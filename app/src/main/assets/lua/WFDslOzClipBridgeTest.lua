--[[----------------------------------------------------------------------------

WFDslOzClipBridgeTest.lua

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


-- Unit tests for WFDslOzClipBridge, the ML/ACR bridge backing the `clip`
-- operator (DSLSemanticExt.md 2-3). Seeds real '.wfindex' / 'cullingScores.db'
-- sqlite fixtures next to a WFCatMockCatalog's doc store so the real
-- embedding-lookup path (not just the graceful-degradation path) is exercised,
-- not just the evaluator-level mock used by WFDslOzEvaluatorTest.


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzClipBridge      = require 'WFDslOzClipBridge'
local WFDslOzTestUtils       = require 'WFDslOzTestUtils'
local WFCatMockCatalog       = require 'WFCatMockCatalog'
local WFSQLiteDatabase       = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local WFMsgPack              = require 'WFMsgPack'
local rapidjson              = require 'rapidjson'


--============================================================================--

local WFDslOzClipBridgeTest = {}

local ID_A = string.rep( 'a', 32 )
local ID_B = string.rep( 'b', 32 )
local ID_HIT = string.rep( 'c', 32 )
local ID_CULLING_MISS = string.rep( 'd', 32 )
local ID_NEVER_INDEXED = string.rep( 'e', 32 )
local ID_PROBE = string.rep( 'f', 32 )
local ID_ZERO = string.rep( '0', 32 )


local savedAgImageIO

-- CI STOPGAP [2026-07-21]: on Windows, resolving a not-yet-cached module name
-- walks WFLuaPackageLoaderWin.cpp's getResourceLocation(), which takes a
-- process-wide mutex and LoadLibrary()s every not-yet-loaded Lua-resource DLL
-- before giving up. AgImageIO isn't backed by any file in this repo, so the
-- FIRST real `require 'AgImageIO'` in the whole self-test process (triggered
-- by a text ref, below) has been observed to hang on Windows CI -- and since
-- that lookup holds the mutex for the duration, every later test's first use
-- of any new module cascades into the same hang. Pre-seed package.loaded so
-- require() hits Lua's own cache and never reaches the native loader. Must be
-- a TABLE, not `false`: Lua's `x ~= nil` is true for `false`, so the bridge's
-- `agImageIO.getTextEmbeddings` lookup would still run and error on indexing
-- a boolean. An empty table reproduces the exact same "no getTextEmbeddings"
-- degrade path the real absent-binding case takes, so test intent is
-- unchanged. This does not explain or fix the underlying Windows loader
-- hazard -- see PR discussion -- it only keeps these tests from tripping over
-- it while that is investigated separately.
function WFDslOzClipBridgeTest.setUpClass()
	savedAgImageIO = package.loaded[ 'AgImageIO' ]
	package.loaded[ 'AgImageIO' ] = {}
end

function WFDslOzClipBridgeTest.tearDownClass()
	package.loaded[ 'AgImageIO' ] = savedAgImageIO
end


local newRealDocStorePath = WFDslOzTestUtils.newRealDocStorePath

-- Seeds a '.wfindex'-shaped db (assets: ozAssetId -> localId) and a
-- 'cullingScores.db'-shaped db (SimilarityEmbeddings: localId -> packed
-- float vector) next to docStorePath. entries: array of
-- { ozAssetId, localId, embedding (optional; nil means "no culling row yet") }.
local function seedEmbeddingFixtures( docStorePath, entries )
	local wfindexPath, cullingPath =
		WFDslOzClipBridge.siblingPathsFor( docStorePath )
	local schema = WFSQLiteDatabaseSchema( '1.0' )

	local wfindexDb = WFSQLiteDatabase( wfindexPath, schema )
	wfindexDb:exec "CREATE TABLE assets( assetId TEXT, docId INTEGER )"
	for _, e in ipairs( entries ) do
		wfindexDb:exec( "INSERT INTO assets( assetId, docId ) VALUES ( ?, ? )",
			e.ozAssetId, e.localId )
	end
	wfindexDb:close()
	wfindexDb = nil

	local cullingDb = WFSQLiteDatabase( cullingPath, schema )
	cullingDb:exec
		"CREATE TABLE SimilarityEmbeddings( localAssetId INTEGER, data BLOB )"
	for _, e in ipairs( entries ) do
		if e.embedding ~= nil then
			cullingDb:exec(
				"INSERT INTO SimilarityEmbeddings( localAssetId, data ) "
						.. "VALUES ( ?, ? )",
				e.localId, WFMsgPack.pack( e.embedding ) )
		end
	end
	cullingDb:close()
	cullingDb = nil

	-- WFDslOzClipBridge.ensureDbs() reopens these same files read-only right
	-- after this returns. On Windows a just-closed connection can leave the
	-- OS file lock held until Lua finalizes any lingering prepared-statement
	-- userdata (see WFSQLiteReadOnlyDatabaseImpTest.lua's tearDown for the
	-- same close-then-touch-again hazard), so force that GC now.
	collectgarbage()
	collectgarbage()
end


--============================================================================--
-- Graceful degradation (DSLSemanticExt.md 7): a missing culling db/wfindex
-- must never break the runtime -- every image just scores null.
--============================================================================--


function WFDslOzClipBridgeTest.rxTestClipGracefulDegradationWithNoCullingDb( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Default mock catalog: ':memory:N' docStore path, so no real
	-- '.wfindex'/'cullingScores.db' can exist at the derived paths.
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzClipBridge.new( catalog )

	local scores = bridge:clip( { 'assetA' }, 'text query' )

	rxTest:expectEqual( 1, #scores )
	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )

	bridge:close()
end


--============================================================================--
-- Real embedding lookup via seeded '.wfindex' / 'cullingScores.db' fixtures
--============================================================================--


function WFDslOzClipBridgeTest.rxTestClipImageEmbeddingViaWfindexAndCullingDb( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	-- Self-similarity: ref is the same asset, so the centroid IS its own
	-- (normalized) embedding -- cosine of a vector with itself is ~1.0.
	local scores = bridge:clip( { ID_A }, ID_A )

	rxTest:expectEqual( 1, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 1.0 ) < 0.0001,
		'expected ~1.0 self-similarity, got: ' .. tostring( scores[ 1 ] ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipAssetObjectRefIsUnembeddable( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )
	local scores = bridge:clip( { ID_A }, { id = ID_A } )

	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )
	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipMultipleImagesAlignedInInputOrder( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
		{ ozAssetId = ID_B, localId = 2, embedding = { 0, 1, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	-- ref = asset-a's own embedding: asset-a should score ~1.0 (parallel),
	-- asset-b should score ~0.0 (orthogonal) -- and stay aligned to the
	-- REQUESTED order (b, a), not insertion/fixture order (a, b).
	local scores = bridge:clip( { ID_B, ID_A }, ID_A )

	rxTest:expectEqual( 2, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.0 ) < 0.0001,
		'expected asset-b (orthogonal) to score ~0.0, got: '
				.. tostring( scores[ 1 ] ) )
	rxTest:expectTrue( math.abs( scores[ 2 ] - 1.0 ) < 0.0001,
		'expected asset-a (parallel) to score ~1.0, got: '
				.. tostring( scores[ 2 ] ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipMissingEmbeddingForOneImageOnly( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
		-- asset-b IS in the wfindex (has a localId) but has no row in
		-- cullingScores.db yet -- e.g. never culled.
		{ ozAssetId = ID_B, localId = 2, embedding = nil },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	local scores = bridge:clip( { ID_A, ID_B }, ID_A )

	rxTest:expectEqual( 2, #scores )
	rxTest:expectTrue( scores[ 1 ] ~= rapidjson.null,
		'expected asset-a to have a real score' )
	rxTest:expectEqual( rapidjson.null, scores[ 2 ] )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipBatchPrefetchResolvesMixOfHitsAndMisses( rxTest )
	-- clip() batch-resolves every uncached id via two IN(...) passes rather
	-- than one query pair per id; exercise that with a mix in one call:
	-- a real hit, a wfindex hit with no culling row, and an id absent from
	-- the wfindex entirely.
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_HIT, localId = 1, embedding = { 1, 0, 0 } },
		{ ozAssetId = ID_CULLING_MISS, localId = 2, embedding = nil },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	local scores = bridge:clip(
		{ ID_HIT, ID_CULLING_MISS, ID_NEVER_INDEXED }, ID_HIT )

	rxTest:expectEqual( 3, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 1.0 ) < 0.0001,
		'expected asset-hit to self-match' )
	rxTest:expectEqual( rapidjson.null, scores[ 2 ] )
	rxTest:expectEqual( rapidjson.null, scores[ 3 ] )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipRefCentroidOfMultipleLeaves( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
		{ ozAssetId = ID_B, localId = 2, embedding = { 0, 1, 0 } },
		-- The probe: parallel to the (a+b) centroid direction (1,1,0).
		{ ozAssetId = ID_PROBE, localId = 3, embedding = { 1, 1, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	-- ref = { ID_A, ID_B }: each L2-normalized then averaged, giving a
	-- centroid parallel to (1,1,0) -- cosine( probe, centroid ) should be
	-- ~1.0, whereas cosine( probe, asset-a alone ) is only ~0.707.
	local centroidScores = bridge:clip(
		{ ID_PROBE }, { ID_A, ID_B } )
	local singleLeafScores = bridge:clip( { ID_PROBE }, ID_A )

	rxTest:expectTrue( centroidScores[ 1 ] > singleLeafScores[ 1 ],
		'expected the two-leaf centroid to align more closely with the probe '
				.. 'than a single leaf alone' )
	rxTest:expectTrue( math.abs( centroidScores[ 1 ] - 1.0 ) < 0.0001,
		'expected ~1.0 for the probe parallel to the centroid, got: '
				.. tostring( centroidScores[ 1 ] ) )

	bridge:close()
end


--============================================================================--
-- Text tower (a non-ID string ref leaf), reached through the lazily-required
-- AgImageIO binding -- not present in this repo, so the Mac self-test host
-- always exercises the graceful-degradation branch unless stubbed.
--============================================================================--


function WFDslOzClipBridgeTest.rxTestClipTextRefViaStubbedAgImageIO( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = 'asset-a', localId = 1, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	local saved = package.loaded[ 'AgImageIO' ]
	package.loaded[ 'AgImageIO' ] = {
		getTextEmbeddings = function( _ ) return { 1, 0, 0 } end,
	}

	local ok, scores = pcall( function()
		return bridge:clip( { 'asset-a' }, 'a parallel query' )
	end )

	package.loaded[ 'AgImageIO' ] = saved

	rxTest:expectTrue( ok, 'clip should not error: ' .. tostring( scores ) )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 1.0 ) < 0.0001,
		'expected the stubbed text embedding to align with asset-a, got: '
				.. tostring( scores[ 1 ] ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipTextRefWithoutAgImageIoDegradesToNull( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = 'asset-a', localId = 1, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	-- No AgImageIO binding available in this test host: a purely-text ref
	-- must degrade to a null score, not error.
	local scores = bridge:clip( { 'asset-a' }, 'unreachable text query' )

	rxTest:expectEqual( 1, #scores )
	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )

	bridge:close()
end


--============================================================================--
-- Native vector-math edge cases (WFVectorUtils.cosineSimilarity throws on a
-- zero-norm vector -- a degenerate embedding must still score null rather
-- than erroring the whole clip() call)
--============================================================================--


function WFDslOzClipBridgeTest.rxTestClipZeroNormEmbeddingDegradesToNullInsteadOfErroring( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		-- An all-zero embedding: WFVectorUtils.cosineSimilarity throws
		-- "division by zero" for this natively.
		{ ozAssetId = ID_ZERO, localId = 1, embedding = { 0, 0, 0 } },
		{ ozAssetId = ID_A, localId = 2, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	local ok, scores = pcall( function()
		return bridge:clip( { ID_ZERO, ID_A }, ID_A )
	end )

	rxTest:expectTrue( ok, 'clip() must not throw for a zero-norm embedding: '
		.. tostring( scores ) )
	rxTest:expectEqual( 2, #scores )
	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )
	rxTest:expectTrue( math.abs( scores[ 2 ] - 1.0 ) < 0.0001 )

	bridge:close()
end


--============================================================================--
-- Caching + lifecycle
--============================================================================--


function WFDslOzClipBridgeTest.rxTestClipCachesEmbeddingLookups( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedEmbeddingFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, embedding = { 1, 0, 0 } },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzClipBridge.new( catalog )

	local first = bridge:clip( { ID_A }, ID_A )
	rxTest:expectTrue( math.abs( first[ 1 ] - 1.0 ) < 0.0001 )

	-- Overwrite the embedding on disk to an orthogonal vector. If the second
	-- clip() call re-queried the db, self-similarity would now read ~0.0
	-- instead of ~1.0 -- a cache hit must keep returning the ORIGINAL value.
	local _, cullingPath = WFDslOzClipBridge.siblingPathsFor( docStorePath )
	local rewriteDb = WFSQLiteDatabase( cullingPath, WFSQLiteDatabaseSchema( '1.0' ) )
	rewriteDb:exec(
		"UPDATE SimilarityEmbeddings SET data = ? WHERE localAssetId = ?",
		WFMsgPack.pack( { 0, 1, 0 } ), 1 )
	rewriteDb:close()

	local second = bridge:clip( { ID_A }, ID_A )

	rxTest:expectEqual( first[ 1 ], second[ 1 ] )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzClipBridgeTest.rxTestClipCloseIsSafeBeforeAnyLookup( rxTest )
	-- ensureDbs() is never triggered since clip() was never called; close()
	-- must still be a no-op, not error on nil db handles.
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzClipBridge.new( catalog )

	local ok = pcall( function() bridge:close() end )
	rxTest:expectTrue( ok, 'close() before any lookup should not error' )
end


--============================================================================--

return WFRxTestCase.wrapSuite( 'WFDslOzClipBridgeTest', WFDslOzClipBridgeTest )
