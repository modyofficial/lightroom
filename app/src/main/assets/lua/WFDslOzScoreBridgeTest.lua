--[[----------------------------------------------------------------------------

WFDslOzScoreBridgeTest.lua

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


-- Unit tests for WFDslOzScoreBridge, the ML bridge backing the `score`
-- operator (DSLScoreExt.md). Seeds real '.wfindex' / 'cullingScores.db'
-- sqlite fixtures next to a WFCatMockCatalog's doc store so the real scalar
-- read path (not just the graceful-degradation path) is exercised, mirroring
-- WFDslOzClipBridgeTest's approach for the sibling `clip` bridge.


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzScoreBridge = require 'WFDslOzScoreBridge'
local WFDslOzClipBridge  = require 'WFDslOzClipBridge'
local WFDslOzTestUtils   = require 'WFDslOzTestUtils'
local WFCatMockCatalog   = require 'WFCatMockCatalog'
local WFSQLiteDatabase   = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local rapidjson          = require 'rapidjson'


--============================================================================--

local WFDslOzScoreBridgeTest = {}

local ID_A = string.rep( 'a', 32 )
local ID_B = string.rep( 'b', 32 )


local newRealDocStorePath = WFDslOzTestUtils.newRealDocStorePath

-- Seeds a '.wfindex'-shaped db (assets: ozAssetId -> localId) and a
-- 'cullingScores.db'-shaped db with the three scalar-model tables
-- (Aesthetics, CleanupScores, CullingScore) next to docStorePath. entries:
-- array of { ozAssetId, localId }. Each entry may also carry any of the
-- scalar columns (overallScore, severe_blur_prob, eyeSharpnessScore, ...) to
-- seed a row in the matching table; a column left nil seeds no row in that
-- table for that asset (mirroring "never scored by that model").
local function seedScoreFixtures( docStorePath, entries )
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
		"CREATE TABLE Aesthetics( localAssetId INTEGER, overallScore REAL )"
	cullingDb:exec
		"CREATE TABLE CleanupScores( localAssetId INTEGER, severe_blur_prob REAL )"
	cullingDb:exec
		"CREATE TABLE CullingScore( localAssetId INTEGER, eyeSharpnessScore REAL )"
	for _, e in ipairs( entries ) do
		if e.overallScore ~= nil then
			cullingDb:exec(
				"INSERT INTO Aesthetics( localAssetId, overallScore ) VALUES ( ?, ? )",
				e.localId, e.overallScore )
		end
		if e.severe_blur_prob ~= nil then
			cullingDb:exec(
				"INSERT INTO CleanupScores( localAssetId, severe_blur_prob ) "
						.. "VALUES ( ?, ? )",
				e.localId, e.severe_blur_prob )
		end
		if e.eyeSharpnessScore ~= nil then
			cullingDb:exec(
				"INSERT INTO CullingScore( localAssetId, eyeSharpnessScore ) "
						.. "VALUES ( ?, ? )",
				e.localId, e.eyeSharpnessScore )
		end
	end
	cullingDb:close()
	cullingDb = nil

	-- See WFDslOzClipBridgeTest's seedEmbeddingFixtures for why this GC is
	-- needed before ensureDbs() reopens these same files read-only.
	collectgarbage()
	collectgarbage()
end


--============================================================================--
-- Graceful degradation (mirrors DSLSemanticExt.md Section 7 for `clip`): a missing
-- culling db/wfindex must never break the runtime -- every scalar or clip
-- request just scores null.
--============================================================================--


function WFDslOzScoreBridgeTest.rxTestScoreGracefulDegradationWithNoCullingDb( rxTest )
	rxTest:setTimeLimit( 10 )

	-- Default mock catalog: ':memory:N' docStore path, so no real
	-- '.wfindex'/'cullingScores.db' can exist at the derived paths.
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'severe_blur' },
	}

	rxTest:expectEqual( 1, #scores )
	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )

	bridge:close()
end


--============================================================================--
-- Scalar models: real reads via seeded '.wfindex' / 'cullingScores.db'.
--============================================================================--


function WFDslOzScoreBridgeTest.rxTestScoreScalarModelReadsFromCullingScoresDb( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, overallScore = 0.42 },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'aesthetic_overall' },
	}

	rxTest:expectEqual( 1, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.42 ) < 0.0001,
		'expected 0.42, got: ' .. tostring( scores[ 1 ] ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreEyeSharpnessNegativeSentinelScoresNull( rxTest )
	-- eye_sharpness carries a -1 "no face detected" sentinel that must map to
	-- null (unscoreable), never a literal -1 score.
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, eyeSharpnessScore = -1 },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'eye_sharpness' },
	}

	rxTest:expectEqual( rapidjson.null, scores[ 1 ] )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreEyeSharpnessNonNegativeReturnsValue( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, eyeSharpnessScore = 0.75 },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'eye_sharpness' },
	}

	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.75 ) < 0.0001,
		'expected 0.75, got: ' .. tostring( scores[ 1 ] ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreUnknownModelErrors( rxTest )
	rxTest:setTimeLimit( 10 )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local ok, err = pcall( function()
		return bridge:score{ { id = ID_A, model = 'not_a_real_model' } }
	end )

	rxTest:expectTrue( not ok )
	rxTest:expectTrue(
		string.find( tostring( err ), "not_a_real_model' - not registered", 1, true ) ~= nil,
		'expected an unknown-model error naming the bad model, got: ' .. tostring( err ) )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreRepeatedIdWithinModelGroupBothScored( rxTest )
	-- A map that generates parallel scoring rows can easily repeat the same
	-- (id, model) pair; every occurrence must still get the correct score
	-- (dedup before batchRead is a query-width optimization, not a
	-- correctness change to the result).
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, overallScore = 0.9 },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'aesthetic_overall' },
		{ id = ID_A, model = 'aesthetic_overall' },
	}

	rxTest:expectEqual( 2, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.9 ) < 0.0001 )
	rxTest:expectTrue( math.abs( scores[ 2 ] - 0.9 ) < 0.0001 )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreTwoScalarModelsShareIdResolution( rxTest )
	-- One score() call spanning two scalar models over the SAME asset set:
	-- each model gets its own batchRead, but both share the id->localAssetId
	-- resolution (the mapping is a property of the catalog, not the model).
	-- Exercised at the correctness level: both models must still resolve.
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1,
			overallScore = 0.5, severe_blur_prob = 0.1 },
	} )

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog )

	local scores = bridge:score{
		{ id = ID_A, model = 'aesthetic_overall' },
		{ id = ID_A, model = 'severe_blur' },
	}

	rxTest:expectEqual( 2, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.5 ) < 0.0001,
		'expected aesthetic_overall 0.5, got: ' .. tostring( scores[ 1 ] ) )
	rxTest:expectTrue( math.abs( scores[ 2 ] - 0.1 ) < 0.0001,
		'expected severe_blur 0.1, got: ' .. tostring( scores[ 2 ] ) )

	bridge:close()
end


--============================================================================--
-- `clip` model: delegates to a supplied WFDslOzClipBridge rather than the
-- default scalar cullingScores.db/wfindex path.
--============================================================================--


-- A minimal clip-bridge stub: records every (ids, ref) call it receives and
-- returns a fixed score per id (index-aligned), so tests can assert on
-- grouping/call shape without a real embedding pipeline.
local function stubClipBridge( scoreForId )
	local calls = {}
	local closed = false
	return {
		calls = calls,
		isClosed = function() return closed end,
		clip = function( _, ids, ref )
			calls[ #calls + 1 ] = { ids = ids, ref = ref }
			local out = {}
			for i, id in ipairs( ids ) do
				out[ i ] = scoreForId[ id ] or rapidjson.null
			end
			return out
		end,
		close = function() closed = true end,
	}
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreClipModelDelegatesToClipBridge( rxTest )
	rxTest:setTimeLimit( 10 )

	local clip = stubClipBridge{ [ ID_A ] = 0.8 }
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzScoreBridge.new( catalog, { clipBridge = clip } )

	local scores = bridge:score{
		{ id = ID_A, model = 'clip', params = { ref = 'a query' } },
	}

	rxTest:expectEqual( 1, #scores )
	rxTest:expectEqual( 0.8, scores[ 1 ] )
	rxTest:expectEqual( 1, #clip.calls )
	rxTest:expectEqual( 'a query', clip.calls[ 1 ].ref )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreClipGroupSharesQueryPerRef( rxTest )
	-- Requests that share the SAME ref are sub-grouped so the query vector is
	-- embedded once; requests with a DIFFERENT ref get their own clip() call.
	-- Results must stay aligned to the original request order regardless.
	rxTest:setTimeLimit( 10 )

	local clip = stubClipBridge{ [ ID_A ] = 0.1, [ ID_B ] = 0.2 }
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzScoreBridge.new( catalog, { clipBridge = clip } )

	local scores = bridge:score{
		{ id = ID_A, model = 'clip', params = { ref = 'shared query' } },
		{ id = ID_B, model = 'clip', params = { ref = 'other query' } },
		{ id = ID_B, model = 'clip', params = { ref = 'shared query' } },
	}

	rxTest:expectEqual( 3, #scores )
	rxTest:expectEqual( 0.1, scores[ 1 ] )
	rxTest:expectEqual( 0.2, scores[ 2 ] )
	rxTest:expectEqual( 0.2, scores[ 3 ] )

	-- Two distinct refs -> two clip() calls, not three.
	rxTest:expectEqual( 2, #clip.calls )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreMixedClipAndScalarModelsInOneCall( rxTest )
	rxTest:setTimeLimit( 10 )

	local docStorePath = newRealDocStorePath()
	seedScoreFixtures( docStorePath, {
		{ ozAssetId = ID_A, localId = 1, overallScore = 0.3 },
	} )

	local clip = stubClipBridge{ [ ID_B ] = 0.6 }
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, docStorePath )
	local bridge = WFDslOzScoreBridge.new( catalog, { clipBridge = clip } )

	local scores = bridge:score{
		{ id = ID_A, model = 'aesthetic_overall' },
		{ id = ID_B, model = 'clip', params = { ref = 'q' } },
	}

	rxTest:expectEqual( 2, #scores )
	rxTest:expectTrue( math.abs( scores[ 1 ] - 0.3 ) < 0.0001,
		'expected aesthetic_overall 0.3, got: ' .. tostring( scores[ 1 ] ) )
	rxTest:expectEqual( 0.6, scores[ 2 ] )

	bridge:close()
end

--------------------------------------------------------------------------------

function WFDslOzScoreBridgeTest.rxTestScoreCloseDoesNotCloseClipBridge( rxTest )
	-- The clip bridge is owned by the runtime (shared with the `clip`
	-- capability), so WFDslOzScoreBridge must not close it.
	rxTest:setTimeLimit( 10 )

	local clip = stubClipBridge{}
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local bridge = WFDslOzScoreBridge.new( catalog, { clipBridge = clip } )

	bridge:close()

	rxTest:expectTrue( not clip.isClosed(),
		'WFDslOzScoreBridge:close() must not close the supplied clip bridge' )
end


--============================================================================--

return WFRxTestCase.wrapSuite( 'WFDslOzScoreBridgeTest', WFDslOzScoreBridgeTest )
