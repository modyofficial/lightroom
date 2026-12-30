--[[----------------------------------------------------------------------------

WFDslOzWFRuntime.lua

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


-- WF-wired factory for WFDslOzRuntime.
--
-- This is the only DSLOz file that imports WF modules. It constructs a
-- WFDslOzRuntime with live WF capabilities injected:
--
--   * A WFDslOzResolverRouter pre-registered for albums, assets,
--     albumAssets, and versions via WFDslOzWFResolver.
--   * An in-memory WFSQLiteDatabase as the scratch dbFixture.
--
-- Construction:
--
--     local runtime = WFDslOzWFRuntime.new( wfCatalog )
--     local runtime = WFDslOzWFRuntime.new( wfCatalog, opts )
--
--         wfCatalog - WFCatalog instance.
--         opts      - forwarded to WFDslOzResolverRouter.newWithCore
--                     (quiesceForReads, allowDocScan, approvalCallback, etc.).
--                     opts.operators is also forwarded to the runtime as
--                     extension pipe operators.
--                     opts.dbFixture - external dbFixture to use instead of
--                     creating a fresh in-memory database.
--                     opts.dbSchema - table schema for the scratch db.
--                     opts.mlBridge - external clip(imageIds, ref) capability
--                     to use instead of constructing WFDslOzClipBridge (see
--                     that file's opts.imageEmbeddingProvider /
--                     opts.textEmbeddingProvider for a finer-grained seam).
--                     WF will not close a caller-supplied bridge; the
--                     supplier owns its lifecycle.
--                     opts.scoreBridge - external score(requests) capability
--                     to use instead of constructing WFDslOzScoreBridge. Same
--                     external-ownership contract as opts.mlBridge above: WF
--                     will not close a caller-supplied bridge.
--
-- The returned runtime owns the in-memory database. Call runtime:close()
-- when done to release it.


local Rx = require 'Rx'

local WFDslOzRuntime        = require 'WFDslOzRuntime'
local WFDslOzResolverRouter = require 'WFDslOzResolverRouter'
local WFDslOzClipBridge     = require 'WFDslOzClipBridge'
local WFDslOzScoreBridge    = require 'WFDslOzScoreBridge'
local WFDslOzAstSerializer  = require 'WFDslOzAstSerializer'
local WFDslOzLexer          = require 'WFDslOzLexer'
local WFDslOzPathParser     = require 'WFDslOzPathParser'
local WFSQLiteDatabase      = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local KSJsonEncoder         = require 'KSJsonEncoder'
local rapidjson             = require 'rapidjson'
local LightKitGuardrail     = require 'LightKitGuardrail'
local WFLogger              = require 'WFLogger'
local WFCapabilities        = require 'WFCapabilities'
local WFConfiguration       = require 'WFConfiguration'
local WFAnalytics           = require 'WFAnalytics'
local WFPerformanceUtils    = require 'WFPerformanceUtils'
local KSDate                = require 'KSDate'
local Observable = Rx.Observable

local logger = WFLogger( 'WFDslOzWFRuntime' )

-- Gates the Dunamis/Splunk shipping of DSL errors+scripts (see
-- reportDslFailure below) -- opt-in, unlike LightKitGuardrail.isEnabled's
-- opt-out convention, since this is a new network-bound behavior that should
-- stay silent until a rollout explicitly turns it on via config.lua.
-- isDslErrorLoggingEnabled below also accepts a config.lua
-- `LightKit.dslErrorLoggingEnabled = true` override (same
-- WFCapabilities-or-WFConfiguration pattern as WFCatUser.lua's forceUpgrade
-- check), for local dev without a setCapability call.
local kDslErrorLoggingEnabledCapability = 'LightKit.dslErrorLoggingEnabled'

-- LightKit DSL execute: diagnostic-log category/threshold for
-- maybeLogLongExecutionInDiagnosticLogWithStaticDescription (see
-- lightKitExecute's :finally below).
local kDslExecuteTimingCategory = 'LightKitDslExecute'
local kDslExecuteTimingThresholdSeconds = 0.5


local WFDslOzWFRuntime = {}

-- Shared LightKit scratch db. There is exactly one process-global scratch store
-- for the LightKit runtime, used by every consumer that fronts it -- the HTTP
-- /execute + /db/bootstrap endpoints (WFAgentHttpHandlers) and the in-app Lumos
-- chat bot (NmbRootModel parseDSLScript). All go through lightKitExecute /
-- lightKitBootstrapDb below, so `sql`-statement state and read-your-writes behave
-- identically regardless of consumer. Consumers never run concurrently against
-- one catalog, so a single shared store is fine.
local _lightKitScratchDb = nil
local _lightKitScratchDbFixture = nil
local _lightKitScratchDbSchema = nil

-- Shared LightKit ML/ACR bridge. WFDslOzClipBridge.new(catalog) is expensive
-- (cullingScores.db / catalog.wfindex / AgImageIO), so lightKitExecute reuses
-- one bridge across calls instead of building/tearing one down per script --
-- most scripts never invoke `clip` at all. Unlike the scratch db, this is
-- catalog-specific, so it is rebuilt (not just reused) whenever the catalog
-- passed to lightKitExecute differs from the one the cached bridge was built
-- for (see ensureLightKitMlBridge).
local _lightKitMlBridge = nil
local _lightKitMlBridgeCatalog = nil

-- Shared LightKit score bridge (parallels the ML bridge). It wraps the shared
-- clip bridge above for the `clip` model and reads cullingScores.db for the
-- scalar models; rebuilt whenever the catalog changes.
local _lightKitScoreBridge = nil
local _lightKitScoreBridgeCatalog = nil


--------------------------------------------------------------------------------

local TYPE_MAP = {
	string  = 'TEXT',
	number  = 'NUMERIC',
	boolean = 'INTEGER',
	json    = 'TEXT',
}

-- Table/column names come straight from the (untrusted) /db/bootstrap JSON
-- body and are concatenated into CREATE TABLE DDL, so validate each as a plain
-- SQL identifier to prevent DDL injection. Reject anything that isn't a bare
-- [A-Za-z_][A-Za-z0-9_]* token.
local function assertSqlIdentifier( name, kind )
	if type( name ) ~= 'string' or not name:match( '^[%a_][%w_]*$' ) then
		error( string.format(
			"db schema: invalid %s identifier %q", kind, tostring( name ) ) )
	end
	return name
end

-- A JSON `[]` and `{}` both decode to an empty Lua table, so an empty `t` is
-- always accepted as "no entries" here (matches the old ipairs(t or {})
-- behavior). What must be rejected is a NON-empty `t` with no integer keys --
-- a JSON object rather than an array -- since ipairs would silently iterate
-- zero times over it, quietly dropping every entry the caller declared.
local function assertArrayShaped( t, what )
	if type( t ) ~= 'table' then
		error( string.format( "db schema: %s must be an array, got %s",
			what, type( t ) ) )
	end
	if next( t ) ~= nil and #t == 0 then
		error( string.format(
			"db schema: %s looks like a JSON object, not an array "
				.. "-- its entries would be silently ignored", what ) )
	end
end

-- Validate a schema's shape with no side effects: every table/column name is
-- a safe SQL identifier, and uniqueConstraints (when present) is a proper
-- array of arrays of column-name strings. Raises before bootstrapSchema runs
-- any DDL, so a malformed schema never partially applies -- important now
-- that the scratch db is a long-lived connection rather than a disposable one
-- (see lightKitBootstrapDb).
local function validateSchema( dbSchema )
	if not dbSchema or not dbSchema.tables then return end
	for tableName, tableDef in pairs( dbSchema.tables ) do
		assertSqlIdentifier( tableName, 'table' )
		for colName in pairs( tableDef.columns ) do
			assertSqlIdentifier( colName, 'column' )
		end
		if tableDef.uniqueConstraints ~= nil then
			assertArrayShaped( tableDef.uniqueConstraints,
				string.format( 'table %q uniqueConstraints', tableName ) )
			for _, cols in ipairs( tableDef.uniqueConstraints ) do
				assertArrayShaped( cols,
					string.format( 'table %q uniqueConstraints entry', tableName ) )
				for _, colName in ipairs( cols ) do
					assertSqlIdentifier( colName, 'column' )
				end
			end
		end
	end
end

local function bootstrapSchema( db, dbSchema )
	if not dbSchema or not dbSchema.tables then return end
	validateSchema( dbSchema )
	for tableName, tableDef in pairs( dbSchema.tables ) do
		local colDefs = {}
		for colName, colType in pairs( tableDef.columns ) do
			local sqlType = TYPE_MAP[ colType ] or 'TEXT'
			if tableDef.primaryKey == colName then
				colDefs[ #colDefs + 1 ] = colName .. ' ' .. sqlType
					.. ' PRIMARY KEY'
			else
				colDefs[ #colDefs + 1 ] = colName .. ' ' .. sqlType
			end
		end
		local ddl = 'CREATE TABLE IF NOT EXISTS '
			.. tableName .. ' (' .. table.concat( colDefs, ', ' ) .. ')'
		db:exec( ddl )

		-- Honor uniqueConstraints with a UNIQUE INDEX per entry, mirroring the
		-- reference SqlJsDbFixture. Without these the schema's INSERT OR IGNORE /
		-- INSERT OR REPLACE dedup/upsert (asset_tags, album_memberships,
		-- dimension_findings, work_log) silently no-ops -> duplicate/stale rows.
		for idx, cols in ipairs( tableDef.uniqueConstraints or {} ) do
			local idxCols = {}
			for _, colName in ipairs( cols ) do
				idxCols[ #idxCols + 1 ] = colName
			end
			local indexDdl = 'CREATE UNIQUE INDEX IF NOT EXISTS '
				.. 'uq_' .. tableName .. '_' .. idx
				.. ' ON ' .. tableName
				.. ' (' .. table.concat( idxCols, ', ' ) .. ')'
			db:exec( indexDdl )
		end
	end
end

-- Drop every table declared in a previously-bootstrapped schema. Used when
-- re-bootstrapping the shared LightKit connection so the new schema gets
-- genuinely fresh, isolated tables -- even if it redeclares a table name from
-- the prior schema -- rather than tearing down and reopening the whole
-- SQLite connection on every bootstrap. No-op when dbSchema is nil (the very
-- first bootstrap on a freshly-opened connection). Table names were already
-- validated when that prior schema was bootstrapped.
local function dropSchemaTables( db, dbSchema )
	if not dbSchema or not dbSchema.tables then return end
	for tableName in pairs( dbSchema.tables ) do
		db:exec( 'DROP TABLE IF EXISTS ' .. tableName )
	end
end

--------------------------------------------------------------------------------

local function classifySql( sql )
	local trimmed = sql:match( '^%s*(.-)%s*$' )
	local upper = trimmed:upper()
	-- ATTACH / DETACH are the one hard deny: they can reach sqlite databases
	-- OUTSIDE the :memory: scratch sandbox (attach an on-disk file, then read or
	-- write it). Every other statement type is allowed to run against the
	-- disposable scratch db (PR #6261 review -- a full allowlist was too strict).
	if upper:find( '^ATTACH%f[%W]' ) or upper:find( '^DETACH%f[%W]' ) then
		return 'denied'
	end
	if upper:find( '^SELECT' ) or upper:find( '^WITH' ) then
		return 'query'
	end
	if upper:find( '^INSERT' )
		or upper:find( '^UPDATE' )
		or upper:find( '^DELETE' )
		or upper:find( '^REPLACE' ) then
		-- A RETURNING clause makes a mutation produce rows. Match it as a
		-- delimited keyword, and only after blanking string literals, so a
		-- value like VALUES ('returning') is not mistaken for the clause.
		local noStrings = upper:gsub( "'[^']*'", '' )
		if noStrings:find( '%f[%w]RETURNING%f[%W]' ) then
			return 'query'
		end
		return 'mutation'
	end
	return 'noop'
end

--------------------------------------------------------------------------------

local json_null = KSJsonEncoder.json_null

-- This RapidJSON binding is permissive for a bare non-JSON token such as
-- `ready`: decode may report success and return an empty array. Match JS
-- JSON.parse semantics by calling it only for a syntactically plausible JSON
-- root; failed parses still preserve the original SQL string.
local function looksLikeJsonText( value )
	local trimmed = value:match( '^%s*(.-)%s*$' )
	if trimmed == 'true' or trimmed == 'false' or trimmed == 'null' then
		return true
	end
	local first = trimmed:sub( 1, 1 )
	return first == '{' or first == '[' or first == '"'
		or first == '-' or first:match( '%d' ) ~= nil
end

local function deserialiseRow( row, tableDef )
	if not tableDef then return row end
	for colName, colType in pairs( tableDef.columns ) do
		local value = row[ colName ]
		if value ~= nil then
			if colType == 'json'
					and type( value ) == 'string'
					and looksLikeJsonText( value ) then
				local ok, decoded = pcall(
					rapidjson.decode,
					value )
				if ok then row[ colName ] = decoded end
			elseif colType == 'boolean' then
				if value == 0 then row[ colName ] = false
				elseif value == 1 then row[ colName ] = true
				end
			end
		end
	end
	return row
end

local function shapeRows( rows )
	if #rows == 0 then return rows end
	local firstRow = rows[ 1 ]
	local colCount = 0
	local singleKey
	for k in pairs( firstRow ) do
		colCount = colCount + 1
		singleKey = k
		if colCount > 1 then break end
	end
	if colCount ~= 1 then return rows end
	local flat = {}
	for i, row in ipairs( rows ) do
		flat[ i ] = row[ singleKey ]
	end
	return flat
end

--------------------------------------------------------------------------------

-- Split a SELECT column list on top-level commas only. Commas inside a
-- function call -- COALESCE(a, b), json_extract(p, '$.x') -- must not split a
-- single projected column into fragments, which would make the name extraction
-- below invent phantom column keys (e.g. 'name' out of COALESCE(t.name, ...)).
-- Tracks parenthesis depth; a comma at depth 0 is a real column separator.
local function splitTopLevelColumns( colsPart )
	local cols = {}
	local depth = 0
	local startIdx = 1
	for i = 1, #colsPart do
		local ch = colsPart:sub( i, i )
		if ch == '(' then
			depth = depth + 1
		elseif ch == ')' then
			depth = depth - 1
		elseif ch == ',' and depth == 0 then
			cols[ #cols + 1 ] = colsPart:sub( startIdx, i - 1 )
			startIdx = i + 1
		end
	end
	cols[ #cols + 1 ] = colsPart:sub( startIdx )
	return cols
end

local function extractSelectColumns( sql )
	local colsPart = sql:match( '^%s*SELECT%s+(.-)%s+FROM%s' )
		or sql:match( '^%s*SELECT%s+(.+)%s*$' )
	if not colsPart then return nil end
	colsPart = colsPart:gsub( ';%s*$', '' )
	local names = {}
	for _, col in ipairs( splitTopLevelColumns( colsPart ) ) do
		col = col:match( '^%s*(.-)%s*$' )
		local alias = col:match( '%s+AS%s+(%S+)%s*$' )
			or col:match( '%s+as%s+(%S+)%s*$' )
		if alias then
			names[ #names + 1 ] = alias
		else
			local name = col:match( '%.([%a_][%w_]*)%s*$' )
				or col:match( '^([%a_][%w_]*)%s*$' )
			if name then names[ #names + 1 ] = name end
		end
	end
	if #names == 0 then return nil end
	return names
end

local function fillNulls( rows, sql )
	local cols = extractSelectColumns( sql )
	if not cols then return end
	for _, row in ipairs( rows ) do
		for _, colName in ipairs( cols ) do
			if row[ colName ] == nil then
				row[ colName ] = json_null
			end
		end
	end
end

-- Extract the tables a statement references in FROM / JOIN / INTO / UPDATE /
-- DELETE FROM positions, so the caller can reject statements that touch
-- tables the schema never declared (mirrors the TS reference's
-- extractReferencedTables in fixtures/sqlBinding.ts). String and quoted-
-- identifier literals are blanked first -- all four SQLite quote forms
-- ('...', "...", `...`, [...]) -- so a keyword inside a quoted value or
-- column name is not mistaken for a table clause. A name immediately
-- followed by '(' is a table-valued function call (json_each(...)) and is
-- skipped -- unless the keyword was INTO, where 'name (cols)' is an INSERT
-- column list. Common-table-expression names (WITH x AS (...)) are collected
-- and excluded, since a CTE alias is not a declared schema table.
local function referencedTables( sql )
	-- String literals are values -- blank them. Quoted IDENTIFIERS ("...",
	-- `...`, [...]) name tables/columns, so replace each with a placeholder WORD
	-- (not a blank) so a quoted table in FROM/JOIN/INTO/UPDATE position is still
	-- seen by the scanner below and checked against the schema allowlist. A bare
	-- blank would let e.g. `FROM "sqlite_master"` slip the guard (the scanner
	-- sees no table name) while SQLite still resolves the quoted identifier at
	-- exec time. The placeholder is not a declared table, so it is rejected.
	local stripped = sql
		:gsub( "'[^']*'", ' ' )
		:gsub( '"[^"]*"', ' __QID__ ' )
		:gsub( '`[^`]*`', ' __QID__ ' )
		:gsub( '%[[^%]]*%]', ' __QID__ ' )
	local cteNames = {}
	if stripped:upper():match( '^%s*WITH%f[%W]' ) then
		for name in stripped:gmatch( '([%a_][%w_]*)%s*[Aa][Ss]%s*%(' ) do
			cteNames[ name ] = true
		end
	end
	local out = {}
	local seen = {}
	local prev = nil
	local prevPrev = nil
	local prevEnd = 0
	local idx = 1
	while true do
		local s, e = stripped:find( '[%a_][%w_]*', idx )
		if not s then break end
		local word = stripped:sub( s, e )
		local kw = prev and prev:upper()
		local isUpsertSet = kw == 'UPDATE'
			and prevPrev and prevPrev:upper() == 'DO'
		if not isUpsertSet
				and ( kw == 'FROM' or kw == 'JOIN' or kw == 'INTO' or kw == 'UPDATE' )
				and stripped:sub( prevEnd + 1, s - 1 ):match( '^%s*$' ) then
			local followedByParen =
				stripped:match( '^%s*%(', e + 1 ) ~= nil
			local isTableValuedFn = followedByParen and kw ~= 'INTO'
			if not isTableValuedFn and not seen[ word ]
					and not cteNames[ word ] then
				seen[ word ] = true
				out[ #out + 1 ] = word
			end
		end
		prevPrev = prev
		prev = word
		prevEnd = e
		idx = e + 1
	end
	return out
end

-- Resolve the schema table a SELECT's rows belong to from the statement's
-- FROM/JOIN clause, rather than guessing by column overlap (which is
-- nondeterministic when two tables share a column name). Returns the first
-- referenced declared table's def.
-- 'refTables' is the already-computed referencedTables( sql ) list, threaded in
-- from the exec guard so the statement is tokenised once, not twice.
local function resolveTableDef( refTables, dbSchema )
	if not dbSchema or not dbSchema.tables then return nil end
	for _, name in ipairs( refTables ) do
		local def = dbSchema.tables[ name ]
		if def then return def end
	end
	return nil
end

local function makeDbFixture( db, dbSchema )
	-- histogram(score, bins) (DSLSemanticExt.md Section 4) is opt-in per-connection
	-- (see WFSQLiteDatabaseImp_installHistogramFunction) so it stays scoped to
	-- this DSLOzPath scratch db, not every WFSQLiteDatabase in the app.
	db._db:installHistogramFunction()

	return {
		exec = function( _, sql, params )
			-- Tokenise once and thread the result to resolveTableDef below.
			local refTables = referencedTables( sql )
			if dbSchema and dbSchema.tables then
				for _, t in ipairs( refTables ) do
					if not dbSchema.tables[ t ] then
						-- level 0: this error crosses an HTTP boundary as JSON
						-- (see WFAgentHttpHandlers /execute); the default
						-- position prefix embeds a double-quoted
						-- [string "..."] chunk name that has caused response
						-- corruption over that transport, so skip it here.
						error( string.format(
							"sql statement references undeclared table '%s'",
							t ), 0 )
					end
				end
			end
			local kind = classifySql( sql )
			if kind == 'denied' then
				-- Sandbox gate: ATTACH/DETACH can reach sqlite databases outside
				-- the :memory: scratch db, so they are a hard deny. Every other
				-- statement type is allowed to run -- the scratch db is disposable
				-- and per-session. level 0: same HTTP-boundary reason as the
				-- undeclared-table error above.
				error( "sql statement type is not permitted: ATTACH and DETACH are "
					.. "disallowed -- they can reach sqlite databases outside the "
					.. "scratch sandbox", 0 )
			elseif kind == 'query' then
				local stmt = db:prepare( sql, unpack( params ) )
				local rows = stmt:gatherArrayOfTables()
				stmt:finalize()
				fillNulls( rows, sql )
				if dbSchema then
					local tableDef = resolveTableDef( refTables, dbSchema )
					for _, row in ipairs( rows ) do
						deserialiseRow( row, tableDef )
					end
				end
				return Observable.just( {
					kind = 'rows',
					rows = shapeRows( rows ),
				} )
			elseif kind == 'mutation' then
				db:exec( sql, unpack( params ) )
				local count = db:getAffectedRowCount()
				return Observable.just( {
					kind = 'rowcount',
					rowcount = count,
				} )
			else
				-- Everything that is not a query, a mutation, or a denied
				-- ATTACH/DETACH (PRAGMA, VACUUM, CREATE/DROP/ALTER, CREATE
				-- TRIGGER, ...) runs against the disposable scratch db.
				db:exec( sql, unpack( params ) )
				return Observable.just( { kind = 'noop' } )
			end
		end,
	}
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntime.new( wfCatalog, opts )
	assert( wfCatalog ~= nil,
		'WFDslOzWFRuntime.new: wfCatalog required' )

	local router = WFDslOzResolverRouter.newWithCore( wfCatalog, opts )

	local externalFixture = opts and opts.dbFixture
	local dbSchema = opts and opts.dbSchema

	local db, dbFixture, onClose

	if externalFixture then
		dbFixture = externalFixture
		onClose = nil
	else
		db = WFSQLiteDatabase( ':memory:', WFSQLiteDatabaseSchema( '1.0' ) )
		if dbSchema then
			bootstrapSchema( db, dbSchema )
		end
		dbFixture = makeDbFixture( db, dbSchema )
		onClose = function() db:close() end
	end

	-- ML/ACR bridge backing the `clip` operator (DSLSemanticExt.md Section 2); injected
	-- as an abstract capability so the interpreter stays WF-free. opts.mlBridge
	-- mirrors opts.dbFixture above -- a caller (e.g. Nimbus) can supply its own
	-- clip(imageIds, ref) capability so WF never constructs WFDslOzClipBridge
	-- (and never touches cullingScores.db / AgImageIO) at all; WF then leaves
	-- closing it to the supplier, same as an external dbFixture.
	local externalMlBridge = opts and opts.mlBridge
	local mlBridge = externalMlBridge or WFDslOzClipBridge.new( wfCatalog )
	-- score bridge backing the `score` operator (DSLScoreExt.md); like mlBridge
	-- it can be supplied externally, and it shares the clip bridge above for the
	-- `clip` model so there is one embedding/text lifecycle.
	local externalScoreBridge = opts and opts.scoreBridge
	local scoreBridge = externalScoreBridge
		or WFDslOzScoreBridge.new( wfCatalog, { clipBridge = mlBridge } )
	local closeDb = onClose
	onClose = function()
		-- pcall'd so a throw closing the scratch db can't skip closing the
		-- bridge's own read-only handles (neither depends on the other).
		if closeDb then pcall( closeDb ) end
		if not externalScoreBridge then scoreBridge:close() end
		if not externalMlBridge then mlBridge:close() end
	end

	-- Resolve the write-sandbox folder id for the `sandboxuuid` literal
	-- (DSL V2 Section 3.0/Section 4.2). The sandbox is the top-level album whose name matches
	-- the configured folder name (default "00 Lightroom Assistant Scratch
	-- Folder"), mirroring how LightKitGuardrail locates its sandbox root. A
	-- provider (Observable) so the id is resolved once per runtime, off the
	-- index store, and memoized by WFDslOzRuntime -- the sandbox always exists
	-- (an app-level guarantee), so there is no create/error path here.
	local sandboxFolderName = ( opts and opts.sandboxFolderName )
			or '00 Lightroom Assistant Scratch Folder'
	local function sandboxAlbumIdProvider()
		-- Filter and tiebreak in SQL rather than pulling every top-level album:
		-- on a large catalog (10k+ folders) the old unfiltered SELECT
		-- materialized the whole albums table every call, and since nb builds a
		-- fresh runtime per request the per-runtime memoization below can't
		-- amortise that cost. ORDER BY albumId LIMIT 1 also makes the pick
		-- deterministic if a user ever names two top-level albums identically.
		return wfCatalog:indexStore():query( {
						sql = 'SELECT albumId FROM albums WHERE parentId IS NULL '
								.. 'AND name = ? ORDER BY albumId LIMIT 1',
						quiesceUntilUpToDate = true,
						sandboxFolderName,
				} ):take( 1 ):map( function( rows )
						return rows[ 1 ] and rows[ 1 ][ 1 ] or nil
				end )
	end

	return WFDslOzRuntime.new({
		resolver  = router,
		dbFixture = dbFixture,
		operators = opts and opts.operators,
		mlBridge  = mlBridge,
		scoreBridge = scoreBridge,
		onClose   = onClose,
		sandboxAlbumIdProvider = sandboxAlbumIdProvider,
	})
end

--------------------------------------------------------------------------------

-- Bootstrap the given db with dbSchema's tables (CREATE TABLE ...) and return a
-- dbFixture over it. Distinct from the file-local makeDbFixture in that this
-- MUTATES db by creating the schema's tables first. Used by the LightKit
-- /db/bootstrap handler to stand up a scratch store.
function WFDslOzWFRuntime.makeBootstrappedDbFixture( db, dbSchema )
	if dbSchema then
		bootstrapSchema( db, dbSchema )
	end
	return makeDbFixture( db, dbSchema )
end

--------------------------------------------------------------------------------

-- Canonical organize-domain scratchpad schema. HAND-MIRROR of
-- ORGANIZE_SCRATCHPAD_SCHEMA in the lr-playground repo's
-- packages/libs/lrvmorganize/src/organizeSchema.ts (the TS single source of
-- truth used by agentcli/execsvc), as of commit
-- e7d1a8fad09e322197eda371116f96c1d8b16795 (2026-06-08). Keep the two in sync
-- -- there is no compile-time link, so update this anchor whenever they are
-- resynced. This is the default the in-app Lumos chat bot auto-bootstraps:
-- its harness runs in the cloud and never sends a schema, so the scratch db
-- is seeded here instead of over an external wire.
local LIGHTKIT_DEFAULT_SCHEMA = {
	tables = {
		assets = {
			columns = { asset_id = 'string', capture_date = 'string',
				latitude = 'number', longitude = 'number', rating = 'number',
				flag = 'string', caption = 'string' },
			primaryKey = 'asset_id',
		},
		asset_tags = {
			columns = { id = 'string', asset_id = 'string', tag = 'string',
				score = 'number', session_id = 'string' },
			primaryKey = 'id',
			uniqueConstraints = { { 'asset_id', 'tag', 'session_id' } },
		},
		scores = {
			columns = { id = 'string', handle = 'string', asset_id = 'string',
				score = 'number', model = 'string' },
			primaryKey = 'id',
			uniqueConstraints = { { 'handle', 'asset_id' } },
		},
		album_memberships = {
			columns = { id = 'string', asset_id = 'string', album_id = 'string',
				session_id = 'string' },
			primaryKey = 'id',
			uniqueConstraints = { { 'asset_id', 'album_id', 'session_id' } },
		},
		dimension_findings = {
			columns = { id = 'string', dimension = 'string', finding_key = 'string',
				label = 'string', criteria = 'json', album_id = 'string',
				asset_count = 'number', confidence = 'number', session_id = 'string' },
			primaryKey = 'id',
			uniqueConstraints = { { 'dimension', 'finding_key', 'session_id' } },
		},
		work_log = {
			columns = { id = 'string', batch_id = 'string', source_album = 'string',
				target_album = 'string', status = 'string', asset_count = 'number',
				criteria = 'json', started_at = 'string', completed_at = 'string',
				error = 'string', session_id = 'string' },
			primaryKey = 'id',
			uniqueConstraints = { { 'batch_id', 'session_id' } },
		},
		scratch = {
			columns = { key = 'string', value = 'json' },
			primaryKey = 'key',
		},
	},
}

-- LightKit: expose the canonical default schema so callers (and tests) can
-- inspect what the chat bot auto-seeds without reaching into this module's
-- private state.
function WFDslOzWFRuntime.lightKitDefaultSchema()
	return LIGHTKIT_DEFAULT_SCHEMA
end

-- Ensure the shared scratch db exists, lazily bootstrapping the canonical
-- default schema if nothing has bootstrapped yet. An explicit lightKitBootstrapDb
-- (HTTP /db/bootstrap, or the WS RPC) always wins -- it replaces the fixture -- so
-- external harnesses that push their own schema are unaffected; this only fills
-- the gap for the chat bot, which never bootstraps explicitly.
local function ensureLightKitScratchDb()
	if not _lightKitScratchDbFixture then
		WFDslOzWFRuntime.lightKitBootstrapDb( LIGHTKIT_DEFAULT_SCHEMA )
	end
end

-- LightKit: (re)bootstrap the shared scratch db from a schema of the form
-- { tables = { <name> = { columns = {...}, primaryKey = "..." } } }. The
-- connection itself is long-lived -- opened once and reused across calls,
-- not torn down and reopened on every bootstrap; only lightKitResetScratchDb
-- actually closes it. Re-bootstrapping drops the PRIOR schema's tables from
-- that same connection before creating the new ones, so callers still see
-- fresh, isolated tables. The whole schema is validated before anything is
-- dropped or created, so a malformed schema leaves the previously
-- bootstrapped scratch db completely untouched. Returns
-- { ok = true, tables = { <name>, ... } }. THE single explicit bootstrap path --
-- used by HTTP /db/bootstrap and by the canonical-default seed above; the
-- WebSocket dbBootstrap RPC re-enters here too when that transport is present.
--
-- force (optional, default false): when false and the scratch db has already
-- been bootstrapped at least once, this is a no-op that returns the existing
-- fixture's table list without touching the db. A caller that legitimately
-- wants to reset (a new test run, a genuinely new schema) must pass
-- force = true. Without this guard, a client that calls/polls this
-- unconditionally (e.g. the WebSocket dbBootstrap RPC) wipes the scratch db
-- on every call instead of just the first.
function WFDslOzWFRuntime.lightKitBootstrapDb( schema, force )
	assert( schema and schema.tables,
		'WFDslOzWFRuntime.lightKitBootstrapDb: schema.tables required' )

	if not force and _lightKitScratchDbFixture then
		local tableNames = {}
		for name in pairs( _lightKitScratchDbSchema.tables ) do
			tableNames[ #tableNames + 1 ] = name
		end
		return { ok = true, tables = tableNames }
	end

	validateSchema( schema )

	if not _lightKitScratchDb then
		_lightKitScratchDb = WFSQLiteDatabase( ':memory:', WFSQLiteDatabaseSchema( '1.0' ) )
	end

	-- Commit the schema + fixture pointers TOGETHER, only after DDL succeeds.
	-- makeBootstrappedDbFixture can throw past validateSchema (a CREATE-TABLE
	-- error). If _lightKitScratchDbSchema were reassigned before such a throw, a
	-- later non-forced call would report the new schema's tables against a db
	-- whose old tables are dropped and whose new tables were never created.
	-- Build into locals under a pcall; on failure the old tables are already
	-- dropped, so reset the scratch db to a clean slate (the next call
	-- re-bootstraps) rather than leaving a half-built db behind stale pointers.
	local newSchema = { tables = schema.tables }
	local ok, fixtureOrErr = pcall( function()
		dropSchemaTables( _lightKitScratchDb, _lightKitScratchDbSchema )
		return WFDslOzWFRuntime.makeBootstrappedDbFixture( _lightKitScratchDb, newSchema )
	end )
	if not ok then
		WFDslOzWFRuntime.lightKitResetScratchDb()
		error( fixtureOrErr, 0 )
	end
	_lightKitScratchDbSchema = newSchema
	_lightKitScratchDbFixture = fixtureOrErr

	local tableNames = {}
	for name in pairs( schema.tables ) do
		tableNames[ #tableNames + 1 ] = name
	end

	return { ok = true, tables = tableNames }
end

--------------------------------------------------------------------------------

-- LightKit: return the shared ML/ACR bridge for `catalog`, building one if
-- none is cached yet, or rebuilding it if the cached bridge was built for a
-- DIFFERENT catalog (e.g. the user switched catalogs between messages). This
-- is the one place a stale bridge could otherwise be served.
local function ensureLightKitMlBridge( catalog )
	if _lightKitMlBridge and _lightKitMlBridgeCatalog ~= catalog then
		_lightKitMlBridge:close()
		_lightKitMlBridge = nil
		_lightKitMlBridgeCatalog = nil
	end
	if not _lightKitMlBridge then
		_lightKitMlBridge = WFDslOzClipBridge.new( catalog )
		_lightKitMlBridgeCatalog = catalog
	end
	return _lightKitMlBridge
end

-- LightKit: return the shared score bridge for `catalog`, rebuilding it if the
-- cached one was built for a different catalog. It wraps the shared clip bridge
-- (same catalog) for the `clip` model, so the two share one lifecycle.
local function ensureLightKitScoreBridge( catalog )
	if _lightKitScoreBridge and _lightKitScoreBridgeCatalog ~= catalog then
		_lightKitScoreBridge:close()
		_lightKitScoreBridge = nil
		_lightKitScoreBridgeCatalog = nil
	end
	if not _lightKitScoreBridge then
		_lightKitScoreBridge = WFDslOzScoreBridge.new( catalog,
			{ clipBridge = ensureLightKitMlBridge( catalog ) } )
		_lightKitScoreBridgeCatalog = catalog
	end
	return _lightKitScoreBridge
end

-- LightKit: drop the shared scratch db and ML bridge so a fresh caller / test
-- starts isolated. Leaked state would otherwise persist across tests or
-- sessions.
function WFDslOzWFRuntime.lightKitResetScratchDb()
	if _lightKitScratchDb then
		_lightKitScratchDb:close()
		_lightKitScratchDb = nil
		_lightKitScratchDbFixture = nil
		_lightKitScratchDbSchema = nil
	end
	if _lightKitMlBridge then
		_lightKitMlBridge:close()
		_lightKitMlBridge = nil
		_lightKitMlBridgeCatalog = nil
	end
	if _lightKitScoreBridge then
		_lightKitScoreBridge:close()
		_lightKitScoreBridge = nil
		_lightKitScoreBridgeCatalog = nil
	end
end

--------------------------------------------------------------------------------

-- LightKit: serialize a raw lightKitExecute result to the JSON STRING an
-- external (HTTP/WebSocket) client parses. Kept separate from lightKitExecute
-- because it is a TRANSPORT concern: the in-app chat consumer wants the raw
-- value, while the external node clients want this string (with the empty-list /
-- null disambiguation Lua can't otherwise carry). Transport edges call this.
function WFDslOzWFRuntime.lightKitSerialize( result )
	-- A top-level empty result is an empty list read (Lua can't distinguish {}
	-- the empty array from {} the empty object, and the DSL never returns a bare
	-- empty doc - a not-found scalar PK is nil). Emit [] so clients see an array.
	-- Nested empties are left to the encoder so empty payload sub-objects stay {}.
	if result == nil then
		return 'null'
	elseif type( result ) == 'table' and next( result ) == nil then
		return '[]'
	end
	return KSJsonEncoder.prettyPrint( result )
end

-- LightKit: true when Dunamis/Splunk shipping of DSL errors+scripts (see
-- reportDslFailure below) is turned on for this environment. Opt-in (default
-- off), matching WFAgentServer.enabled/executeEnabled's convention -- unlike
-- LightKitGuardrail.isEnabled's opt-out convention, a brand-new network-bound
-- behavior should stay silent until a rollout explicitly turns it on via
-- config.lua. The WFConfiguration check is a local-dev convenience -- same
-- WFCapabilities-or-WFConfiguration pattern as WFCatUser.lua's forceUpgrade
-- check -- so `LightKit.dslErrorLoggingEnabled = true` in config.lua works without
-- a setCapability call.
local function isDslErrorLoggingEnabled()
	-- == 'true' / == true, not Lua truthiness: WFCapabilities values are
	-- strings, so plain truthiness would treat ANY value -- including the
	-- string 'false' -- as enabled. Matches WFCatUser.lua's forceUpgrade
	-- check, which this file's comments already claim parity with.
	return WFCapabilities.getCapability( kDslErrorLoggingEnabledCapability ) == 'true'
		or WFConfiguration.LightKit.dslErrorLoggingEnabled == true
end

-- LightKit: true when per-execute DslExecute timing telemetry (see
-- reportDslTiming below) is shipped to Dunamis/Splunk. Opt-in (default off) and
-- SEPARATE from LightKit.dslErrorLoggingEnabled (failure shipping): per-execute
-- events are far higher volume, so they gate independently. Same
-- WFCapabilities-or-WFConfiguration pattern as isDslErrorLoggingEnabled.
local kDslExecuteLoggingEnabledCapability = 'LightKit.dslExecuteLoggingEnabled'

local function isDslExecuteLoggingEnabled()
	return WFCapabilities.getCapability( kDslExecuteLoggingEnabledCapability ) == 'true'
		or WFConfiguration.LightKit.dslExecuteLoggingEnabled == true
end

-- Gates whether the shipped content.dslScript is SANITIZED before shipping
-- (real string literals redacted to str#N, SQL scrubbed wholesale; see
-- redactAstNode). Defaults to ON -- the safe default for production analytics.
-- A local developer can turn sanitization OFF to inspect the real reconstructed
-- script via a config.lua `LightKit.dslLoggingSanitize = false` override.
--
-- This opt-out is DELIBERATELY config.lua-only and NOT a WFCapabilities
-- capability (unlike isDslErrorLoggingEnabled above, whose opt-IN is safe
-- to expose to a rollout): the unsanitized script carries real user data, so
-- the switch that ships it must not be flippable by a production capability --
-- only a local build's config.lua can disable sanitization. Only an explicit
-- false disables it, so an unset -- or any other value -- keeps production
-- sanitized.
local function isDslScriptSanitizationEnabled()
	-- == false, not `not ...`: only an explicit boolean false in config.lua
	-- turns sanitization off; nil (unset) or any other value stays ON, so a
	-- production build with no such config is always sanitized.
	if WFConfiguration.LightKit.dslLoggingSanitize == false then
		return false
	end
	return true
end

-- Every DSL parse error is formatted by WFDslOzPathParser's errAt() with a
-- fixed prefix; anything else reaching this chokepoint is an eval-time error
-- (guardrail rejection, SQL error, resolver error, etc). Both currently share
-- one untagged Observable.throw channel (WFDslOzPath.lua), so this is the only
-- way to tell them apart after the fact. The prefix comes from the parser's
-- exported WFDslOzPathParser.kParseErrorPrefix constant, so a future reword of
-- that message moves both the mint site and this match together.
local function classifyDslError( err )
	local prefix = WFDslOzPathParser.kParseErrorPrefix
	if tostring( err ):sub( 1, #prefix ) == prefix then
		return 'parse'
	end
	return 'eval'
end

-- Placeholder shipped as content.dslScript when a failing script cannot be
-- lexed or parsed here -- without a parse there is no AST to anonymize, so we
-- ship this fixed marker rather than risk leaking the raw text. (For a
-- phase == 'parse' failure the same script won't parse here either, so this is
-- always the shipped value in that case, which is intended: zero leak risk.)
local kUnparseableScriptPlaceholder = '<unparseable DSL script omitted>'

-- Map one raw string to its stable 'str#N' label within ctx's dedup, minting a
-- fresh label the first time and reusing it thereafter so identical originals
-- share a label. Used for value_string values AND bare object keys.
local function redactString( ctx, value )
	local anon = ctx.strByValue[ value ]
	if not anon then
		ctx.nextStr = ctx.nextStr + 1
		anon = 'str#' .. ctx.nextStr
		ctx.strByValue[ value ] = anon
	end
	return anon
end

-- Redact one AST node in place, recursing generically over the plain
-- nested-table tree (no per-node-type visitor -- keying on the `type` tag
-- catches nodes in every structural position, including nested map bodies,
-- arrays, and object entries). ctx carries ONE dedup map + counter shared
-- across the whole script:
--   * value_string -> its .value becomes 'str#N', with identical originals
--     mapped to the SAME N so referential structure survives (a reader can
--     tell two occurrences are the same entity) without carrying the real
--     value. This subsumes bare unquoted hex entity ids, which parse to
--     value_string.
--   * bare object keys (value_object entries and map-body object_literal
--     descriptors store identifier/string keys as plain strings on entry.key,
--     which the generic recursion never reaches) -> redacted to 'str#N' through
--     the same dedup, so a user-authored field name can never ship raw. $N keys
--     are value_reg tables and fall through to the recursion.
--   * sql_stmt -> its .sqlTemplate is scrubbed wholesale to a marker.
-- value_number and every other node type (roots, nav names, field paths,
-- projection keys, register refs, operators, pipe names) are left untouched --
-- schema/structural, not user data. The AST is a finite tree with no cycles,
-- so the recursion terminates; { line, col } loc tables carry only numbers and
-- are harmlessly walked.
local function redactAstNode( node, ctx )
	if type( node ) ~= 'table' then return end

	if ctx.seen[ node ] then return end
	ctx.seen[ node ] = true

	local t = node.type
	if t == 'value_string' then
		node.value = redactString( ctx, node.value )
		return
	end
	if t == 'sql_stmt' then
		-- Scrubbed wholesale for now: per-token SQL-literal scrubbing (binding
		-- out just the embedded literals) is deliberately deferred as separate
		-- work, since parsing/redacting arbitrary SQL is out of scope here.
		node.sqlTemplate = '<sql redacted>'
		return
	end

	-- Object keys are stored as BARE Lua strings on entry.key (identifier and
	-- string keys alike -- only $N keys are value_reg tables), so the generic
	-- recursion below never reaches them. Redact them here for both the
	-- value_object node (.type) and the map-body object_literal descriptor
	-- (.kind), through the same dedup, so a user-authored field name can never
	-- ship raw. value_reg keys fall through to the recursion as tables.
	if t == 'value_object' or node.kind == 'object_literal' then
		for _, entry in ipairs( node.entries ) do
			if type( entry.key ) == 'string' then
				entry.key = redactString( ctx, entry.key )
			end
		end
	end

	for _, v in pairs( node ) do
		if type( v ) == 'table' then
			redactAstNode( v, ctx )
		end
	end
end

-- LightKit: produce the value shipped as content.dslScript for a DSL failure.
-- Instead of the raw script we ship a RECONSTRUCTED DSL SOURCE view: the script
-- is lexed + parsed and the AST is serialized back to compact DSL source with
-- WFDslOzAstSerializer.serialize.
--
-- 'sanitize' (default true) gates the redaction step. When ON (the production
-- default) the AST is redacted in place first (see redactAstNode -- string
-- literals to 'str#N', SQL scrubbed wholesale, numbers and structure kept), so a
-- reader can still see the script's shape and tell which entities recur without
-- any real ids, names, or SQL leaking; an unparseable script ships a fixed
-- placeholder (kUnparseableScriptPlaceholder) rather than risk leaking raw text.
-- When OFF (a local-dev opt-out, see isDslScriptSanitizationEnabled) the real
-- reconstructed source is serialized with no redaction, and an unparseable
-- script falls back to the raw text -- nothing is being hidden in that mode.
local function anonymizeDslScript( script, sanitize )
	-- Default ON: a nil flag sanitizes, so no caller can accidentally ship raw
	-- user data by omitting the argument. Only an explicit false skips it.
	if sanitize == nil then sanitize = true end

	local tokens, lexErr = WFDslOzLexer.tokenize( script )
	if lexErr then
		return sanitize and kUnparseableScriptPlaceholder or script
	end

	local ast, parseErr = WFDslOzPathParser.parse( tokens )
	if parseErr then
		return sanitize and kUnparseableScriptPlaceholder or script
	end

	if sanitize then
		redactAstNode( ast, { strByValue = {}, nextStr = 0, seen = {} } )
	end

	return WFDslOzAstSerializer.serialize( ast )
end

-- LightKit: scrub potentially-private text out of a DSL error message before it
-- ships to analytics under sanitize. Parse errors (WFDslOzPathParser.errAt)
-- embed the offending lexeme via %q, and eval/SQL errors may quote values, so
-- the CONTENTS of every quoted run ("...", '...', `...`) are replaced with a
-- 'str#N' placeholder (deduped within this message). The error's structure and
-- unquoted words (the errAt message, schema names) are kept, so a reader still
-- sees WHY it failed -- just not the raw quoted text. This dedup is independent
-- of the script's, so labels here are NOT expected to match content.dslScript.
local function redactDslErrorText( errText )
	local nextId = 0
	local byValue = {}
	local function label( value )
		local anon = byValue[ value ]
		if not anon then
			nextId = nextId + 1
			anon = 'str#' .. nextId
			byValue[ value ] = anon
		end
		return anon
	end
	for _, quote in ipairs( { '"', "'", '`' } ) do
		errText = errText:gsub( quote .. '([^' .. quote .. ']*)' .. quote,
			function( inner ) return quote .. label( inner ) .. quote end )
	end
	return errText
end

-- LightKit: log one DSL failure to WFLogger (script + error, always -- this
-- logger is silent by default per config.lua's `loggers` table, same as every
-- other WF logger), and -- only when LightKit.dslErrorLoggingEnabled is set -- ship
-- it (with an anonymized view of the script -- string literals
-- redacted to str#N, SQL scrubbed wholesale, reconstructed DSL source shipped,
-- a placeholder when unparseable; see anonymizeDslScript) to
-- Dunamis/Splunk via WFAnalytics.trackEvent, mirroring the event shape
-- WFAnalytics.trackEventDownloadFailure already uses for a different error
-- family. phase is 'setup' (runtime construction failed before any script ran),
-- 'parse', or 'eval' (see classifyDslError). event.error_desc carries the error
-- message, which under sanitize is first passed through redactDslErrorText so a
-- user string quoted into a parse error (errAt's `near %q`) cannot leak. The
-- shipping step is pcall'd: a failure inside
-- trackEvent/sanitizeForAnalytics/redactDslErrorText/anonymizeDslScript must
-- never replace the real DSL error this function exists to report
-- (lightKitExecute re-raises that error immediately after calling this).
local function reportDslFailure( script, err, phase )
	logger:errorf( 'LightKit DSL %s error: %s\nscript:\n%s',
		phase, tostring( err ), script )

	if not isDslErrorLoggingEnabled() then return end

	-- The WHOLE body is wrapped in a closure, not just pcall'd around
	-- trackEvent directly: the sanitize gate, redactDslErrorText, and
	-- anonymizeDslScript all run BEFORE trackEvent as argument/setup
	-- expressions, so pcall'ing only the trackEvent call would leave them
	-- unprotected. sanitize is read ONCE so the error text and the script are
	-- redacted under the same gate (both raw only in local-dev, both scrubbed
	-- in prod). errText is redacted first (parse errors quote the offending
	-- lexeme via %q; see redactDslErrorText) so a user string in the error
	-- message cannot ship past content.dslScript's redaction.
	local ok, pErr = pcall( function()
		local sanitize = isDslScriptSanitizationEnabled()
		local errText = tostring( err )
		if sanitize then
			errText = redactDslErrorText( errText )
		end
		WFAnalytics.trackEvent {
			[ 'event.type' ]        = 'error',
			[ 'event.subcategory' ] = 'LightKit',
			[ 'event.subtype' ]     = 'DslError',
			[ 'event.error_code' ]  = phase,
			[ 'event.error_desc' ]  = WFAnalytics.sanitizeForAnalytics( errText ),
			[ 'content.dslScript' ] = anonymizeDslScript( script, sanitize ),
		}
	end )
	if not ok then
		logger:debugf( 'LightKit DSL analytics ship suppressed: %s', tostring( pErr ) )
	end
end

-- LightKit: report the total runtime of one DSL execute call. The timing +
-- full-script LOCAL WFLogger lines are unconditional -- silent by default per
-- config.lua's `loggers` table, same as every other WF logger (see
-- reportDslFailure above for the local/shipped split this file otherwise uses).
-- Timing + status stays at 'info' so it is cheap for prod; the full script text
-- moves to 'debug' so it is not carried on every info line.
--
-- ADDITIONALLY, when LightKit.dslExecuteLoggingEnabled is opted in (see
-- isDslExecuteLoggingEnabled), one DslExecute event -- timing + status +
-- anonymized script -- is shipped to Dunamis/Splunk per execute. This is
-- SEPARATE from and INDEPENDENT of the DslError failure event
-- (LightKit.dslErrorLoggingEnabled): a failure with both flags on ships BOTH events.
-- Called from lightKitExecute's :finally, so this fires exactly once per execute
-- however it completed (a value, defaultIfEmpty's nil, a setup failure, or a
-- re-thrown error -- see didError).
local function reportDslTiming( script, durationSeconds, didError )
	logger:infof( 'LightKit DSL execute completed in %.3fs (%s)',
		durationSeconds, didError and 'error' or 'ok' )
	logger:debugf( 'LightKit DSL execute script:\n%s', script )

	if not isDslExecuteLoggingEnabled() then return end

	-- The WHOLE body is inside the pcall closure for the same reason as
	-- reportDslFailure: the sanitize gate + anonymizeDslScript run before
	-- trackEvent as setup expressions, and an analytics failure must never break
	-- the :finally this is called from (which also closes the runtime).
	local ok, pErr = pcall( function()
		local sanitize = isDslScriptSanitizationEnabled()
		WFAnalytics.trackEvent {
			[ 'event.type' ]        = didError and 'error' or 'info',
			[ 'event.subcategory' ] = 'LightKit',
			[ 'event.subtype' ]     = 'DslExecute',
			[ 'event.duration_ms' ] = math.floor( durationSeconds * 1000 + 0.5 ),
			[ 'event.status' ]      = didError and 'error' or 'ok',
			[ 'content.dslScript' ] = anonymizeDslScript( script, sanitize ),
		}
	end )
	if not ok then
		logger:debugf( 'LightKit DSL execute telemetry ship suppressed: %s',
			tostring( pErr ) )
	end
end

-- LightKit: execute one DSL script against `catalog`, returning an Observable
-- that emits the RAW DSL result value exactly once (or errors via onError). THE
-- single execute recipe for every LightKit consumer (the in-app chat bot, plus
-- the HTTP / WebSocket transports) -- transport is transport, so all funnel
-- through here and get identical DSL semantics: a fresh quiescing runtime over
-- the shared scratch db, and the one-shot take/defaultIfEmpty guard so pure
-- writes still emit. Consumers adapt the raw value themselves: the chat bot uses
-- it directly; the external transports call lightKitSerialize for their wire.
--
-- Every failure AT OR AFTER the runtime-construction pcall( WFDslOzWFRuntime.new,
-- ... ) below -- a setup error building the runtime, or a parse/eval error
-- surfacing mid-script -- is logged via reportDslFailure and then re-raised
-- UNCHANGED via the returned Observable's onError (never a synchronous throw),
-- so every consumer's existing :catch observes those failure kinds identically,
-- and reportDslTiming (called from :finally) reports the total runtime (setup
-- through close, see startTime below) however the call completed. The EXCEPTION
-- is the setup that runs BEFORE that pcall -- ensureLightKitScratchDb(),
-- ensureLightKitMlBridge( catalog ), and the approvalCallback opts expression
-- ( LightKitGuardrail.isEnabled() / makeApprovalCallback( catalog ) ): a throw in
-- any of those bypasses both the onError surface and the :finally timing,
-- propagating synchronously (the HTTP/WebSocket handler's outer pcall still
-- catches it as a raw error).
function WFDslOzWFRuntime.lightKitExecute( catalog, script )
	-- Seed the shared scratch db with the canonical default if nothing has
	-- bootstrapped yet, so `sql` statements work for the chat bot (which never
	-- bootstraps explicitly). A prior explicit bootstrap is left untouched.
	ensureLightKitScratchDb()

	local startTime = KSDate.timeNowForAnimation()

	-- quiesceForReads: each call is a fresh runtime, so a read-back in a later
	-- call carries no in-script read-your-writes state. Quiesce so reads wait
	-- for the index to reflect memberships/docs committed by a prior call
	-- (e.g. a relation add or delete, then a '.assets' read).
	local ok, runtimeOrErr = pcall( WFDslOzWFRuntime.new, catalog, {
		quiesceForReads  = true,
		dbFixture        = _lightKitScratchDbFixture,
		dbSchema         = _lightKitScratchDbSchema,
		-- Shared across calls (see ensureLightKitMlBridge): most scripts never
		-- invoke `clip`, so most LightKit messages should not pay a fresh
		-- WFDslOzClipBridge construction cost. Supplying opts.mlBridge marks it
		-- as externally-owned, so runtime:close() below does not close it.
		mlBridge         = ensureLightKitMlBridge( catalog ),
		scoreBridge      = ensureLightKitScoreBridge( catalog ),
		approvalCallback = LightKitGuardrail.isEnabled()
				and LightKitGuardrail.makeApprovalCallback( catalog )
				or nil,
	} )

	if not ok then
		reportDslFailure( script, runtimeOrErr, 'setup' )
		-- Observable.throw, not a synchronous error(): a setup failure must
		-- surface the same way a parse/eval error does (onError on the
		-- returned Observable), so every consumer's existing :catch (the
		-- HTTP/WebSocket /execute handlers included) observes it consistently
		-- -- and :finally still runs, so reportDslTiming above's "however it
		-- completed" promise holds for setup failures too.
		return Observable.throw( runtimeOrErr ):finally( function()
			reportDslTiming( script, KSDate.timeNowForAnimation() - startTime, true )
		end )
	end

	local runtime = runtimeOrErr
	local didError = false

	-- Gate on debug: a non-nil ctx.trace makes the evaluator do per-statement
	-- work (alloc + callback), not just the no-op debugf below.
	local execOpts
	if logger:isEnabled( 'debug' ) then
		execOpts = {
			-- WFLogger-only (never shipped to Dunamis) per-statement debug
			-- trace -- statement type + evaluation depth. Deliberately omits
			-- stateBefore/stateAfter (full evaluator state, up to and
			-- including entire catalog query results) to keep each trace call
			-- cheap regardless of script size.
			trace = function( event )
				logger:debugf( 'LightKit DSL trace: stmt=%s depth=%d',
					tostring( event.stmt and event.stmt.type ), event.depth )
			end,
		}
	end

	return runtime:execute( script, execOpts )
		:take( 1 )
		-- A write (put/delete) or a not-found scalar PK read can complete
		-- WITHOUT emitting a value. Emit nil so we always produce a result
		-- rather than leaving a consumer blocked on a stream that never fires.
		:defaultIfEmpty( nil )
		:catch( function( err )
			didError = true
			reportDslFailure( script, err, classifyDslError( err ) )
			return Observable.throw( err )
		end )
		:finally( function()
			runtime:close()
			reportDslTiming( script, KSDate.timeNowForAnimation() - startTime, didError )
			WFPerformanceUtils.maybeLogLongExecutionInDiagnosticLogWithStaticDescription(
				kDslExecuteTimingCategory, 'LightKit DSL execute',
				startTime, kDslExecuteTimingThresholdSeconds )
		end )
end

--------------------------------------------------------------------------------

-- FIXME [sewillia 2026-06-17]: A process-global approval-provider registry
-- (setApprovalProvider / getApprovalProvider) could be added here if a caller
-- needs to inject a guardrail without a direct reference to the entry point.
-- Entry points (WFAgentHttpHandlers /execute, NmbRootModel parseDSLScript)
-- currently wire LightKitGuardrail.makeApprovalCallback directly, so no
-- registry is needed today.


--============================================================================--

return WFDslOzWFRuntime
