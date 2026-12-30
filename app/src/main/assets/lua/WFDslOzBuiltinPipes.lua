--[[----------------------------------------------------------------------------

WFDslOzBuiltinPipes.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe and its suppliers, if any. The intellectual and technical concepts
contained herein are proprietary to Adobe and its suppliers and are protected
by all applicable intellectual property laws, including trade secret and
copyright laws. Dissemination of this information or reproduction of this
material is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]


-- Pipe operator registry plus the phase-1 built-ins: single, filter, map.
--
-- Extensions registered at runtime (phase 3) share this same registry and
-- the same contract. An operator record is:
--
--     {
--         level = 'element' | 'array',
--         execute = function( input, argsAst, ctx ) -> result
--             -- may also return an Rx Observable; the evaluator flattens.
--             -- 'argsAst' is whatever the parser produced for this pipe's
--             -- args (a value_* AST node for generic pipes; a cond AST for
--             -- filter; a map-body descriptor for map; nil for single).
--             -- 'ctx' is the evaluator context with:
--             --   ctx.materializeValue( valueAst ) -> concrete Lua value
--             --   ctx.derefPath( tbl, pathList )   -> nested lookup
--         end,
--     }
--
-- The filter and map built-ins have specialised arg ASTs produced by the
-- parser (see WFDslOzParser: parseFilterBody, parseMapBody). All other
-- operators receive a generic value_* AST node and decode it via
-- ctx.materializeValue as needed.


local Rx = require 'Rx'
local rapidjson = require 'rapidjson'
local KSIdGenerator = require 'KSIdGenerator'

local Observable = Rx.Observable

-- Sentinel for an explicit JSON null. The map/projection pipes emit this
-- (a rapidjson.null value) for a missing leaf so the slot survives rapidjson
-- serialization on the return path, rather than collapsing the array length
-- the way a bare Lua nil would.
local json_null = rapidjson.null


local WFDslOzBuiltinPipes = {}


--============================================================================--
-- Registry object
--============================================================================--


local Registry = {}
Registry.__index = Registry

--------------------------------------------------------------------------------

function Registry.new()
	return setmetatable( { _ops = {} }, Registry )
end

--------------------------------------------------------------------------------

function Registry:register( name, operator )
	assert( type( name ) == 'string',
		'operator name must be a string' )
	assert( type( operator ) == 'table',
		'operator must be a table with level and execute' )
	assert( operator.level == 'element' or operator.level == 'array',
		"operator.level must be 'element' or 'array'" )
	assert( type( operator.execute ) == 'function',
		'operator.execute must be a function' )
	self._ops[ name ] = operator
end

--------------------------------------------------------------------------------

function Registry:get( name )
	return self._ops[ name ]
end


WFDslOzBuiltinPipes.Registry = Registry


--============================================================================--
-- Pipe-body helpers (in-memory condition evaluator + map-body applier).
--
-- These reuse the same condition AST that the bracket filter produces, so
-- '| filter .score >= 0.8' and 'assets[score>=0.8]' go through the same
-- cond AST shape. The difference is execution: brackets are handed to the
-- resolver (SQL); pipes evaluate in Lua against the current $1 array.
--============================================================================--


-- Extract a concrete Lua value from a (frozen) value AST node. The
-- evaluator is responsible for freezing out value_reg nodes before handing
-- the AST to a pipe, so encountering one here is a programmer error.
local function materializeValue( node )
	if node == nil then return nil end
	local t = node.type
	if t == 'value_string' then return node.value end
	if t == 'value_number' then return node.value end
	if t == 'value_bool' then return node.value end
	if t == 'value_null' then return nil end
	if t == 'value_array' then
		-- A null element must survive as json_null, not a bare Lua nil: a nil
		-- would leave a hole, and ipairs/# over the resulting array are then
		-- undefined -- silently dropping every element after the hole (same
		-- hazard rankDeref below already guards against for map projections).
		local out = {}
		for i, item in ipairs( node.items ) do
			local v = materializeValue( item )
			out[ i ] = v == nil and json_null or v
		end
		return rapidjson.array( out )
	end
	if t == 'value_object' then
		local out = {}
		for _, entry in ipairs( node.entries ) do
			local key = entry.key
			if type( key ) == 'table' then
				-- Should have been frozen to a concrete string at
				-- evaluator time.
				error( 'materializeValue: unfrozen register-key in object' )
			end
			-- An explicit null value must survive as json_null, not a bare Lua
			-- nil: a nil would DROP the key entirely (Lua table semantics),
			-- diverging from wf where '{ k: null }' keeps k with a null value.
			-- Symmetric with the value_array branch above.
			local v = materializeValue( entry.value )
			out[ key ] = v == nil and json_null or v
		end
		return out
	end
	if t == 'value_reg' then
		error( 'materializeValue: unfrozen value_reg (evaluator bug)' )
	end
	if t == 'value_uuid' then
		-- A `uuid` reaching materialize is a per-element map-body value (the
		-- evaluator's freezeMapBody deliberately leaves map-body uuids unfrozen so
		-- each element gets a fresh id, per spec Section 4.4 "inside a per-element body it
		-- generates once per element"). Every other context pre-freezes uuid to a
		-- value_string up front, so it never arrives here.
		return KSIdGenerator.uuidInLowercaseHex()
	end
	error( 'materializeValue: unknown value node type ' .. tostring( t ) )
end

--------------------------------------------------------------------------------

-- Dereference a dotted field path against a row. Walks each segment
-- one at a time, returning nil for any missing intermediate. We do
-- the loop manually rather than calling derefOpt(row, unpack(path))
-- because Lua's `and`/`or` short-circuit only carries the FIRST
-- return value, which would silently truncate a multi-segment path
-- to a single-segment one. (Real bug caught in phase 3.)
--
-- WF convention: 'payload' is a logical alias for the doc itself.
-- WF doc-store -> index-store map functions read fields like name,
-- captureDate, develop directly off the top-level doc; nothing is
-- bucketed under a synthetic 'payload' key. The DSLOzQL spec uses
-- '.payload.X' in its examples (because that's the upstream TS
-- impl's shape). To make spec-style scripts run against WF docs
-- without needing rewrites, treat 'payload' as a no-op step when
-- the current row has no real 'payload' field. Junction docs that
-- genuinely carry a 'payload' field still resolve normally.
local function derefPath( row, path )
	if row == nil or path == nil or #path == 0 then return row end
	local cur = row
	for _, key in ipairs( path ) do
		if type( cur ) ~= 'table' then return nil end
		if key == 'payload' and cur.payload == nil then
			-- Skip; the doc itself is the payload.
		else
			cur = cur[ key ]
		end
	end
	return cur
end

--------------------------------------------------------------------------------

-- Rank-polymorphic dereference for 'map .field' (DSLOzPath sections 4.4 and
-- 11.3). Recurses into nested arrays so the projection preserves the input's
-- nesting shape, and emits the json_null sentinel for a missing leaf so the
-- element keeps its array slot through rapidjson serialization. A bare Lua
-- nil would leave a hole that rapidjson drops, collapsing the array length.
local function rankDeref( elem, path )
	if #path > 0 and type( elem ) == 'table' and elem[ 1 ] ~= nil then
		local out = {}
		for i = 1, #elem do
			out[ i ] = rankDeref( elem[ i ], path )
		end
		return out
	end
	local v = derefPath( elem, path )
	if v == nil then return json_null end
	return v
end

--------------------------------------------------------------------------------

-- Canonical key for a sibling-lookup descriptor. Used to dedupe lookups
-- across a cond / map-body AST and to index the prefetched result map.
local function lookupKey( root, keyPath, navs, tailPath )
	return root .. '\0' .. table.concat( keyPath, '.' )
			.. '\0' .. table.concat( navs or {}, '.' )
			.. '\0' .. table.concat( tailPath, '.' )
end

--------------------------------------------------------------------------------

-- Walk a cond AST or map-body AST and collect every distinct
-- sibling-lookup descriptor (DSLOzQL section 11.1 '[.expr]' form). Returns
-- a list of { key, root, keyPath, navs, tailPath } - the 'key' is the
-- canonical lookup key, used by the prefetch result map.
local function collectLookups( node, out, seen )
	out = out or {}
	seen = seen or {}
	if node == nil then return out end
	local t = node.type or node.kind

	if t == 'cond_lookup_binop' then
		local L = node.lookup
		local k = lookupKey( L.root, L.keyPath, L.navs, L.tailPath )
		if not seen[ k ] then
			seen[ k ] = true
			out[ #out + 1 ] = { key = k, root = L.root,
				keyPath = L.keyPath, navs = L.navs or {},
				tailPath = L.tailPath }
		end
		-- The RHS may itself be a sibling-lookup operand (DSL V2 Section 6).
		collectLookups( node.value, out, seen )
		return out
	end

	if t == 'cond_binop' then
		-- The RHS may be a sibling-lookup operand (a catalog re-fetch used as
		-- a comparison operand, DSL V2 Section 6). Collect it for batch prefetch.
		collectLookups( node.value, out, seen )
		return out
	end

	if t == 'cond_pipe_binop' then
		-- The per-row `(@.path | op ...)` LHS holds no sibling lookups, but the
		-- RHS may be a value_lookup / value_element_pipe operand (DSL V2 Section 6).
		collectLookups( node.value, out, seen )
		return out
	end

	if t == 'cond_expr_binop' then
		collectLookups( node.left, out, seen )
		collectLookups( node.right, out, seen )
		return out
	end

	if t == 'cond_expr_in' then
		collectLookups( node.left, out, seen )
		collectLookups( node.values, out, seen )
		return out
	end

	if t == 'value_array' then
		for _, item in ipairs( node.items or {} ) do
			collectLookups( item, out, seen )
		end
		return out
	end

	if t == 'value_lookup' then
		-- Sibling-lookup used as a comparison operand (either side). Same
		-- descriptor as a cond_lookup_binop LHS / a map-body sibling_lookup.
		local k = lookupKey( node.root, node.keyPath,
			node.navs, node.tailPath )
		if not seen[ k ] then
			seen[ k ] = true
			out[ #out + 1 ] = { key = k, root = node.root,
				keyPath = node.keyPath, navs = node.navs or {},
				tailPath = node.tailPath }
		end
		return out
	end

	if t == 'sibling_lookup' then
		-- Map-body sibling-lookup descriptor (same shape, different
		-- carrier).
		local k = lookupKey( node.root, node.keyPath,
			node.navs, node.tailPath )
		if not seen[ k ] then
			seen[ k ] = true
			out[ #out + 1 ] = { key = k, root = node.root,
				keyPath = node.keyPath, navs = node.navs or {},
				tailPath = node.tailPath }
		end
		return out
	end

	if t == 'object_literal' then
		-- Per-row object literal in a map body. Recurse into each
		-- entry's body to collect any embedded sibling lookups.
		for _, entry in ipairs( node.entries ) do
			collectLookups( entry.body, out, seen )
		end
		return out
	end

	if t == 'tuple' then
		-- Tuple map body. Recurse into each element body.
		for _, item in ipairs( node.items ) do
			collectLookups( item, out, seen )
		end
		return out
	end

	if t == 'cond_and' or t == 'cond_or' then
		collectLookups( node.left, out, seen )
		collectLookups( node.right, out, seen )
	elseif t == 'cond_not' then
		collectLookups( node.cond, out, seen )
	end
	return out
end

--------------------------------------------------------------------------------

-- Build a frozen query spec for one sibling-lookup batch fetch:
-- 'root[id in keys].(id; tailPath)'. The record projection forces the
-- doc-fetch path on WFDslOzWFResolver when tailPath is multi-segment;
-- for single-segment tailPaths the resolver may use the index path
-- (and will require the column to be in the index schema).
local function makeLookupSpec( root, keys, tailPath )
	local items = {}
	for i, k in ipairs( keys ) do
		items[ i ] = { type = 'value_string', value = k }
	end
	return {
		verb = 'query',
		sigil = nil,
		root = root,
		filter = {
			type = 'cond_in',
			field = { 'id' },
			values = { type = 'value_array', items = items },
		},
		navs = {},
		projection = {
			type = 'proj_record',
			items = {
				{ key = 'id', path = { 'id' } },
				{ key = '__v', path = tailPath },
			},
		},
		forceQuiesce = false,
	}
end

--------------------------------------------------------------------------------

-- A sibling lookup whose tail crosses a relationship cannot use the field-only
-- batch projection above: navigation changes the result root, and the resolver
-- owns the join columns. Execute the ordinary catalog query for one distinct
-- key and cache its result for all rows carrying that key.
local function makeNavigatedLookupSpec( root, key, navs, tailPath )
	local navAsts = {}
	for i, name in ipairs( navs ) do
		navAsts[ i ] = { name = name, filter = nil }
	end
	local projection = nil
	if #tailPath > 0 then
		projection = { type = 'proj_single', path = tailPath }
	end
	return {
		verb = 'query',
		sigil = nil,
		root = root,
		filter = {
			type = 'cond_pk',
			ref = { type = 'value_string', value = key },
		},
		navs = navAsts,
		projection = projection,
		forceQuiesce = false,
	}
end

--------------------------------------------------------------------------------

-- For each lookup descriptor, walk the input rows extracting distinct
-- key values, issue one batch query, and build a map of key -> projected
-- value. Returns Observable<{ [lookupKey] = { [key] = value, ... } }>.
local function prefetchLookups( input, lookups, ctx )
	if #lookups == 0 then return Observable.just( {} ) end

	local function step( i, results )
		if i > #lookups then return Observable.just( results ) end
		local L = lookups[ i ]
		local keys = {}
		local seenKeys = {}
		for _, row in ipairs( input ) do
			local k = derefPath( row, L.keyPath )
			if k ~= nil and not seenKeys[ k ] then
				seenKeys[ k ] = true
				keys[ #keys + 1 ] = k
			end
		end
		if #keys == 0 then
			results[ L.key ] = {}
			return step( i + 1, results )
		end
		if #L.navs > 0 then
			-- TODO [sewillia 2026-08-06]: this issues one navigated query per
			-- distinct key and chains them through flatMap, so both round trips
			-- and subscription depth grow O(#keys) (PR #6261 review). Batching is
			-- not available -- a nav changes the result root, so
			-- makeNavigatedLookupSpec can't take a key set (see its comment) --
			-- and the resolver has no concurrent-query precedent (reads quiesce),
			-- so a zip fan-out is unsafe. The fix is a flat sequential drain that
			-- keeps subscription depth constant, mirroring evalScript's serial
			-- state-machine sequencer; deferred as its own change since it is a
			-- delicate async rewrite of a working path.
			local valuesByKey = {}
			local function fetchKey( keyIndex )
				if keyIndex > #keys then
					results[ L.key ] = valuesByKey
					return step( i + 1, results )
				end
				local key = keys[ keyIndex ]
				local spec = makeNavigatedLookupSpec(
					L.root, key, L.navs, L.tailPath )
				return ctx.resolver:query( spec ):take( 1 ):flatMap( function( value )
					valuesByKey[ key ] = value
					return fetchKey( keyIndex + 1 )
				end )
			end
			return fetchKey( 1 )
		end
		local spec = makeLookupSpec( L.root, keys, L.tailPath )
		local raw = ctx.resolver:query( spec )
		return raw:take( 1 ):flatMap( function( rows )
			local m = {}
			if type( rows ) == 'table' then
				for _, r in ipairs( rows ) do
					if type( r ) == 'table' and r.id ~= nil then
						m[ r.id ] = r.__v
					end
				end
			end
			results[ L.key ] = m
			return step( i + 1, results )
		end )
	end

	return step( 1, {} )
end

--------------------------------------------------------------------------------

-- Evaluate a bracket/pipe condition AST against a single row. Returns a
-- Lua boolean. 'lookupMaps' is the prefetched-lookup result table from
-- prefetchLookups (or nil when the cond has no sibling lookups).
-- Forward declaration: a per-row `(@.path | op ...)` sub-pipeline evaluator
-- (Step 7.3a), defined after the base operators (single/count/deal/slice) it
-- dispatches to. Shared by the map body (element_pipe) and the filter predicate
-- (cond_pipe_binop / value_element_pipe operands).
local applyElementPipe

local function evalCondOnRow( cond, row, lookupMaps )
	local t = cond.type

	-- Resolve a value_lookup operand (a sibling-lookup / catalog re-fetch used
	-- as a comparison operand, DSL V2 Section 6) against the prefetched maps for this
	-- row - same mechanism as a cond_lookup_binop LHS.
	local function resolveLookupOperand( vl )
		local k = lookupKey( vl.root, vl.keyPath, vl.navs, vl.tailPath )
		local map = lookupMaps and lookupMaps[ k ]
		if map == nil then
			error( 'evalCondOnRow: missing prefetched lookup for '
					.. k .. '; collectLookups out of sync with eval' )
		end
		local rowKey = derefPath( row, vl.keyPath )
		local value = rowKey ~= nil and map[ rowKey ] or nil
		if vl.pipes ~= nil and #vl.pipes > 0 then
			value = applyElementPipe( value, {}, vl.pipes, {} )
		end
		return value
	end

	-- Resolve a comparison RHS value node against the row: a value_field derefs
	-- a current-element path, a value_lookup resolves a prefetched sibling
	-- lookup, everything else is a materialized literal.
	local function resolveRhs( value )
		if value ~= nil and value.type == 'value_field' then
			return derefPath( row, value.path )
		end
		if value ~= nil and value.type == 'value_lookup' then
			return resolveLookupOperand( value )
		end
		if value ~= nil and value.type == 'value_element_pipe' then
			-- Per-row `(@.path | op ...)` operand (Step 7.3a): run it for this row.
			return applyElementPipe( row, value.path, value.pipes, value.tail )
		end
		return materializeValue( value )
	end

	local function compareValues( lhs, op, rhs )
		if lhs == json_null then lhs = nil end
		if rhs == json_null then rhs = nil end
		if op == '=' then return lhs == rhs end
		if op == '!=' then return lhs ~= rhs end
		if lhs == nil or rhs == nil then return false end
		if op == '>' then return lhs > rhs end
		if op == '>=' then return lhs >= rhs end
		if op == '<' then return lhs < rhs end
		if op == '<=' then return lhs <= rhs end
		error( 'evalCondOnRow: unknown op ' .. tostring( op ) )
	end

	if t == 'cond_binop' then
		local lhs = derefPath( row, cond.field )
		-- DSL V2 Section 6: the RHS is a general expression - a current-element field
		-- (value_field), a sibling-lookup (value_lookup), or a value literal.
		local rhs = resolveRhs( cond.value )
		return compareValues( lhs, cond.op, rhs )
	end

	if t == 'cond_lookup_binop' then
		local L = cond.lookup
		local k = lookupKey( L.root, L.keyPath, L.navs, L.tailPath )
		local map = lookupMaps and lookupMaps[ k ]
		if map == nil then
			error( 'evalCondOnRow: missing prefetched lookup for '
					.. k .. '; collectLookups out of sync with eval' )
		end
		local rowKey = derefPath( row, L.keyPath )
		local lhs = rowKey ~= nil and map[ rowKey ] or nil
		if L.pipes ~= nil and #L.pipes > 0 then
			lhs = applyElementPipe( lhs, {}, L.pipes, {} )
		end
		-- DSL V2 Section 6: the RHS may also be a field / sibling-lookup / literal.
		local rhs = resolveRhs( cond.value )
		return compareValues( lhs, cond.op, rhs )
	end

	if t == 'cond_pipe_binop' then
		-- Per-row `(@.path | op ...)` LHS (Step 7.3a): run the sub-pipeline for
		-- this row, then compare against the resolved RHS (field / lookup /
		-- literal / another per-row pipe).
		local lhs = applyElementPipe( row, cond.pipe.path,
				cond.pipe.pipes, cond.pipe.tail )
		local rhs = resolveRhs( cond.value )
		return compareValues( lhs, cond.op, rhs )
	end

	if t == 'cond_expr_binop' then
		return compareValues(
			resolveRhs( cond.left ), cond.op, resolveRhs( cond.right ) )
	end

	if t == 'cond_expr_in' then
		local lhs = resolveRhs( cond.left )
		for _, value in ipairs( cond.values.items or {} ) do
			if compareValues( lhs, '=', resolveRhs( value ) ) then return true end
		end
		return false
	end

	if t == 'cond_in' then
		local lhs = derefPath( row, cond.field )
		local arr = materializeValue( cond.values )
		for _, v in ipairs( arr ) do
			if lhs == v then return true end
		end
		return false
	end

	if t == 'cond_undefined' then
		-- `eq null` / `ne null`. A missing key derefs to a bare Lua nil; an
		-- EXPLICIT null value (e.g. the `null` in a `{ x: null }` literal, or an
		-- array-slot sentinel) derefs to the json_null sentinel. Per DSL V2 M3 a
		-- missing field and an explicit null are the SAME absent value, so both
		-- must satisfy the IS NULL test.
		local v = derefPath( row, cond.field )
		return v == nil or v == json_null
	end

	if t == 'cond_pk' then
		error( "cond_pk (primary-key shorthand) is not valid in a pipe filter" )
	end

	if t == 'cond_and' then
		return evalCondOnRow( cond.left, row, lookupMaps )
				and evalCondOnRow( cond.right, row, lookupMaps )
	end

	if t == 'cond_or' then
		return evalCondOnRow( cond.left, row, lookupMaps )
				or evalCondOnRow( cond.right, row, lookupMaps )
	end

	if t == 'cond_not' then
		return not evalCondOnRow( cond.cond, row, lookupMaps )
	end

	error( 'evalCondOnRow: unknown condition type ' .. tostring( t ) )
end


--============================================================================--
-- Built-in operators
--============================================================================--


-- A "scalar" for array-op purposes is either a bare value (string / number /
-- boolean) or a single record (a dict-shaped table with no positional [1]).
-- isObjectScalar identifies the latter.
local function isObjectScalar( v )
	return v ~= json_null and type( v ) == 'table'
		and v[ 1 ] == nil and next( v ) ~= nil
end

--------------------------------------------------------------------------------

-- Normalise an array-op input so a scalar (a bare value OR a single record)
-- is treated as a 1-element array. An array stays an array; an empty table
-- stays the empty array; nil stays nil (callers decide whether nil is an
-- error or an empty result).
local function asArrayInput( input )
	if input == nil or input == json_null then return nil end
	if type( input ) ~= 'table' or isObjectScalar( input ) then
		return { input }
	end
	return input
end

--------------------------------------------------------------------------------

-- single - array-level. Requires $1 to be an array of exactly one element;
-- returns the element. Zero or many is an error.
local singleOp = {
	level = 'array',
	execute = function( input )
		-- Spec section 4.3: "single unwraps a single-element array; scalar
		-- input passes through unchanged; errors on 0 or >1 elements." A
		-- scalar (a bare value or a single record) is normalised to a
		-- 1-element array so it unwraps back to itself; null/undefined (Lua
		-- nil) is not a value and remains an error.
		local arr = asArrayInput( input )
		if arr == nil then
			error( '| single: expected array or scalar, got null' )
		end
		local n = #arr
		if n ~= 1 then
			error( string.format(
				'| single: expected exactly one element, got %d', n ) )
		end
		return arr[ 1 ]
	end,
}

--------------------------------------------------------------------------------

-- filter - array-level. argsAst is a condition AST (see parseFilterBody).
-- Evaluates against each element in Lua. When the cond uses a
-- sibling-lookup '[.expr]' (DSLOzQL section 11.1), pre-fetches the looked-up
-- values in a single batch resolver query before applying the filter.
local filterOp = {
	level = 'array',
	execute = function( input, argsAst, ctx )
		-- A scalar (a bare value or a single record) filters as a 1-element
		-- array, so 'filter <cond>' over a scalar yields [scalar] when the
		-- predicate holds and [] when it does not. null stays the empty array.
		input = asArrayInput( input )
		if input == nil then return {} end
		local lookups = collectLookups( argsAst )
		if #lookups == 0 then
			local out = {}
			for _, row in ipairs( input ) do
				if evalCondOnRow( argsAst, row, nil ) then
					out[ #out + 1 ] = row
				end
			end
			return out
		end
		return prefetchLookups( input, lookups, ctx )
				:map( function( maps )
			local out = {}
			for _, row in ipairs( input ) do
				if evalCondOnRow( argsAst, row, maps ) then
					out[ #out + 1 ] = row
				end
			end
			return out
		end )
	end,
}

--------------------------------------------------------------------------------

-- map - array-level (but rank-polymorphic for scalars: if input is not an
-- array, apply the body once). argsAst is a map-body descriptor from
-- parseMapBody: { kind = 'element_path', path = {...} },
-- { kind = 'value', value = <frozen value AST> },
-- { kind = 'sibling_lookup', root, keyPath, navs, tailPath } per DSLOzQL section 11.1, or
-- { kind = 'object_literal', entries = [{ key, body }, ...] } where each
-- nested body is recursively a map-body descriptor.
local mapOp = {
	level = 'array',
	execute = function( input, argsAst, ctx )
		-- Recursive per-element apply. 'body' may be the top-level
		-- argsAst or any nested entry body inside an object_literal.
		local function applyBody( body, elem, maps )
			if body.kind == 'element_path' then
				return rankDeref( elem, body.path )
			end
			if body.kind == 'element_pipe' then
				-- Per-row sub-pipeline `(@.path | op ...)` (Step 7.3a): run it
				-- once for this element via the shared helper (same evaluator
				-- the filter predicate `cond_pipe_binop` uses).
				return applyElementPipe( elem, body.path, body.pipes, body.tail )
			end
			if body.kind == 'value' then
				-- An explicit null literal ('map { k: null }') must survive as
				-- json_null so the key is kept; a bare Lua nil would drop it.
				-- A nil from a MISSING projection (element_path / sibling_lookup
				-- below) is still dropped, as an absent field should be.
				local v = materializeValue( body.value )
				if v == nil then return json_null end
				return v
			end
			if body.kind == 'sibling_lookup' then
				local k = lookupKey( body.root,
					body.keyPath, body.navs, body.tailPath )
				local map = maps and maps[ k ]
				local rk = derefPath( elem, body.keyPath )
				if rk == nil or map == nil then return nil end
				local value = map[ rk ]
				if body.pipes ~= nil and #body.pipes > 0 then
					value = applyElementPipe( value, {}, body.pipes, {} )
				end
				return value
			end
			if body.kind == 'object_literal' then
				local out = {}
				for _, entry in ipairs( body.entries ) do
					local value = applyBody( entry.body, elem, maps )
					out[ entry.key ] = value == nil and json_null or value
				end
				return out
			end
			if body.kind == 'body_projection' then
				local value = applyBody( body.body, elem, maps )
				return rankDeref( value, body.path )
			end
			if body.kind == 'nested_map' then
				local source = applyBody( body.source, elem, maps )
				if type( source ) == 'table' and source[ 1 ] ~= nil then
					local out = {}
					for i, child in ipairs( source ) do
						out[ i ] = applyBody( body.body, child, maps )
					end
					return rapidjson.array( out )
				end
				if type( source ) == 'table' and next( source ) == nil then
					return rapidjson.array( {} )
				end
				return applyBody( body.body, source, maps )
			end
			if body.kind == 'tuple' then
				-- A tuple can only appear nested inside an object-literal
				-- entry now (a bare top-level 'map [ ... ]' is a parse
				-- error -- see parseMapBody's isTopLevel guard), e.g.
				-- 'map { ref: [.a, .b] }' shapes the 'ref' field into a
				-- positional array by applying each element body.
				local out = {}
				for i, item in ipairs( body.items ) do
					local value = applyBody( item, elem, maps )
					out[ i ] = value == nil and json_null or value
				end
				return rapidjson.array( out )
			end
			error( '| map: unknown body kind ' .. tostring( body.kind ) )
		end
		local function applyOne( elem, maps )
			return applyBody( argsAst, elem, maps )
		end
		-- Rank polymorphism: an array-shaped input (table with a [1])
		-- maps each element; everything else (scalar, nil, dict-like
		-- table) applies the body once. An empty table coming from
		-- filterOp is treated as the empty array (zero element-wise
		-- applications) rather than as a scalar.
		if type( input ) == 'table' and next( input ) == nil then
			return {}
		end
		local isArray = type( input ) == 'table' and input[ 1 ] ~= nil
		local lookups = collectLookups( argsAst )
		if not isArray then
			-- Scalar branch: no per-element prefetch (a single element
			-- can be looked up inline if needed). Sibling-lookup on a
			-- scalar is unusual but we support it via a 1-element
			-- prefetch to keep the contract consistent.
			--
			if #lookups == 0 then
				local value = applyOne( input, nil )
				return value == nil and json_null or value
			end
			return prefetchLookups( { input }, lookups, ctx )
					:map( function( maps )
				local value = applyOne( input, maps )
				return value == nil and json_null or value
			end )
		end
		if #lookups == 0 then
			local out = {}
			for i, row in ipairs( input ) do
				local value = applyOne( row, nil )
				out[ i ] = value == nil and json_null or value
			end
			return rapidjson.array( out )
		end
		return prefetchLookups( input, lookups, ctx )
				:map( function( maps )
			local out = {}
			for i, row in ipairs( input ) do
				local value = applyOne( row, maps )
				out[ i ] = value == nil and json_null or value
			end
			return rapidjson.array( out )
		end )
	end,
}


--============================================================================--
-- count / deal / slice (path-dialect built-ins, available in both)
--============================================================================--


-- count - array-level. Returns the length of $1 as a scalar integer.
-- Per spec section 11.1: array -> length; null/undefined -> 0;
-- non-array (object / string / number / boolean) -> 1.
local countOp = {
	level = 'array',
	execute = function( input )
		if input == nil or input == json_null then return 0 end
		if type( input ) ~= 'table' then return 1 end
		-- Empty table OR dict-like table with no positional [1] is
		-- treated as a single record (count 1) per the spec's
		-- 'scalar -> 1' rule. Only positionally-indexed tables count
		-- as arrays.
		if input[ 1 ] == nil then
			return next( input ) == nil and 0 or 1
		end
		return #input
	end,
}

--------------------------------------------------------------------------------

-- deal - array-level. Randomly selects N distinct elements from $1
-- without replacement. K's `N?list`. argsAst is a value_number node;
-- materialize() extracts the integer.
local dealOp = {
	level = 'array',
	execute = function( input, argsAst )
		-- null/undefined is not a list (DSLOzPath section 11.5: null -> error).
		if input == nil then
			error( '| deal: expected an array, got null' )
		end
		-- A scalar (a bare value or a single record) deals as a 1-element array.
		input = asArrayInput( input )
		local n = materializeValue( argsAst )
		if type( n ) ~= 'number' then
			error( string.format( '| deal: N must be an integer, got %s',
				tostring( n ) ) )
		end
		if n < 0 then
			error( string.format( '| deal: N must be >= 0, got %d', n ) )
		end
		n = math.floor( n )
		local len = #input
		-- Fisher-Yates shuffle a copy, then take the first n.
		local copy = {}
		for i = 1, len do copy[ i ] = input[ i ] end
		for i = len, 2, -1 do
			local j = math.random( i )
			copy[ i ], copy[ j ] = copy[ j ], copy[ i ]
		end
		local out = {}
		for i = 1, math.min( n, len ) do out[ i ] = copy[ i ] end
		return out
	end,
}

--------------------------------------------------------------------------------

-- slice - array-level. Returns a contiguous sub-array from { offset,
-- count }. Out-of-range offset / count clamps gracefully.
local sliceOp = {
	level = 'array',
	execute = function( input, argsAst )
		-- null/undefined is not a list (DSLOzPath section 11.6: null -> error).
		if input == nil then
			error( '| slice: expected an array, got null' )
		end
		-- A scalar (a bare value or a single record) slices as a 1-element array.
		input = asArrayInput( input )
		local args = materializeValue( argsAst )
		if type( args ) ~= 'table' then
			error( "| slice: expects { offset = N, count = M } object" )
		end
		local offset = args.offset or 0
		local count = args.count or #input
		if type( offset ) == 'number' and offset < 0 then
			error( string.format(
				'| slice: offset must be >= 0, got %d', offset ) )
		end
		if type( count ) == 'number' and count < 0 then
			error( string.format(
				'| slice: count must be >= 0, got %d', count ) )
		end
		local out = {}
		local startIdx = offset + 1  -- 1-indexed
		local endIdx = math.min( offset + count, #input )
		for i = startIdx, endIdx do
			out[ #out + 1 ] = input[ i ]
		end
		return out
	end,
}


-- The synchronous base operators, keyed by name, for the per-row
-- `(@.path | op ...)` sub-pipeline evaluator (Step 7.3a). Only these built-ins
-- are valid inside a per-row pipe; `score` is async and intentionally absent.
local BASE_OPS = {
	single = singleOp,
	count = countOp,
	deal = dealOp,
	slice = sliceOp,
}

-- Evaluate a per-row `(@.path | op ...)` sub-pipeline for one element (assigned to
-- the forward-declared `applyElementPipe`): dereference the current-element
-- field path, apply each base operator in turn, then project any trailing
-- `.field`. rankDeref emits the json_null slot sentinel for a missing field; the
-- operators expect a bare nil (undefined) for "absent", so normalise it.
applyElementPipe = function( elem, path, pipes, tail )
	local v = rankDeref( elem, path )
	if v == json_null then v = nil end
	for _, pipe in ipairs( pipes ) do
		local op = BASE_OPS[ pipe.name ]
		if op == nil then
			error( "per-row (@... | op): '" .. tostring( pipe.name )
				.. "' is not a supported operator "
				.. "(use single / count / deal / slice)" )
		end
		v = op.execute( v, pipe.args )
	end
	if tail ~= nil and #tail > 0 then
		v = rankDeref( v, tail )
		if v == json_null then v = nil end
	end
	return v
end


--============================================================================--
-- Public: populate a registry with the built-ins.
--============================================================================--


function WFDslOzBuiltinPipes.registerInto( registry )
	registry:register( 'single', singleOp )
	registry:register( 'filter', filterOp )
	registry:register( 'map', mapOp )
	registry:register( 'count', countOp )
	registry:register( 'deal', dealOp )
	registry:register( 'slice', sliceOp )
end

--------------------------------------------------------------------------------

-- Convenience: returns a fresh Registry already populated with the
-- built-ins.
function WFDslOzBuiltinPipes.newDefaultRegistry()
	local r = Registry.new()
	WFDslOzBuiltinPipes.registerInto( r )
	return r
end


--============================================================================--
-- Expose internal helpers for the evaluator (which also needs
-- materializeValue / derefPath / evalCondOnRow when freezing specs and when
-- running non-pipe statements that manipulate current $1).
--============================================================================--


WFDslOzBuiltinPipes.materializeValue = materializeValue
WFDslOzBuiltinPipes.derefPath = derefPath
WFDslOzBuiltinPipes.evalCondOnRow = evalCondOnRow


--============================================================================--

return WFDslOzBuiltinPipes
