--[[----------------------------------------------------------------------------

WFCatSearchByTetherSessionTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]--

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local WFPlatformInfo = require 'WFPlatformInfo'

--==============================================================================

local WFCatSearchByTetherSessionTest = {}

if WFPlatformInfo.isDesktop then

local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils  = require 'KSTableUtils'

local WFCatMockCatalog    = require 'WFCatMockCatalog'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'

--------------------------------------------------------------------------------

local function createAssetWithSessionId( rxTest, wfCatalog, sessionId, optDocSubtype )

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	local assetDocValue = WFCatAssetTestUtils.createAssetDocument(
		rxTest, wfCatalog, assetId, { docSubtype = optDocSubtype or 'image' } )

	if sessionId then
		KSTableUtils.setNested( assetDocValue, sessionId, '_localOnly', 'tether', 'sessionId' )
	end

	rxTest:waitFor( wfCatalog:docStore():setDocValue( assetDocValue ) )

	return rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):pluck( '_localId' ) )

end

--------------------------------------------------------------------------------

local function queryTetherSession( rxTest, wfCatalog, sessionId )

	local rows = rxTest:getFirstValue(
		wfCatalog:indexStore():queryOnce {
			sql = [[SELECT docId FROM tetherSession WHERE sessionId = ? ORDER BY docId]],
			sessionId,
			quiesceUntilUpToDate = true,
		} )

	return rows

end

--------------------------------------------------------------------------------

function WFCatSearchByTetherSessionTest.rxTestImageAssetAppearsForMatchingSession( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetLocalId = createAssetWithSessionId( rxTest, wfCatalog, 42 )

	local rows = queryTetherSession( rxTest, wfCatalog, 42 )

	rxTest:expectTrue( #rows == 1, "Expected 1 row for sessionId 42" )
	rxTest:expectTrue( rows[ 1 ][ 1 ] == assetLocalId,
		"Expected docId to match asset local ID" )

end

--------------------------------------------------------------------------------

function WFCatSearchByTetherSessionTest.rxTestVideoAssetAppearsForMatchingSession( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetLocalId = createAssetWithSessionId( rxTest, wfCatalog, 99, 'video' )

	local rows = queryTetherSession( rxTest, wfCatalog, 99 )

	rxTest:expectTrue( #rows == 1, "Expected 1 row for video asset with sessionId 99" )
	rxTest:expectTrue( rows[ 1 ][ 1 ] == assetLocalId,
		"Expected docId to match video asset local ID" )

end

--------------------------------------------------------------------------------

function WFCatSearchByTetherSessionTest.rxTestAssetWithoutSessionIdDoesNotAppear( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	createAssetWithSessionId( rxTest, wfCatalog, nil )

	local rows = queryTetherSession( rxTest, wfCatalog, 42 )

	rxTest:expectTrue( #rows == 0, "Expected no rows for asset without sessionId" )

end

--------------------------------------------------------------------------------
-- Verifies hasOneRowPerDocument: only assets from the queried session appear,
-- not assets from a different session.

function WFCatSearchByTetherSessionTest.rxTestAssetsFromDifferentSessionsAreIsolated( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local session1LocalId = createAssetWithSessionId( rxTest, wfCatalog, 1001 )
	local session2LocalId = createAssetWithSessionId( rxTest, wfCatalog, 2002 )

	local rowsFor1001 = queryTetherSession( rxTest, wfCatalog, 1001 )
	local rowsFor2002 = queryTetherSession( rxTest, wfCatalog, 2002 )

	rxTest:expectTrue( #rowsFor1001 == 1, "Expected 1 row for session 1001" )
	rxTest:expectTrue( rowsFor1001[ 1 ][ 1 ] == session1LocalId,
		"Session 1001 row should belong to session1 asset" )

	rxTest:expectTrue( #rowsFor2002 == 1, "Expected 1 row for session 2002" )
	rxTest:expectTrue( rowsFor2002[ 1 ][ 1 ] == session2LocalId,
		"Session 2002 row should belong to session2 asset" )

end

--------------------------------------------------------------------------------
-- Verifies hasOneRowPerDocument row-removal: clearing the sessionId removes
-- the row so clearAllTetherSessions (which queries this table) will not return
-- stale assets after a restart.

function WFCatSearchByTetherSessionTest.rxTestRowRemovedWhenSessionIdCleared( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue = WFCatAssetTestUtils.createAssetDocument(
		rxTest, wfCatalog, assetId, {} )
	KSTableUtils.setNested( assetDocValue, 42, '_localOnly', 'tether', 'sessionId' )
	rxTest:waitFor( wfCatalog:docStore():setDocValue( assetDocValue ) )

	local assetLocalId = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):pluck( '_localId' ) )

	local rowsBefore = queryTetherSession( rxTest, wfCatalog, 42 )
	rxTest:expectTrue( #rowsBefore == 1,
		"Expected 1 row before clearing sessionId" )
	rxTest:expectTrue( rowsBefore[ 1 ][ 1 ] == assetLocalId,
		"Row should match the asset" )

	-- Clear the sessionId by setting it to false (WF overlay removal sentinel).
	local clearOverlay = {
		_id        = assetId,
		_localOnly = {
			tether = {
				sessionId = false,
			},
		},
	}
	rxTest:waitFor( wfCatalog:docStore():applyOverlay( clearOverlay ) )

	local rowsAfter = queryTetherSession( rxTest, wfCatalog, 42 )
	rxTest:expectTrue( #rowsAfter == 0,
		"Expected 0 rows after clearing sessionId" )

end

--==============================================================================

end -- WFPlatformInfo.isDesktop

return WFRxTestCase.wrapSuite(
	'WFCatSearchByTetherSessionTest', WFCatSearchByTetherSessionTest )
