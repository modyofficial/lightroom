--[[----------------------------------------------------------------------------

WFDslOzTestUtils.lua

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


-- Shared helpers for dsloz test files. Not a test file itself -- see
-- WFDslOzClipBridgeTest.lua / WFDslOzWFRuntimeTest.lua for usage.


local KSPathUtils   = require 'KSPathUtils'
local WFFileUtils   = require 'WFFileUtils'
local KSIdGenerator = require 'KSIdGenerator'


local WFDslOzTestUtils = {}


-- A real, file-backed docStorePath in a fresh temp directory. WFDslOzClipBridge
-- derives sibling '.wfindex' / 'cullingScores.db' paths from
-- catalog:docStore():path() via string manipulation, which only makes sense
-- against a real file -- WFCatMockCatalog.createFakeWFCatalog's default
-- ':memory:N' docStore path is not one.
function WFDslOzTestUtils.newRealDocStorePath()
	local tempDir = KSPathUtils.child(
		KSPathUtils.getStandardFilePath( 'temp' ),
		KSIdGenerator.uuidInLowercaseHex() )
	WFFileUtils.mkdir( tempDir )
	return KSPathUtils.child( tempDir, 'catalog.wf' )
end


--============================================================================--

return WFDslOzTestUtils
