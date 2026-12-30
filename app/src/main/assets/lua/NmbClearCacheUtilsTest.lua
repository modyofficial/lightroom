--[[----------------------------------------------------------------------------

NmbClearCacheUtilsTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

local WFRxTestCase = require 'WFRxTestCase'
local WFPlatformInfo = require 'WFPlatformInfo'

-- This test is only valid on the Desktop platforms.

if not WFPlatformInfo.isDesktop then
	return {}
end

local NmbClearCacheUtils = require 'NmbClearCacheUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatVolumeAgent = require 'WFCatVolumeAgent'
local WFFileUtils = require 'WFFileUtils'

--------------------------------------------------------------------------------

local NmbClearCacheUtilsTest = {}

--------------------------------------------------------------------------------

--[[!
	\brief Test that clearCacheOnAllVolumes clears cache on all volume agents,
		including those on custom storage locations (NMB-22934).
--]]

function NmbClearCacheUtilsTest.rxTestClearCacheOnAllVolumes( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create a fake catalog with multiple volume agents

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local mainVolumeGuid = wfCatalog:fileSpec():catalogPathInfo().volumeGuid
	local customVolumeGuid = 'custom-volume-guid-for-originals'

	-- Create volume agents for both main and custom volumes

	local mainVolumePath = wfCatalog:fileSpec():catalogPath()
	local mainVolumeRootPath = WFFileUtils.removeVolumeFromPath( mainVolumePath )

	local mainVolumeAgent = WFCatVolumeAgent(
		wfCatalog, mainVolumeRootPath, mainVolumeGuid, nil, nil,
		{ keepAllOriginals = false, keepAllProxies = false },
		{ targetCacheSize = 1000, debugReactivePurge = true }
	)

	local customVolumeAgent = WFCatVolumeAgent(
		wfCatalog, mainVolumeRootPath, customVolumeGuid, nil, nil,
		{ keepAllOriginals = false, keepAllProxies = false },
		{ targetCacheSize = 1000, debugReactivePurge = true }
	)

	wfCatalog:addVolumeAgent( mainVolumeAgent )
	wfCatalog:addVolumeAgent( customVolumeAgent )

	rxTest:finally( function()
		mainVolumeAgent:close()
		customVolumeAgent:close()
	end )

	-- Call clearCacheOnAllVolumes and verify it completes successfully

	rxTest:expectSingleValue(
		NmbClearCacheUtils.clearCacheOnAllVolumes( wfCatalog ),
		true
	)

end

--------------------------------------------------------------------------------

--[[!
	\brief Test clearCacheOnAllVolumes with no volume agents (edge case).
--]]

function NmbClearCacheUtilsTest.rxTestClearCacheWithNoVolumes( rxTest )

	rxTest:setTimeLimit( 5 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Don't add any volume agents - test edge case

	-- Call clearCacheOnAllVolumes and verify it returns true immediately

	rxTest:expectSingleValue(
		NmbClearCacheUtils.clearCacheOnAllVolumes( wfCatalog ),
		true
	)

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'NmbClearCacheUtilsTest', NmbClearCacheUtilsTest )

