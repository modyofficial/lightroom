--[[----------------------------------------------------------------------------

WFDslOzWFRuntimeTest.lua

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


-- Unit tests for the scratch-db fixture built by WFDslOzWFRuntime. These
-- exercise the module-level helpers (schema bootstrap, SQL classification,
-- row shaping, JSON/boolean deserialisation, referenced-table validation,
-- DDL identifier validation) through the public
-- WFDslOzWFRuntime.makeBootstrappedDbFixture entry point, which needs only a
-- WFSQLiteDatabase -- no WFCatalog. The one external-fixture test uses a mock
-- catalog because that path runs through WFDslOzWFRuntime.new.


local WFRxTestCase = require 'WFRxTestCase'

local WFCatMockCatalog       = require 'WFCatMockCatalog'
local WFDslOzWFRuntime       = require 'WFDslOzWFRuntime'
local WFSQLiteDatabase       = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local WFDslOzTestUtils       = require 'WFDslOzTestUtils'
local WFDslOzLexer           = require 'WFDslOzLexer'
local KSJsonEncoder          = require 'KSJsonEncoder'
local KSTableUtils           = require 'KSTableUtils'
local WFCapabilities         = require 'WFCapabilities'
local WFConfiguration        = require 'WFConfiguration'
local WFLogger               = require 'WFLogger'
local rapidjson              = require 'rapidjson'


--============================================================================--

local WFDslOzWFRuntimeTest = {}


local SCHEMA = {
	tables = {
		picks = {
			columns = {
				asset_id = 'string',
				score    = 'number',
				meta     = 'json',
				flagged  = 'boolean',
			},
			primaryKey = 'asset_id',
		},
		notes = {
			columns = {
				id   = 'string',
				body = 'string',
			},
			primaryKey = 'id',
		},
	},
}

-- For uniqueConstraints regression coverage: 'id' is the primary key, but
-- (asset_id, tag, session_id) must be enforced unique too, mirroring
-- LIGHTKIT_DEFAULT_SCHEMA's asset_tags table.
local SCHEMA_WITH_UNIQUE = {
	tables = {
		tags = {
			columns = {
				id         = 'string',
				asset_id   = 'string',
				tag        = 'string',
				session_id = 'string',
			},
			primaryKey = 'id',
			uniqueConstraints = { { 'asset_id', 'tag', 'session_id' } },
		},
	},
}


local function newFixture( dbSchema )
	local db = WFSQLiteDatabase( ':memory:', WFSQLiteDatabaseSchema( '1.0' ) )
	local fixture = WFDslOzWFRuntime.makeBootstrappedDbFixture(
		db, dbSchema or SCHEMA )
	return fixture, db
end

local function exec( rxTest, fixture, sql )
	return rxTest:getFirstValue( fixture:exec( sql, {} ) )
end

-- Synchronously drain an observable expected to error. Returns the error
-- message, or nil if the observable completed/emitted instead of erroring.
local function firstError( obs )
	local errMsg
	obs:subscribe(
		function() end,
		function( e ) errMsg = tostring( e ) end,
		function() end )
	return errMsg
end


-- The lightKit* functions below share one process-global scratch db
-- (agent-runtime: plumbing for nimbus chatbot db and websocket), so tests that
-- touch it must not leak state into unrelated tests. Same for the toggles:
-- tests that turn on LightKit.dslErrorLoggingEnabled (a capability) or turn off
-- LightKit.dslLoggingSanitize (config.lua-only) must not leak either to
-- unrelated tests (mirrors WFAgentHttpHandlersTest's tearDown for
-- WFAgentServer.executeEnabled).
function WFDslOzWFRuntimeTest.tearDown()
	WFDslOzWFRuntime.lightKitResetScratchDb()
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', nil )
	WFCapabilities.setCapability( 'LightKit.dslExecuteLoggingEnabled', nil )
	-- Pin the sub-table before clearing the field: WFConfiguration returns a
	-- fresh LightKit table per access, so a bare nested write would land on a
	-- throwaway (mirrors WFImageStorageServiceTest's WFConfiguration.Tools reset).
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = nil
	WFConfiguration.LightKit.dslErrorLoggingEnabled = nil
end


--============================================================================--
-- SQL classification: query vs mutation vs noop
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestInsertReturnsRowcount( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	local result = exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a1', 0.9)]] )
	rxTest:expectEqual( 'rowcount', result.kind )
	rxTest:expectEqual( 1, result.rowcount )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestInsertSelectUpsertDoesNotReferenceSetTable( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a1', 0.1)]] )
	exec( rxTest, fixture, [[
		INSERT INTO picks (asset_id, score)
		SELECT 'a1', 0.9 WHERE true
		ON CONFLICT(asset_id) DO UPDATE SET score=excluded.score]] )
	local result = exec( rxTest, fixture,
		[[SELECT score FROM picks WHERE asset_id='a1']] )
	rxTest:expectEqual( 0.9, result.rows[ 1 ] )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestSelectReturnsRows( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id) VALUES ('a1')]] )
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id) VALUES ('a2')]] )
	local result = exec( rxTest, fixture, [[SELECT asset_id FROM picks]] )
	rxTest:expectEqual( 'rows', result.kind )
	rxTest:expectEqual( 2, #result.rows )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestNoopStatement( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	local result = exec( rxTest, fixture, [[PRAGMA user_version]] )
	rxTest:expectEqual( 'noop', result.kind )
	db:close()
end


--============================================================================--
-- Row shaping: single-column flattens, multi-column keeps objects
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestSingleColumnSelectFlattens( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id) VALUES ('a1')]] )
	local result = exec( rxTest, fixture, [[SELECT asset_id FROM picks]] )
	-- A single projected column collapses to a flat scalar array, so the
	-- value is result.rows[1], not result.rows[1].asset_id.
	rxTest:expectEqual( 'a1', result.rows[ 1 ] )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestMultiColumnSelectKeepsObjects( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a1', 0.5)]] )
	local result = exec( rxTest, fixture,
		[[SELECT asset_id, score FROM picks]] )
	rxTest:expectEqual( 'a1', result.rows[ 1 ].asset_id )
	rxTest:expectEqual( 0.5, result.rows[ 1 ].score )
	db:close()
end


--============================================================================--
-- Column (de)serialisation: json decodes, boolean coerces 0/1 -> false/true
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestJsonColumnRoundTrip( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, meta) VALUES ('a1', '{"k":42}')]] )
	local result = exec( rxTest, fixture,
		[[SELECT asset_id, meta FROM picks]] )
	rxTest:expectEqual( 42, result.rows[ 1 ].meta.k )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestJsonColumnBareStringIsPreservedWhenFlattened( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, meta) VALUES ('a1', 'ready')]] )
	local result = exec( rxTest, fixture,
		[[SELECT meta FROM picks WHERE asset_id='a1']] )
	rxTest:expectEqual( 'ready', result.rows[ 1 ] )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestJsonColumnBareStringIsPreservedInRowObject( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, meta) VALUES ('a1', 'ready')]] )
	local result = exec( rxTest, fixture,
		[[SELECT asset_id, meta FROM picks WHERE asset_id='a1']] )
	rxTest:expectEqual( 'ready', result.rows[ 1 ].meta )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestJsonArrayDecodesBeforeSingleColumnFlatten( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, meta) VALUES ('a1', '[2,3,5]')]] )
	local result = exec( rxTest, fixture,
		[[SELECT meta FROM picks WHERE asset_id='a1']] )
	rxTest:expectEqual( 3, #result.rows[ 1 ] )
	rxTest:expectEqual( 2, result.rows[ 1 ][ 1 ] )
	rxTest:expectEqual( 5, result.rows[ 1 ][ 3 ] )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestBooleanColumnRoundTrip( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, flagged) VALUES ('a1', 1)]] )
	local result = exec( rxTest, fixture,
		[[SELECT asset_id, flagged FROM picks]] )
	rxTest:expectEqual( true, result.rows[ 1 ].flagged )
	db:close()
end


--============================================================================--
-- Regression: extractSelectColumns must be parenthesis-aware
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestFunctionCallColumnNoPhantomKey( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a1', 0.5)]] )
	-- The comma inside COALESCE(...) must not split the projection, which
	-- would make fillNulls invent a phantom 'score' key (the qualified inner
	-- p.score) on a row where the real output column is the COALESCE
	-- expression, not 'score'.
	local result = exec( rxTest, fixture,
		[[SELECT p.asset_id, COALESCE(p.score, 0) FROM picks p]] )
	rxTest:expectEqual( 'a1', result.rows[ 1 ].asset_id )
	rxTest:expectTrue( result.rows[ 1 ].score == nil )
	db:close()
end


--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestSelectNullWithoutFromPreservesJsonNull( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	local result = exec( rxTest, fixture, [[SELECT NULL AS value]] )
	rxTest:expectEqual( 1, #result.rows )
	rxTest:expectTrue( result.rows[ 1 ] == KSJsonEncoder.json_null )
	db:close()
end


--============================================================================--
-- Referenced-table validation
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestUndeclaredTableRejected( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	local ok, err = pcall( function()
		fixture:exec( [[SELECT * FROM ghosts]], {} )
	end )
	rxTest:expectTrue( not ok )
	rxTest:expectTrue( type( err ) == 'string'
		and err:find( 'undeclared table' ) ~= nil )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestCteInsertNotRejected( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id) VALUES ('a1')]] )
	-- A CTE alias (staging) is not a declared schema table, so the
	-- referenced-table validator must not reject the statement. Old behaviour
	-- raised "undeclared table 'staging'" synchronously from exec.
	exec( rxTest, fixture, [[
		WITH staging AS (SELECT asset_id FROM picks)
		INSERT INTO notes (id) SELECT asset_id FROM staging
	]] )
	local check = exec( rxTest, fixture, [[SELECT id FROM notes]] )
	rxTest:expectEqual( 'a1', check.rows[ 1 ] )
	db:close()
end


--============================================================================--
-- DDL identifier validation (injection guard)
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestDdlIdentifierInjectionRejected( rxTest )
	rxTest:setTimeLimit( 10 )
	local db = WFSQLiteDatabase( ':memory:', WFSQLiteDatabaseSchema( '1.0' ) )
	local badSchema = {
		tables = {
			[ 'picks); DROP TABLE x;--' ] = {
				columns = { id = 'string' },
			},
		},
	}
	local ok, err = pcall( function()
		WFDslOzWFRuntime.makeBootstrappedDbFixture( db, badSchema )
	end )
	rxTest:expectTrue( not ok )
	rxTest:expectTrue( type( err ) == 'string'
		and err:find( 'invalid table identifier' ) ~= nil )
	db:close()
end


--============================================================================--
-- External fixture ownership: runtime:close() must not close a borrowed db
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestExternalFixtureSurvivesRuntimeClose( rxTest )
	rxTest:setTimeLimit( 60 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local fixture, db = newFixture()
	local runtime = WFDslOzWFRuntime.new( wfCatalog, { dbFixture = fixture } )
	runtime:close()
	-- The runtime borrowed an external fixture, so onClose is not wired and
	-- close() must leave the caller-owned db live. A post-close exec proves it.
	local result = rxTest:getFirstValue( fixture:exec(
		[[INSERT INTO picks (asset_id) VALUES ('after-close')]], {} ) )
	rxTest:expectEqual( 'rowcount', result.kind )
	db:close()
end


--============================================================================--
-- ML/ACR bridge + histogram wiring (c44898e909 / fef580dfc0)
--============================================================================--


local newRealDocStorePath = WFDslOzTestUtils.newRealDocStorePath

--------------------------------------------------------------------------------

-- There is no standalone `clip` statement anymore (removed, DSL V2 migration
-- Milestone 1); `score` with `model: "clip"` is the language-level surface
-- that exercises the same real mlBridge/clipBridge wiring end to end (the
-- score bridge shares the clip bridge for its `model: "clip"` dispatch, per
-- WFDslOzWFRuntime.new).
function WFDslOzWFRuntimeTest.rxTestNewWiresMlBridgeSoScoreClipModelDoesNotError( rxTest )
	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog(
		rxTest, newRealDocStorePath() )
	local runtime = WFDslOzWFRuntime.new( wfCatalog )

	local errMsg, result
	runtime:execute(
			'{ id: "a1", model: "clip", params: { ref: "text query" } }\n| score' )
		:subscribe(
			function( v ) result = v end,
			function( e ) errMsg = tostring( e ) end,
			function() end )

	rxTest:expectTrue( errMsg == nil,
		'expected score { model: "clip" } to run without error, got: '
				.. tostring( errMsg ) )
	rxTest:expectEqual( 1, #result )
	rxTest:expectEqual( 'a1', result[ 1 ].id )
	-- No cullingScores.db/.wfindex on disk for this fresh catalog, so the
	-- real bridge degrades gracefully to a null score rather than erroring.
	rxTest:expectEqual( rapidjson.null, result[ 1 ].score )

	runtime:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestCloseClosesMlBridgeAlongsideScratchDb( rxTest )
	rxTest:setTimeLimit( 10 )

	-- WFDslOzWFRuntime.lua requires WFDslOzClipBridge once at its own
	-- module-load time, so stubbing package.loaded['WFDslOzClipBridge'] only
	-- takes effect if WFDslOzWFRuntime itself is re-required afterward.
	-- Force that by clearing its cache entry too, then restore both caches
	-- unconditionally so no other test observes the stub.
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local savedClipBridge = package.loaded[ 'WFDslOzClipBridge' ]
	local savedWFRuntime = package.loaded[ 'WFDslOzWFRuntime' ]

	local bridgeClosed = false
	package.loaded[ 'WFDslOzClipBridge' ] = {
		new = function()
			return {
				clip = function() return {} end,
				close = function() bridgeClosed = true end,
			}
		end,
	}
	package.loaded[ 'WFDslOzWFRuntime' ] = nil

	local ok, err = pcall( function()
		local freshWFDslOzWFRuntime = require 'WFDslOzWFRuntime'
		local runtime = freshWFDslOzWFRuntime.new( wfCatalog )
		runtime:close()
	end )

	package.loaded[ 'WFDslOzClipBridge' ] = savedClipBridge
	package.loaded[ 'WFDslOzWFRuntime' ] = savedWFRuntime

	rxTest:expectTrue( ok,
		'runtime construction/close should not error: ' .. tostring( err ) )
	rxTest:expectTrue( bridgeClosed,
		'expected runtime:close() to also close the stubbed mlBridge' )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestCloseStillClosesMlBridgeWhenScratchDbCloseThrows( rxTest )
	-- If the scratch db's close() throws, the bridge's own read-only handles
	-- must still be released rather than leaking (neither close depends on
	-- the other). Stub WFSQLiteDatabase itself so the internal scratch-db
	-- constructor returns a fake whose close() throws.
	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local savedClipBridge = package.loaded[ 'WFDslOzClipBridge' ]
	local savedSQLiteDatabase = package.loaded[ 'WFSQLiteDatabase' ]
	local savedWFRuntime = package.loaded[ 'WFDslOzWFRuntime' ]

	local bridgeClosed = false
	package.loaded[ 'WFDslOzClipBridge' ] = {
		new = function()
			return {
				clip = function() return {} end,
				close = function() bridgeClosed = true end,
			}
		end,
	}
	package.loaded[ 'WFSQLiteDatabase' ] = function()
		return {
			_db = { installHistogramFunction = function() end },
			close = function() error( 'simulated scratch-db close failure' ) end,
		}
	end
	package.loaded[ 'WFDslOzWFRuntime' ] = nil

	local ok, err = pcall( function()
		local freshWFDslOzWFRuntime = require 'WFDslOzWFRuntime'
		local runtime = freshWFDslOzWFRuntime.new( wfCatalog )
		runtime:close()
	end )

	package.loaded[ 'WFDslOzClipBridge' ] = savedClipBridge
	package.loaded[ 'WFSQLiteDatabase' ] = savedSQLiteDatabase
	package.loaded[ 'WFDslOzWFRuntime' ] = savedWFRuntime

	rxTest:expectTrue( ok,
		'runtime:close() must not propagate the scratch-db close error: '
				.. tostring( err ) )
	rxTest:expectTrue( bridgeClosed,
		'expected the mlBridge to still be closed even though the scratch '
				.. 'db close() threw' )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestHistogramAvailableThroughScratchDbFixture( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture()

	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a1', 0.1)]] )
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a2', 0.5)]] )
	exec( rxTest, fixture,
		[[INSERT INTO picks (asset_id, score) VALUES ('a3', 0.9)]] )

	local result = exec( rxTest, fixture,
		[[SELECT histogram(score, 2) FROM picks]] )
	local bins = rapidjson.decode( result.rows[ 1 ] )

	rxTest:expectEqual( 2, #bins )

	db:close()
end


--============================================================================--
-- uniqueConstraints regression (bootstrapSchema now creates a UNIQUE INDEX
-- per entry; previously declared but unenforced, so INSERT OR IGNORE / INSERT
-- OR REPLACE dedup/upsert silently no-op'd)
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestUniqueConstraintInsertOrIgnoreDeduplicates( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture( SCHEMA_WITH_UNIQUE )

	exec( rxTest, fixture, [[
		INSERT OR IGNORE INTO tags (id, asset_id, tag, session_id)
		VALUES ('t1', 'a1', 'cat', 's1')]] )
	-- Different primary key ('t2'), but the same (asset_id, tag, session_id)
	-- triple. Without the unique index this would insert a second row.
	exec( rxTest, fixture, [[
		INSERT OR IGNORE INTO tags (id, asset_id, tag, session_id)
		VALUES ('t2', 'a1', 'cat', 's1')]] )

	local result = exec( rxTest, fixture, [[SELECT id FROM tags]] )
	rxTest:expectEqual( 1, #result.rows )
	rxTest:expectEqual( 't1', result.rows[ 1 ] )
	db:close()
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestUniqueConstraintInsertOrReplaceUpserts( rxTest )
	rxTest:setTimeLimit( 10 )
	local fixture, db = newFixture( SCHEMA_WITH_UNIQUE )

	exec( rxTest, fixture, [[
		INSERT OR REPLACE INTO tags (id, asset_id, tag, session_id)
		VALUES ('t1', 'a1', 'cat', 's1')]] )
	-- Same (asset_id, tag, session_id) triple, different id. The unique index
	-- must make this REPLACE the first row rather than add a second.
	exec( rxTest, fixture, [[
		INSERT OR REPLACE INTO tags (id, asset_id, tag, session_id)
		VALUES ('t2', 'a1', 'cat', 's1')]] )

	local result = exec( rxTest, fixture, [[SELECT id FROM tags]] )
	rxTest:expectEqual( 1, #result.rows )
	rxTest:expectEqual( 't2', result.rows[ 1 ] )
	db:close()
end

--------------------------------------------------------------------------------

-- Regression (PR #6251 review): a uniqueConstraints entry that decodes from
-- JSON as an object rather than an array (e.g. {"0": [...]} instead of
-- [[...]]) must be rejected, not silently skipped by ipairs -- which would
-- quietly re-introduce the dedup/upsert bug the index fix above closes.
function WFDslOzWFRuntimeTest.rxTestUniqueConstraintNonArrayShapeRejected( rxTest )
	rxTest:setTimeLimit( 10 )
	local db = WFSQLiteDatabase( ':memory:', WFSQLiteDatabaseSchema( '1.0' ) )
	local badSchema = {
		tables = {
			tags = {
				columns = { id = 'string', asset_id = 'string' },
				primaryKey = 'id',
				uniqueConstraints = { objectShaped = { 'asset_id' } },
			},
		},
	}
	local ok, err = pcall( function()
		WFDslOzWFRuntime.makeBootstrappedDbFixture( db, badSchema )
	end )
	rxTest:expectTrue( not ok )
	rxTest:expectTrue( type( err ) == 'string'
		and err:find( 'looks like a JSON object' ) ~= nil )
	db:close()
end

--------------------------------------------------------------------------------

-- An empty uniqueConstraints (JSON [] or {} -- both decode to an empty Lua
-- table, indistinguishable) must still be accepted as "no constraints", not
-- rejected as malformed.
function WFDslOzWFRuntimeTest.rxTestUniqueConstraintEmptyArrayAccepted( rxTest )
	rxTest:setTimeLimit( 10 )
	local schema = {
		tables = {
			tags = {
				columns = { id = 'string' },
				primaryKey = 'id',
				uniqueConstraints = {},
			},
		},
	}
	local fixture, db = newFixture( schema )
	local result = exec( rxTest, fixture,
		[[INSERT INTO tags (id) VALUES ('t1')]] )
	rxTest:expectEqual( 'rowcount', result.kind )
	db:close()
end


--============================================================================--
-- LightKit shared scratch db (agent-runtime: plumbing for nimbus chatbot db
-- and websocket): lightKitBootstrapDb / lightKitResetScratchDb /
-- lightKitSerialize / lightKitDefaultSchema / lightKitExecute
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestLightKitDefaultSchemaHasExpectedTables( rxTest )
	rxTest:setTimeLimit( 10 )
	local schema = WFDslOzWFRuntime.lightKitDefaultSchema()
	rxTest:expectTrue( schema ~= nil and schema.tables ~= nil )
	rxTest:expectTrue( schema.tables.scratch ~= nil )
	rxTest:expectEqual( 'key', schema.tables.scratch.primaryKey )
	rxTest:expectTrue( schema.tables.asset_tags ~= nil )
	rxTest:expectEqual( 1, #schema.tables.asset_tags.uniqueConstraints )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbReturnsTableNames( rxTest )
	rxTest:setTimeLimit( 10 )
	local result = WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { foo = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 1, #result.tables )
	rxTest:expectEqual( 'foo', result.tables[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbRejectsSchemaWithoutTables( rxTest )
	rxTest:setTimeLimit( 10 )
	local ok, err = pcall( WFDslOzWFRuntime.lightKitBootstrapDb, {} )
	rxTest:expectTrue( not ok )
	rxTest:expectTrue( type( err ) == 'string'
		and err:find( 'schema.tables required' ) ~= nil )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbReplacesPriorScratchDb( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { a = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog,
		[[sql`INSERT INTO a (id) VALUES ('x')`]] ) )

	-- Re-bootstrapping with a different schema must close the prior scratch
	-- db outright, not merge alongside it -- table 'a' and its data are gone.
	-- force = true: without it, a second bootstrap call is a no-op (see
	-- rxTestLightKitBootstrapDbIsIdempotentWithoutForce).
	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { b = { columns = { id = 'string' }, primaryKey = 'id' } },
	}, true )

	local errMsg = firstError(
		WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT id FROM a`]] ) )
	rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'undeclared table' ) ~= nil,
		'expected table a to be gone after re-bootstrap, got: ' .. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

-- Sandbox gate (PR #6261 review): ATTACH/DETACH can reach sqlite databases
-- outside the :memory: scratch db, so they are rejected before reaching
-- db:exec. Every OTHER statement type (PRAGMA, VACUUM, CREATE/DROP, ...) is
-- allowed to run against the disposable scratch db. Serial because a regression
-- that failed to reject an ATTACH would run it against the shared scratch db.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRejectsAttachDetachSql_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local deniedForms = {
		[[ATTACH DATABASE ':memory:' AS x]],
		[[DETACH DATABASE x]],
	}
	for _, form in ipairs( deniedForms ) do
		local script = 'sql`' .. form .. '`'
		local errMsg = firstError(
			WFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )
		rxTest:expectTrue(
			errMsg ~= nil and errMsg:find( 'not permitted', 1, true ) ~= nil,
			'expected ATTACH/DETACH to be rejected: ' .. form
				.. ' -- got: ' .. tostring( errMsg ) )
	end

	-- A non-ATTACH/DETACH statement (a harmless read PRAGMA) is NOT rejected --
	-- the gate denies only ATTACH/DETACH, everything else runs.
	local pragmaErr = firstError( WFDslOzWFRuntime.lightKitExecute(
		wfCatalog, [[sql`PRAGMA user_version`]] ) )
	rxTest:expectTrue(
		pragmaErr == nil or pragmaErr:find( 'not permitted', 1, true ) == nil,
		'a non-ATTACH/DETACH statement must not be rejected, got: '
			.. tostring( pragmaErr ) )
end

--------------------------------------------------------------------------------

-- A quoted identifier in table position (`FROM "sqlite_master"`) must NOT slip
-- the schema allowlist: referencedTables replaces quoted-identifier runs with a
-- placeholder token so the guard still sees an (undeclared) table and rejects
-- it, rather than blanking it and letting SQLite resolve the real quoted name at
-- exec (PR #6261 review).
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRejectsQuotedIdentifierTableBypass( rxTest )
	rxTest:setTimeLimit( 10 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local errMsg = firstError( WFDslOzWFRuntime.lightKitExecute(
		wfCatalog, [[sql`SELECT name FROM "sqlite_master"`]] ) )
	rxTest:expectTrue(
		errMsg ~= nil and errMsg:find( 'undeclared table', 1, true ) ~= nil,
		'quoted-identifier table must be caught by the allowlist, got: '
			.. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

-- Regression for the bootstrap-ordering bug (PR #6251 review): if a
-- re-bootstrap fails partway through (e.g. a malformed schema), the
-- PREVIOUSLY bootstrapped scratch db must remain fully intact and usable,
-- not left half-swapped or pointing at a closed connection.
function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbFailureLeavesPriorScratchDbIntact( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { good = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog,
		[[sql`INSERT INTO good (id) VALUES ('x')`]] ) )

	-- A malformed schema (bad column identifier) must fail lightKitBootstrapDb
	-- without disturbing the already-bootstrapped 'good' table or its data.
	-- force = true: this must be a genuine re-bootstrap ATTEMPT (so the
	-- malformed schema actually gets validated), not the no-op default a
	-- second unforced call would otherwise be.
	local ok = pcall( WFDslOzWFRuntime.lightKitBootstrapDb, {
		tables = {
			bad = {
				columns = { [ 'id); DROP TABLE x;--' ] = 'string' },
				primaryKey = 'id',
			},
		},
	}, true )
	rxTest:expectTrue( not ok, 'expected the malformed schema to be rejected' )

	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute(
		wfCatalog, [[sql`SELECT id FROM good`]] ) )
	rxTest:expectEqual( 'x', result[ 1 ] )
end

--------------------------------------------------------------------------------

-- Regression for the atomic re-bootstrap fix (PR #6263 review): a re-bootstrap
-- that PASSES validateSchema but throws mid-DDL must not leave the schema
-- pointer advanced past a half-built db. validateSchema checks identifier SHAPE
-- only, so a uniqueConstraint on 'ghost_col' -- a valid identifier that is NOT a
-- declared column -- slips past it and fails at CREATE UNIQUE INDEX ("no such
-- column"). After that failure the scratch db must be reset, so a later
-- non-forced bootstrap re-bootstraps cleanly and never reports the failed
-- schema's tables.
function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbMidDdlFailureResetsScratchDb( rxTest )
	rxTest:setTimeLimit( 20 )

	-- A prior successful bootstrap, so the failing re-bootstrap has a real fixture
	-- it could (in the buggy ordering) leave behind alongside an advanced schema
	-- pointer.
	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { good = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	local badSchema = {
		tables = {
			bad = {
				columns = { id = 'string' },
				primaryKey = 'id',
				uniqueConstraints = { { 'ghost_col' } },
			},
		},
	}
	-- force = true so this is a genuine re-bootstrap attempt (the malformed schema
	-- actually reaches the DDL), not the no-op an unforced second call would be.
	local ok = pcall( WFDslOzWFRuntime.lightKitBootstrapDb, badSchema, true )
	rxTest:expectTrue( not ok,
		'expected the mid-DDL uniqueConstraint failure to propagate' )

	-- A subsequent non-forced bootstrap must re-bootstrap cleanly (the failed
	-- attempt reset the scratch db), reporting the NEW schema's tables -- never
	-- the failed schema's 'bad' table (which the pre-fix ordering would report,
	-- since it advanced the schema pointer before the throw).
	local result = WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { cleanC = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 1, #result.tables )
	rxTest:expectEqual( 'cleanC', result.tables[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitResetScratchDbClearsBootstrappedState( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { custom = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	WFDslOzWFRuntime.lightKitResetScratchDb()

	-- The dropped custom table must be gone...
	local errMsg = firstError(
		WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM custom`]] ) )
	rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'undeclared table' ) ~= nil,
		'expected custom to be gone after reset, got: ' .. tostring( errMsg ) )

	-- ...and the next lightKitExecute call must lazily re-seed the canonical
	-- default schema rather than staying db-less.
	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute(
		wfCatalog, [[sql`SELECT key FROM scratch`]] ) )
	rxTest:expectEqual( 0, #result )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitSerializeNilBecomesJsonNull( rxTest )
	rxTest:setTimeLimit( 10 )
	rxTest:expectEqual( 'null', WFDslOzWFRuntime.lightKitSerialize( nil ) )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitSerializeEmptyTableBecomesEmptyArray( rxTest )
	rxTest:setTimeLimit( 10 )
	rxTest:expectEqual( '[]', WFDslOzWFRuntime.lightKitSerialize( {} ) )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitSerializeNonEmptyTableBecomesPrettyJson( rxTest )
	rxTest:setTimeLimit( 10 )
	local json = WFDslOzWFRuntime.lightKitSerialize( { ok = true } )
	rxTest:expectTrue( json:find( '"ok"' ) ~= nil and json:find( 'true' ) ~= nil )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteAutoSeedsDefaultSchemaWhenNothingBootstrapped( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Nothing bootstrapped this scratch db (tearDown resets between tests),
	-- so 'scratch' -- a LIGHTKIT_DEFAULT_SCHEMA-only table -- must still work.
	-- This is the fix for the chat bot, which never bootstraps explicitly.
	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[
		sql`INSERT INTO scratch (key, value) VALUES ('foo', '"bar"')`
		sql`SELECT value FROM scratch WHERE key = 'foo'`
	]] ) )

	rxTest:expectEqual( 'bar', result[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteSharesScratchDbAcrossCalls( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Simulates two different LightKit consumers -- e.g. HTTP /execute and the
	-- in-app chat bot -- each calling lightKitExecute independently with no
	-- bootstrap between them. Both must see the SAME process-global scratch
	-- db (agent-runtime: plumbing for nimbus chatbot db and websocket), not a
	-- fresh one per call.
	rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog,
		[[sql`INSERT INTO scratch (key, value) VALUES ('shared-key', '"from-caller-one"')`]] ) )

	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog,
		[[sql`SELECT value FROM scratch WHERE key = 'shared-key'`]] ) )

	rxTest:expectEqual( 'from-caller-one', result[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteHonorsExplicitBootstrapOverDefault( rxTest )
	rxTest:setTimeLimit( 20 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { custom = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	-- lightKitExecute's lazy auto-seed must not clobber an explicit bootstrap
	-- that already ran.
	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[
		sql`INSERT INTO custom (id) VALUES ('x')`
		sql`SELECT id FROM custom`
	]] ) )
	rxTest:expectEqual( 'x', result[ 1 ] )

	-- The explicit bootstrap replaced the fixture wholesale (not merged), so a
	-- default-schema-only table ('scratch') must no longer be reachable.
	local errMsg = firstError(
		WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM scratch`]] ) )
	rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'undeclared table' ) ~= nil,
		'expected scratch to be unreachable after an explicit custom bootstrap, got: '
				.. tostring( errMsg ) )
end


--============================================================================--
-- LightKit shared ML/ACR bridge (PR #6251 review): lightKitExecute must reuse
-- one WFDslOzClipBridge across calls for the same catalog, not build/tear one
-- down per script, and must rebuild it if the catalog changes.
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestLightKitExecuteSharesMlBridgeAcrossCallsForSameCatalog( rxTest )
	rxTest:setTimeLimit( 20 )

	-- WFDslOzWFRuntime requires WFDslOzClipBridge once at its own module-load
	-- time, so stubbing package.loaded['WFDslOzClipBridge'] only takes effect
	-- if WFDslOzWFRuntime itself is re-required afterward (same technique as
	-- rxTestCloseClosesMlBridgeAlongsideScratchDb above).
	local savedClipBridge = package.loaded[ 'WFDslOzClipBridge' ]
	local savedWFRuntime = package.loaded[ 'WFDslOzWFRuntime' ]

	local constructCount = 0
	package.loaded[ 'WFDslOzClipBridge' ] = {
		new = function()
			constructCount = constructCount + 1
			return {
				clip = function() return {} end,
				close = function() end,
			}
		end,
	}
	package.loaded[ 'WFDslOzWFRuntime' ] = nil

	local ok, err = pcall( function()
		local freshWFDslOzWFRuntime = require 'WFDslOzWFRuntime'
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

		rxTest:getFirstValue( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[42]] ) )
		rxTest:getFirstValue( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[42]] ) )

		freshWFDslOzWFRuntime.lightKitResetScratchDb()
	end )

	package.loaded[ 'WFDslOzClipBridge' ] = savedClipBridge
	package.loaded[ 'WFDslOzWFRuntime' ] = savedWFRuntime

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
	rxTest:expectEqual( 1, constructCount )
end

--------------------------------------------------------------------------------

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRebuildsMlBridgeWhenCatalogChanges( rxTest )
	rxTest:setTimeLimit( 20 )

	local savedClipBridge = package.loaded[ 'WFDslOzClipBridge' ]
	local savedWFRuntime = package.loaded[ 'WFDslOzWFRuntime' ]

	local constructCount = 0
	local closedCount = 0
	package.loaded[ 'WFDslOzClipBridge' ] = {
		new = function()
			constructCount = constructCount + 1
			return {
				clip = function() return {} end,
				close = function() closedCount = closedCount + 1 end,
			}
		end,
	}
	package.loaded[ 'WFDslOzWFRuntime' ] = nil

	local ok, err = pcall( function()
		local freshWFDslOzWFRuntime = require 'WFDslOzWFRuntime'
		local catalogOne = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local catalogTwo = WFCatMockCatalog.createFakeWFCatalog( rxTest )

		rxTest:getFirstValue( freshWFDslOzWFRuntime.lightKitExecute( catalogOne, [[42]] ) )
		-- A different catalog must rebuild the bridge, not reuse the stale one.
		rxTest:getFirstValue( freshWFDslOzWFRuntime.lightKitExecute( catalogTwo, [[42]] ) )

		freshWFDslOzWFRuntime.lightKitResetScratchDb()
	end )

	package.loaded[ 'WFDslOzClipBridge' ] = savedClipBridge
	package.loaded[ 'WFDslOzWFRuntime' ] = savedWFRuntime

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
	rxTest:expectEqual( 2, constructCount )
	-- The stale bridge (catalogOne) closes on rebuild; the current one
	-- (catalogTwo) closes via the final lightKitResetScratchDb().
	rxTest:expectEqual( 2, closedCount )
end


--============================================================================--
-- LightKit DSL failure logging / Dunamis shipping / LightKit.dslErrorLoggingEnabled
--============================================================================--


-- Runs fn against a fresh WFDslOzWFRuntime module built with WFAnalytics
-- stubbed out, so trackEvent calls can be captured without touching the real
-- Dunamis/analytics pipeline. Same re-require technique as
-- rxTestLightKitExecuteRebuildsMlBridgeWhenCatalogChanges above (module-level
-- requires are captured once at load time, so intercepting one means
-- re-requiring the whole module after stubbing its dependency).
--
-- optTrackEventImpl overrides the default recording stub (e.g. one that
-- throws, to test reportDslFailure's pcall protection) -- trackedEvents is
-- unused by fn in that case.
local function withStubbedWFAnalytics( fn, optTrackEventImpl )
	local savedWFAnalytics = package.loaded[ 'WFAnalytics' ]
	local savedWFRuntime = package.loaded[ 'WFDslOzWFRuntime' ]

	local trackedEvents = {}
	package.loaded[ 'WFAnalytics' ] = {
		trackEvent = optTrackEventImpl or function( detailTable )
			trackedEvents[ #trackedEvents + 1 ] = detailTable
		end,
		sanitizeForAnalytics = function( str ) return str end,
	}
	package.loaded[ 'WFDslOzWFRuntime' ] = nil

	local ok, err = pcall( function()
		local freshWFDslOzWFRuntime = require 'WFDslOzWFRuntime'
		fn( freshWFDslOzWFRuntime, trackedEvents )
	end )

	package.loaded[ 'WFAnalytics' ] = savedWFAnalytics
	package.loaded[ 'WFDslOzWFRuntime' ] = savedWFRuntime

	return ok, err
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRethrowsErrorUnchanged( rxTest )
	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- The new logging :catch must re-raise the SAME error, not alter or
	-- swallow it -- this is the exact assertion the pre-existing
	-- WFAgentHttpHandlersTest.rxTestExecuteReturns500OnDslError relies on one
	-- layer up (an 'undeclared table' eval error reaching the HTTP 500 body).
	local errMsg = firstError(
		WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
	rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'undeclared table' ) ~= nil,
		'expected an unchanged undeclared-table error, got: ' .. tostring( errMsg ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteSetupFailureSurfacesViaObservableNotSyncThrow( rxTest )
	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Force the pcall(WFDslOzWFRuntime.new, ...) branch inside lightKitExecute
	-- to fail. lightKitExecute looks up WFDslOzWFRuntime.new through the live
	-- module table at call time (not a local upvalue captured at load time),
	-- so swapping it here -- and restoring it immediately after
	-- lightKitExecute returns, since the swap is only needed for that one
	-- synchronous pcall -- works without the re-require technique
	-- withStubbedWFAnalytics needs for WFAnalytics.
	local savedNew = WFDslOzWFRuntime.new
	WFDslOzWFRuntime.new = function() error( 'boom: setup failure', 0 ) end

	-- A setup failure must surface via the returned Observable's onError, the
	-- same contract a parse/eval error uses -- NOT a synchronous throw out of
	-- lightKitExecute itself -- so every consumer's existing :catch (the
	-- HTTP/WebSocket /execute handlers included) observes it consistently.
	local ok, obsOrErr = pcall(
		WFDslOzWFRuntime.lightKitExecute, wfCatalog, [[sql`SELECT 1`]] )

	WFDslOzWFRuntime.new = savedNew

	rxTest:expectTrue( ok,
		'lightKitExecute must not throw synchronously on a setup failure' )

	local errMsg = firstError( obsOrErr )
	rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'boom: setup failure' ) ~= nil,
		'expected the setup error to surface via onError, got: ' .. tostring( errMsg ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteWorksWithTraceInstalledWhenDebugEnabled( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Regression test for the trace-callback perf fix: lightKitExecute now
	-- only installs a trace callback when the logger's debug channel is on
	-- (WFDslOzEvaluator's evalScript skips building the per-statement event
	-- table entirely when ctx.trace is nil, so an unconditionally-installed
	-- trace cost every execute regardless of whether anything was
	-- listening). Every OTHER test in this file exercises the default-off
	-- (no trace installed) path; this one forces debug on and confirms the
	-- conditional install -- and the trace callback itself -- still works
	-- when it IS wired up.
	local logger = WFLogger 'WFDslOzWFRuntime'
	logger:saveConfiguration()
	logger:setLevel( 'debug' )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local result = rxTest:getFirstValue(
		WFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 AS one`]] ) )

	logger:restoreConfiguration()

	rxTest:expectEqual( 1, result[ 1 ] )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteDoesNotShipToDunamisByDefault( rxTest )
	rxTest:setTimeLimit( 10 )

	-- LightKit.dslErrorLoggingEnabled is opt-in; tearDown resets it to nil, so this
	-- test runs with it unset (the default, off state) deliberately.
	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
		rxTest:expectEqual( 0, #trackedEvents )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsEvalErrorToDunamisWhenEnabled( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local script = [[sql`SELECT 1 FROM nope`]]
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'eval', event[ 'event.error_code' ] )
		rxTest:expectEqual( 'LightKit', event[ 'event.subcategory' ] )
		rxTest:expectEqual( 'DslError', event[ 'event.subtype' ] )
		-- content.dslScript now ships the redacted structural AST, not the raw
		-- script: the SQL text ('nope') must be scrubbed out and the SQL marker
		-- present, in a non-empty structural dump.
		local shippedScript = event[ 'content.dslScript' ]
		rxTest:expectTrue( type( shippedScript ) == 'string' and #shippedScript > 0,
			'expected a non-empty structural dslScript, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'nope', 1, true ) == nil,
			'raw SQL text must not appear in the shipped script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( '<sql redacted>', 1, true ) ~= nil,
			'expected the SQL redaction marker in the shipped script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue(
			event[ 'event.error_desc' ] ~= nil
				and event[ 'event.error_desc' ]:find( 'undeclared table' ) ~= nil,
			'expected event.error_desc to carry the underlying error message' )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsParseErrorToDunamisWhenEnabled( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- Unbalanced paren: a genuine parse error, not an eval-time one.
		local script = [[catalog.albums.$album.assets.asset(]]
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		rxTest:expectEqual( 'parse', trackedEvents[ 1 ][ 'event.error_code' ] )
		-- A script that fails to parse cannot be structurally anonymized, so the
		-- safe placeholder is shipped and the raw script text never leaks.
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]
		rxTest:expectEqual( '<unparseable DSL script omitted>', shippedScript )
		rxTest:expectTrue( shippedScript:find( 'catalog', 1, true ) == nil,
			'raw script text must not leak on a parse failure, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteDoesNotShipWhenCapabilityIsLiteralFalseString( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Regression test for the truthiness bug: WFCapabilities values are
	-- strings, so a capability literally set to the string 'false' must NOT
	-- enable Dunamis shipping (plain Lua truthiness would treat any non-nil
	-- string, including 'false', as ON).
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'false' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
		rxTest:expectEqual( 0, #trackedEvents )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

-- Serial: enables Dunamis shipping PROCESS-GLOBALLY via config (not the per-test
-- capability), which would otherwise let the "does not ship by default" test
-- observe a shipped event and fail. Running serially keeps the global-on window
-- to itself.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsWhenEnabledSolelyByConfig_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )

	-- WFConfiguration.LightKit.dslErrorLoggingEnabled == true is a standalone opt-in
	-- (the local-dev convenience path), independent of the WFCapabilities
	-- capability -- so shipping happens with ONLY the config flag set, no
	-- capability. The `LightKit = LightKit or {}` pin is required because
	-- WFConfiguration returns a fresh sub-table per access, so a bare nested write
	-- would not persist to the reader.
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslErrorLoggingEnabled = true

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
		rxTest:expectEqual( 1, #trackedEvents )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsSetupFailureWithSetupErrorCode( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- Force the pcall( WFDslOzWFRuntime.new, ... ) branch inside lightKitExecute
		-- to throw so the failure is a SETUP failure (before any script runs).
		-- lightKitExecute resolves .new through the live module table at call time,
		-- so swapping it on this fresh module is enough; the fresh module is
		-- discarded when withStubbedWFAnalytics restores package.loaded, so no
		-- restore is needed.
		freshWFDslOzWFRuntime.new = function() error( 'boom: setup failure', 0 ) end
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1`]] ) )

		rxTest:expectEqual( 1, #trackedEvents )
		rxTest:expectEqual( 'setup', trackedEvents[ 1 ][ 'event.error_code' ] )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRedactsRepeatedStringLiteralsConsistently( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local realId = 'a006e21c71244916a58138e72a74fc75'

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- The same entity id embedded twice as a value_string in an array
		-- literal (a NON-SQL path, since 'sql' SQL is now scrubbed wholesale). A
		-- trailing 'sql' against an undeclared table forces a real eval error so
		-- the failure is shipped. Both occurrences must redact to the SAME str#N
		-- token (referential structure preserved), and the real id must not
		-- appear anywhere in the structural dump.
		local script = string.format(
			'[ "%s", "%s" ]\nsql`SELECT 1 FROM nope`', realId, realId )
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( realId, 1, true ) == nil,
			'the real entity id must not appear in the shipped script, got: '
				.. tostring( shippedScript ) )

		local anonTokens = {}
		for tok in shippedScript:gmatch( 'str#(%d+)' ) do
			anonTokens[ #anonTokens + 1 ] = tok
		end
		rxTest:expectTrue( #anonTokens >= 2,
			'expected both repeated literals to redact to str#N tokens, got: '
				.. tostring( shippedScript ) )
		rxTest:expectEqual( anonTokens[ 1 ], anonTokens[ 2 ] )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRedactsStringLiteralInShippedAst( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- A user-data string literal (an album name) in a bare value statement
		-- must be redacted to a str#N token, never shipped verbatim. The trailing
		-- 'sql' against an undeclared table forces a real eval error so shipping
		-- happens.
		local script = '"My Private Album"\nsql`SELECT 1 FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'My Private Album', 1, true ) == nil,
			'the album name literal must not appear in the shipped script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#%d+' ) ~= nil,
			'expected the string literal to be replaced by a str#N token, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecutePreservesNumericLiteralInShippedAst( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- A numeric literal is schema/structural, not user data, so it is kept
		-- verbatim in the shipped structural dump (unlike string literals). A
		-- distinctive value makes a coincidental match implausible.
		local script = '918273\nsql`SELECT 1 FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( '918273', 1, true ) ~= nil,
			'expected the numeric literal to be preserved verbatim, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteScrubsSqlWholesaleInShippedAst( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- 'sql' SQL is scrubbed wholesale to a marker: none of the SQL text --
		-- table names, column names, keywords, or embedded string literals --
		-- may leak into the shipped structural dump.
		local script =
			[[sql`SELECT secret_column FROM nope WHERE note = 'sensitive-value'`]]
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( '<sql redacted>', 1, true ) ~= nil,
			'expected the SQL redaction marker, got: ' .. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'secret_column', 1, true ) == nil,
			'a SQL column name must not leak, got: ' .. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'sensitive-value', 1, true ) == nil,
			'an embedded SQL string literal must not leak, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'SELECT', 1, true ) == nil,
			'raw SQL keywords must not leak, got: ' .. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

-- Serial: this flips the PROCESS-GLOBAL LightKit.dslLoggingSanitize off, so a
-- concurrently-running shipping test would see it and ship raw data. Running it
-- serially keeps the global-off window to itself.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsUnsanitizedScriptWhenSanitizationDisabled_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Sanitization is opt-OUT (default on). A local developer can disable it via
	-- a config.lua `LightKit.dslLoggingSanitize = false` override to
	-- ship/inspect the REAL reconstructed script: string literals and SQL text
	-- stay intact, and no redaction tokens or SQL markers appear. (The opt-out
	-- is config.lua-only, never a production capability -- see
	-- isDslScriptSanitizationEnabled.) The `LightKit = LightKit or {}` pin is
	-- required because WFConfiguration returns a fresh sub-table per access, so a
	-- bare nested write would not persist to the reader.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = false

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- A real album name (a bare string literal) and real SQL (via sql against
		-- an undeclared table, which forces the eval error that triggers shipping).
		local script =
			'"My Private Album"\nsql`SELECT secret_column FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'My Private Album', 1, true ) ~= nil,
			'expected the real string literal with sanitization off, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'secret_column', 1, true ) ~= nil,
			'expected the real SQL text with sanitization off, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'SELECT', 1, true ) ~= nil,
			'expected the real SQL keyword with sanitization off, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#', 1, true ) == nil,
			'no redaction tokens expected with sanitization off, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( '<sql redacted>', 1, true ) == nil,
			'SQL must not be scrubbed with sanitization off, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

-- Serial: flips the PROCESS-GLOBAL LightKit.dslLoggingSanitize off (see the
-- unsanitized test above), so it must not overlap a concurrent shipping test.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteUnsanitizedScriptIsTokenEquivalentToOriginal_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )

	-- With sanitization OFF, content.dslScript is the SERIALIZER's reconstruction
	-- of the ORIGINAL script (parsed then re-emitted, with NO redaction), so it
	-- must be TOKEN-EQUIVALENT to what was submitted: the same lexer tokens (type
	-- + value), differing only in whitespace. This is the strong "the
	-- un-anonymized view faithfully reproduces the DSL" guarantee that the
	-- substring checks in the test above do not make -- and it exercises the real
	-- serializer round-trip through the production shipping path. The
	-- `LightKit = LightKit or {}` pin is required because WFConfiguration returns a
	-- fresh sub-table per access.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = false

	-- A parseable script exercising varied value node types -- string / number /
	-- array / object literals bound into named registers -- plus a trailing 'sql'
	-- against an undeclared table to force the eval error that ships the (whole,
	-- reconstructed) script.
	local script = table.concat( {
		'"my-album-name" > $album',
		'[ 1, 2, 3 ] > $nums',
		'{ subtype: "collection", count: 42 } > $meta',
		'sql`SELECT id FROM nope WHERE owner = $album`',
	}, '\n' )

	-- Reduce a script to its lexer token stream (type + value), dropping source
	-- positions so ONLY tokens and content are compared -- whitespace aside.
	local function tokenStream( src )
		local tokens, lexErr = WFDslOzLexer.tokenize( src )
		assert( lexErr == nil, 'lex error: ' .. tostring( lexErr ) )
		local out = {}
		for _, tok in ipairs( tokens ) do
			out[ #out + 1 ] = { type = tok.type, value = tok.value }
		end
		return out
	end

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]
		rxTest:expectTrue( type( shippedScript ) == 'string' and #shippedScript > 0,
			'expected a non-empty reconstructed script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue(
			KSTableUtils.deepEquals(
				tokenStream( script ), tokenStream( shippedScript ) ),
			'the unsanitized reconstruction must be token-equivalent to the '
				.. 'original.\noriginal:\n' .. script
				.. '\nreconstructed:\n' .. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteStaysSanitizedWhenSanitizeConfigNotFalse( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Only an explicit boolean false disables sanitization; any other value
	-- (here true) must keep it ON, so production never ships raw data by
	-- accident. This is the guard that makes the opt-out safe-by-default.
	-- (Setting true is harmless in parallel -- it never turns sanitization off
	-- for a concurrent test -- so this one need not be serial. The pin is still
	-- required so the write reaches the reader; see the disable test above.)
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = true

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local script =
			'"My Private Album"\nsql`SELECT secret_column FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'My Private Album', 1, true ) == nil,
			'a non-false sanitize value must still redact the album name, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'secret_column', 1, true ) == nil,
			'a non-false sanitize value must still scrub SQL, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#', 1, true ) ~= nil,
			'expected redaction tokens with sanitization on, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( '<sql redacted>', 1, true ) ~= nil,
			'expected the SQL redaction marker with sanitization on, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteStaysSanitizedWhenSanitizeConfigIsFalseString( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Only an explicit BOOLEAN false disables sanitization; the STRING 'false'
	-- (the config check is == false, a boolean comparison) must NOT, so a
	-- mis-typed config value can never accidentally ship raw user data. Setting a
	-- non-disabling value is harmless in parallel (it never turns sanitization off
	-- for a concurrent test), so this need not be serial. The pin is still
	-- required so the write reaches the reader; see the disable test below.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = 'false'

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local script = '"My Private Album"\nsql`SELECT 1 FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'My Private Album', 1, true ) == nil,
			'a string sanitize value must still redact the album name, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#', 1, true ) ~= nil,
			'expected redaction tokens with a non-boolean sanitize value, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

-- Serial: this flips the PROCESS-GLOBAL LightKit.dslLoggingSanitize off, so a
-- concurrently-running shipping test would see it and ship raw data. Running it
-- serially keeps the global-off window to itself.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsRawUnparseableScriptWhenSanitizationDisabled_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )

	-- With sanitization OFF (the config.lua-only opt-out), a script that fails to
	-- parse ships its RAW text rather than the '<unparseable DSL script omitted>'
	-- placeholder -- the local-dev inspect mode hides nothing, not even scripts
	-- that never parsed. The `LightKit = LightKit or {}` pin is required because
	-- WFConfiguration returns a fresh sub-table per access, so a bare nested write
	-- would not persist to the reader.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = false

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- An unterminated '(expr)' path root is a genuine parse error, so it
		-- reaches reportDslFailure with phase 'parse' and is equally unparseable
		-- inside anonymizeDslScript.
		local script = '("raw-unparseable-token"'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'parse', event[ 'event.error_code' ] )

		local shippedScript = event[ 'content.dslScript' ]
		rxTest:expectTrue(
			shippedScript:find( 'raw-unparseable-token', 1, true ) ~= nil,
			'with sanitization off, the raw unparseable script must ship verbatim, '
				.. 'got: ' .. tostring( shippedScript ) )
		rxTest:expectTrue(
			shippedScript ~= '<unparseable DSL script omitted>',
			'the placeholder must not be shipped with sanitization off, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRedactsObjectKeyInShippedAst( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- User data carried in an object KEY position, not a value: object keys
		-- are stored as BARE Lua strings on entry.key, which the generic AST
		-- recursion never reaches, so this key would ship raw without explicit
		-- key redaction. The trailing 'sql' against an undeclared table forces a
		-- real eval error so the failure is shipped.
		local script = '{ "user@example.com": 1 }\nsql`SELECT 1 FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'user@example.com', 1, true ) == nil,
			'a user-authored object key must not leak in the shipped script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#%d+' ) ~= nil,
			'expected the object key to be replaced by a str#N token, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRedactsNestedStringLiteralsInShippedAst( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- Two user-data string literals in nested positions the generic AST
		-- recursion must still reach: one inside a value_array, one as a
		-- value_object entry VALUE. Neither may ship verbatim; each must become a
		-- str#N token. The trailing 'sql' against an undeclared table forces the
		-- eval error that triggers shipping.
		local script =
			'{ a: [ "arr-secret" ], b: { key: "obj-secret" } }\nsql`SELECT 1 FROM nope`'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local shippedScript = trackedEvents[ 1 ][ 'content.dslScript' ]

		rxTest:expectTrue( shippedScript:find( 'arr-secret', 1, true ) == nil,
			'the array string literal must not leak, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'obj-secret', 1, true ) == nil,
			'the object-value string literal must not leak, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#%d+' ) ~= nil,
			'expected the nested literals redacted to str#N tokens, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteRedactsErrorDescQuotedTextWhenEnabled( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- A parse error whose offending lexeme is a user string: a `> catalog...`
		-- redirect sink requires an identifier in root position, so a quoted string
		-- there fails with 'expected path root identifier ... near
		-- "user@example.com"', which embeds the raw string in the message via
		-- errAt's %q. Under sanitize the quoted run must be redacted before it
		-- ships as event.error_desc.
		local script = 'null > "user@example.com"'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'parse', event[ 'event.error_code' ] )

		local errDesc = event[ 'event.error_desc' ]
		rxTest:expectTrue( type( errDesc ) == 'string',
			'expected an error_desc string, got: ' .. tostring( errDesc ) )
		rxTest:expectTrue( errDesc:find( 'user@example.com', 1, true ) == nil,
			'the quoted user string must not leak in error_desc, got: '
				.. tostring( errDesc ) )
		rxTest:expectTrue( errDesc:find( 'str#', 1, true ) ~= nil,
			'expected the quoted text redacted to a str#N token in error_desc, got: '
				.. tostring( errDesc ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

-- Serial: this flips the PROCESS-GLOBAL LightKit.dslLoggingSanitize off, so a
-- concurrently-running shipping test would see it and ship raw data. Running it
-- serially keeps the global-off window to itself.
function WFDslOzWFRuntimeTest.rxTestLightKitExecuteDoesNotRedactErrorDescWhenSanitizationDisabled_testSerially( rxTest )
	rxTest:setTimeLimit( 10 )

	-- The config.lua-only sanitization opt-out applies to error_desc too: with it
	-- off, the raw parse-error message -- including the quoted user string --
	-- ships verbatim, matching the local-dev inspect mode content.dslScript uses.
	-- The `LightKit = LightKit or {}` pin is required because WFConfiguration
	-- returns a fresh sub-table per access, so a bare nested write would not
	-- persist to the reader.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFConfiguration.LightKit = WFConfiguration.LightKit or {}
	WFConfiguration.LightKit.dslLoggingSanitize = false

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local script = 'null > "user@example.com"'
		firstError( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'parse', event[ 'event.error_code' ] )

		local errDesc = event[ 'event.error_desc' ]
		rxTest:expectTrue(
			errDesc ~= nil and errDesc:find( 'user@example.com', 1, true ) ~= nil,
			'with sanitization off, the raw error text must ship verbatim, got: '
				.. tostring( errDesc ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteSurvivesTrackEventThrowing( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		local errMsg = firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
		-- A throwing trackEvent must not replace the real DSL error --
		-- reportDslFailure pcall's the entire shipping step precisely so an
		-- analytics failure can never corrupt the primary error path.
		rxTest:expectTrue( errMsg ~= nil and errMsg:find( 'undeclared table' ) ~= nil,
			'expected the original DSL error, unreplaced by the trackEvent '
				.. 'failure, got: ' .. tostring( errMsg ) )
	end, function() error( 'Dunamis is down', 0 ) end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end


--============================================================================--
-- LightKit DSL per-execute timing telemetry / DslExecute event /
-- LightKit.dslExecuteLoggingEnabled
--============================================================================--


function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsDslExecuteOnSuccessWhenEnabled( rxTest )
	rxTest:setTimeLimit( 10 )

	WFCapabilities.setCapability( 'LightKit.dslExecuteLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		-- A SUCCESSFUL script (the trailing SELECT resolves) that also carries a
		-- bare string literal, so we confirm the shipped script is still
		-- anonymized on the success path.
		local script = '"My Album"\nsql`SELECT 1 AS one`'
		rxTest:getFirstValue( freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, script ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'DslExecute', event[ 'event.subtype' ] )
		rxTest:expectEqual( 'LightKit', event[ 'event.subcategory' ] )
		rxTest:expectEqual( 'ok', event[ 'event.status' ] )
		rxTest:expectEqual( 'info', event[ 'event.type' ] )
		rxTest:expectEqual( 'number', type( event[ 'event.duration_ms' ] ) )

		local shippedScript = event[ 'content.dslScript' ]
		rxTest:expectTrue( shippedScript:find( 'My Album', 1, true ) == nil,
			'the album name literal must not appear in the shipped script, got: '
				.. tostring( shippedScript ) )
		rxTest:expectTrue( shippedScript:find( 'str#%d+' ) ~= nil,
			'expected the string literal to be replaced by a str#N token, got: '
				.. tostring( shippedScript ) )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteFailureShipsBothDslErrorAndDslExecute( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Both gates on: a failure ships TWO events -- the failure DslError AND the
	-- per-execute DslExecute (status=error) -- through two independent gates.
	WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
	WFCapabilities.setCapability( 'LightKit.dslExecuteLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )

		rxTest:expectEqual( 2, #trackedEvents )
		-- Find each by subtype rather than assuming ship order.
		local dslError, dslExecute
		for _, event in ipairs( trackedEvents ) do
			if event[ 'event.subtype' ] == 'DslError' then dslError = event end
			if event[ 'event.subtype' ] == 'DslExecute' then dslExecute = event end
		end
		rxTest:expectTrue( dslError ~= nil, 'expected a DslError event to be shipped' )
		rxTest:expectTrue( dslExecute ~= nil, 'expected a DslExecute event to be shipped' )
		rxTest:expectEqual( 'error', dslExecute[ 'event.status' ] )
		rxTest:expectEqual( 'error', dslExecute[ 'event.type' ] )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteDoesNotShipDslExecuteWhenOnlyFailureShippingOn( rxTest )
	rxTest:setTimeLimit( 10 )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

		-- With NEITHER flag set, a successful execute ships nothing at all.
		rxTest:getFirstValue(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 AS one`]] ) )
		rxTest:expectEqual( 0, #trackedEvents )

		-- Turn ONLY failure shipping on (not the execute flag). A failing execute
		-- now ships exactly the DslError, and NO DslExecute -- the gates are
		-- separate.
		WFCapabilities.setCapability( 'LightKit.dslErrorLoggingEnabled', 'true' )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )
		rxTest:expectEqual( 1, #trackedEvents )
		rxTest:expectEqual( 'DslError', trackedEvents[ 1 ][ 'event.subtype' ] )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitExecuteShipsDslExecuteIndependentOfFailureShipping( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Execute logging on, failure shipping OFF: the failing script ships the
	-- per-execute DslExecute (status=error) but NOT the DslError -- the two gates
	-- are fully independent.
	WFCapabilities.setCapability( 'LightKit.dslExecuteLoggingEnabled', 'true' )

	local ok, err = withStubbedWFAnalytics( function( freshWFDslOzWFRuntime, trackedEvents )
		local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
		firstError(
			freshWFDslOzWFRuntime.lightKitExecute( wfCatalog, [[sql`SELECT 1 FROM nope`]] ) )

		rxTest:expectEqual( 1, #trackedEvents )
		local event = trackedEvents[ 1 ]
		rxTest:expectEqual( 'DslExecute', event[ 'event.subtype' ] )
		rxTest:expectEqual( 'error', event[ 'event.status' ] )
	end )

	rxTest:expectTrue( ok, 'unexpected error: ' .. tostring( err ) )
end

function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbIsIdempotentWithoutForce( rxTest )
	rxTest:setTimeLimit( 10 )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	-- No force: a second bootstrap call must be a no-op, leaving the FIRST
	-- schema's tables in place -- this is the fix for a caller (e.g. a polling
	-- WebSocket dbBootstrap RPC) that calls/re-calls this repeatedly without
	-- meaning to wipe the scratch db every time.
	local result = WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'first', result.tables[ 1 ] )
end

function WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbResetsWithForce( rxTest )
	rxTest:setTimeLimit( 10 )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	-- force = true: a caller that genuinely wants a fresh reset (e.g. a new
	-- test run) still gets one.
	local result = WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
	}, true )

	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'second', result.tables[ 1 ] )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzWFRuntimeTest', WFDslOzWFRuntimeTest )
