--[[----------------------------------------------------------------------------

NmbConnectorsTest.lua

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

------------------------------------------------------------------------------]]

local WFRxTestCase = require 'WFRxTestCase'
local WFPlatformInfo = require 'WFPlatformInfo'

-- NmbConnectors is desktop (Lightroom Classic/Nimbus) only.

if not WFPlatformInfo.isDesktop then
	return {}
end

local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local NmbConnectors = require 'NmbConnectors'

local derefOpt = KSTableUtils.derefOpt

--------------------------------------------------------------------------------

local NmbConnectorsTest = {}

--------------------------------------------------------------------------------

-- WF-2939: the project-album name bypasses maybeMakeAlbumNameValid and is
-- written verbatim into the synced project album document, so control
-- characters must be stripped from it before it enters the sync payload. The
-- serviceId is a service-provided opaque identifier (not user free-text), so it
-- is written through unchanged.

function NmbConnectorsTest.rxTestCreateConnectionSanitizesName( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId )

	local serviceId = "FlickrConnector"

	local rawProjectName = "My\1Project\127"
	local expectedProjectName = "MyProject"

	local result = rxTest:getFirstValue(
		NmbConnectors.createConnectionFromPhotos( wfCatalog, serviceId, { assetId }, rawProjectName ) )

	local projectAlbumDoc = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( result.projectAlbumId ) )

	-- The user-supplied project name is sanitized.
	rxTest:expectEqual( expectedProjectName, projectAlbumDoc.name )

	-- The opaque serviceId is written through unchanged.
	rxTest:expectEqual( serviceId,
		derefOpt( projectAlbumDoc, 'publishInfo', 'serviceId' ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'NmbConnectorsTest', NmbConnectorsTest )
