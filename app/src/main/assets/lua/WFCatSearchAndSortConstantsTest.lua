--[[----------------------------------------------------------------------------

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

-------------------------------------------------------------------------------]]

local WFRxTestCase = require 'WFRxTestCase'
local WFCatSearchAndSortConstants = require 'WFCatSearchAndSortConstants'
local WFCapabilities = require 'WFCapabilities'

--------------------------------------------------------------------------------

local WFCatSearchAndSortConstantsTest = {}

--------------------------------------------------------------------------------

local function cleanupState()

	-- Reset state between tests
	
	WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	WFCapabilities.setCapability( "useUSSV3", nil )

end

--------------------------------------------------------------------------------

function WFCatSearchAndSortConstantsTest.rxTestSetCanUseUSSV3_True_testSerially( rxTest )

	rxTest:finally( cleanupState )

	-- Test setting USS v3 enabled requires both capability and migration flag
	
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )
	WFCapabilities.setCapability( "useUSSV3", "true" )
	
	-- Verify getSearchUrl returns v3 URL (test with isStage = false)

	local url, isV3 = WFCatSearchAndSortConstants.getSearchUrl( false )
	rxTest:expectEqual( true, isV3 )
	rxTest:expectTrue( url ~= nil )

end

--------------------------------------------------------------------------------

function WFCatSearchAndSortConstantsTest.rxTestSetCanUseUSSV3_False_testSerially( rxTest )

	rxTest:finally( cleanupState )

	-- Test setting USS v3 enabled to false

	WFCatSearchAndSortConstants.setCanUseUSSV3( false )

	-- Verify getSearchUrl returns v2 URL (test with isStage = false)

	local url, isV3 = WFCatSearchAndSortConstants.getSearchUrl( false )
	rxTest:expectEqual( false, isV3 )
	rxTest:expectTrue( url ~= nil )

end

--------------------------------------------------------------------------------

function WFCatSearchAndSortConstantsTest.rxTestSetCanUseUSSV3_MigrationTrueCapabilityFalse_testSerially( rxTest )

	rxTest:finally( cleanupState )

	-- Test migration complete but capability disabled

	WFCatSearchAndSortConstants.setCanUseUSSV3( true )
	WFCapabilities.setCapability( "useUSSV3", "false" )

	-- Verify getSearchUrl returns v2 URL (capability overrides, test with isStage = false)

	local url, isV3 = WFCatSearchAndSortConstants.getSearchUrl( false )
	rxTest:expectEqual( false, isV3 )
	rxTest:expectTrue( url ~= nil )

end

--------------------------------------------------------------------------------

function WFCatSearchAndSortConstantsTest.rxTestSetCanUseUSSV3_MigrationFalseCapabilityTrue_testSerially( rxTest )

	rxTest:finally( cleanupState )

	-- Test capability enabled but migration not complete

	WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	WFCapabilities.setCapability( "useUSSV3", "true" )

	-- Verify getSearchUrl returns v2 URL (migration not complete, test with isStage = false)

	local url, isV3 = WFCatSearchAndSortConstants.getSearchUrl( false )
	rxTest:expectEqual( false, isV3 )
	rxTest:expectTrue( url ~= nil )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchAndSortConstantsTest', WFCatSearchAndSortConstantsTest )
