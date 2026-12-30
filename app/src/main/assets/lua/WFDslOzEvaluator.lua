--[[----------------------------------------------------------------------------

WFDslOzEvaluator.lua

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


-- Evaluator for DslOzQL phase 1.
--
-- The evaluator walks a script AST (from WFDslOzParser), maintains the
-- register file, and sequences statements through RxLua. Each statement is
-- represented as an Observable<state> where state = { registers = {...} },
-- and statements are chained with :flatMap so asynchronous resolver
-- results compose naturally with synchronous register manipulation.
--
-- Phase 1 statement coverage:
--   literal statement (sets $1; also the prepopulation form that replaces the
--     removed 'args' directive)
--   named-register redirect (> $name) -- a sink that binds $1 and consumes it
--   query expression (table_root [filter] nav* projection? pipe_chain?)
--
-- put, del, and toMask are parse-time errors in phase 1 (see
-- WFDslOzParser); this evaluator never sees them.
--
-- Exports:
--
--     WFDslOzEvaluator.run( scriptAst, resolver, opts ) -> Observable<Value>
--
--         opts.registry    - pipe operator registry; defaults to a fresh
--                            registry pre-populated with the built-ins
--                            (single, count, deal, slice, score, filter,
--                            map). If you supply your own, you are
--                            responsible for including the built-ins.
--         opts.initialRegs - pre-populated register file. Defaults to
--                            empty ($1..$N all nil).
--         opts.trace       - optional function(event) called after each
--                            statement. See evalScript for the event
--                            shape. Use for debugging/shape probing.
--
--     The returned Observable emits the final value of $1 and completes.
--     Errors are delivered via the Observable's error channel.


local Rx = require 'Rx'
local KSIdGenerator = require 'KSIdGenerator'
local rapidjson = require 'rapidjson'

local WFDslOzBuiltinPipes = require 'WFDslOzBuiltinPipes'

local Observable = Rx.Observable

local materializeValue = WFDslOzBuiltinPipes.materializeValue
local derefPath        = WFDslOzBuiltinPipes.derefPath
local evalCondOnRow    = WFDslOzBuiltinPipes.evalCondOnRow

-- Reserved register-file key carrying the write-sandbox album id for this run
-- (resolved once by the runtime, seeded in run()). It is a string key, so it
-- never collides with the numeric register indices and rides through every
-- register-file copy (withRegister / evalExprRoot / ...). freezeValue reads it
-- to resolve the `sandboxuuid` reserved literal (value_sandboxuuid). Prefixed
-- with '\0' (unreachable from the lexer, which never emits NUL in an
-- identifier) so a user-authored `$name` register can never collide with,
-- read, or clobber this key via `> $sandboxAlbumId`.
local kSandboxRegKey = '\0sandboxAlbumId'


local WFDslOzEvaluator = {}


--============================================================================--
-- Utilities: Lua-value <-> value AST node conversions
--============================================================================--


-- Wrap a raw Lua value in a concrete value_* AST node. Used when freezing
-- value_reg nodes: the register holds a Lua value, and resolvers expect a
-- frozen AST.
local function wrapLuaValue( v )
	if v == nil then return { type = 'value_null' } end
	-- The map/projection pipes emit the rapidjson.null sentinel for a missing
	-- field so the slot survives rapidjson serialization on the return path.
	-- When such a value is frozen out of a register -- e.g. a captured
	-- projection ($N) interpolated into a 'sql' or 'put' body -- treat the
	-- sentinel as an explicit JSON null rather than erroring on its Lua type.
	if v == rapidjson.null then return { type = 'value_null' } end
	if type( v ) == 'string' then
		return { type = 'value_string', value = v }
	end
	if type( v ) == 'number' then
		return { type = 'value_number', value = v }
	end
	if type( v ) == 'boolean' then
		return { type = 'value_bool', value = v }
	end
	if type( v ) == 'table' then
		-- Array-shaped (at least one positive integer index) -> value_array.
		-- Also treat an empty table as value_array since Lua cannot
		-- distinguish empty-list from empty-dict and the common case
		-- flowing through the evaluator is array-shaped registers.
		if v[ 1 ] ~= nil or next( v ) == nil then
			local items = {}
			for i, item in ipairs( v ) do
				items[ i ] = wrapLuaValue( item )
			end
			return { type = 'value_array', items = items }
		end
		-- Dict-shaped -> value_object.
		local entries = {}
		for k, val in pairs( v ) do
			entries[ #entries + 1 ] = {
				key = tostring( k ),
				value = wrapLuaValue( val ),
			}
		end
		return { type = 'value_object', entries = entries }
	end
	error( 'wrapLuaValue: unsupported Lua type ' .. type( v ) )
end


--============================================================================--
-- Value/cond freezing
--============================================================================--


-- Resolve value_reg and value_uuid nodes against the current register file,
-- producing an AST containing only concrete value_* nodes. All other nodes
-- pass through unchanged.
local function freezeValue( node, registers, resolved, keepUuid )
	if node == nil then return nil end
	local t = node.type

	if t == 'value_query' then
		-- A `(expr)` / catalog-path sub-pipeline hole. Two resolution paths:
		--  (1) Pre-resolved into the `resolved` map (an array/object-literal
		--      element via evalLiteralStmt, or a filter-operand via the
		--      operator_stmt case) -- freeze the resolved value in its place.
		--  (2) Carried in a cond_pk (a mid-path `.(expr)` substitution) -- it is
		--      resolved LATER by resolveSubqueries, so freezing must PASS IT
		--      THROUGH unchanged (as the pre-migration code did).
		local r = resolved and resolved[ node ]
		if r ~= nil then
			return freezeValue( r, registers, resolved, keepUuid )
		end
		return node
	end

	if t == 'value_reg' then
		-- K-style rank-polymorphic path lookup: when the current
		-- value is an array, map the rest of the path across each
		-- element. This is the spec's section 1.2 model - operations on a
		-- single record return a record; operations on an array of
		-- records map element-wise. Combined with the 'payload'
		-- no-op alias.
		local function walkRegPath( v, path, idx )
			-- Nothing left to navigate: the value itself is the result.
			if idx > #path then return v end
			-- Rank-polymorphic: an array maps the remaining path across each
			-- element, preserving length. An empty array must be recognised
			-- as an array (map over zero elements -> empty array), NOT treated
			-- as an object to navigate into -- hence the `next(v) == nil` arm,
			-- matching wrapLuaValue's own empty-table-is-array convention. A
			-- missing per-element leaf becomes the json_null sentinel so the
			-- array slot survives; a bare Lua nil would leave a hole and
			-- collapse the array under ipairs/#.
			if type( v ) == 'table' and ( v[ 1 ] ~= nil or next( v ) == nil ) then
				local out = {}
				for i = 1, #v do
					local r = walkRegPath( v[ i ], path, idx )
					out[ i ] = r == nil and rapidjson.null or r
				end
				return out
			end
			-- Object (or a scalar, which has no fields): navigate one segment.
			if type( v ) ~= 'table' then return nil end
			local key = path[ idx ]
			if key == 'payload' and v.payload == nil then
				-- 'payload' is a no-op alias when the doc IS the payload.
				return walkRegPath( v, path, idx + 1 )
			end
			return walkRegPath( v[ key ], path, idx + 1 )
		end
		local v = walkRegPath( registers[ node.index ], node.path, 1 )
		return wrapLuaValue( v )
	end

	if t == 'value_uuid' then
		-- In a per-element map body (keepUuid) leave `uuid` UNFROZEN so each
		-- element materializes a fresh id (spec Section 4.4). Everywhere else resolve it
		-- once up front (a write-path key / create signal is a single id).
		if keepUuid then return node end
		return { type = 'value_string',
				value = KSIdGenerator.uuidInLowercaseHex() }
	end

	if t == 'value_sandboxuuid' then
		-- Resolves to the write-sandbox folder id, seeded once per run into the
		-- register file by run() (design decision 2: the sandbox always exists,
		-- so there is no create/error branch beyond the not-configured guard).
		local id = registers[ kSandboxRegKey ]
		if id == nil then
			error( 'sandboxuuid is unavailable -- no write-sandbox album is ' ..
					'configured for this runtime' )
		end
		return { type = 'value_string', value = id }
	end

	if t == 'value_array' then
		local items = {}
		for i, item in ipairs( node.items ) do
			items[ i ] = freezeValue( item, registers, resolved, keepUuid )
		end
		return { type = 'value_array', items = items }
	end

	if t == 'value_object' then
		local entries = {}
		for _, entry in ipairs( node.entries ) do
			local key = entry.key
			if type( key ) == 'table' then
				-- $N-keyed entry - resolve to a concrete string.
				local keyFrozen = freezeValue( key, registers, resolved )
				local concrete = materializeValue( keyFrozen )
				if concrete == nil then
					error( 'object key resolved to null' )
				end
				key = tostring( concrete )
			end
			entries[ #entries + 1 ] = {
				key = key,
				value = freezeValue( entry.value, registers, resolved, keepUuid ),
			}
		end
		return { type = 'value_object', entries = entries }
	end

	if t == 'value_element_pipe' then
		-- Per-row `(@.path | op ...)` used as a comparison operand (Step 7.3a).
		-- Freeze each pipe's args so a $name/uuid inside (e.g. `deal $n`) is
		-- resolved before the operator runs; the ops here are only
		-- single/count/deal/slice, whose args are a plain value node (or nil).
		local pipes = {}
		for i, pipe in ipairs( node.pipes ) do
			local args = pipe.args
			if type( args ) == 'table' and args.type ~= nil then
				args = freezeValue( args, registers, resolved )
			end
			pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
		end
		return { type = 'value_element_pipe', path = node.path,
			pipes = pipes, tail = node.tail }
	end

	if t == 'value_lookup' and node.pipes ~= nil then
		local pipes = {}
		for i, pipe in ipairs( node.pipes ) do
			local args = pipe.args
			if type( args ) == 'table' and args.type ~= nil then
				args = freezeValue( args, registers, resolved )
			end
			pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
		end
		return { type = 'value_lookup', root = node.root,
			keyPath = node.keyPath, navs = node.navs or {},
			tailPath = node.tailPath, pipes = pipes }
	end

	-- Already concrete (string/number/bool/null/undefined) - pass through.
	return node
end

--------------------------------------------------------------------------------

local function freezeCond( cond, registers, resolved )
	if cond == nil then return nil end
	local t = cond.type

	if t == 'cond_pk' then
		return { type = 'cond_pk', ref = freezeValue( cond.ref, registers, resolved ) }
	end

	if t == 'cond_binop' then
		return {
			type = 'cond_binop',
			field = cond.field,
			op = cond.op,
			value = freezeValue( cond.value, registers, resolved ),
		}
	end

	if t == 'cond_in' then
		return {
			type = 'cond_in',
			field = cond.field,
			values = freezeValue( cond.values, registers, resolved ),
		}
	end

	if t == 'cond_undefined' then
		return cond
	end

	if t == 'cond_and' then
		return {
			type = 'cond_and',
			left = freezeCond( cond.left, registers, resolved ),
			right = freezeCond( cond.right, registers, resolved ),
		}
	end

	if t == 'cond_or' then
		return {
			type = 'cond_or',
			left = freezeCond( cond.left, registers, resolved ),
			right = freezeCond( cond.right, registers, resolved ),
		}
	end

	if t == 'cond_not' then
		return {
			type = 'cond_not',
			cond = freezeCond( cond.cond, registers, resolved ),
		}
	end

	if t == 'cond_lookup_binop' then
		local lookup = cond.lookup
		if lookup.pipes ~= nil then
			local pipes = {}
			for i, pipe in ipairs( lookup.pipes ) do
				local args = pipe.args
				if type( args ) == 'table' and args.type ~= nil then
					args = freezeValue( args, registers, resolved )
				end
				pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
			end
			lookup = { root = lookup.root, keyPath = lookup.keyPath,
				navs = lookup.navs or {}, tailPath = lookup.tailPath,
				pipes = pipes }
		end
		return {
			type = 'cond_lookup_binop',
			lookup = lookup,
			op = cond.op,
			value = freezeValue( cond.value, registers, resolved ),
		}
	end

	if t == 'cond_pipe_binop' then
		-- Per-row `(@.path | op ...)` LHS (Step 7.3a). Freeze the pipe's args
		-- (mirroring freezeValue's value_element_pipe / freezeMapBody's
		-- element_pipe) and freeze the RHS operand.
		local pipes = {}
		for i, pipe in ipairs( cond.pipe.pipes ) do
			local args = pipe.args
			if type( args ) == 'table' and args.type ~= nil then
				args = freezeValue( args, registers, resolved )
			end
			pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
		end
		return {
			type = 'cond_pipe_binop',
			pipe = { path = cond.pipe.path, pipes = pipes,
				tail = cond.pipe.tail },
			op = cond.op,
			value = freezeValue( cond.value, registers, resolved ),
		}
	end

	if t == 'cond_expr_binop' then
		return {
			type = 'cond_expr_binop',
			left = freezeValue( cond.left, registers, resolved ),
			op = cond.op,
			right = freezeValue( cond.right, registers, resolved ),
		}
	end

	if t == 'cond_expr_in' then
		return {
			type = 'cond_expr_in',
			left = freezeValue( cond.left, registers, resolved ),
			values = freezeValue( cond.values, registers, resolved ),
		}
	end

	error( 'freezeCond: unknown condition type ' .. tostring( t ) )
end

--------------------------------------------------------------------------------

local function freezeNavs( navs, registers )
	local out = {}
	for i, nav in ipairs( navs ) do
		out[ i ] = {
			name = nav.name,
			filter = nav.filter and freezeCond( nav.filter, registers )
					or nil,
		}
	end
	return out
end



--============================================================================--
-- State helpers
--============================================================================--


-- Shallow-copy state and overwrite $1 with the given value. Phase 1 does
-- not mutate state in place - each statement produces a fresh state - so
-- that concurrent/retried observables do not see partial updates.
local function withRegister( state, index, value )
	local newRegs = {}
	for k, v in pairs( state.registers ) do newRegs[ k ] = v end
	newRegs[ index ] = value
	return { registers = newRegs }
end


--============================================================================--
-- Observable helpers
--============================================================================--


-- Convert a pipe-op result (which may be either a plain value or an
-- Observable) into an Observable. This is the same pattern
-- WFDslOzResolver.MockResolver uses internally.
local function asObservable( v )
	if type( v ) == 'table' and type( v.subscribe ) == 'function' then
		return v
	end
	return Observable.just( v )
end


--============================================================================--
-- Pipe application
--============================================================================--


-- Apply 'execute' across each item in 'items' sequentially (preserving
-- input order), tolerating a mix of plain values and Observable returns.
-- Returns Observable<resultsList>.
--
-- Sequential rather than parallel: simpler, deterministic order, and
-- avoids exhausting downstream services (an `| score` operator that hits
-- a model server should run one item at a time by default). Operators
-- that want internal concurrency can implement it themselves.
local function applyElementSeq( items, execute, args, ctx )
	if #items == 0 then return Observable.just( {} ) end
	local results = {}
	local function step( i )
		if i > #items then return Observable.just( results ) end
		-- Guard per-element throws the same way as safeExecute, so an
		-- operator error becomes an Rx error rather than a raw unwind.
		local ok, raw = pcall( execute, items[ i ], args, ctx )
		if not ok then return Observable.throw( raw ) end
		return asObservable( raw ):flatMap( function( value )
			results[ i ] = value
			return step( i + 1 )
		end )
	end
	return step( 1 )
end

--------------------------------------------------------------------------------

-- Apply a single pipe stage to 'input' and return an Observable of the
-- result. 'element' level operators are mapped over arrays automatically;
-- 'array' level operators receive the whole array and decide their own
-- output shape. Operators may return either a plain value or an
-- Observable - both are handled uniformly via asObservable / flatMap.
-- Run an operator's execute and normalise the result to an Observable.
-- A synchronous throw (e.g. `single` on 0 elements) is converted to an
-- Observable error so it travels the Rx error channel to the subscriber
-- rather than unwinding as a raw Lua error - which, when the operator runs
-- in a worker-thread response continuation, would otherwise crash the worker.
local function safeExecute( op, input, args, ctx )
	local ok, result = pcall( op.execute, input, args, ctx )
	if not ok then
		return Observable.throw( result )
	end
	return asObservable( result )
end

local function applyPipe( pipe, input, registry, ctx )
	local op = registry:get( pipe.name )
	if op == nil then
		error( string.format(
			"unknown pipe operator '%s'", pipe.name ) )
	end

	if op.level == 'array' then
		return safeExecute( op, input, pipe.args, ctx )
	end

	-- Element-level on a non-array input: apply once, no broadcasting.
	if type( input ) ~= 'table' or input[ 1 ] == nil then
		return safeExecute( op, input, pipe.args, ctx )
	end

	-- Element-level on an array: run each item through the operator,
	-- preserving input order, and gather the results. Operator returns
	-- may be sync or Observable - applyElementSeq normalises both.
	return applyElementSeq( input, op.execute, pipe.args, ctx )
end

--------------------------------------------------------------------------------

-- Recursively freeze a map-body descriptor so any value_reg inside a
-- 'value' kind (e.g. `map { id: $1 }`) becomes a concrete value_*. Other
-- kinds (element_path, sibling_lookup, object_literal entries) are
-- recursively walked.
local function freezeMapBody( body, registers, resolved )
	if body == nil then return nil end
	if body.kind == 'value' then
		-- keepUuid = true: leave any `uuid` in a map-body value UNFROZEN so it
		-- regenerates per element at materialize time (spec Section 4.4); registers and
		-- the run-constant `sandboxuuid` still resolve here.
		return { kind = 'value',
			value = freezeValue( body.value, registers, resolved, true ) }
	end
	if body.kind == 'object_literal' then
		local entries = {}
		for i, entry in ipairs( body.entries ) do
			entries[ i ] = { key = entry.key,
				body = freezeMapBody( entry.body, registers, resolved ) }
		end
		return { kind = 'object_literal', entries = entries }
	end
	if body.kind == 'tuple' then
		-- Each tuple item is itself a map-body (element_path, value with a
		-- possible $name register ref, sibling_lookup, ...). Recurse so a $name
		-- inside 'map [.id, $r2]' gets frozen; otherwise materializeValue
		-- hits an unfrozen value_reg.
		local items = {}
		for i, item in ipairs( body.items ) do
			items[ i ] = freezeMapBody( item, registers, resolved )
		end
		return { kind = 'tuple', items = items }
	end
	if body.kind == 'element_pipe' then
		-- Per-row sub-pipeline `(@.path | op ...)` (Step 7.3a). Freeze each pipe's
		-- args so a $name inside (e.g. `deal $n`) is resolved before the operator
		-- runs; the ops here are only single/count/deal/slice, whose args are a
		-- plain value node (or nil), so freezeValue covers them. keepUuid = true
		-- (like the `value` map-body branch above): a `uuid` in a pipe arg stays
		-- UNFROZEN so it regenerates per element, rather than freezing once and
		-- reusing the same id across every row.
		local pipes = {}
		for i, pipe in ipairs( body.pipes ) do
			local args = pipe.args
			if type( args ) == 'table' and args.type ~= nil then
				args = freezeValue( args, registers, resolved, true )
			end
			pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
		end
		return { kind = 'element_pipe', path = body.path,
			pipes = pipes, tail = body.tail }
	end
	if body.kind == 'sibling_lookup' and body.pipes ~= nil then
		local pipes = {}
		for i, pipe in ipairs( body.pipes ) do
			local args = pipe.args
			if type( args ) == 'table' and args.type ~= nil then
				args = freezeValue( args, registers, resolved )
			end
			pipes[ i ] = { type = pipe.type, name = pipe.name, args = args }
		end
		return { kind = 'sibling_lookup', root = body.root,
			keyPath = body.keyPath, navs = body.navs or {},
			tailPath = body.tailPath, pipes = pipes }
	end
	if body.kind == 'nested_map' then
		return { kind = 'nested_map',
			source = freezeMapBody( body.source, registers, resolved ),
			body = freezeMapBody( body.body, registers, resolved ) }
	end
	if body.kind == 'body_projection' then
		return { kind = 'body_projection',
			body = freezeMapBody( body.body, registers, resolved ), path = body.path }
	end
	-- element_path and sibling_lookup carry only static strings; nothing
	-- to freeze.
	return body
end

--------------------------------------------------------------------------------

-- Freeze a pipe stage's args so any embedded value_reg / value_uuid is
-- resolved before the pipe operator runs against array-of-rows data.
-- Pipe operators don't have access to the register file, so this work
-- has to happen here in the evaluator.
local function freezePipe( pipe, registers, resolved )
	if pipe == nil then return nil end
	local args = pipe.args
	if args == nil then return pipe end
	local frozenArgs
	if pipe.name == 'filter' then
		frozenArgs = freezeCond( args, registers, resolved )
	elseif pipe.name == 'map' then
		frozenArgs = freezeMapBody( args, registers, resolved )
	elseif type( args ) == 'table' and args.type ~= nil then
		-- Generic operator with a single value arg.
		frozenArgs = freezeValue( args, registers, resolved )
	else
		frozenArgs = args
	end
	return { type = pipe.type, name = pipe.name, args = frozenArgs }
end

--------------------------------------------------------------------------------

-- Apply a chain of pipes left-to-right. Returns an Observable of the final
-- piped value. Pipe operators receive a derived ctx with .registers set
-- to the register file at pipeline-start time so extension operators
-- can read $N values via ctx.registers (mirrors upstream's
-- `execute(input, args, registers)` signature).
local function applyPipes( pipes, input, registry, ctx, registers )
	if #pipes == 0 then return Observable.just( input ) end
	local pipeCtx = setmetatable( { registers = registers },
		{ __index = ctx } )
	local obs = Observable.just( input )
	for _, stage in ipairs( pipes ) do
		local capturedStage = freezePipe( stage, registers )
		obs = obs:flatMap( function( v )
			return applyPipe( capturedStage, v, registry, pipeCtx )
		end )
	end
	return obs
end


--============================================================================--
-- Statement evaluators
--============================================================================--


local evalStatement
local evalScript


-- Freeze a query AST's filter, navs, and projection against the current
-- registers, producing the spec that resolvers consume (see
-- WFDslOzResolver for the shape).
--
-- 'forceQuiesce' (optional) is OR'd onto the resolver's configured
-- quiesce default. It is set true when the script has done any write
-- before this read, implementing read-your-writes within a script.
local function freezeQuerySpec( q, registers, forceQuiesce )
	return {
		verb = 'query',
		sigil = q.sigil,
		root = q.root,
		filter = freezeCond( q.filter, registers ),
		navs = freezeNavs( q.navs, registers ),
		projection = q.projection,
		forceQuiesce = forceQuiesce and true or false,
		loc = q.loc,
	}
end

--------------------------------------------------------------------------------

-- Freeze a put statement's filter and navs. Returns the spec passed to
-- resolver:put (see WFDslOzResolver). 'createMode' is preserved verbatim
-- from the parser (it tracks whether the original filter contained a
-- 'uuid' literal, which signals INSERT vs UPDATE per DSLOzQL.md s7.1).
local function freezePutSpec( stmt, registers )
	return {
		verb = 'put',
		root = stmt.root,
		filter = freezeCond( stmt.filter, registers ),
		navs = freezeNavs( stmt.navs, registers ),
		relationOp = stmt.relationOp,
		createMode = stmt.createMode,
		loc = stmt.loc,
	}
end

--------------------------------------------------------------------------------

local function freezeDelSpec( stmt, registers )
	return {
		verb = 'del',
		root = stmt.root,
		filter = freezeCond( stmt.filter, registers ),
		navs = freezeNavs( stmt.navs or {}, registers ),
		projection = stmt.projection,
		loc = stmt.loc,
	}
end

--------------------------------------------------------------------------------

-- Collect the `value_query` holes (each a `(expr)` / catalog-path sub-pipeline)
-- embedded in a value tree (array element / object-entry value) OR a filter
-- condition (a comparison/`in` operand), so they can be pre-resolved before the
-- (synchronous) freeze. These holes are CONSTANT (they don't bind `@`), so
-- resolving them once up front is correct.
local function collectValueQueries( node, out )
	if type( node ) ~= 'table' then return end
	local t = node.type
	if t == 'value_query' then
		out[ #out + 1 ] = node
		return
	end
	if t == 'value_array' then
		for _, item in ipairs( node.items or {} ) do
			collectValueQueries( item, out )
		end
	elseif t == 'value_object' then
		for _, entry in ipairs( node.entries or {} ) do
			if type( entry.key ) == 'table' then
				collectValueQueries( entry.key, out )
			end
			collectValueQueries( entry.value, out )
		end
	elseif t == 'cond_binop' or t == 'cond_lookup_binop'
			or t == 'cond_pipe_binop' then
		collectValueQueries( node.value, out )
	elseif t == 'cond_expr_binop' then
		collectValueQueries( node.left, out )
		collectValueQueries( node.right, out )
	elseif t == 'cond_expr_in' then
		collectValueQueries( node.left, out )
		collectValueQueries( node.values, out )
	elseif t == 'cond_in' then
		collectValueQueries( node.values, out )
	elseif t == 'cond_and' or t == 'cond_or' then
		collectValueQueries( node.left, out )
		collectValueQueries( node.right, out )
	elseif t == 'cond_not' then
		collectValueQueries( node.cond, out )
	elseif node.kind == 'value' then
		collectValueQueries( node.value, out )
	elseif node.kind == 'object_literal' then
		for _, entry in ipairs( node.entries or {} ) do
			collectValueQueries( entry.body, out )
		end
	elseif node.kind == 'tuple' then
		for _, item in ipairs( node.items or {} ) do
			collectValueQueries( item, out )
		end
	elseif node.kind == 'nested_map' then
		collectValueQueries( node.source, out )
		collectValueQueries( node.body, out )
	elseif node.kind == 'body_projection' then
		collectValueQueries( node.body, out )
	end
end

local function evalLiteralStmt( stmt, state, ctx )
	-- A literal's value tree may carry `(expr)` / catalog-path holes (value_query)
	-- as array elements / object-entry values (DSL V2 Section 3.0). Resolve each by
	-- running it as a sub-pipeline (it shares the outer registers, so it sees the
	-- named registers and $1), collect node->value into `resolved`, then freeze the
	-- value tree with those holes filled.
	local queries = {}
	collectValueQueries( stmt.value, queries )
	local resolved = {}
	local function finish()
		local frozen = freezeValue( stmt.value, state.registers, resolved )
		return Observable.just( withRegister( state, 1, materializeValue( frozen ) ) )
	end
	if #queries == 0 then return finish() end
	local function step( i )
		if i > #queries then return finish() end
		local q = queries[ i ]
		return evalScript( { statements = q.statements }, state, ctx )
				:flatMap( function( innerState )
			resolved[ q ] = wrapLuaValue( innerState.registers[ 1 ] )
			return step( i + 1 )
		end )
	end
	return step( 1 )
end

--------------------------------------------------------------------------------

local function evalRedirectStmt( stmt, state )
	-- A redirect is a SINK: bind the current pipeline value ($1) into the named
	-- register $regIndex and CONSUME it -- the pipeline value is gone afterward
	-- (it is NOT a tee). Named registers are global; the pipeline value is not,
	-- so anything needed after a redirect must be stashed in its own register.
	-- _dirty is carried through unchanged.
	local newRegs = {}
	for k, v in pairs( state.registers ) do newRegs[ k ] = v end
	newRegs[ stmt.regIndex ] = state.registers[ 1 ]
	newRegs[ 1 ] = nil    -- the sink consumes the pipeline value
	return Observable.just( {
		registers = newRegs,
		_dirty = state._dirty,
	} )
end

--------------------------------------------------------------------------------

--============================================================================--
-- Multidimensional path broadcasting
--
-- The resolver-oriented query AST represents every dynamic path key as a
-- primary-key condition. Two array-valued keys therefore compile to two
-- independent SQL IN clauses (or nested mutation loops), which is a Cartesian
-- product. LrPath instead has ONE shared broadcast axis: scalars lift, every
-- array dimension must have the same length, and dimensions zip by index.
--
-- The parser preserves a lossless ordered pathSegments list on query_expr and
-- redirect_put nodes. The helpers below resolve those segment values, validate
-- all dimensions before resolver dispatch, and lower each index to an ordinary
-- scalar query/write path. Ordinary paths with only one dynamic segment stay
-- on the existing optimized resolver path.
--============================================================================--


-- Core catalog navigation transitions. This mirrors the WF resolver schema's
-- nav table, but lives here because multidimensional lowering must decide which
-- source segments are resource navigation and which are projected field names
-- BEFORE handing a scalar path to the resolver.
local coreNavTargets = {
	albums = { assets = 'albumAssets', albums = 'albums' },
	assets = { versions = 'versions' },
	albumAssets = { asset = 'assets' },
	versions = {},
	stacks = {},
}

--------------------------------------------------------------------------------

-- Resolve every dynamic source path segment against the current register file.
-- A value_query is asynchronous (it is an arbitrary `(expr)` sub-pipeline), so
-- segment resolution is sequenced through evalScript. Returns an Observable of
-- { segments, arrayCount, length }. Mismatches and nested/ragged key arrays are
-- rejected here, before any catalog read, approval, or mutation.
local function resolveBroadcastSegments( pathSegments, state, ctx )
	local frozen = {}
	local function assertPathScalar( node )
		if node.type == 'value_string' or node.type == 'value_number'
				or node.type == 'value_bool' then
			return
		end
		error( 'path segment must resolve to a scalar key, got '
				.. tostring( node.type ) )
	end

	local function finish()
		local arrayCount = 0
		local length = nil
		for _, seg in ipairs( frozen ) do
			local node = seg.kind == 'value' and seg.value or nil
			if node ~= nil and node.type == 'value_array' then
				arrayCount = arrayCount + 1
				local n = #node.items
				if length == nil then
					length = n
				elseif n ~= length then
					error( string.format(
						'Array length mismatch: path dimensions have %d and %d elements',
						length, n ) )
				end
				for _, item in ipairs( node.items ) do
					if item.type == 'value_array' or item.type == 'value_object' then
						error( 'a primary-key key must be a scalar or an array of '
							.. 'scalars; got an array of arrays/objects' )
					end
					assertPathScalar( item )
				end
			elseif node ~= nil then
				assertPathScalar( node )
			end
		end
		return Observable.just( {
			segments = frozen,
			arrayCount = arrayCount,
			length = length or 0,
		} )
	end

	local function step( i )
		if i > #pathSegments then return finish() end
		local seg = pathSegments[ i ]
		if seg.kind == 'identifier' then
			frozen[ i ] = { kind = 'identifier', value = seg.value }
			return step( i + 1 )
		end
		local node = seg.value
		if node ~= nil and node.type == 'value_query' then
			return evalScript( { statements = node.statements }, state, ctx )
				:flatMap( function( innerState )
					frozen[ i ] = {
						kind = 'value',
						value = wrapLuaValue( innerState.registers[ 1 ] ),
					}
					return step( i + 1 )
				end )
		end
		frozen[ i ] = {
			kind = 'value',
			value = freezeValue( node, state.registers ),
		}
		return step( i + 1 )
	end

	return step( 1 )
end

--------------------------------------------------------------------------------

local function scalarPathNode( node, index )
	if node.type ~= 'value_array' then return node end
	return node.items[ index ]
end

--------------------------------------------------------------------------------

-- Dynamic path keys ultimately address catalog ids or JSON field names. Match
-- the TS path conversion for scalar JSON primitives; null is not a valid key.
local function pathKeyString( node )
	if node.type == 'value_string' then return node.value end
	if node.type == 'value_number' then return tostring( node.value ) end
	if node.type == 'value_bool' then return node.value and 'true' or 'false' end
	if node.type == 'value_null' then
		error( 'path segment resolved to null; expected a scalar key' )
	end
	error( 'path segment must resolve to a scalar key, got '
			.. tostring( node.type ) )
end

--------------------------------------------------------------------------------

-- Build one ordinary scalar query AST from the lossless source segments at a
-- given broadcast index. The first dynamic key on a resource selects its PK;
-- a later dynamic key without an intervening nav is a dynamic projected field.
-- Static known resource names navigate; all other static names begin a JSON
-- projection tail.
local function buildConcreteQuery( stmt, frozenSegments, index )
	local q = {
		type = 'query_expr',
		sigil = stmt.sigil,
		root = stmt.root,
		filter = nil,
		navs = {},
		projection = nil,
		totalProjection = stmt.totalProjection and true or false,
		pathSegments = {},
		pipes = stmt.pipes or {},
		loc = stmt.loc,
	}
	local currentRoot = stmt.root
	local projectionPath = nil

	local function targetFilter()
		if #q.navs == 0 then return q.filter end
		return q.navs[ #q.navs ].filter
	end

	local function setTargetFilter( ref )
		local cond = { type = 'cond_pk', ref = ref }
		if #q.navs == 0 then
			q.filter = cond
		else
			q.navs[ #q.navs ].filter = cond
		end
	end

	for _, seg in ipairs( frozenSegments ) do
		if seg.kind == 'identifier' then
			local value = seg.value
			if projectionPath ~= nil then
				projectionPath[ #projectionPath + 1 ] = value
			elseif #value == 32 and string.match( value, '^[0-9a-f]+$' ) then
				if targetFilter() == nil then
					setTargetFilter( { type = 'value_string', value = value } )
				else
					projectionPath = { value }
				end
			else
				local nextRoot = coreNavTargets[ currentRoot ]
					and coreNavTargets[ currentRoot ][ value ] or nil
				if nextRoot ~= nil then
					q.navs[ #q.navs + 1 ] = {
						type = 'nav', name = value, filter = nil,
					}
					currentRoot = nextRoot
				else
					projectionPath = { value }
				end
			end
		else
			local node = scalarPathNode( seg.value, index )
			local key = pathKeyString( node )
			if projectionPath ~= nil then
				projectionPath[ #projectionPath + 1 ] = key
			elseif targetFilter() == nil then
				setTargetFilter( { type = 'value_string', value = key } )
			else
				-- A dynamic segment has the same meaning as the equivalent
				-- concrete source token. If it names a known child resource,
				-- navigate; otherwise it begins a dynamic JSON projection tail.
				local nextRoot = coreNavTargets[ currentRoot ]
					and coreNavTargets[ currentRoot ][ key ] or nil
				if nextRoot ~= nil then
					q.navs[ #q.navs + 1 ] = {
						type = 'nav', name = key, filter = nil,
					}
					currentRoot = nextRoot
				else
					projectionPath = { key }
				end
			end
		end
	end

	if projectionPath ~= nil then
		q.projection = {
			type = 'proj_single',
			path = projectionPath,
			field = #projectionPath == 1 and projectionPath[ 1 ] or nil,
		}
	end
	return q
end

--------------------------------------------------------------------------------

local function dynamicSegmentCount( pathSegments )
	local n = 0
	for _, seg in ipairs( pathSegments ) do
		if seg.kind == 'value' then n = n + 1 end
	end
	return n
end

--------------------------------------------------------------------------------

local function projectionPathsEqual( a, b )
	if a == nil or b == nil or a.type ~= 'proj_single'
			or b.type ~= 'proj_single' then
		return a == nil and b == nil
	end
	local ap, bp = a.path or {}, b.path or {}
	if #ap ~= #bp then return false end
	for i = 1, #ap do
		if ap[ i ] ~= bp[ i ] then return false end
	end
	return true
end

--------------------------------------------------------------------------------

-- Plan the value side of a broadcast write against the already-validated path
-- width. A direct value array zips by index. For an object value, every
-- immediate array-valued field zips by index while scalar fields lift. This is
-- deliberately shallow, matching the TS interpreter: nested arrays are scalar
-- JSON field values until their containing top-level field is selected.
--
-- Returns { zipped = bool, values = array-or-nil }. Every participating value
-- dimension is validated here, before approval or resolver dispatch.
local function planBroadcastValue( value, pathLength )
	if type( value ) ~= 'table' then
		return { zipped = false }
	end

	if value[ 1 ] ~= nil then
		if #value ~= pathLength then
			error( string.format(
				'Array length mismatch: path has %d elements, value has %d elements',
				pathLength, #value ) )
		end
		return { zipped = true, values = value }
	end

	local arrayFields = {}
	for field, fieldValue in pairs( value ) do
		if type( fieldValue ) == 'table' and fieldValue[ 1 ] ~= nil then
			if #fieldValue ~= pathLength then
				error( string.format(
					'Array length mismatch: path has %d elements,'
							.. ' value array has %d elements',
					pathLength, #fieldValue ) )
			end
			arrayFields[ field ] = true
		end
	end
	if next( arrayFields ) == nil then
		return { zipped = false }
	end

	local values = {}
	for i = 1, pathLength do
		local item = {}
		for field, fieldValue in pairs( value ) do
			if arrayFields[ field ] then
				item[ field ] = fieldValue[ i ]
			else
				item[ field ] = fieldValue
			end
		end
		values[ i ] = item
	end
	return { zipped = true, values = values }
end

--------------------------------------------------------------------------------

-- The album-asset order handler already accepts a fully validated parallel
-- payload vector and batches it without losing target/value alignment. Keep
-- that optimization after semantic planning; all generic root handlers receive
-- concrete scalar values instead of interpreting DSL rank themselves.
local function resolverCanBatchPlannedValue( query )
	return query.root == 'albums'
		and #query.navs == 1
		and query.navs[ 1 ].name == 'assets'
		and query.navs[ 1 ].filter ~= nil
		and query.projection ~= nil
		and query.projection.type == 'proj_single'
		and query.projection.path ~= nil
		and query.projection.path[ 1 ] == 'payload'
end

--------------------------------------------------------------------------------

-- True when the frozen filter is a scalar primary-key lookup (catalog.X.$1
-- with a scalar $1). An array $1 broadcasts and stays an array.
local function isScalarPkFilter( filter )
	return filter ~= nil
		and filter.type == 'cond_pk'
		and filter.ref ~= nil
		and filter.ref.type ~= 'value_array'
end

-- The id string of a scalar primary-key filter, for not-found messages.
local function scalarPkId( filter )
	local ref = filter and filter.ref
	return ref and ref.value or '?'
end

-- Forward declaration: resolveSubqueries (defined after evalQueryExpr) resolves
-- any catalog-rooted `.(expr)` substitution (a value_query carried in a cond_pk)
-- up front -- it is a constant, register-rooted sub-query. evalQueryExpr and
-- resolveSubqueries are mutually recursive (a sub-query is itself a query).
local resolveSubqueries

local function evalStandardQueryExpr( stmt, state, ctx )
	local spec = freezeQuerySpec( stmt, state.registers, state._dirty )

	-- Resolve any nested catalog-rooted substitution sub-queries (DSL V2 Section 3.1)
	-- first; each splices its scalar/array result in as a primary-key value.
	-- A no-op (synchronous just(spec)) when the spec carries none.
	return resolveSubqueries( spec, state, ctx ):flatMap( function()

	-- Rank-polymorphism (spec 1.2): a scalar primary-key lookup yields a
	-- scalar; an array key yields an array. The resolver always returns SQL
	-- rows (an array). When the terminal key is scalar and no nav re-expanded
	-- it (navs are one-to-many), unbox the single row to a scalar - through a
	-- projection (e.g. catalog.assets.$1.payload.captureDate) and through
	-- rank-preserving pipes (map) too. Always unboxed -- not just on the final
	-- statement -- so a scalar-PK read held in $N is a scalar record for
	-- downstream register access; array-level operators re-wrap a scalar to a
	-- 1-element array themselves (see asArrayInput in WFDslOzBuiltinPipes), so
	-- this strands no operator. Document SHAPE (the canonical
	-- { id, type, subtype, payload } envelope) is handled in the resolver,
	-- not here.
	local navs = stmt.navs or {}
	-- A direct scalar primary-key read (catalog.X.$1 with a scalar $1, no
	-- nav) addresses exactly one record by id. It drives both rank-unboxing
	-- (a single row -> scalar) and not-found: zero rows means the record
	-- doesn't exist, so throw - mirroring the TS interpreter's by-id fetch.
	-- A filtered / collection read returns [] instead; pipes run afterwards.
	-- When the last nav also carries a scalar PK filter (e.g.
	-- catalog.albums.$1.assets.$r2), the junction is addressed by a unique
	-- compound key and is also a scalar read.
	local lastFrozenNavFilter = #navs > 0
			and spec.navs[ #navs ].filter or nil
	local isScalarPkRead = isScalarPkFilter( spec.filter )
			and ( #navs == 0 or isScalarPkFilter( lastFrozenNavFilter ) )
	local throwNotFound = isScalarPkRead and ( spec.projection == nil )
			and not stmt.totalProjection
	local unboxScalar = isScalarPkRead

	local projectionIsNonNil = spec.projection ~= nil or stmt.totalProjection
	return ctx.resolver:query( spec )
		:flatMap( function( rows )
			if throwNotFound
					and ( type( rows ) ~= 'table' or rows[ 1 ] == nil ) then
				return Observable.throw( 'Record not found: '
						.. tostring( scalarPkId( spec.filter ) ) )
			end
			-- A scalar PK read with a field-path projection that returns no
			-- rows means the field is absent for the addressed record, not that
			-- the record is missing. Total projection is a JSON value, so retain
			-- an explicit null sentinel rather than leaking Lua nil/no-emission.
			if isScalarPkRead and projectionIsNonNil
					and type( rows ) == 'table'
					and rows[ 1 ] == nil then
				rows = rapidjson.array( { rapidjson.null } )
			end
			return applyPipes( stmt.pipes, rows,
				ctx.registry, ctx, state.registers )
		end )
		:map( function( finalValue )
			-- Unbox only a non-empty positional array; a collapsing pipe
			-- (single/count) may already have produced a scalar or object,
			-- and an empty result (PK not found) stays as-is.
			if unboxScalar and type( finalValue ) == 'table'
					and finalValue ~= rapidjson.null
					and finalValue[ 1 ] ~= nil then
				finalValue = finalValue[ 1 ]
			end
			return withRegister( state, 1, finalValue )
		end )
	end )
end

--------------------------------------------------------------------------------

local function evalQueryExpr( stmt, state, ctx )
	local pathSegments = stmt.pathSegments or {}
	-- One dynamic key is the established resolver fast path. The lossless
	-- lowering is needed once another dynamic segment can meet it (array+array
	-- zip, array+scalar lifting, or two scalar dynamic segments).
	if dynamicSegmentCount( pathSegments ) < 2 then
		return evalStandardQueryExpr( stmt, state, ctx )
	end

	return resolveBroadcastSegments( pathSegments, state, ctx )
		:flatMap( function( plan )
			-- An empty shared array axis produces one empty result and performs
			-- no resolver call. Check this before constructing index 1: empty
			-- value_array nodes have no first item to scalarize.
			if plan.arrayCount > 0 and plan.length == 0 then
				return Observable.just( withRegister(
					state, 1, rapidjson.array( {} ) ) )
			end
			local concreteFirst = buildConcreteQuery( stmt, plan.segments, 1 )
			-- A single array path dimension with otherwise scalar resource keys
			-- already has correct scalar-lifting semantics in the resolver and may
			-- use a native bulk API/query. Keep that fast path unless rebuilding
			-- the source path reveals a dynamic projection the legacy lowering
			-- lost (e.g. catalog.assets.$ids.$field).
			if plan.arrayCount == 1
					and projectionPathsEqual(
						concreteFirst.projection, stmt.projection ) then
				return evalStandardQueryExpr( stmt, state, ctx )
			end
			-- Two scalar dynamic segments still need the lossless interpretation
			-- (the latter is a dynamic field, not a second PK predicate), but only
			-- one scalar resolver call is required.
			if plan.arrayCount == 0 then
				return evalStandardQueryExpr( concreteFirst, state, ctx )
			end

			local results = {}
			local function step( i )
				if i > plan.length then
					return Observable.just( withRegister(
						state, 1, rapidjson.array( results ) ) )
				end
				local concrete = buildConcreteQuery(
					stmt, plan.segments, i )
				return evalStandardQueryExpr( concrete, state, ctx )
					:flatMap( function( innerState )
						local value = innerState.registers[ 1 ]
						-- Preserve the shared result axis even when total projection
						-- currently yields nil on this backend. The transport already
						-- maps this sentinel to an array-slot null/undefined.
						results[ i ] = value == nil and rapidjson.null or value
						return step( i + 1 )
					end )
			end
			return step( 1 )
		end )
end

-- Resolve every catalog-rooted `.(expr)` substitution sub-query in a frozen
-- query spec, in sequence, replacing each value_query (carried in a cond_pk
-- ref) with its frozen scalar/array result. Returns Observable<spec> (the same
-- spec table, mutated in place). Sub-queries are constant (register-rooted,
-- never `@`), so resolving them up front is correct; a sub-query may itself
-- contain a nested substitution, handled by the recursion through
-- evalQueryExpr.
resolveSubqueries = function( spec, state, ctx )
	local pkNodes = {}
	local function collect( cond )
		if cond == nil then return end
		local t = cond.type
		if t == 'cond_pk' and cond.ref ~= nil
				and cond.ref.type == 'value_query' then
			pkNodes[ #pkNodes + 1 ] = cond
		elseif t == 'cond_and' or t == 'cond_or' then
			collect( cond.left )
			collect( cond.right )
		elseif t == 'cond_not' then
			collect( cond.cond )
		end
	end
	collect( spec.filter )
	for _, nav in ipairs( spec.navs or {} ) do
		collect( nav.filter )
	end
	if #pkNodes == 0 then return Observable.just( spec ) end

	local function step( i )
		if i > #pkNodes then return Observable.just( spec ) end
		local node = pkNodes[ i ]
		-- Run the substitution's inner expression as a sub-pipeline (it may be a
		-- catalog query, a `|` pipeline, an `(expr)` root, a filter/map, ...); its
		-- final pipeline value is the resolved key. The sub-pipeline shares the
		-- outer register file, so it sees named registers (and the current $1).
		return evalScript( { statements = node.ref.statements }, state, ctx )
				:flatMap( function( innerState )
			-- Replace the value_query with its resolved value, frozen to the
			-- value node shape the resolver's cond_pk expects.
			node.ref = wrapLuaValue( innerState.registers[ 1 ] )
			return step( i + 1 )
		end )
	end
	return step( 1 )
end

--------------------------------------------------------------------------------

-- Mark a state as 'dirty' (any write happened in this script). Used to
-- implement read-your-writes: subsequent reads in the script see
-- spec.forceQuiesce = true and quiesce the index regardless of the
-- resolver's default. _dirty is monotonic per-script; once true it
-- never goes back to false.
local function markDirty( state )
	state._dirty = true
	return state
end

--------------------------------------------------------------------------------

local function evalPutStmt( stmt, state, ctx )
	local spec = freezePutSpec( stmt, state.registers )
	-- Body is materialised before being handed to the resolver: the
	-- resolver should not need to know about value_* AST nodes.
	local frozenBody = freezeValue( stmt.body, state.registers )
	local body = materializeValue( frozenBody )
	-- Relation puts (+= / -=) have no 'record' to write back, so they
	-- leave $1 unchanged. This is a deliberate read of section 1.3's
	-- 'writes its result to $1' rule: a relation mutation has no
	-- meaningful result, so we preserve the existing $1 (typically the
	-- target id). Plain create/update puts overwrite $1 with the
	-- created or updated record per section 7.1.
	if stmt.relationOp ~= nil then
		return ctx.resolver:put( spec, body )
			:map( function() return markDirty( state ) end )
	end
	return ctx.resolver:put( spec, body )
		:map( function( resultDoc )
			return markDirty( withRegister( state, 1, resultDoc ) )
		end )
end

--------------------------------------------------------------------------------

local function evalDelStmt( stmt, state, ctx )
	local spec = freezeDelSpec( stmt, state.registers )
	-- Per section 7.2, 'del' does not write a meaningful value to $1.
	-- We set $1 to nil so the script behaviour is predictable rather
	-- than leaving stale state in place.
	return ctx.resolver:del( spec )
		:map( function()
			return markDirty( withRegister( state, 1, nil ) )
		end )
end

--------------------------------------------------------------------------------

-- True for a materialized empty object/array (Lua cannot distinguish `{}` from
-- `[]`). Used to detect the relation-add form `{} > catalog...assets.($ids)`.
local function isEmptyTable( v )
	return type( v ) == 'table' and next( v ) == nil
end

-- Evaluate a catalog redirect: `$1 > catalog.path` (DSL V2 Section 4.2), the gated
-- merge-patch write that replaced the `put` verb. The value written is the
-- CURRENT pipeline value ($1). The body-dependent decisions the old parser made
-- on the inline body are made here from the runtime body:
--   * relation-add   -- a `{}` body against a `...assets.($ids)` (cond_pk) nav
--                      becomes a relation add: the nav's ref is the operand and
--                      the nav's filter is stripped (QL 'albums[$1].assets += $2').
--   * payload nesting -- a scalar-tail `X.payload.order` nests $1 as { order: $1 }.
--   * create-by-subtype -- a bare record whose body carries 'subtype' is a create.
-- A redirect is a sink: it consumes $1 (the write yields nothing, Section 4.2).
local function evalSingleRedirectPutStmt( stmt, state, ctx )
	local registers = state.registers
	local body = registers[ 1 ]

	-- Delete is `null > catalog.path` (DSL V2 Section 4.3). **Only a literal `null`
	-- deletes** -- tracked as pipeline provenance (`_lastLiteralNull`), because
	-- Lua conflates a literal null and a resolved null (both `nil`). A value that
	-- merely resolves to nil is an error, so a stray unbound value can never
	-- quietly erase data.
	if state._lastLiteralNull then
		if stmt.relationPk then
			-- Relation remove (QL 'albums[$1].assets -= $2'): the last nav's
			-- cond_pk ref is the operand; strip its filter so the resolver sees
			-- the '-=' shape.
			local lastNav = stmt.navs[ #stmt.navs ]
			local removeBody = materializeValue(
				freezeValue( lastNav.filter.ref, registers ) )
			local navs = {}
			for i = 1, #stmt.navs do
				local copy = {}
				for k, v in pairs( stmt.navs[ i ] ) do copy[ k ] = v end
				if i == #stmt.navs then copy.filter = nil end
				navs[ i ] = copy
			end
			local spec = {
				verb = 'put',
				root = stmt.root,
				filter = freezeCond( stmt.filter, registers ),
				navs = freezeNavs( navs, registers ),
				relationOp = 'remove',
				createMode = false,
				loc = stmt.loc,
			}
			return ctx.resolver:put( spec, removeBody ):map( function()
				return markDirty( withRegister( state, 1, nil ) )
			end )
		end
		local delSpec = {
			verb = 'del',
			root = stmt.root,
			filter = freezeCond( stmt.filter, registers ),
			navs = freezeNavs( stmt.navs, registers ),
			projection = stmt.projection,
			loc = stmt.loc,
		}
		return ctx.resolver:del( delSpec ):map( function()
			return markDirty( withRegister( state, 1, nil ) )
		end )
	end

	if body == nil then
		return Observable.throw(
			'Cannot write a null value to a catalog path - only a literal `null` '
				.. 'deletes. A register or projection that resolves to null is an '
				.. 'error; write `null > catalog....` (a literal null) to delete.' )
	end

	local effectiveBody = body
	local navs = stmt.navs
	local relationOp = nil

	if not stmt.isPayloadWrite and stmt.relationPk and isEmptyTable( body ) then
		-- Relation add: the last nav's cond_pk ref is the operand; strip the
		-- filter so the resolver sees the '+= $ref' shape.
		relationOp = 'add'
		local lastNav = stmt.navs[ #stmt.navs ]
		effectiveBody = materializeValue(
			freezeValue( lastNav.filter.ref, registers ) )
		navs = {}
		for i = 1, #stmt.navs do
			local copy = {}
			for k, v in pairs( stmt.navs[ i ] ) do copy[ k ] = v end
			if i == #stmt.navs then copy.filter = nil end
			navs[ i ] = copy
		end
	elseif stmt.isPayloadWrite and #stmt.payloadKeys > 0 then
		-- Scalar-tail payload write: nest $1 under the field path.
		for i = #stmt.payloadKeys, 1, -1 do
			effectiveBody = { [ stmt.payloadKeys[ i ] ] = effectiveBody }
		end
	end

	local createMode = stmt.createModeFromUuid
	if not createMode and relationOp == nil and #navs == 0
			and not stmt.isPayloadWrite
			and type( effectiveBody ) == 'table'
			and effectiveBody.subtype ~= nil then
		createMode = true
	end

	local spec = {
		verb = 'put',
		root = stmt.root,
		filter = freezeCond( stmt.filter, registers ),
		navs = freezeNavs( navs, registers ),
		relationOp = relationOp,
		createMode = createMode,
		loc = stmt.loc,
	}

	-- The sink consumes $1 (writes yield nothing, Section 4.2): complete the write,
	-- then clear $1 and mark the script dirty (read-your-writes).
	return ctx.resolver:put( spec, effectiveBody ):map( function()
		return markDirty( withRegister( state, 1, nil ) )
	end )
end

--------------------------------------------------------------------------------

-- Lower a catalog redirect's path and value dimensions to concrete scalar
-- target/value pairs. Path arrays and write-value arrays share one axis;
-- scalars lift and every participating array must have the same length. All
-- dimensions are resolved and validated before the first resolver call, so an
-- unequal or invalid shape cannot partially mutate the catalog. Scalar-value
-- operations with one path array retain their existing native bulk fast path.
local function evalRedirectPutStmt( stmt, state, ctx )
	local pathSegments = stmt.pathSegments or {}
	local dynamicCount = dynamicSegmentCount( pathSegments )
	if dynamicCount == 0 then
		return evalSingleRedirectPutStmt( stmt, state, ctx )
	end

	return resolveBroadcastSegments( pathSegments, state, ctx )
		:flatMap( function( plan )
			-- A single scalar dynamic segment needs no lossless reconstruction and
			-- has no target axis with which the value could zip.
			if plan.arrayCount == 0 and dynamicCount == 1 then
				return evalSingleRedirectPutStmt( stmt, state, ctx )
			end

			local valuePlan = { zipped = false }
			if plan.arrayCount > 0 and not state._lastLiteralNull then
				valuePlan = planBroadcastValue(
					state.registers[ 1 ], plan.length )
			end
			-- Empty dimensions are a no-op sink. Do not construct a concrete
			-- index-1 path (there is no element) and do not approve or mutate. The
			-- value was planned first so a non-empty value axis still mismatches.
			if plan.arrayCount > 0 and plan.length == 0 then
				return Observable.just( withRegister( state, 1, nil ) )
			end
			local concreteFirst = buildConcreteQuery( stmt, plan.segments, 1 )
			-- Preserve native one-array bulk writes when the value is scalar. A
			-- validated album-asset order vector may also stay batched because that
			-- resolver API explicitly preserves positional target/value alignment.
			-- Generic value arrays lower to scalar pairs below.
			if plan.arrayCount == 1
					and projectionPathsEqual(
						concreteFirst.projection, stmt.projection )
					and ( not valuePlan.zipped
						or resolverCanBatchPlannedValue( concreteFirst ) ) then
				return evalSingleRedirectPutStmt( stmt, state, ctx )
			end
			if plan.arrayCount == 0 then
				local q = concreteFirst
				local projection = q.projection
				local isPayloadWrite = projection ~= nil
					and projection.path ~= nil
					and projection.path[ 1 ] == 'payload'
				local payloadKeys = {}
				if isPayloadWrite then
					for k = 2, #projection.path do
						payloadKeys[ #payloadKeys + 1 ] = projection.path[ k ]
					end
				end
				return evalSingleRedirectPutStmt( {
					type = 'redirect_put', root = q.root, filter = q.filter,
					navs = q.navs, projection = projection, pathSegments = {},
					createModeFromUuid = stmt.createModeFromUuid,
					isPayloadWrite = isPayloadWrite, payloadKeys = payloadKeys,
					relationPk = #q.navs > 0
						and q.navs[ #q.navs ].filter ~= nil
						and q.navs[ #q.navs ].filter.type == 'cond_pk',
					loc = stmt.loc,
				}, state, ctx )
			end

			local function step( i )
				if i > plan.length then
					return Observable.just( markDirty(
						withRegister( state, 1, nil ) ) )
				end
				local q = buildConcreteQuery( stmt, plan.segments, i )
				local projection = q.projection
				local isPayloadWrite = projection ~= nil
					and projection.path ~= nil
					and projection.path[ 1 ] == 'payload'
				local payloadKeys = {}
				if isPayloadWrite then
					for k = 2, #projection.path do
						payloadKeys[ #payloadKeys + 1 ] = projection.path[ k ]
					end
				end
				local relationPk = #q.navs > 0
					and q.navs[ #q.navs ].filter ~= nil
					and q.navs[ #q.navs ].filter.type == 'cond_pk'
				local concrete = {
					type = 'redirect_put',
					root = q.root,
					filter = q.filter,
					navs = q.navs,
					projection = projection,
					pathSegments = {},
					createModeFromUuid = stmt.createModeFromUuid,
					isPayloadWrite = isPayloadWrite,
					payloadKeys = payloadKeys,
					relationPk = relationPk,
					loc = stmt.loc,
				}
				-- Generic handlers receive one concrete value for one concrete target.
				-- A scalar value reuses the original state; a value-axis zip selects
				-- the body at this shared-axis index.
				local itemState = state
				if valuePlan.zipped then
					itemState = withRegister(
						state, 1, valuePlan.values[ i ] )
					itemState._dirty = state._dirty
				end
				return evalSingleRedirectPutStmt( concrete, itemState, ctx )
					:flatMap( function() return step( i + 1 ) end )
			end
			return step( 1 )
		end )
end

--------------------------------------------------------------------------------

-- Evaluate a 'sql' statement (LrQPath section 13). Scans the SQL template for
-- bare $1 / $name references, resolves them against the register
-- file, replaces each with a '?' placeholder, and calls ctx.dbFixture:exec.
-- The result becomes $1. Requires opts.dbFixture to be set; errors clearly
-- if none is configured.
local function evalSqlStmt( stmt, state, ctx )
	if ctx.dbFixture == nil then
		error( "sql statement requires opts.dbFixture; "
			.. "no scratch store is configured for this resolver" )
	end

	local template = stmt.sqlTemplate
	local params = {}
	local parts = {}
	local pos = 1
	local len = #template
	local inQuote = false

	while pos <= len do
		local ch = template:sub( pos, pos )

		if ch == '\'' then
			inQuote = not inQuote
			parts[ #parts + 1 ] = ch
			pos = pos + 1
		elseif inQuote then
			parts[ #parts + 1 ] = ch
			pos = pos + 1
		elseif ch ~= '$' then
			parts[ #parts + 1 ] = ch
			pos = pos + 1
		else
			-- A register reference: '$1' (the pipeline) or '$name' (a named
			-- register). Dotted navigation is illegal inside SQL. Numeric $2..
			-- no longer exist; the parser rejects them before evaluation, so
			-- here we only ever see $1 or a named register (DSLEnhancements Section 7).
			local cur = pos + 1
			local regKey = nil
			local nextCh = template:sub( cur, cur )
			if nextCh:match( '%d' ) then
				local numStart = cur
				while cur <= len
						and template:sub( cur, cur ):match( '%d' ) do
					cur = cur + 1
				end
				regKey = tonumber( template:sub( numStart, cur - 1 ) )
			elseif nextCh:match( '[%a_]' ) then
				local nameStart = cur
				while cur <= len
						and template:sub( cur, cur ):match( '[%w_]' ) do
					cur = cur + 1
				end
				regKey = template:sub( nameStart, cur - 1 )
			end
			if regKey == nil then
				parts[ #parts + 1 ] = '$'
				pos = pos + 1
			else
				if template:sub( cur, cur ) == '.' then
					error( "SQL register '$" .. tostring( regKey )
						.. "' must be bare; project before binding or use json_extract", 0 )
				end

				local value = state.registers[ regKey ]

				-- Detect a trailing 'IN' on a word boundary (so JOIN /
				-- MARGIN / WITHIN don't false-match). Look only at the last
				-- few emitted chars rather than concatenating the whole
				-- prefix buffer on every $N (that was O(k*n)).
				local tailStart = math.max( 1, #parts - 12 )
				local tail = table.concat( parts, '', tailStart, #parts )
				local isIn = tail:upper():match( '%f[%w]IN%s*$' )

				if isIn and type( value ) == 'table' then
					-- Build placeholders by index, not ipairs: ipairs stops
					-- at the first nil, and a nil item appended to params
					-- would leave a hole that misaligns every '?' after it
					-- (same hazard as the scalar branch below). Emit a
					-- literal NULL for a nil slot and append nothing; and
					-- normalize each non-nil item the same way as the scalar
					-- branch (table -> JSON text, boolean -> 0/1).
					-- materializeValue now preserves an explicit array null as
					-- the rapidjson.null sentinel rather than a bare nil (so
					-- it doesn't leave a hole), so that must bind SQL NULL too.
					local placeholders = {}
					for i = 1, #value do
						local item = value[ i ]
						if item == nil or item == rapidjson.null then
							placeholders[ #placeholders + 1 ] = 'NULL'
						else
							if type( item ) == 'table' then
								item = rapidjson.encode( item )
							elseif type( item ) == 'boolean' then
								item = item and 1 or 0
							end
							placeholders[ #placeholders + 1 ] = '?'
							params[ #params + 1 ] = item
						end
					end
					-- An empty array would yield 'IN ()', which SQLite rejects
					-- as a syntax error; 'IN (NULL)' matches nothing instead.
					if #placeholders == 0 then
						placeholders[ 1 ] = 'NULL'
					end
					parts[ #parts + 1 ] = string.format(
						'(%s)',
						table.concat( placeholders, ', ' ) )
				elseif value == nil then
					-- A missing register leaves value nil. Appending nil to params would not grow
					-- the array (Lua holes), so a '?' here would bind to
					-- the next param and misalign every placeholder after
					-- it. Emit a literal NULL instead and append nothing.
					parts[ #parts + 1 ] = 'NULL'
				else
					if type( value ) == 'table' then
						value = rapidjson.encode(
							value )
					elseif type( value ) == 'boolean' then
						value = value and 1 or 0
					end
					params[ #params + 1 ] = value
					parts[ #parts + 1 ] = '?'
				end
				pos = cur
			end
		end
	end

	local sql = table.concat( parts )

	return ctx.dbFixture:exec( sql, params )
		:map( function( result )
			local value
			if type( result ) == 'table' and result.kind then
				if result.kind == 'rowcount' then
					value = result.rowcount
				elseif result.kind == 'rows' then
					value = result.rows
				else
					value = nil
				end
			else
				value = result
			end
			return withRegister( state, 1, value )
		end )
end

--------------------------------------------------------------------------------

-- Human-readable type label for score-request validation errors, matching the
-- TS interpreter: Lua 'table' -> 'object'; nil -> 'undefined'; the rapidjson
-- null sentinel -> 'null'.
local function describeTypeName( v )
	if v == nil then return 'undefined' end
	if v == rapidjson.null then return 'null' end
	local t = type( v )
	if t == 'table' then return 'object' end
	return t
end

--------------------------------------------------------------------------------

-- score (bare) (DSLScoreExt.md). Broadcasts over $1, where each element is a
-- request record { id, model, params? } built upstream with `map`. Replaces $1
-- with raw { id, model, score } records (score = rapidjson null for an
-- unscoreable request). The interpreter owns the { id, model, score } shape:
-- it pairs each request's own id+model with the bridge's aligned score, so a
-- coalescing backend can never misalign them. Mirrors the TS executeScore.
local function evalScoreStmt( _, state, ctx )
	if ctx.scoreBridge == nil then
		error( '`score` operator requires a DslScore capability - none is configured' )
	end

	local input = state.registers[ 1 ]
	if input == nil then
		error( 'score: expected an array or scalar as $1, got undefined' )
	end
	if input == rapidjson.null then
		error( 'score: expected an array or scalar as $1, got null' )
	end

	-- Normalize $1 to an array (same rule as clip): a non-empty positional
	-- array flows as-is; an empty table is the empty corpus; a scalar/object is
	-- a single element (a single request record).
	local arr
	if type( input ) == 'table' and input[ 1 ] ~= nil then
		arr = input
	elseif type( input ) == 'table' and next( input ) == nil then
		arr = {}
	else
		arr = { input }
	end

	-- Each element must be a request record { id, model, params? }. Anything
	-- else (a bare id string, a positional array, a missing field) is a script
	-- bug -- surface it rather than feed junk to the backend.
	local requests = {}
	for i = 1, #arr do
		local elem = arr[ i ]
		if type( elem ) ~= 'table' or elem == rapidjson.null or elem[ 1 ] ~= nil then
			error( 'score: each element of $1 must be a request record { id, model } - '
				.. 'build requests with a `.{ ... }` map, e.g. '
				.. 'catalog.assets.{ id: @.id, model: "severe_blur" }' )
		end
		local id = elem.id
		local model = elem.model
		if type( id ) ~= 'string' then
			error( "score: each request needs a string 'id', got " .. describeTypeName( id ) )
		end
		if type( model ) ~= 'string' then
			error( "score: each request needs a string 'model', got " .. describeTypeName( model ) )
		end
		requests[ i ] = { id = id, model = model, params = elem.params }
	end

	if #requests == 0 then
		return Observable.just( withRegister( state, 1, rapidjson.array( {} ) ) )
	end

	-- The bridge yields one aligned score per request: a number, or the
	-- rapidjson null sentinel when unscoreable (never a nil hole, so # stays
	-- reliable).
	local scores = ctx.scoreBridge:score( requests )
	if type( scores ) ~= 'table' or #scores ~= #requests then
		error( 'score: capability returned '
			.. ( type( scores ) == 'table' and tostring( #scores ) or 'non-array' )
			.. ' scores for ' .. tostring( #requests )
			.. ' requests - expected one aligned score per request' )
	end

	local records = {}
	for i = 1, #requests do
		records[ i ] = {
			id = requests[ i ].id,
			model = requests[ i ].model,
			score = scores[ i ],
		}
	end
	return Observable.just( withRegister( state, 1, rapidjson.array( records ) ) )
end

--------------------------------------------------------------------------------

-- A parenthesized `(expr)` path ROOT (DSL V2 Section 3.1 / Milestone 7.2): run the
-- inner statements as a self-contained sub-pipeline and set $1 to the result.
-- A root IS its own value, so the sub-pipeline starts fresh ($1 = nil); named
-- registers are SHARED (same register file), so `($album.payload)` still reads
-- $album. A redirect inside the parens is rejected by the parser, so the inner
-- never mutates a named register - it only reads them and produces a value.
local function evalExprRoot( stmt, state, ctx )
	-- Copy the register file so named registers are visible to the inner
	-- expression, but start its pipeline value fresh (nil): a root ignores any
	-- inbound $1.
	local innerRegs = {}
	for k, v in pairs( state.registers ) do innerRegs[ k ] = v end
	innerRegs[ 1 ] = nil
	local innerState = {
		registers = innerRegs,
		_ctx = ctx,
		_depth = state._depth,
		_dirty = state._dirty,
	}
	return evalScript( { statements = stmt.statements }, innerState, ctx )
		:map( function( finalState )
			-- The inner sub-pipeline's result is its final $1; splice it back as
			-- the outer pipeline value. Named registers are unchanged (the inner
			-- cannot redirect), so the outer register file is otherwise intact.
			return withRegister( state, 1, finalState.registers[ 1 ] )
		end )
end

--------------------------------------------------------------------------------

function evalStatement( stmt, state, ctx )
	local t = stmt.type
	if t == 'score_stmt' then
		return evalScoreStmt( stmt, state, ctx )
	end
	if t == 'literal_stmt' then
		return evalLiteralStmt( stmt, state, ctx )
	end
	if t == 'expr_root' then
		return evalExprRoot( stmt, state, ctx )
	end
	if t == 'redirect' then
		return evalRedirectStmt( stmt, state )
	end
	if t == 'redirect_put' then
		return evalRedirectPutStmt( stmt, state, ctx )
	end
	if t == 'query_expr' then
		return evalQueryExpr( stmt, state, ctx )
	end
	if t == 'put_stmt' then
		return evalPutStmt( stmt, state, ctx )
	end
	if t == 'del_stmt' then
		return evalDelStmt( stmt, state, ctx )
	end
	if t == 'sql_stmt' then
		return evalSqlStmt( stmt, state, ctx )
	end
	if t == 'operator_stmt' then
		-- Path-dialect bare-statement operator: run the pipe over $1
		-- and replace $1 with the result. Same machinery as a
		-- QL '| op' stage; freeze the pipe args so any embedded
		-- $N register reference is resolved before the operator runs.
		local input = state.registers[ 1 ]
		local pipeCtx = setmetatable(
			{ registers = state.registers }, { __index = ctx } )
		local function runWith( resolved )
			local frozen = freezePipe( stmt.pipe, state.registers, resolved )
			return applyPipe( frozen, input, ctx.registry, pipeCtx )
				:map( function( out )
					return withRegister( state, 1, out )
				end )
		end
		-- A map over an empty array never evaluates its body. In particular,
		-- constant SQL/catalog expression holes remain lazy for empty input.
		if stmt.pipe.name == 'map' and type( input ) == 'table'
				and next( input ) == nil then
			return runWith( nil )
		end
		-- A `(expr)` / catalog-path operand embedded in the pipe's args (e.g. a
		-- filter predicate's CONSTANT RHS operand, `?(@.x eq (["v"] | single))`)
		-- is a value_query: resolve each by running it as a sub-pipeline (it
		-- shares the outer registers), then freeze with the holes filled.
		local queries = {}
		collectValueQueries( stmt.pipe and stmt.pipe.args, queries )
		if #queries == 0 then return runWith( nil ) end
		local resolved = {}
		local function step( i )
			if i > #queries then return runWith( resolved ) end
			local q = queries[ i ]
			return evalScript( { statements = q.statements }, state, ctx )
					:flatMap( function( innerState )
				resolved[ q ] = wrapLuaValue( innerState.registers[ 1 ] )
				return step( i + 1 )
			end )
		end
		return step( 1 )
	end
	error( 'evalStatement: unknown statement type ' .. tostring( t ) )
end

--------------------------------------------------------------------------------

-- evalScript is called both for the outermost script and for capture
-- bodies. 'script' is { statements = {...} }. An explicit serial state
-- machine awaits each statement Observable before advancing to the next.
--
-- If ctx.trace is set, it fires once per statement after the statement
-- observable emits. The trace payload is:
--   { stmt = <stmt ast>, stateBefore = <state>, stateAfter = <state>,
--     depth = <number> }
-- depth is 1 for statements at the top level of the script, 2 for
-- statements inside a capture body, and so on.
function evalScript( script, state, ctx )
	if ctx == nil then
		-- Called from a capture; fetch from state.
		ctx = state._ctx
	end
	-- Stash ctx in state so nested captures inherit it without needing to
	-- thread through every closure.
	local enriched = {
		registers = state.registers,
		_ctx = ctx,
		_depth = ( state._depth or 0 ) + 1,
		_dirty = state._dirty,
	}

	-- Execute statements with an explicit serial state machine. Most statement
	-- Observables emit synchronously; process those in this loop so stack depth
	-- stays constant. If a resolver is asynchronous, its completion resumes the
	-- same loop later. Do not use Observable.from(...):concatMap here: its mapper
	-- sees outer statement emissions independently of the prior inner result, so
	-- a mutable `currentState` races ahead and later statements can run against
	-- stale registers.
	if #script.statements == 0 then return Observable.just( enriched ) end
	return Observable.create( function( observer )
		local index = 1
		local currentState = enriched
		local activeDisposable
		local disposed = false
		local draining = false
		local drain

		local function decorateState( capturedStmt, before, nextS )
			nextS._ctx = ctx
			nextS._depth = before._depth
			-- _dirty is monotonic per script: once set, it stays set.
			nextS._dirty = nextS._dirty or before._dirty
			-- Track literal-null provenance for catalog deletion.
			nextS._lastLiteralNull =
				capturedStmt.type == 'literal_stmt'
				and capturedStmt.value ~= nil
				and capturedStmt.value.type == 'value_null'
			if ctx.trace then
				ctx.trace{
					stmt = capturedStmt,
					stateBefore = before,
					stateAfter = nextS,
					depth = before._depth,
				}
			end
			return nextS
		end

		drain = function()
			if disposed or draining then return end
			draining = true
			while not disposed and index <= #script.statements do
				local capturedStmt = script.statements[ index ]
				local before = currentState
				local emitted = false
				local completed = false
				local failed = false
				local nextState

				local ok, statementObs = pcall(
					evalStatement, capturedStmt, before, ctx )
				if not ok then
					disposed = true
					observer:onError( statementObs )
					break
				end

				activeDisposable = statementObs:subscribe(
					function( s )
						emitted = true
						nextState = decorateState( capturedStmt, before, s )
					end,
					function( err )
						failed = true
						disposed = true
						observer:onError( err )
					end,
					function()
						completed = true
						if emitted then
							currentState = nextState
							index = index + 1
						else
							-- Preserve Rx semantics: a statement that emits no state
							-- terminates the script without manufacturing one.
							disposed = true
							observer:onCompleted()
						end
						if not draining and not disposed then drain() end
					end )

				if failed or disposed then break end
				if not completed then
					-- Asynchronous statement: its completion callback resumes drain.
					draining = false
					return
				end
				activeDisposable = nil
			end

			if not disposed and index > #script.statements then
				disposed = true
				observer:onNext( currentState )
				observer:onCompleted()
			end
			draining = false
		end

		drain()
		return Rx.Disposable.create( function()
			disposed = true
			if activeDisposable and activeDisposable.dispose then
				activeDisposable:dispose()
			end
		end )
	end )
end


--============================================================================--
-- Public entry point
--============================================================================--


function WFDslOzEvaluator.run( scriptAst, resolver, opts )
	assert( type( scriptAst ) == 'table' and scriptAst.type == 'script',
		'run: scriptAst must be a script node produced by WFDslOzParser' )
	assert( resolver ~= nil, 'run: resolver must not be nil' )

	opts = opts or {}

	local registry = opts.registry
	if registry == nil then
		registry = WFDslOzBuiltinPipes.newDefaultRegistry()
	end

	local initialRegs = opts.initialRegs or {}
	-- Shallow copy so the caller's table isn't mutated.
	local regs = {}
	for k, v in pairs( initialRegs ) do regs[ k ] = v end

	-- Seed the write-sandbox album id (resolved once per run by the runtime) so
	-- the `sandboxuuid` reserved literal can resolve during freezing.
	if opts.sandboxAlbumId ~= nil then
		regs[ kSandboxRegKey ] = opts.sandboxAlbumId
	end

	local ctx = {
		resolver = resolver,
		registry = registry,
		trace = opts.trace,
		dbFixture = opts.dbFixture,
		mlBridge = opts.mlBridge,
		scoreBridge = opts.scoreBridge,
		materializeValue = materializeValue,
		derefPath = derefPath,
		evalCondOnRow = evalCondOnRow,
	}

	local state = { registers = regs }

	return evalScript( scriptAst, state, ctx )
		:map( function( finalState )
			return finalState.registers[ 1 ]
		end )
end


--============================================================================--
-- Expose internals for tests and for WFDslOzWFResolver (which also needs
-- wrapLuaValue for shaping row results).
--============================================================================--


WFDslOzEvaluator.wrapLuaValue    = wrapLuaValue
WFDslOzEvaluator.freezeValue     = freezeValue
WFDslOzEvaluator.freezeCond      = freezeCond
WFDslOzEvaluator.freezeQuerySpec = freezeQuerySpec
WFDslOzEvaluator.freezePutSpec   = freezePutSpec
WFDslOzEvaluator.freezeDelSpec   = freezeDelSpec


--============================================================================--

return WFDslOzEvaluator
