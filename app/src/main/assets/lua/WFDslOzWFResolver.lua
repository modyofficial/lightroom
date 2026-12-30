--[[----------------------------------------------------------------------------

WFDslOzWFResolver.lua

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


-- WF-backed resolver for DslOzQL phase 1.
--
-- Translates a frozen query spec (see WFDslOzResolver for the shape) into
-- an index-store SQL query and runs it against the supplied WFCatalog. The
-- filter becomes a WHERE clause; navs become joins or primary-key lookups;
-- projections choose the SELECT column list.
--
-- Scope and limitations (phase 1):
--
--   * Supported roots: albums, assets, albumAssets (index-store table
--     'album_asset_v2'), versions.
--   * Supported fields: any column in the standard WF index schema for
--     those roots. We do NOT fall back to docStore:docValue() for
--     non-indexed payload.* fields yet - a follow-up PR will wire that in
--     (plan phase 1 verification point).
--   * Default (no-projection) reads return ID-only rows. Full payload
--     assembly also requires the docStore fallback.
--   * Sigils '!' and '?' are accepted but are no-ops against the local
--     index (they are meaningful only for tagged roots in phase 3).
--   * No mutations - put / del / toMask are phase 2/4.
--
-- Construction:
--
--     local resolver = WFDslOzWFResolver.new( wfCatalog, opts? )
--
--         wfCatalog - a WFCatalog instance (gives us indexStore()).
--         opts.schema - optional schema map override (see the defaultSchema
--                       table below for the shape).
--         opts.calm - query calm rate; defaults to 2 (same as
--                     WFCatSearchQuery).


local Rx = require 'Rx'

local WFCatAlbums   = require 'WFCatAlbums'
local WFCatAsset    = require 'WFCatAsset'
local WFCatVersions = require 'WFCatVersions'
local WFCatTrash    = require 'WFCatTrash'
local WFCatStacks   = require 'WFCatStacks'

local WFDslOzBuiltinPipes = require 'WFDslOzBuiltinPipes'
local rapidjson = require 'rapidjson'

-- The in-memory cond evaluator from the pipe-filter built-in works on
-- the same cond AST shape we get from splitFilter(), so we reuse it
-- for the doc-fallback filter.
local evalCondOnRow = WFDslOzBuiltinPipes.evalCondOnRow

local Observable = Rx.Observable
local json_null = rapidjson.null

-- Fold a bare Lua nil to the JSON null sentinel, leaving every other value
-- (including false / 0 / '') untouched. Used by the shapers below so an absent
-- field survives serialisation as null rather than collapsing an array slot.
local function nilToNull( v )
	return v == nil and json_null or v
end


local WFDslOzWFResolver = {}


--============================================================================--
-- Default schema map
--============================================================================--


-- Per-root schema description. For each QL table root we document:
--   sqlTable - the physical index-store table name
--   primaryKey - the column that QL calls 'id'
--   columns - the flat set of accepted index columns (for validation + to
--       flag fields that need the docStore fallback)
--   navs - { [navName] = navDescriptor } where navDescriptor describes how
--       navigating that name from a row of this root is compiled. The
--       descriptor is consumed below by buildNav(); shape:
--           {
--               resultRoot = <string>,      -- new root after navigating
--               join = 'inner' | 'none',    -- join strategy
--               on = { leftCol, rightCol }, -- join condition (if any)
--           }
--
-- The intent of keeping this declarative is so that consumers can swap in a
-- richer schema (or a schema scoped to a particular catalog type - Desktop
-- vs Mobile vs Classic) without touching the SQL builder below.
local defaultSchema = {

	albums = {
		sqlTable = 'albums',
		primaryKey = 'albumId',
		-- A primary document root: whole-doc reads return the canonical
		-- { id, type, subtype, payload } document (see shapeRestDoc).
		-- Junction roots (albumAssets) are also doc-fetched, but shaped by
		-- shapeJunctionDoc into { id, type, subtype, asset, payload } - the
		-- 'asset' relationship lifted to a top-level field (see docShape).
		isDocumentRoot = true,
		columns = {
			albumId = true, spaceId = true, name = true, nameLC = true,
			updateTimestamp = true, createdTimestamp = true, parentId = true,
			coverId = true, sortOrder = true, subtype = true, hidden = true,
			isMarkedForOffline = true, assetSortOrder = true,
			hasDisplayFilters = true, title = true, syncStatus = true,
			selectiveSyncStatus = true, selectiveSyncLastUpdated = true,
		},
		navs = {
			assets = {
				resultRoot = 'albumAssets',
				join = 'none',
				on = { 'albumId', 'albumId' },
				-- When a cond_pk nav filter follows this transition
				-- (catalog.albums.$1.assets.$r2), $r2 addresses the asset,
				-- not the junction doc's own fullDocId.
				navFilterKey = 'assetId',
			},
			albums = {
				resultRoot = 'albums',
				join = 'none',
				on = { 'albumId', 'parentId' },
			},
		},
	},

	assets = {
		sqlTable = 'assets',
		primaryKey = 'assetId',
		isDocumentRoot = true,
		columns = {
			width = true, height = true, orientation = true,
			captureDate = true, filename = true, filenameLC = true,
			assetId = true, subtype = true, rating = true, flag = true,
			duration = true, isMedia = true, isMarkedForOffline = true,
			spaceId = true, importedByUser = true, serverCreated = true,
		},
		navs = {
			versions = {
				resultRoot = 'versions',
				join = 'none',
				on = { 'assetId', 'assetId' },
			},
		},
	},

	albumAssets = {
		sqlTable = 'album_asset_v2',
		primaryKey = 'fullDocId',
		-- Junction root: a no-projection read fetches the album_asset doc
		-- and shapes it via shapeJunctionDoc (docShape) into
		-- { id, type, subtype, asset, payload } rather than the canonical
		-- payload-bag form, so the DSL can navigate '.asset.id' and read
		-- '.payload.order' off each row.
		isDocumentRoot = true,
		docShape = 'junction',
		columns = {
			assetId = true, albumId = true, sortOrder = true,
			fullDocId = true,
		},
		navs = {
			asset = {
				resultRoot = 'assets',
				join = 'inner',
				on = { 'assetId', 'assetId' },
			},
		},
	},

	versions = {
		sqlTable = 'versions',
		primaryKey = 'docId',
		columns = {
			docId = true, assetId = true,
		},
		navs = {},
	},

	stacks = {
		sqlTable = 'stacks',
		primaryKey = 'stackId',
		columns = {
			stackId = true, ozCoverId = true, coverId = true,
			coverSubtype = true,
		},
		navs = {},
	},

}


-- QL field name 'id' is the logical primary key of each root. When we see
-- 'id' in a filter or projection, we substitute the root's actual primary
-- key column name.
local function resolveColumn( rootSchema, fieldName )
	if fieldName == 'id' then return rootSchema.primaryKey end
	if rootSchema.columns[ fieldName ] then return fieldName end
	return nil
end

--------------------------------------------------------------------------------

-- Drop a leading 'payload' segment when the resulting tail is a single
-- indexed column. WF docs store fields flat at the top level (no separate
-- 'payload' bag), so 'payload.X' and 'X' read the same value. Recognising
-- this lets queries like 'assets[$1].payload.captureDate' or
-- 'assets[payload.rating > 3]' answer from the index store directly when
-- the column is indexed - no doc fetch needed. Paths that don't fit this
-- shape (multi-segment after stripping payload, or tails that aren't
-- indexed) pass through unchanged for the doc-fetch path.
local function normalizeFieldPath( path, rootSchema )
	if path == nil or #path ~= 2 or path[ 1 ] ~= 'payload' then
		return path
	end
	if resolveColumn( rootSchema, path[ 2 ] ) == nil then
		return path
	end
	return { path[ 2 ] }
end


--============================================================================--
-- Value-node -> scalar helpers
--
-- Frozen condition values are value_* AST nodes. The SQL builder needs to
-- turn them into a list of positional SQL parameters.
--============================================================================--


-- Convert a frozen value AST into a flat list of SQL parameter values.
-- Scalars return a single-element list; arrays return their elements.
-- Objects are not supported on the RHS of a WHERE clause - that's a
-- programmer error and we raise.
local function valueToSqlParams( node )
	if node == nil then return {} end
	local t = node.type
	if t == 'value_string' then return { node.value } end
	if t == 'value_number' then return { node.value } end
	if t == 'value_bool' then
		-- Index store stores booleans as 0/1.
		return { node.value and 1 or 0 }
	end
	if t == 'value_null' then return { nil } end
	if t == 'value_array' then
		local out = {}
		for _, item in ipairs( node.items ) do
			local sub = valueToSqlParams( item )
			for _, p in ipairs( sub ) do
				out[ #out + 1 ] = p
			end
		end
		return out
	end
	error( 'valueToSqlParams: cannot convert ' .. tostring( t )
			.. ' to SQL param' )
end

--------------------------------------------------------------------------------

-- Return true iff the frozen value is array-shaped (determines whether a
-- primary-key filter compiles to '= ?' or to 'IN (?, ?, ...)').
local function isArrayValue( node )
	return node ~= nil and node.type == 'value_array'
end


--============================================================================--
-- WHERE builder
--
-- Walks a frozen condition AST and emits:
--   { sql = 'col = ? AND ...', params = { v1, v2, ... } }
--
-- Field names in the condition come from the DSL (e.g. 'id', 'subtype');
-- we resolve them against the current root's schema.
--============================================================================--


local buildWhere


-- A primary-key shorthand key ([$N]) must be a scalar or an array of scalars
-- (DSLOzPath section 4.1). An array whose items are themselves arrays/objects
-- would be silently flattened by valueToSqlParams into a mismatched parameter
-- list (and the wrong rows); reject it explicitly instead.
local function assertScalarPkItems( node, opName )
	if node == nil or node.type ~= 'value_array' then return end
	for _, item in ipairs( node.items ) do
		if item ~= nil
				and ( item.type == 'value_array'
					or item.type == 'value_object' ) then
			error( string.format(
				'%s: a primary-key key must be a scalar or an array of'
							.. ' scalars; got an array of arrays/objects'
							.. ' (nested %s)',
				opName or 'read', item.type ) )
		end
	end
end

--------------------------------------------------------------------------------

-- Build the WHERE fragment for a primary-key shorthand condition ([$N]).
-- Degenerate to '= ?' for scalar ref, 'IN (?, ?, ...)' for array ref.
local function buildPk( cond, rootSchema )
	assertScalarPkItems( cond.ref )
	local pkCol = rootSchema.primaryKey
	if isArrayValue( cond.ref ) then
		local items = cond.ref.items
		if #items == 0 then
			-- Empty IN clause is logically 'false'; emit a constant
			-- condition so SQL does not choke.
			return { sql = '0 = 1', params = {} }
		end
		local placeholders = {}
		for i = 1, #items do placeholders[ i ] = '?' end
		return {
			sql = string.format( '%s IN (%s)', pkCol,
				table.concat( placeholders, ', ' ) ),
			params = valueToSqlParams( cond.ref ),
		}
	end
	return {
		sql = string.format( '%s = ?', pkCol ),
		params = valueToSqlParams( cond.ref ),
	}
end

--------------------------------------------------------------------------------

-- Compile a single binary-op or 'undefined' or 'in' condition against the
-- root's schema.
local function buildSimpleCond( cond, rootSchema )

	if cond.type == 'cond_pk' then
		return buildPk( cond, rootSchema )
	end

	-- Normalise 'payload.X' to 'X' when X is indexed (WF's flat doc
	-- layout makes the 'payload' segment a no-op alias). Anything still
	-- multi-segment after that is a true nested-doc path the SQL builder
	-- can't handle - splitFilter should have classified it doc-side
	-- before reaching here, so seeing it now is a programmer error.
	local field = normalizeFieldPath( cond.field, rootSchema )
	if #field ~= 1 then
		error( string.format(
			"WFDslOzWFResolver: multi-segment field path '%s' reached"
					.. " buildSimpleCond - splitFilter should have routed"
					.. " it to the doc-fetch path",
			table.concat( cond.field, '.' ) ) )
	end
	local fieldName = field[ 1 ]
	local col = resolveColumn( rootSchema, fieldName )
	if col == nil then
		error( string.format(
			"WFDslOzWFResolver: unknown field '%s' on root '%s'",
			fieldName, rootSchema.sqlTable ) )
	end

	if cond.type == 'cond_undefined' then
		return { sql = string.format( '%s IS NULL', col ), params = {} }
	end

	if cond.type == 'cond_in' then
		local items = cond.values.items
		if #items == 0 then
			return { sql = '0 = 1', params = {} }
		end
		local placeholders = {}
		for i = 1, #items do placeholders[ i ] = '?' end
		return {
			sql = string.format( '%s IN (%s)', col,
				table.concat( placeholders, ', ' ) ),
			params = valueToSqlParams( cond.values ),
		}
	end

	if cond.type == 'cond_binop' then
		-- Special-case array-valued primary key / equality to IN (so that
		-- broadcasting a register array through a '=' filter works).
		if cond.op == '=' and isArrayValue( cond.value ) then
			local items = cond.value.items
			if #items == 0 then
				return { sql = '0 = 1', params = {} }
			end
			local placeholders = {}
			for i = 1, #items do placeholders[ i ] = '?' end
			return {
				sql = string.format( '%s IN (%s)', col,
					table.concat( placeholders, ', ' ) ),
				params = valueToSqlParams( cond.value ),
			}
		end
		return {
			sql = string.format( '%s %s ?', col, cond.op ),
			params = valueToSqlParams( cond.value ),
		}
	end

	error( 'buildSimpleCond: unexpected condition type '
			.. tostring( cond.type ) )

end

--------------------------------------------------------------------------------

--============================================================================--
-- Filter split: classify a frozen cond AST into an index-evaluable part
-- (compiles to SQL WHERE) and a doc-evaluable part (filtered in Lua over
-- candidate docs from bulkDocValue).
--
-- Algorithm:
--   * cond_and(L, R) -> AND each side's halves; either half may be nil.
--   * cond_or(L, R)  -> if both sides classify uniformly to one side,
--                       keep there; mixed OR cannot be split safely
--                       without changing semantics, so the whole cond
--                       goes doc-side.
--   * cond_not(C)    -> if C splits cleanly into one side, push not
--                       into that side; if C is mixed, the whole cond
--                       goes doc-side (not(A AND B) = not A OR not B
--                       and we can't recover that without an OR split).
--   * leaf (pk / binop / in / undefined) -> index-side iff the field
--                       path is single-segment AND resolveColumn finds
--                       a matching index column. cond_pk is always
--                       index (primary key is always indexed).
--============================================================================--


-- Classify a single (non-boolean) leaf condition as index-evaluable.
-- A leaf is index-side iff:
--   * it's a primary-key shorthand (cond_pk) - the index always has the
--     primary key column; or
--   * its field path is a single identifier (after normalising 'payload.X'
--     to 'X') AND that identifier resolves to a column in the root's
--     index schema via resolveColumn.
-- Anything else (true multi-segment paths like 'payload.aesthetics.score',
-- or fields that don't appear in the index schema map) is doc-side: it
-- can only be evaluated by inspecting the full document.
local function leafIsIndex( cond, rootSchema )
	if cond.type == 'cond_pk' then return true end
	if cond.type == 'cond_binop'
			or cond.type == 'cond_in'
			or cond.type == 'cond_undefined' then
		local field = normalizeFieldPath( cond.field, rootSchema )
		if #field ~= 1 then return false end
		return resolveColumn( rootSchema, field[ 1 ] ) ~= nil
	end
	return false
end

--------------------------------------------------------------------------------

-- AND two cond fragments together, with nil acting as the identity (the
-- result is the same as ANDing in 'true'). Used by splitFilter to
-- recombine the two halves of each child without emitting spurious
-- cond_and nodes around nils.
local function andCondFragment( a, b )
	if a == nil then return b end
	if b == nil then return a end
	return { type = 'cond_and', left = a, right = b }
end

--------------------------------------------------------------------------------

-- splitFilter walks a cond AST and returns ( indexCond, docCond ): the
-- portion that compiles to a SQL WHERE on the index, and the portion
-- that must be evaluated in Lua against fetched docs. Either half may
-- be nil. Variable convention in the body:
--   * lI / lD = (index, doc) halves of the left  child's split.
--   * rI / rD = (index, doc) halves of the right child's split.
--   * cI / cD = (index, doc) halves of a not(C)'s child.
-- See the section header above for the per-node algorithm.
local splitFilter

splitFilter = function( cond, rootSchema )
	if cond == nil then return nil, nil end

	if cond.type == 'cond_and' then
		local lI, lD = splitFilter( cond.left, rootSchema )
		local rI, rD = splitFilter( cond.right, rootSchema )
		return andCondFragment( lI, rI ), andCondFragment( lD, rD )
	end

	if cond.type == 'cond_or' then
		-- OR distributes over neither half cleanly: a row satisfies
		-- (A or B) if either side holds, so we can't drop B from the
		-- SQL WHERE without changing semantics. The only safe split
		-- is when BOTH children classify uniformly to one side.
		local lI, lD = splitFilter( cond.left, rootSchema )
		local rI, rD = splitFilter( cond.right, rootSchema )
		if lD == nil and rD == nil then return cond, nil end
		if lI == nil and rI == nil then return nil, cond end
		return nil, cond  -- mixed - the whole OR goes doc-side.
	end

	if cond.type == 'cond_not' then
		-- not(A and B) = not A or not B - an OR we cannot split. So
		-- we only push 'not' through when the child split produced a
		-- single-side result.
		local cI, cD = splitFilter( cond.cond, rootSchema )
		if cD == nil then return cond, nil end
		if cI == nil then return nil, cond end
		return nil, cond
	end

	if leafIsIndex( cond, rootSchema ) then return cond, nil end
	return nil, cond
end


--============================================================================--

buildWhere = function( cond, rootSchema )
	if cond == nil then return { sql = nil, params = {} } end

	if cond.type == 'cond_and' then
		local l = buildWhere( cond.left, rootSchema )
		local r = buildWhere( cond.right, rootSchema )
		local params = {}
		for _, p in ipairs( l.params ) do params[ #params + 1 ] = p end
		for _, p in ipairs( r.params ) do params[ #params + 1 ] = p end
		return {
			sql = string.format( '(%s) AND (%s)', l.sql, r.sql ),
			params = params,
		}
	end

	if cond.type == 'cond_or' then
		local l = buildWhere( cond.left, rootSchema )
		local r = buildWhere( cond.right, rootSchema )
		local params = {}
		for _, p in ipairs( l.params ) do params[ #params + 1 ] = p end
		for _, p in ipairs( r.params ) do params[ #params + 1 ] = p end
		return {
			sql = string.format( '(%s) OR (%s)', l.sql, r.sql ),
			params = params,
		}
	end

	if cond.type == 'cond_not' then
		local inner = buildWhere( cond.cond, rootSchema )
		return {
			sql = string.format( 'NOT (%s)', inner.sql ),
			params = inner.params,
		}
	end

	return buildSimpleCond( cond, rootSchema )
end


--============================================================================--
-- Projection -> SELECT list
--============================================================================--


-- Nested-table dereference with nil-tolerance: returns t[path[1]][path[2]]...
-- or nil if any intermediate key is missing. WF convention: 'payload'
-- is a logical alias for the doc itself (WF docs store fields flat
-- top-level, not bucketed under a 'payload' bag) - skip a 'payload'
-- segment when the current value has no real 'payload' field. See
-- the derefPath in WFDslOzBuiltinPipes for the full rationale.
local function derefPath( t, path )
	if t == nil then return nil end
	local cur = t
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

-- Returns true iff the projection includes any path that is still
-- multi-segment after the 'payload.X' normalization. Such a projection
-- forces the doc-fetch path because the index can't supply nested
-- fields. Single 'payload.X' paths whose tail is an indexed column
-- normalise to 'X' and stay on the index.
local function projAstHasMultiSegment( projAst, rootSchema )
	if projAst == nil then return false end
	-- Anything that isn't exactly one indexed segment needs the doc-fetch
	-- path: multi-segment (e.g. payload.aesthetics.score) AND a zero-length
	-- path (a whole-doc projection, e.g. a no-tail sibling lookup
	-- 'assets[.id]' -> { __v: <whole doc> }).
	local function multi( path )
		return #normalizeFieldPath( path, rootSchema ) ~= 1
	end
	if projAst.type == 'proj_single' then
		return projAst.path and multi( projAst.path ) or false
	end
	if projAst.type == 'proj_tuple' then
		for _, path in ipairs( projAst.fields ) do
			if multi( path ) then return true end
		end
		return false
	end
	if projAst.type == 'proj_record' then
		for _, item in ipairs( projAst.items ) do
			if multi( item.path ) then return true end
		end
		return false
	end
	return false
end

--============================================================================--
-- Index- vs doc-kind: the central duality of the read pipeline
--
-- compileSpec emits a plan classified as one of two kinds:
--
--   * kind = 'index'
--       The SELECT lists the columns the projection asks for and the
--       resolver shapes each positional row directly. No docStore
--       round trip. Used when the filter is fully index-evaluable AND
--       no projection path is multi-segment. Field-name resolution
--       goes through resolveColumn (so the DSL's 'id' becomes the
--       schema's 'albumId' / 'assetId' / etc. for the SELECT list).
--
--   * kind = 'doc'
--       The SELECT lists only the primary key. The resolver follows
--       up with bulkDocValue, REST-shapes each result, optionally
--       applies docFilter (the index-unsafe tail of the user's
--       filter), and then shapes the surviving docs. Used when the
--       filter has any doc-evaluable leaf OR the projection touches a
--       multi-segment path. Doc-side projections look up fields
--       directly by the user-visible name on the REST-shaped doc -
--       NOT through resolveColumn - because the doc's top-level
--       fields use the canonical 'id' / 'subtype' names that the DSL
--       refers to.
--
-- This asymmetry (index uses resolveColumn, doc uses direct lookup)
-- is intentional: we route writes via 'id' end-to-end by reshaping
-- the doc once, at the docStore boundary, rather than special-casing
-- every projection path.
--============================================================================--


--------------------------------------------------------------------------------

-- Build a doc-shaper: takes a REST-shaped doc and returns the projected
-- value. The CALLER (Resolver:query, in the doc-fetch path) is
-- responsible for invoking shapeRestDoc on each docStore result before
-- handing it to this shaper - the shaper itself assumes the canonical
-- 'id' field is already populated and looks up paths verbatim.
--
-- Used in the doc-fetch path - either when the projection has
-- multi-segment paths or when the filter has a doc-evaluable tail.
local function makeDocShaper( projAst )
	if projAst == nil then
		-- No projection: emit the whole canonical document (shapeRestDoc
		-- has already produced the { id, type, subtype, payload } shape).
		return function( doc )
			return doc
		end
	end
	if projAst.type == 'proj_single' then
		-- Single-segment: doc[field]. Multi-segment: derefPath.
		local path = projAst.path
		if #path == 1 then
			local field = path[ 1 ]
			return function( doc )
				if doc == nil then return json_null end
				local value = doc[ field ]
				return nilToNull( value )
			end
		end
		return function( doc )
			local value = derefPath( doc, path )
			return nilToNull( value )
		end
	end
	if projAst.type == 'proj_tuple' then
		local fields = projAst.fields
		return function( doc )
			local t = {}
			for i, path in ipairs( fields ) do
				local value = derefPath( doc, path )
				t[ i ] = nilToNull( value )
			end
			return rapidjson.array( t )
		end
	end
	if projAst.type == 'proj_record' then
		local items = projAst.items
		return function( doc )
			local t = {}
			for _, item in ipairs( items ) do
				local value = derefPath( doc, item.path )
				t[ item.key ] = nilToNull( value )
			end
			return t
		end
	end
	error( 'makeDocShaper: unknown projection type '
			.. tostring( projAst.type ) )
end

--------------------------------------------------------------------------------

-- Build an index-shaper: takes a positional row from indexStore:query
-- and returns the projected value. Only used when no doc fetch is
-- required (filter is index-only and projection paths are all
-- single-segment).
local function makeIndexProjection( projAst, rootSchema )

	if projAst == nil then
		-- No projection: emit a record of every indexed column so
		-- downstream pipes (filter / map / sibling-lookup) can read
		-- field paths off the row. Aligns with DSLOzQL Section 6's "asset
		-- records" wording and makes 'albums[$1].assets | filter ...'
		-- work without forcing the caller to write an explicit record
		-- projection.
		local cols = {}
		local keys = {}
		-- Pin the primary key first (column index 1) so callers that
		-- only need it stay efficient; sort the rest by name for
		-- deterministic SQL order.
		cols[ 1 ] = rootSchema.primaryKey
		keys[ 1 ] = rootSchema.primaryKey
		local rest = {}
		for col in pairs( rootSchema.columns ) do
			if col ~= rootSchema.primaryKey then
				rest[ #rest + 1 ] = col
			end
		end
		table.sort( rest )
		for i, col in ipairs( rest ) do
			cols[ i + 1 ] = col
			keys[ i + 1 ] = col
		end
		local pk = rootSchema.primaryKey
		return {
			columns = cols,
			shaper = function( row )
				local t = {}
				for i = 1, #cols do
					t[ keys[ i ] ] = row[ i ]
				end
				t.id = t[ pk ]
				return t
			end,
		}
	end

	if projAst.type == 'proj_single' then
		-- Caller already classified true multi-segment projections as
		-- doc-kind via projAstHasMultiSegment, so we only see paths
		-- whose normalised form is single-segment.
		local path = normalizeFieldPath( projAst.path, rootSchema )
		local field = path[ 1 ]
		local col = resolveColumn( rootSchema, field )
		if col == nil then
			error( string.format(
				"WFDslOzWFResolver: unknown projection field '%s' on"
						.. " root '%s'", field, rootSchema.sqlTable ) )
		end
		return {
			columns = { col },
			shaper = function( row )
				return nilToNull( row[ 1 ] )
			end,
		}
	end

	if projAst.type == 'proj_tuple' then
		local cols = {}
		for i, path in ipairs( projAst.fields ) do
			local field = normalizeFieldPath( path, rootSchema )[ 1 ]
			local col = resolveColumn( rootSchema, field )
			if col == nil then
				error( string.format(
					"WFDslOzWFResolver: unknown projection field '%s'",
					field ) )
			end
			cols[ i ] = col
		end
		return {
			columns = cols,
			shaper = function( row )
				local t = {}
				for i = 1, #cols do
					t[ i ] = nilToNull( row[ i ] )
				end
				return rapidjson.array( t )
			end,
		}
	end

	if projAst.type == 'proj_record' then
		local cols = {}
		local keys = {}
		for i, item in ipairs( projAst.items ) do
			local field = normalizeFieldPath( item.path, rootSchema )[ 1 ]
			local col = resolveColumn( rootSchema, field )
			if col == nil then
				error( string.format(
					"WFDslOzWFResolver: unknown projection field '%s'",
					field ) )
			end
			cols[ i ] = col
			keys[ i ] = item.key
		end
		return {
			columns = cols,
			shaper = function( row )
				local t = {}
				for i = 1, #cols do
					t[ keys[ i ] ] = nilToNull( row[ i ] )
				end
				return t
			end,
		}
	end

	error( 'makeIndexProjection: unknown projection type '
			.. tostring( projAst.type ) )

end


--============================================================================--
-- Nav compilation
--
-- Each nav transforms the 'current root' to a new root and adds a filter
-- (for 'none' joins) or a join clause. For phase 1 we implement the simple
-- cases shown in the schema table above.
--============================================================================--


-- Mutates 'state' in place with the nav's effect and returns the new
-- effective root schema. 'state' is:
--   { rootSchema = ..., whereParts = { {sql, params}, ... },
--     joins = { joinClause, ... }, fromTable = 'albums', mainAlias = 'a' }
local function applyNav( state, nav, defaultSchemaTable )

	local currentRoot = state.rootSchema
	local navDesc = currentRoot.navs and currentRoot.navs[ nav.name ]
	if navDesc == nil then
		error( string.format(
			"WFDslOzWFResolver: unknown nav '%s' from root '%s'",
			nav.name, currentRoot.sqlTable ) )
	end

	local nextRoot = defaultSchemaTable[ navDesc.resultRoot ]
	if nextRoot == nil then
		error( string.format(
			"WFDslOzWFResolver: nav '%s' resolves to unknown root '%s'",
			nav.name, navDesc.resultRoot ) )
	end

	if navDesc.join == 'none' then
		-- We move to a different table; the previous main-table filter
		-- becomes a constraint on the join column of the new table. In
		-- phase 1 we model this simply: the nav must ultimately root
		-- everything through a single fromTable, so we rewrite fromTable
		-- to the new root and re-express the prior filter as a filter on
		-- the join column of the NEW table.
		--
		-- Concretely: albums[$1].assets
		--   before nav: fromTable=albums, where: albumId=$1
		--   after nav:  fromTable=album_asset_v2, where: albumId=$1
		-- No join needed because both filter columns are directly on the
		-- album_asset_v2 table.

		-- Map existing whereParts: any occurrence of leftCol becomes
		-- rightCol. In phase 1 we do this as a raw string replacement on
		-- the filter SQL fragments produced so far - which is acceptable
		-- because our fragments never alias column names.
		local leftCol = navDesc.on[ 1 ]
		local rightCol = navDesc.on[ 2 ]
		if leftCol ~= rightCol then
			for _, part in ipairs( state.whereParts ) do
				part.sql = string.gsub( part.sql,
					'%f[%w]' .. leftCol .. '%f[%W]',
					rightCol )
			end
		end
		state.fromTable = nextRoot.sqlTable
		state.fromAlias = string.sub( nextRoot.sqlTable, 1, 1 )
		state.mainAlias = state.fromAlias
		state.rootSchema = nextRoot

	elseif navDesc.join == 'inner' then
		-- Add an INNER JOIN clause. Phase 1 supports exactly one join at a
		-- time to keep the SQL readable.
		local aliasA = state.mainAlias
		local aliasB = string.sub( nextRoot.sqlTable, 1, 1 )
				.. tostring( #state.joins + 1 )
		state.joins[ #state.joins + 1 ] = string.format(
			'INNER JOIN %s %s ON %s.%s = %s.%s',
			nextRoot.sqlTable, aliasB,
			aliasA, navDesc.on[ 1 ],
			aliasB, navDesc.on[ 2 ] )
		state.mainAlias = aliasB
		state.rootSchema = nextRoot

	else
		error( 'applyNav: unknown join strategy '
				.. tostring( navDesc.join ) )
	end

	-- Apply any per-nav filter to the new root.
	if nav.filter ~= nil then
		-- When the nav declares navFilterKey, a cond_pk filter on the new
		-- root addresses that column (e.g. assetId after albums.assets)
		-- rather than the junction's own primary key (fullDocId).
		local filterSchema = state.rootSchema
		if navDesc.navFilterKey then
			filterSchema = {}
			for k, v in pairs( state.rootSchema ) do
				filterSchema[ k ] = v
			end
			filterSchema.primaryKey = navDesc.navFilterKey
		end
		local w = buildWhere( nav.filter, filterSchema )
		if w.sql then
			state.whereParts[ #state.whereParts + 1 ] = w
		end
	end

end


--============================================================================--
-- Main query compilation
--============================================================================--


-- Compile a frozen query spec into an execution plan that Resolver:query
-- consumes. The returned plan is the contract between the compiler and
-- the runner; its shape:
--
--     {
--         sql = string,                  -- SELECT to issue against indexStore
--         params = { positional, ... },  -- parameters substituted into '?'
--                                         -- placeholders in sql, in order
--         kind = 'index' | 'doc',        -- which post-SQL pipeline to run;
--                                         -- see the 'Index- vs doc-kind'
--                                         -- header above
--         shaper = function,             -- index-kind: shaper(positional row)
--                                         -- doc-kind: shaper(REST-shaped doc)
--         docFilter = condAst | nil,     -- doc-kind: cond AST evaluated in
--                                         -- Lua against each fetched doc
--                                         -- AFTER the SQL prefilter; nil
--                                         -- means no further filtering
--         requiresFullScan = bool,       -- true when the filter has NO
--                                         -- indexed prefix (sql is
--                                         -- 'SELECT pk FROM table' with no
--                                         -- WHERE - the doc filter is doing
--                                         -- all the work). Resolver:query
--                                         -- gates this behind allowDocScan.
--     }
local function compileSpec( spec, schemaTable )
	local rootSchema = schemaTable[ spec.root ]
	if rootSchema == nil then
		error( string.format(
			"WFDslOzWFResolver: unknown table root '%s'", spec.root ) )
	end

	local state = {
		rootSchema = rootSchema,
		fromTable = rootSchema.sqlTable,
		fromAlias = string.sub( rootSchema.sqlTable, 1, 1 ),
		mainAlias = string.sub( rootSchema.sqlTable, 1, 1 ),
		whereParts = {},
		joins = {},
	}

	-- Split the top-level filter against the ORIGINAL root schema and
	-- compile the index half to SQL fragments. Navs may then rewrite
	-- the column references during applyNav (the 'none' join strategy
	-- gsub's the prior root's column to the new root's column on the
	-- existing whereParts). This ordering matches the pre-2.2 flow.
	-- Per-nav filters added inside applyNav are still assumed to be
	-- index-evaluable (extending splitFilter into nav filters is
	-- future work).
	local indexCond, docCond = splitFilter( spec.filter, state.rootSchema )
	if indexCond ~= nil then
		local w = buildWhere( indexCond, state.rootSchema )
		if w.sql then
			state.whereParts[ #state.whereParts + 1 ] = w
		end
	end

	for _, nav in ipairs( spec.navs ) do
		applyNav( state, nav, schemaTable )
	end

	-- Decide whether we need the doc-fetch path. Triggered when:
	--   * the read yields whole documents (no projection) - these must be
	--     the canonical full document from the docStore, not flat index
	--     columns (the index is a filter/projection optimisation, never a
	--     document shape);
	--   * the filter has any doc-evaluable leaves; or
	--   * the projection touches a multi-segment field path (after
	--     'payload.X' normalisation - 'payload.indexedCol' stays index-side).
	local needsDoc = ( spec.projection == nil and state.rootSchema.isDocumentRoot )
			or ( docCond ~= nil )
			or projAstHasMultiSegment( spec.projection, state.rootSchema )

	-- A filter with NO indexed prefix and a doc tail forces a full
	-- table scan; the resolver gates this behind opts.allowDocScan.
	local requiresFullScan = ( indexCond == nil ) and ( docCond ~= nil )

	local selectColumns
	local indexShaper
	local docShaper
	local indexOverlay
	if needsDoc then
		docShaper = makeDocShaper( spec.projection )
		if spec.projection == nil and state.rootSchema.isDocumentRoot
				and state.rootSchema.docShape ~= 'junction' then
			-- Whole-doc read of a document root: also select every indexed
			-- column so the query can overlay the index-derived scalars
			-- (rating, flag, ...) onto the canonical payload. These are
			-- properties of the asset/album that the DSL must be able to
			-- read and filter, but some live only in the index, not the
			-- docStore doc. The doc's own (nested) fields take precedence;
			-- the index only fills gaps. Junction roots shape entirely from
			-- the doc (their index columns are relational keys, not payload
			-- fields), so they skip the overlay.
			local proj = makeIndexProjection( nil, state.rootSchema )
			selectColumns = proj.columns
			indexOverlay = proj.shaper
		else
			selectColumns = { state.rootSchema.primaryKey }
		end
	else
		local proj = makeIndexProjection( spec.projection, state.rootSchema )
		selectColumns = proj.columns
		indexShaper = proj.shaper
	end

	if #state.joins > 0 then
		local alias = state.mainAlias .. '.'
		for i, col in ipairs( selectColumns ) do
			selectColumns[ i ] = alias .. col
		end
	end
	local selectList = table.concat( selectColumns, ', ' )
	local fromClause = string.format( '%s %s',
		state.fromTable, state.fromAlias )
	for _, j in ipairs( state.joins ) do
		fromClause = fromClause .. ' ' .. j
	end

	local whereSql = nil
	local params = {}
	for _, part in ipairs( state.whereParts ) do
		if whereSql then
			whereSql = whereSql .. ' AND (' .. part.sql .. ')'
		else
			whereSql = '(' .. part.sql .. ')'
		end
		for _, p in ipairs( part.params ) do
			params[ #params + 1 ] = p
		end
	end

	local sql = string.format( 'SELECT %s FROM %s', selectList, fromClause )
	if whereSql then
		sql = sql .. ' WHERE ' .. whereSql
	end

	-- NOTE: we deliberately do NOT add a global 'ORDER BY <pk>' here. The
	-- reference lists catalog.assets in fixture/insertion order (F.asset1 is
	-- first regardless of its id's hex value), which no index column
	-- reproduces; the indexStore's natural (rowid/sync) order is the closer
	-- approximation. Ordering by the primary key actively diverged from the
	-- reference (e.g. result[ 1 ] became the smallest-hex id, not F.asset1)
	-- and regressed positional read tests. Full-list ordering (#6a) needs a
	-- different approach and is tracked separately.
	--
	-- A pure primary-key IN-broadcast ('catalog.assets.$1' where $1 is an
	-- array of ids) must still return rows in the REQUESTED id order, matching
	-- the reference's positional 'arrayValues.map(...)' broadcast. The natural
	-- index order does not guarantee that, so capture the requested values
	-- here and let Resolver:query re-map the fetched docs back into this order.
	-- Only valid when the id list is known up front: a top-level cond_pk over
	-- an array ref with no navs.
	local pkInOrder = nil
	if spec.filter ~= nil and spec.filter.type == 'cond_pk'
			and isArrayValue( spec.filter.ref )
			and #spec.navs == 0 then
		pkInOrder = valueToSqlParams( spec.filter.ref )
	end

	return {
		sql = sql,
		params = params,
		kind = needsDoc and 'doc' or 'index',
		shaper = needsDoc and docShaper or indexShaper,
		indexOverlay = indexOverlay,
		docFilter = docCond,
		requiresFullScan = requiresFullScan,
		pkInOrder = pkInOrder,
		-- docShape of the FINAL nav root (after applyNav). Selects the
		-- doc-fetch shaper in Resolver:query (junction vs canonical).
		docShape = state.rootSchema.docShape,
	}
end


--============================================================================--
-- Resolver object
--============================================================================--


local Resolver = {}
Resolver.__index = Resolver

--------------------------------------------------------------------------------

function WFDslOzWFResolver.new( wfCatalog, opts )
	assert( type( wfCatalog ) == 'table',
		'WFDslOzWFResolver.new: wfCatalog must be a table' )
	opts = opts or {}
	return setmetatable( {
		_wfCatalog = wfCatalog,
		_schema = opts.schema or defaultSchema,
		_calm = opts.calm or 2,
		-- When true, indexStore reads pass quiesceUntilUpToDate so the
		-- query waits for any pending index updates to land before
		-- producing rows. Tests that write through the DSL and then
		-- read in a follow-up statement should set this; production
		-- callers leave it off to avoid blocking on long backlogs.
		_quiesceForReads = opts.quiesceForReads and true or false,
		-- Domain-API seams. Tests inject fakes; production picks up the
		-- real WFCat* modules via the require at the top of this file.
		_albumsApi   = opts.albumsApi   or WFCatAlbums,
		_assetApi    = opts.assetApi    or WFCatAsset,
		_versionsApi = opts.versionsApi or WFCatVersions,
		_trashApi    = opts.trashApi    or WFCatTrash,
		_stacksApi   = opts.stacksApi   or WFCatStacks,
		-- When true, accept filters that have no indexed prefix
		-- (forces a full-table scan via SELECT pk + bulkDocValue).
		-- Default off: the resolver errors with a clear message
		-- instead of silently scanning the catalog. See plan
		-- doc/phase 2.2 for the discipline rationale.
		_allowDocScan = opts.allowDocScan and true or false,
		-- Optional knobs for the trash path. Most apps will want to
		-- pass at least a pusherControl; the default ('disabled') is
		-- safe but means no Oz push during the operation.
		_trashOpts   = opts.trashOpts or {},
	}, Resolver )
end

--------------------------------------------------------------------------------

-- Reshape a raw WF doc into the canonical Oz transit shape the DSLOzPath
-- contract presents:
--   { id, type, subtype, payload = { ...everything else... } }
-- Identity fields (id/type/subtype) stay at the top level; all other
-- non-underscore fields move under payload. The WF doc already carries its
-- nested sub-objects (aesthetics, importSource, develop, xmp, ...) as keys,
-- so they land at payload.aesthetics, payload.importSource, etc. - matching
-- the Oz REST resource. Album reference fields become nested {id} form:
--   parentId -> payload.parent.id
--   coverId  -> payload.cover.id
-- Internal underscore-prefixed fields (_id, _deleted, ...) are dropped.
local function shapeRestDoc( doc )
	if type( doc ) ~= 'table' then return doc end
	if doc._id == nil then return doc end
	local payload = {}
	for k, v in pairs( doc ) do
		if type( k ) == 'string'
				and k:sub( 1, 1 ) ~= '_'
				and k ~= 'type' and k ~= 'subtype'
				and k ~= 'parentId' and k ~= 'coverId' then
			payload[ k ] = v
		end
	end
	if doc.parentId ~= nil then
		payload.parent = { id = doc.parentId }
	end
	if doc.coverId ~= nil then
		payload.cover = { id = doc.coverId }
	end
	return {
		id = doc._id,
		type = doc.type,
		subtype = doc.subtype,
		payload = payload,
	}
end

-- Returns an Observable that throws when any of the given album ids belongs
-- to a collection_set (folders have no assets); completes empty otherwise.
local function rejectCollectionSets( wfCatalog, albumIds )
	return wfCatalog:docStore():bulkDocValue( albumIds ):take( 1 )
		:flatMap( function( docs )
			for _, doc in ipairs( docs ) do
				local shaped = shapeRestDoc( doc )
				if type( shaped ) == 'table'
						and shaped.subtype == 'collection_set' then
					return Observable.throw(
						'collection_set albums do not have assets' )
				end
			end
			return Observable.empty()
		end )
end

--------------------------------------------------------------------------------

-- Shape a junction (album_asset) docStore doc into the contract form
-- { id, type, subtype, asset, payload }. Unlike shapeRestDoc, the 'asset'
-- relationship is lifted to a top-level field (the DSL navigates
-- '.assets ... .asset.id'); the 'album' back-reference and identity/underscore
-- fields are dropped, and everything else (order, X-* metadata, ...) stays
-- under payload.
local function shapeJunctionDoc( doc )
	if type( doc ) ~= 'table' then return doc end
	if doc._id == nil then return doc end
	local payload = {}
	for k, v in pairs( doc ) do
		if type( k ) == 'string'
				and k:sub( 1, 1 ) ~= '_'
				and k ~= 'type' and k ~= 'subtype'
				and k ~= 'asset' and k ~= 'album' then
			payload[ k ] = v
		end
	end
	return {
		id = doc._id,
		type = doc.type,
		subtype = doc.subtype,
		asset = doc.asset,
		payload = payload,
	}
end

--------------------------------------------------------------------------------

function Resolver:query( spec )

	-- Compile synchronously; any error flows through the Observable.
	local ok, compiled = pcall( compileSpec, spec, self._schema )
	if not ok then
		return Observable.throw( compiled )
	end

	-- Filters with no indexed prefix would scan the whole table; the
	-- resolver gates this behind opts.allowDocScan so callers opt in
	-- explicitly rather than discover it via slow queries.
	if compiled.requiresFullScan and not self._allowDocScan then
		return Observable.throw(
			'WFDslOzWFResolver: filter has no indexed prefix.'
					.. ' Either add an indexed AND-leaf, add the field'
					.. ' to the index schema, or set'
					.. ' opts.allowDocScan = true on the resolver to'
					.. ' enable a full-table scan.' )
	end

	local queryArgs = {
		sql = compiled.sql,
		calm = self._calm,
		-- Quiesce when either the resolver's default is on OR the
		-- frozen spec asks for it (read-your-writes within a script).
		quiesceUntilUpToDate = self._quiesceForReads
				or spec.forceQuiesce or false,
	}
	for i, p in ipairs( compiled.params ) do queryArgs[ i ] = p end

	local indexStore = self._wfCatalog:indexStore()
	-- indexStore:query is a continuous stream that emits whenever its
	-- watched tables update. The DSL spec is one-shot per statement, so
	-- :take(1) caps the subscription at the first up-to-date result.
	local indexQuery = indexStore:query( queryArgs ):take( 1 )

	-- Junction queries (catalog.albums.$1.assets) must reject collection_set
	-- parents before scanning album_asset_v2, since folders have no assets.
	if compiled.docShape == 'junction' then
		local f = spec.filter
		local albumIds
		if f and f.type == 'cond_pk' and f.ref then
			if f.ref.type == 'value_string' then
				albumIds = { f.ref.value }
			elseif f.ref.type == 'value_array' then
				albumIds = {}
				for _, item in ipairs( f.ref.items ) do
					if item.type == 'value_string' then
						albumIds[ #albumIds + 1 ] = item.value
					end
				end
				if #albumIds == 0 then albumIds = nil end
			end
		end
		if albumIds then
			indexQuery = rejectCollectionSets( self._wfCatalog, albumIds )
				:concat( indexQuery )
		end
	end

	if compiled.kind == 'index' then
		return indexQuery:map( function( rows )
			-- indexStore returns rows as positional arrays in SELECT
			-- order. Shape each one using the projection's shaper.
			local out = {}
			for i, row in ipairs( rows ) do
				out[ i ] = compiled.shaper( row )
			end
			return rapidjson.array( out )
		end )
	end

	-- Doc-fetch pipeline (kind == 'doc'):
	--
	--   1. indexStore:query(sql)         -> ids matching the indexed
	--                                       prefix of the filter (or
	--                                       the whole table when
	--                                       requiresFullScan)
	--   2. docStore:bulkDocValue(ids)    -> full payloads, one per id,
	--                                       in input order
	--   3. shapeRestDoc(doc)             -> rename _id -> id and
	--                                       similar canonical-field
	--                                       fixups so the user's
	--                                       paths line up
	--   4. evalCondOnRow(docFilter, ...) -> evaluate the doc-side tail
	--                                       of the user's filter in
	--                                       Lua (skipped when
	--                                       docFilter == nil, which
	--                                       happens when the doc-fetch
	--                                       path was triggered solely
	--                                       by a multi-segment
	--                                       projection)
	--   5. shaper(doc)                   -> the projection's doc-shaper
	--                                       turns a doc into the value
	--                                       the script will see
	local docStore = self._wfCatalog:docStore()
	local docFilter = compiled.docFilter
	local shaper = compiled.shaper
	local indexOverlay = compiled.indexOverlay
	local pkInOrder = compiled.pkInOrder
	-- Junction roots (albumAssets) shape into { id, type, subtype, asset,
	-- payload }; every other doc root uses the canonical payload-bag form.
	local restShaper = compiled.docShape == 'junction'
			and shapeJunctionDoc or shapeRestDoc
	return indexQuery:flatMap( function( rows )
		local ids = {}
		-- When overlaying, key each index record by its primary key so it
		-- can be merged into the matching canonical doc's payload below.
		local overlayById = indexOverlay and {} or nil
		for i, row in ipairs( rows ) do
			ids[ i ] = row[ 1 ]
			if overlayById then
				overlayById[ row[ 1 ] ] = indexOverlay( row )
			end
		end
		-- Broadcast input-order: re-map the matched ids back into the order
		-- they were requested in, dropping any that the index did not return
		-- (non-existent / out-of-scope). bulkDocValue preserves id order, so
		-- this makes the result line up positionally with the input array.
		if pkInOrder then
			local present = {}
			for _, id in ipairs( ids ) do present[ id ] = true end
			local ordered = {}
			for _, id in ipairs( pkInOrder ) do
				if present[ id ] then
					ordered[ #ordered + 1 ] = id
				end
			end
			ids = ordered
		end
		if #ids == 0 then return Observable.just( {} ) end
		return docStore:bulkDocValue( ids ):take( 1 ):flatMap( function( docs )
			local isJunction = compiled.docShape == 'junction'
			local shapedDocs = {}
			local assetIds = {}
			for _, doc in ipairs( docs ) do
				local s = restShaper( doc )
				shapedDocs[ #shapedDocs + 1 ] = s
				if isJunction and type( s ) == 'table'
						and type( s.asset ) == 'table'
						and s.asset.id ~= nil then
					assetIds[ #assetIds + 1 ] = s.asset.id
				end
			end
			-- For junction (albumAssets) roots, fetch full asset docs so that
			-- .asset.subtype and other payload fields are available downstream.
			local assetLookup
			if isJunction and #assetIds > 0 then
				assetLookup = docStore:bulkDocValue( assetIds ):take( 1 )
					:map( function( assetDocs )
						local byId = {}
						for _, ad in ipairs( assetDocs ) do
							local shaped2 = shapeRestDoc( ad )
							if type( shaped2 ) == 'table'
									and shaped2.id ~= nil then
								byId[ shaped2.id ] = shaped2
							end
						end
						return byId
					end )
			else
				assetLookup = Observable.just( nil )
			end
			return assetLookup:map( function( assetById )
				local out = {}
				for _, s in ipairs( shapedDocs ) do
					if assetById ~= nil and type( s ) == 'table'
							and type( s.asset ) == 'table'
							and s.asset.id ~= nil then
						s.asset = assetById[ s.asset.id ] or s.asset
					end
					-- Overlay index-derived scalars (rating, flag, ...) into
					-- the payload, without overriding fields the doc owns.
					if overlayById and type( s ) == 'table'
							and type( s.payload ) == 'table' then
						local rec = overlayById[ s.id ]
						if rec then
							for k, v in pairs( rec ) do
								if k ~= 'id' and s.payload[ k ] == nil then
									s.payload[ k ] = v
								end
							end
						end
					end
					if docFilter == nil
							or evalCondOnRow( docFilter, s ) then
						out[ #out + 1 ] = shaper( s )
					end
				end
				return rapidjson.array( out )
			end )
		end )
	end )

end

--============================================================================--
-- Mutation helpers (phase 2)
--
-- The DSL frozen spec for put/del does not map 1:1 to a single WF domain
-- method. A 'put' decomposes into:
--
--   * createMode -> create-by-subtype (albums) or reject (assets, versions)
--   * relationOp -> add/remove relation
--   * else       -> per-field update sequenced through the relevant
--                   per-field domain method, then a docStore re-fetch to
--                   honour the spec's "put returns the affected record".
--
-- A 'del' is direct.
--============================================================================--


-- Extract the primary-key value(s) from a frozen put/del filter. Always
-- returns a non-empty list of id strings (single-id filters return a
-- one-element list; array-valued filters broadcast).
--
-- Returns ( idsList, nil ) on success or ( nil, errMsg ) on failure.
--
-- Phase 3d note: broadcast was previously rejected here. Now we return
-- the full list and let the per-write functions decide how to fan out
-- (some WF domain APIs accept lists natively, others need sequencing).
local function extractPkValues( filter, schema, opName )
	if filter == nil then
		return nil, opName .. ': filter is required'
	end
	local valueNode
	if filter.type == 'cond_pk' then
		valueNode = filter.ref
	elseif filter.type == 'cond_binop'
			and filter.op == '='
			and #filter.field == 1
			and ( filter.field[ 1 ] == 'id'
				or filter.field[ 1 ] == schema.primaryKey ) then
		valueNode = filter.value
	elseif filter.type == 'cond_and' then
		-- Search both halves so 'put albums[id=uuid and subtype="X"]'
		-- still resolves the id binding.
		local lids, _ = extractPkValues( filter.left, schema, opName )
		if lids then return lids, nil end
		return extractPkValues( filter.right, schema, opName )
	else
		return nil, string.format(
			"%s: filter must be a primary-key match (e.g. [id=$1] or [$1])",
			opName )
	end

	if valueNode.type == 'value_string' then
		return { valueNode.value }, nil
	end
	if valueNode.type == 'value_array' then
		local ids = {}
		for i, item in ipairs( valueNode.items ) do
			if item.type ~= 'value_string' then
				return nil, opName
						.. ': filter array items must be strings'
			end
			ids[ i ] = item.value
		end
		if #ids == 0 then
			return nil, opName .. ': filter array is empty'
		end
		return ids, nil
	end
	return nil, opName
			.. ': filter value must resolve to a string id or array'
end

--------------------------------------------------------------------------------

-- Convenience wrapper: callers that genuinely need exactly one id (e.g.
-- the create path's optDocId argument) error if the filter resolved to
-- a broadcast list.
local function extractSinglePk( filter, schema, opName )
	local ids, err = extractPkValues( filter, schema, opName )
	if err then return nil, err end
	if #ids ~= 1 then
		return nil, opName
				.. ': expected a single id but got an array (broadcast'
				.. ' is not supported on this operation)'
	end
	return ids[ 1 ], nil
end

--------------------------------------------------------------------------------

-- For broadcast post-write reads: bulkDocValue then REST-shape, and
-- collapse a single-element result to a scalar so single-id puts
-- continue to set $1 to one doc. Multi-id puts set $1 to the array of
-- docs (output shape mirrors input shape).
local function fetchDocsAfterBroadcast( docStore, ids, op )
	return op:flatMap( function()
		return docStore:bulkDocValue( ids ):take( 1 ):map( function( docs )
			if #docs == 1 then return shapeRestDoc( docs[ 1 ] ) end
			local out = {}
			for i, d in ipairs( docs ) do
				out[ i ] = shapeRestDoc( d )
			end
			return out
		end )
	end )
end

--------------------------------------------------------------------------------

-- Run a list of zero-arg observable-producing thunks one after the other,
-- discarding intermediate values. Returns Observable<nil>. Used to sequence
-- per-field domain calls when a 'put' touches multiple fields.
local function sequence( thunks )
	if #thunks == 0 then return Observable.just( nil ) end
	-- Each thunk gets :defaultIfEmpty so the chain advances on COMPLETION even
	-- when a thunk emits nothing. Some domain calls (e.g. an album/version/
	-- stack delete that bottoms out in NmbAlbums.deleteAlbumOrFolderWithCache's
	-- :takeLast( 0 )) perform their work but deliberately emit no value; a
	-- bare flatMap fires its callback per emitted value, so without this the
	-- first empty thunk would silently skip every thunk after it. A thunk that
	-- does emit is unaffected -- defaultIfEmpty only supplies a value when the
	-- source was empty.
	local obs = thunks[ 1 ]():defaultIfEmpty( true )
	for i = 2, #thunks do
		local nextOp = thunks[ i ]
		obs = obs:flatMap( function()
			return nextOp():defaultIfEmpty( true )
		end )
	end
	return obs
end

--------------------------------------------------------------------------------

-- After write operations, follow up with a docStore fetch so the script's
-- $1 holds the latest record (per DSLOzQL.md s7.1 'put replaces $1 with
-- the created or updated record'). Relation forms (+=, -=) and del do
--============================================================================--
-- Albums write bindings
--============================================================================--


-- Create. The body's 'subtype' picks the create method (collection /
-- collection_set / smart). The frozen filter contains the resolved uuid
-- (the parser already detected createMode), and we pass it through as the
-- optional docId so the script controls the new id.
-- Forward-declared so writeAlbumsCreate can fall back to the update path:
-- PUT is idempotent, so re-putting an existing id upserts rather than errors.
local writeAlbumsUpdate

local function writeAlbumsCreate( self, spec, body )
	local schema = self._schema.albums
	local newId, idErr = extractSinglePk( spec.filter, schema, 'put albums' )
	if idErr then return Observable.throw( idErr ) end

	if type( body ) ~= 'table' then
		return Observable.throw(
			'put albums: body must be an object' )
	end

	-- Accept both the wrapped form (put X { payload = {...} }) and the
	-- path/bare form (put X.payload {...} -> body is the payload directly),
	-- matching writeAssetsUpdate/writeVersionsUpdate/writeStacksUpdate. The
	-- parser drops the trailing '.payload' path segment, so the path form
	-- arrives as a bare body with no 'payload' key.
	local payload = type( body.payload ) == 'table' and body.payload or body
	local subtype = body.subtype or 'collection'
	local name = payload.name
	local parentId = payload.parent and payload.parent.id

	local docStore = self._wfCatalog:docStore()
	local createOp

	if subtype == 'collection' then
		createOp = self._albumsApi.createAlbum( self._wfCatalog,
			name, parentId,
			payload.hidden, payload.importSource, newId )
	elseif subtype == 'collection_set' then
		-- createFolder's signature has no optHidden parameter (folders are
		-- not hideable), so its argument order differs from createAlbum:
		-- ( catalog, folderName, optParentId, optImportSource, optDocId ).
		-- Pass newId as optDocId so the folder is created with the
		-- client-supplied id; otherwise newId lands in optManifestSourceId,
		-- optDocId is nil, and the folder gets a server-generated id that no
		-- longer matches the id callers (e.g. the guardrail) recorded.
		createOp = self._albumsApi.createFolder( self._wfCatalog,
			name, parentId,
			payload.importSource, newId )
	elseif subtype == 'smart' then
		if payload.predicates == nil then
			return Observable.throw(
				'put albums: smart album requires payload.predicates' )
		end
		createOp = self._albumsApi.createSmartAlbum( self._wfCatalog,
			name, parentId, payload.predicates, newId )
	else
		return Observable.throw( string.format(
			"put albums: unknown subtype %q (expected collection,"
					.. " collection_set, or smart)",
			tostring( subtype ) ) )
	end

	return createOp
		:flatMap( function( createdId )
			local capturedAlbumsApi = self._albumsApi
			local capturedWfCatalog = self._wfCatalog
			local capturedDocStore = docStore
			if payload.assetSortOrder ~= nil then
				-- setAssetSortOrder uses :takeLast(0) internally so it emits
				-- nothing; :defaultIfEmpty(nil) ensures flatMap still fires.
				return capturedAlbumsApi.setAssetSortOrder(
						capturedWfCatalog, createdId, payload.assetSortOrder )
					:defaultIfEmpty( nil )
					:flatMap( function()
						return capturedDocStore:docValue( createdId )
							:take( 1 ):map( shapeRestDoc )
					end )
			end
			return capturedDocStore:docValue( createdId )
				:take( 1 ):map( shapeRestDoc )
		end )
		:catch( function( err )
			-- PUT is idempotent: creating an id that already exists conflicts
			-- in the doc store (revision_without_parent). Re-puts and fixed-id
			-- fixtures re-seeded across calls land here -- upsert by updating
			-- the existing album instead of failing.
			if tostring( err ):find( 'revision_without_parent' ) then
				return writeAlbumsUpdate( self, spec, body )
			end
			return Observable.throw( err )
		end )
end

--------------------------------------------------------------------------------

-- Update. No general 'update album' API exists; we dispatch per-field.
-- For broadcast (multiple ids in the filter), we apply every body field
-- to every id in sequence: id1.name, id1.parentId, id2.name,
-- id2.parentId, ... New writable fields get added here, and any
-- unrecognised field hard-errors per the user's chosen 'Error with
-- field name' policy.
function writeAlbumsUpdate( self, spec, body )
	local schema = self._schema.albums
	local ids, idErr = extractPkValues( spec.filter, schema, 'put albums' )
	if idErr then return Observable.throw( idErr ) end
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put albums: body must be an object' )
	end

	local wfCatalog = self._wfCatalog
	-- Accept both the wrapped form (put X { payload = {...} }) and the
	-- path/bare form (put X.payload {...} -> body is the payload directly),
	-- matching writeAssetsUpdate/writeVersionsUpdate/writeStacksUpdate. The
	-- parser drops the trailing '.payload' path segment, so the path form
	-- arrives as a bare body with no 'payload' key.
	local payload = type( body.payload ) == 'table' and body.payload or body

	-- Validate body fields once (against the first id). Each id will
	-- run the same set of thunks.
	local handled = {}
	local function thunksForId( id )
		local thunks = {}
		local function handle( field, thunk )
			handled[ field ] = true
			thunks[ #thunks + 1 ] = thunk
		end

		if payload.name ~= nil then
			handle( 'name', function()
				return self._albumsApi.renameAlbumOrFolder( wfCatalog, id,
					payload.name )
			end )
		end
		local parentId = payload.parent and payload.parent.id
		if parentId ~= nil then
			handle( 'parent', function()
				return self._albumsApi.reparentAlbumOrFolder( wfCatalog,
					id, parentId )
			end )
		end
		if payload.cover ~= nil then
			handle( 'cover', function()
				local assetId
				if type( payload.cover ) == 'table' then
					assetId = payload.cover.id
				else
					assetId = payload.cover  -- bare string id
				end
				return self._albumsApi.setAlbumCover( wfCatalog, id,
					assetId )
			end )
		end
		if payload.assetSortOrder ~= nil then
			handle( 'assetSortOrder', function()
				return self._albumsApi.setAssetSortOrder( wfCatalog, id,
					payload.assetSortOrder )
			end )
		end
		if payload.hidden ~= nil then
			handle( 'hidden', function()
				if payload.hidden then
					return self._albumsApi.hideAlbum( wfCatalog, id )
				end
				return self._albumsApi.unhideAlbum( wfCatalog, id )
			end )
		end
		return thunks
	end

	local allThunks = {}
	for _, id in ipairs( ids ) do
		for _, t in ipairs( thunksForId( id ) ) do
			allThunks[ #allThunks + 1 ] = t
		end
	end

	-- Surface unknown payload fields with a clear error.
	for field in pairs( payload ) do
		if not handled[ field ] then
			return Observable.throw( string.format(
				"put albums: no writable mapping for field '%s'",
				field ) )
		end
	end

	if #allThunks == 0 then
		return Observable.throw(
			'put albums: body has no writable fields' )
	end

	return fetchDocsAfterBroadcast( wfCatalog:docStore(), ids,
		sequence( allThunks ) )
end

--------------------------------------------------------------------------------

-- Relation add / remove. Body is a single assetId or an array of
-- assetIds; the same body applies to every album when the filter is a
-- broadcast.
local function writeAlbumsRelation( self, spec, body, op )
	local schema = self._schema.albums
	local albumIds, idErr = extractPkValues( spec.filter, schema,
		'put albums.assets ' .. op )
	if idErr then return Observable.throw( idErr ) end

	if #spec.navs ~= 1 or spec.navs[ 1 ].name ~= 'assets' then
		return Observable.throw(
			"put albums: only the '.assets' relation is supported"
					.. ' (phase 2)' )
	end

	local assetIds
	if type( body ) == 'string' then
		assetIds = { body }
	elseif type( body ) == 'table' and body[ 1 ] ~= nil then
		assetIds = body
	elseif type( body ) == 'table' and next( body ) == nil then
		assetIds = {}
	else
		return Observable.throw(
			'put albums.assets: body must be an asset id (string)'
					.. ' or an array of asset ids' )
	end

	if op ~= 'add' and op ~= 'remove' then
		return Observable.throw(
			'put albums.assets: unknown relation op ' .. tostring( op ) )
	end

	-- Sequence one call per album id. addAssetsToAlbumWithOrder /
	-- removeAssetsFromAlbum already take a list of asset ids per call,
	-- so the per-album body is delivered to the API in one shot.
	-- When adding, generate sequential order strings so junction docs
	-- always have a non-nil payload.order (required by the DSL contract).
	local orders = {}
	for i = 1, #assetIds do
		orders[ i ] = string.format( '%08d', i )
	end
	local thunks = {}
	for _, albumId in ipairs( albumIds ) do
		local capturedAlbumId = albumId
		thunks[ #thunks + 1 ] = function()
			if op == 'add' then
				return self._albumsApi.addAssetsToAlbumWithOrder(
					self._wfCatalog, capturedAlbumId,
					assetIds, orders )
			end
			return self._albumsApi.removeAssetsFromAlbum( self._wfCatalog,
				capturedAlbumId, assetIds )
		end
	end
	return rejectCollectionSets( self._wfCatalog, albumIds )
		:concat( sequence( thunks ):defaultIfEmpty( nil ) )
end

--------------------------------------------------------------------------------

-- albumAsset (junction) payload update: 'put albums[$1].assets.$r2.payload {...}'
-- (and the scalar-tail form '...payload.order 99', pre-wrapped to { order = 99 }
-- by the parser). Resolves the junction docId for every (album, asset) pair
-- and routes each writable field through a domain WF API (strict allowlist,
-- no generic doc merge). Distinct from the relation add/remove path: here the
-- '.assets' nav keeps its cond_pk filter (the $r2 asset id) and the body is the
-- junction payload, not the asset operand.
local function writeAlbumAssetsUpdate( self, spec, body )
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put albums.assets: payload must be an object' )
	end

	local albumIds, aErr = extractPkValues( spec.filter,
		self._schema.albums, 'put albums.assets' )
	if aErr then return Observable.throw( aErr ) end

	local assetIds, asErr = extractPkValues( spec.navs[ 1 ].filter,
		self._schema.assets, 'put albums.assets' )
	if asErr then return Observable.throw( asErr ) end

	-- Path form: '.payload {...}' arrives as a bare body; '.payload.X v' was
	-- pre-wrapped to { X = v } by the parser. Accept both, mirroring the
	-- album/asset update bindings.
	local payload = type( body.payload ) == 'table' and body.payload or body

	-- 'order' (the asset's custom sort position within the album) is the only
	-- writable junction field today, via updateAlbumAssetOrdering; any other
	-- field is rejected. Normalise the three accepted body shapes into a
	-- per-asset order vector via orderForAsset( k ):
	--   scalar broadcast:       put ...payload { order: 99 }        -> 99 for all
	--   object-value zip:       put ...payload { order: $r3 }        -> $r3[ k ]
	--   parallel payload array: put ...payload [ {order:o1}, ... ]  -> arr[k].order
	-- Array lengths are pre-validated against the path width by
	-- broadcastLengthError before dispatch.
	local orderForAsset
	if payload[ 1 ] ~= nil then
		for _, entry in ipairs( payload ) do
			if type( entry ) ~= 'table' then
				return Observable.throw( 'put albums.assets: parallel'
						.. ' payload entries must be objects' )
			end
			for field in pairs( entry ) do
				if field ~= 'order' then
					return Observable.throw( string.format(
						"put albums.assets: no writable mapping for field"
								.. " '%s'", field ) )
				end
			end
		end
		orderForAsset = function( k )
			local entry = payload[ k ]
			return entry and entry.order
		end
	else
		for field in pairs( payload ) do
			if field ~= 'order' then
				return Observable.throw( string.format(
					"put albums.assets: no writable mapping for field '%s'",
					field ) )
			end
		end
		local order = payload.order
		if order == nil then
			return Observable.throw(
				'put albums.assets: payload has no writable fields' )
		end
		if type( order ) == 'table' and order[ 1 ] ~= nil then
			orderForAsset = function( k ) return order[ k ] end
		else
			orderForAsset = function() return order end
		end
	end

	local wfCatalog = self._wfCatalog
	local albumsApi = self._albumsApi

	-- Resolve each (album, asset) junction docId INDIVIDUALLY so the docId and
	-- its order stay in lockstep. getAlbumAssetIdFromAlbumIdAssetId resolves via
	-- 'WHERE assetId IN CARRAY(...)', which returns rows in album_asset row
	-- order, NOT input asset-id order, so a positional zip over a single batched
	-- call would assign each order to the wrong member. A non-scalar order value
	-- is rejected before it can reach the scalar 'order' column bind (binding an
	-- array there yields a SQLite 'can't determine carray type' error that also
	-- corrupts album_asset_v2).
	local resolved = { docIds = {}, orders = {}, creates = {} }
	local chain = Observable.just( resolved )
	for _, albumId in ipairs( albumIds ) do
		for k = 1, #assetIds do
			local capturedAlbumId = albumId
			local capturedAssetId = assetIds[ k ]
			local capturedOrder = orderForAsset( k )
			-- Reject a missing order up front. orders and docIds are appended
			-- in lockstep below; a nil order would be a no-op append on orders
			-- while docIds grows, desyncing the two so updateAlbumAssetOrdering
			-- assigns every later order to the wrong junction doc. A nil also
			-- reaches addAssetsToAlbumWithOrder on the create path as an empty
			-- orders array. Both the parallel-payload form ([ {}, {order} ])
			-- and an object-value-zip hole can produce a nil here.
			if capturedOrder == nil then
				return Observable.throw( 'put albums.assets: every targeted'
						.. ' asset must have a non-nil order' )
			end
			if type( capturedOrder ) == 'table' then
				return Observable.throw( 'put albums.assets: order must be'
						.. ' a scalar, not a nested array/object' )
			end
			chain = chain:flatMap( function( acc )
				return albumsApi.getAlbumAssetIdFromAlbumIdAssetId(
						wfCatalog, capturedAlbumId, { capturedAssetId } )
					:take( 1 )
					:map( function( docIds )
						local docId = docIds and docIds[ 1 ]
						if docId ~= nil then
							acc.docIds[ #acc.docIds + 1 ] = docId
							acc.orders[ #acc.orders + 1 ] = capturedOrder
						else
							-- Asset not yet in album; queue a create with order
							acc.creates[ #acc.creates + 1 ] = {
								albumId = capturedAlbumId,
								assetId = capturedAssetId,
								order = capturedOrder,
							}
						end
						return acc
					end )
			end )
		end
	end

	return chain:flatMap( function( acc )
		if #acc.docIds == 0 and #acc.creates == 0 then
			return Observable.throw(
				'put albums.assets: no matching album-asset for the'
						.. ' given album/asset ids' )
		end
		local thunks = {}
		-- Create memberships that don't exist yet (with their order).
		for _, c in ipairs( acc.creates ) do
			local capturedC = c
			thunks[ #thunks + 1 ] = function()
				return albumsApi.addAssetsToAlbumWithOrder(
					wfCatalog, capturedC.albumId,
					{ capturedC.assetId }, { capturedC.order } )
			end
		end
		-- Update order on memberships that already exist.
		if #acc.docIds > 0 then
			thunks[ #thunks + 1 ] = function()
				return fetchDocsAfterBroadcast( wfCatalog:docStore(),
					acc.docIds,
					albumsApi.updateAlbumAssetOrdering(
						wfCatalog, acc.docIds, acc.orders ) )
			end
		end
		return sequence( thunks )
	end )
end


--============================================================================--
-- Assets write bindings
--============================================================================--


-- Asset put: WFCatAsset's per-field methods all accept assetId LISTS
-- natively, so broadcast is essentially free here - just pass ids
-- through. body.filename broadcasts a scalar name uniformly across all ids,
-- or zips an array of names 1:1 with the id list.
local function writeAssetsUpdate( self, spec, body )
	local schema = self._schema.assets
	local ids, idErr = extractPkValues( spec.filter, schema, 'put assets' )
	if idErr then return Observable.throw( idErr ) end
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put assets: body must be an object' )
	end

	local payload = type( body.payload ) == 'table' and body.payload or body
	local wfCatalog = self._wfCatalog
	local thunks = {}
	local handled = {}
	local function handle( field, thunk )
		handled[ field ] = true
		thunks[ #thunks + 1 ] = thunk
	end

	if payload.rating ~= nil then
		handle( 'rating', function()
			return self._assetApi.setRatings( wfCatalog, ids, payload.rating )
		end )
	end
	if payload.flag ~= nil then
		handle( 'flag', function()
			return self._assetApi.setLabelColor( wfCatalog, ids, nil, payload.flag )
		end )
	end
	if payload.filename ~= nil then
		handle( 'filename', function()
			-- setFilename takes one filename per asset id. A scalar filename
			-- broadcasts the same name across all ids; an array zips 1:1 with
			-- the id list (the lengths are pre-validated by
			-- broadcastLengthError). Writing the whole array into a single
			-- id's importSource.fileName (a string) would make the asset
			-- indexer call string.lower on a table and wedge the assets
			-- reindex.
			local names = {}
			if type( payload.filename ) == 'table' then
				for i = 1, #ids do names[ i ] = payload.filename[ i ] end
			else
				for i = 1, #ids do names[ i ] = payload.filename end
			end
			return self._assetApi.setFilename( wfCatalog, ids, names )
		end )
	end
	if payload.keywords ~= nil then
		handle( 'keywords', function()
			-- delete = false: additive set/replace. A 'delete keywords'
			-- DSL form is a future enhancement.
			return self._assetApi.setKeywords( wfCatalog, ids, payload.keywords,
				false )
		end )
	end
	if payload.captureDate ~= nil then
		handle( 'captureDate', function()
			return self._assetApi.editCaptureDate( wfCatalog, ids, nil,
				payload.captureDate )
		end )
	end
	if payload.rotation ~= nil or payload.flip ~= nil then
		handled.rotation = true
		handled.flip = true
		thunks[ #thunks + 1 ] = function()
			return self._assetApi.rotateOrFlipImages( wfCatalog, ids,
				payload.rotation, payload.flip )
		end
	end
	if payload.develop ~= nil then
		return Observable.throw(
			"put assets: 'develop' (XMP) writes land in phase 4 (ACR)" )
	end

	for field in pairs( payload ) do
		if not handled[ field ] then
			return Observable.throw( string.format(
				"put assets: no writable mapping for field '%s'",
				field ) )
		end
	end

	if #thunks == 0 then
		return Observable.throw(
			'put assets: body has no writable fields' )
	end

	return fetchDocsAfterBroadcast( wfCatalog:docStore(), ids,
		sequence( thunks ) )
end


--============================================================================--
-- Versions write bindings
--============================================================================--


local function writeVersionsUpdate( self, spec, body )
	local schema = self._schema.versions
	local ids, idErr = extractPkValues( spec.filter, schema,
		'put versions' )
	if idErr then return Observable.throw( idErr ) end
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put versions: body must be an object' )
	end

	local payload = type( body.payload ) == 'table' and body.payload or body
	local wfCatalog = self._wfCatalog
	local thunks = {}
	local handled = {}

	if payload.versionName ~= nil then
		handled.versionName = true
		for _, id in ipairs( ids ) do
			local capturedId = id
			thunks[ #thunks + 1 ] = function()
				return self._versionsApi.renameVersion( wfCatalog,
					capturedId, payload.versionName )
			end
		end
	end

	for field in pairs( payload ) do
		if not handled[ field ] then
			return Observable.throw( string.format(
				"put versions: no writable mapping for field '%s'"
						.. ' (phase 2 supports only versionName)',
				field ) )
		end
	end

	if #thunks == 0 then
		return Observable.throw(
			'put versions: body has no writable fields' )
	end

	return fetchDocsAfterBroadcast( wfCatalog:docStore(), ids,
		sequence( thunks ) )
end


--============================================================================--
-- Stacks write bindings
--============================================================================--


-- Create a new stack. Body must have assets (array). album is optional.
local function writeStacksCreate( self, _, body )
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put stacks: body must be an object' )
	end

	local payload = type( body.payload ) == 'table' and body.payload or body

	local rawAssets = payload.assets or payload.assetIds or payload.asset_ids
	if type( rawAssets ) ~= 'table' or #rawAssets == 0 then
		return Observable.throw(
			'put stacks: body.assets must be a non-empty array' )
	end
	local assetIds = {}
	for i, v in ipairs( rawAssets ) do
		assetIds[ i ] = type( v ) == 'table' and v.id or v
	end

	local rawAlbum = payload.album or payload.albumId or payload.album_id
	local albumId = type( rawAlbum ) == 'table' and rawAlbum.id or rawAlbum

	local docStore = self._wfCatalog:docStore()
	return self._stacksApi.createStack( self._wfCatalog, assetIds, albumId )
		:flatMap( function( stackId, localStackId )
			return docStore:docValue( localStackId or stackId )
				:take( 1 ):map( shapeRestDoc )
		end )
end

--------------------------------------------------------------------------------

-- Update an existing stack. Dispatches per-field to WFCatStacks methods.
local function writeStacksUpdate( self, spec, body )
	local schema = self._schema.stacks
	local ids, idErr = extractPkValues( spec.filter, schema, 'put stacks' )
	if idErr then return Observable.throw( idErr ) end
	if type( body ) ~= 'table' then
		return Observable.throw(
			'put stacks: body must be an object' )
	end

	local payload = type( body.payload ) == 'table' and body.payload or body
	local wfCatalog = self._wfCatalog
	local thunks = {}
	local handled = {}
	local function handle( field, thunk )
		handled[ field ] = true
		thunks[ #thunks + 1 ] = thunk
	end

	if payload.cover ~= nil then
		local imageId = type( payload.cover ) == 'table' and payload.cover.id or payload.cover
		for _, id in ipairs( ids ) do
			local capturedId = id
			handle( 'cover', function()
				return self._stacksApi.setCover( wfCatalog, capturedId, imageId )
			end )
		end
	end
	if payload.addAssets ~= nil then
		for _, id in ipairs( ids ) do
			local capturedId = id
			handle( 'addAssets', function()
				return self._stacksApi.addAssetsToStack( wfCatalog, capturedId,
					payload.addAssets )
			end )
		end
	end
	if payload.removeAssets ~= nil then
		for _, id in ipairs( ids ) do
			local capturedId = id
			handle( 'removeAssets', function()
				return self._stacksApi.removeAssetsFromStack( wfCatalog,
					capturedId, payload.removeAssets )
			end )
		end
	end

	for field in pairs( payload ) do
		if not handled[ field ] then
			return Observable.throw( string.format(
				"put stacks: no writable mapping for field '%s'",
				field ) )
		end
	end

	if #thunks == 0 then
		return Observable.throw(
			'put stacks: body has no writable fields' )
	end

	return fetchDocsAfterBroadcast( wfCatalog:docStore(), ids,
		sequence( thunks ) )
end


--------------------------------------------------------------------------------

-- The element count of a filter's primary-key value when that value is an
-- array (a broadcast over multiple ids); nil for a scalar pk or a non-pk
-- filter. On the put path only the 'cond_pk' branch is reachable: parsePutStmt
-- rejects bracket predicates (WFDslOzPathParser.lua:932), so a put filter is
-- never a 'cond_binop' or 'cond_and'. The latter two are kept as defensive
-- mirrors of extractPkValues' value-node selection. Note one deliberate
-- divergence from extractPkValues: it also accepts an 'id=' binop on the
-- schema's primaryKey field, whereas this matches only the literal 'id', since
-- that is all DSLOzPath addresses by.
local function pkArrayLength( filter )
	if filter == nil then return nil end
	local valueNode
	if filter.type == 'cond_pk' then
		valueNode = filter.ref
	elseif filter.type == 'cond_binop' and filter.op == '='
			and #filter.field == 1 and filter.field[ 1 ] == 'id' then
		valueNode = filter.value
	elseif filter.type == 'cond_and' then
		-- Left-first, mirroring extractPkValues: the first array half wins and
		-- a second array half is not cross-checked for matching length.
		return pkArrayLength( filter.left ) or pkArrayLength( filter.right )
	else
		return nil
	end
	if valueNode ~= nil and valueNode.type == 'value_array' then
		return #valueNode.items
	end
	return nil
end

--------------------------------------------------------------------------------

-- The broadcast width of a put path: the element count of the first array
-- path segment (the root filter, then any nav filter, in path order), or nil
-- when the path addresses a single record. Mirrors the TS interpreter's
-- 'firstArray' selection in broadcastPut.
local function broadcastPathLength( spec )
	local n = pkArrayLength( spec.filter )
	if n ~= nil then return n end
	for _, nav in ipairs( spec.navs ) do
		n = pkArrayLength( nav.filter )
		if n ~= nil then return n end
	end
	return nil
end

--------------------------------------------------------------------------------

-- Defensive/native-batch backstop for a put whose value shape does not match
-- the path's broadcast width. The v2 evaluator now plans generic value-axis
-- writes into concrete target/value pairs before resolver dispatch. This guard
-- remains for validated native batches (notably album-asset order), direct
-- resolver callers, and legacy evaluator paths. Returns an error string on
-- mismatch, or nil when the shapes agree (or the path is scalar).
--
-- The value-array length is read with '#' over the materialised body, which
-- assumes a dense array (the array-vs-object test, body[ 1 ] ~= nil, assumes
-- the same). A null array item would materialise to a nil hole that '#' cannot
-- measure; null broadcast-array items are not a supported value today and
-- would have to be counted from the value AST if they ever became one.
local function broadcastLengthError( spec, body )
	local n = broadcastPathLength( spec )
	if n == nil or type( body ) ~= 'table' then
		return nil
	end
	if body[ 1 ] ~= nil then
		-- The value is itself an array that zips with the path array.
		if #body ~= n then
			return string.format(
				'Array length mismatch: path has %d elements,'
						.. ' value has %d elements', n, #body )
		end
		return nil
	end
	-- The value is an object: each array-valued field is a parallel zip
	-- partner and must match the path length.
	for _, fieldValue in pairs( body ) do
		if type( fieldValue ) == 'table' and fieldValue[ 1 ] ~= nil
				and #fieldValue ~= n then
			return string.format(
				'Array length mismatch: path has %d elements,'
						.. ' value array has %d elements', n, #fieldValue )
		end
	end
	return nil
end


--============================================================================--
-- Resolver methods (put / del)
--============================================================================--


function Resolver:put( spec, body )

	if spec.relationOp ~= nil then
		if spec.root == 'albums' then
			return writeAlbumsRelation( self, spec, body, spec.relationOp )
		end
		return Observable.throw( string.format(
			"put %s: relation forms (+=, -=) are not supported on this root",
			spec.root ) )
	end

	-- Reject a broadcast put whose value shape does not match the path width
	-- before any per-root dispatch, mirroring the TS interpreter's broadcastPut.
	local lengthErr = broadcastLengthError( spec, body )
	if lengthErr ~= nil then
		return Observable.throw( lengthErr )
	end

	-- albumAsset payload update: 'put albums[$1].assets.$r2.payload {...}'. The
	-- '.assets' nav keeps its cond_pk filter (unlike relation add/remove,
	-- which strips it and sets relationOp), so the body is the junction
	-- payload rather than an album field set.
	if spec.root == 'albums' and not spec.createMode
			and #spec.navs == 1 and spec.navs[ 1 ].name == 'assets'
			and spec.navs[ 1 ].filter ~= nil then
		return writeAlbumAssetsUpdate( self, spec, body )
	end

	if spec.root == 'albums' then
		if spec.createMode then
			return writeAlbumsCreate( self, spec, body )
		end
		return writeAlbumsUpdate( self, spec, body )
	end

	if spec.root == 'assets' then
		if spec.createMode then
			return Observable.throw(
				'put assets: asset creation goes through import / sync;'
						.. ' direct DSL creation is not supported' )
		end
		return writeAssetsUpdate( self, spec, body )
	end

	if spec.root == 'versions' then
		if spec.createMode then
			return Observable.throw(
				'put versions: version creation lands in phase 4 (ACR)' )
		end
		return writeVersionsUpdate( self, spec, body )
	end

	if spec.root == 'stacks' then
		if spec.createMode then
			return writeStacksCreate( self, spec, body )
		end
		return writeStacksUpdate( self, spec, body )
	end

	if spec.root == 'albumAssets' then
		return Observable.throw(
			'put albumAssets: the junction table is read-only;'
					.. ' use put albums[$].assets += instead' )
	end

	return Observable.throw(
		'put: unknown root ' .. tostring( spec.root ) )

end

-- Delete (clear) a single writable payload field on an album. Called when the
-- del spec has a projection, e.g. 'delete catalog.albums.$1.payload.assetSortOrder'.
-- Also handles the junction form 'delete catalog.albums.$1.assets.$r2.payload.order'.
local function writeAlbumsFieldDelete( self, spec )
	local wfCatalog = self._wfCatalog
	local albumsApi = self._albumsApi

	-- Junction case: catalog.albums.$1.assets.$r2.payload.order
	-- spec.navs has one entry: {name='assets', filter=assetId}.
	if #spec.navs == 1 and spec.navs[ 1 ].name == 'assets' then
		local proj = spec.projection
		if proj == nil or proj.type ~= 'proj_single'
				or #proj.path < 2 or proj.path[ 1 ] ~= 'payload' then
			return Observable.throw(
				'del albumAssets: only payload field deletion is supported' )
		end
		if #proj.path > 2 then
			return Observable.throw( string.format(
				"del albumAssets: cannot delete nested payload field '%s'",
				proj.path[ 2 ] ) )
		end
		local field = proj.path[ 2 ]
		if field ~= 'order' then
			return Observable.throw( string.format(
				"del albumAssets: payload field '%s' is not deletable", field ) )
		end
		local albumIds, aErr = extractPkValues( spec.filter,
			self._schema.albums, 'del albumAssets' )
		if aErr then return Observable.throw( aErr ) end
		local assetIds, asErr = extractPkValues( spec.navs[ 1 ].filter,
			self._schema.assets, 'del albumAssets' )
		if asErr then return Observable.throw( asErr ) end
		local docStore = wfCatalog:docStore()
		local chain = Observable.just( nil )
		for _, albumId in ipairs( albumIds ) do
			for k = 1, #assetIds do
				local capturedAlbumId = albumId
				local capturedAssetId = assetIds[ k ]
				chain = chain:flatMap( function()
					return albumsApi.getAlbumAssetIdFromAlbumIdAssetId(
							wfCatalog, capturedAlbumId, { capturedAssetId } )
						:take( 1 )
						:flatMap( function( docIds )
							local docId = docIds and docIds[ 1 ]
							if docId == nil then return Observable.just( nil ) end
							return docStore:applyOverlay(
									{ _id = docId, order = { _delete = true } } )
								:defaultIfEmpty( nil )
						end )
				end )
			end
		end
		return chain
	end

	local schema = self._schema.albums
	local ids, idErr = extractPkValues( spec.filter, schema, 'del albums' )
	if idErr then return Observable.throw( idErr ) end

	local proj = spec.projection
	if proj == nil or proj.type ~= 'proj_single'
			or #proj.path < 2 or proj.path[ 1 ] ~= 'payload' then
		return Observable.throw(
			'del albums: only payload field deletion is supported'
					.. ' (e.g. null > catalog.albums.$album.payload.field)' )
	end
	if #proj.path > 2 then
		return Observable.throw( string.format(
			"del albums: cannot delete nested payload field '%s'",
			proj.path[ 2 ] ) )
	end
	local field = proj.path[ 2 ]
	if field == 'assetSortOrder' then
		local thunks = {}
		for _, id in ipairs( ids ) do
			local capturedId = id
			thunks[ #thunks + 1 ] = function()
				return albumsApi.setAssetSortOrder( wfCatalog, capturedId, nil )
			end
		end
		return sequence( thunks ):defaultIfEmpty( nil )
	end
	return Observable.throw( string.format(
		"del albums: payload field '%s' is not deletable", field ) )
end

--------------------------------------------------------------------------------

function Resolver:del( spec )

	if spec.root == 'albums' then
		-- Payload field delete: 'delete catalog.albums.$1.payload.field'
		if spec.projection ~= nil then
			return writeAlbumsFieldDelete( self, spec )
		end
		-- deleteAlbumOrFolder is per-id; sequence across the list.
		local ids, idErr = extractPkValues( spec.filter,
			self._schema.albums, 'del albums' )
		if idErr then return Observable.throw( idErr ) end
		local thunks = {}
		for _, id in ipairs( ids ) do
			local capturedId = id
			thunks[ #thunks + 1 ] = function()
				return self._albumsApi.deleteAlbumOrFolder(
					self._wfCatalog, capturedId )
			end
		end
		return sequence( thunks )
	end

	if spec.root == 'versions' then
		-- deleteVersion is per-id; sequence across the list.
		local ids, idErr = extractPkValues( spec.filter,
			self._schema.versions, 'del versions' )
		if idErr then return Observable.throw( idErr ) end
		local thunks = {}
		for _, id in ipairs( ids ) do
			local capturedId = id
			thunks[ #thunks + 1 ] = function()
				return self._versionsApi.deleteVersion(
					self._wfCatalog, capturedId )
			end
		end
		return sequence( thunks )
	end

	if spec.root == 'assets' then
		-- 'Move to trash' per the chosen del semantics. WFCatTrash's
		-- moveAssetsToTrash takes a list of asset ids natively, so
		-- broadcast is a single call.
		local ids, idErr = extractPkValues( spec.filter,
			self._schema.assets, 'del assets' )
		if idErr then return Observable.throw( idErr ) end
		local t = self._trashOpts
		return self._trashApi.moveAssetsToTrash(
			self._wfCatalog, ids,
			t.pusherControl,
			t.stackRelatedOverlays,
			t.gatherBinaryFilesToMoveFn,
			t.origin )
	end

	if spec.root == 'stacks' then
		local ids, idErr = extractPkValues( spec.filter,
			self._schema.stacks, 'del stacks' )
		if idErr then return Observable.throw( idErr ) end
		local thunks = {}
		for _, id in ipairs( ids ) do
			local capturedId = id
			thunks[ #thunks + 1 ] = function()
				return self._stacksApi.deleteStack( self._wfCatalog, capturedId )
			end
		end
		return sequence( thunks )
	end

	if spec.root == 'albumAssets' then
		return Observable.throw(
			'del albumAssets: the junction table is read-only;'
					.. ' use put albums[$].assets -= instead' )
	end

	return Observable.throw(
		'del: unknown root ' .. tostring( spec.root ) )

end


--============================================================================--
-- Expose helpers for tests (the SQL builder is the highest-risk surface
-- here; tests want to assert the compiled SQL directly without needing a
-- live WF catalog).
--============================================================================--


WFDslOzWFResolver.defaultSchema = defaultSchema
WFDslOzWFResolver.compileSpec = compileSpec


--============================================================================--

return WFDslOzWFResolver
