--[[----------------------------------------------------------------------------

WFUserFeedbackTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
___________________

Copyright 2024 Adobe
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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require 'KSPathUtils'

	-- WF.oz_client.managed_catalog
local WFUserFeedback = require 'WFUserFeedback'
local WFCatTestSession = require 'WFCatTestSession'

--------------------------------------------------------------------------------

--============================================================================--

local WFUserFeedbackTest = {}

--------------------------------------------------------------------------------

-- @mark Test Data Factory

--------------------------------------------------------------------------------

local WFUserFeedbackTestUtils = {}

--------------------------------------------------------------------------------

local function createMockWfUser( userId )
	return {
		userId = function() return userId end
	}
end

--------------------------------------------------------------------------------

function WFUserFeedbackTestUtils.createTestAssetDocument( assetId, optRevisionId )

	local revisionId = optRevisionId or KSIdGenerator.uuidInLowercaseHex()
	
	return {
		_id = assetId,
		_newRevId = revisionId,
		type = 'asset',
		subtype = 'image',
		captureDate = "2024-01-01T12:00:00Z",
		fileName = "test_image.jpg",
		
		importSource = {
			originalHeight = 3840,
			originalWidth = 5760,
			importedOnDevice = "Test Device",
			importTimestamp = "2024-01-01T12:00:00Z",
			contentType = "image/jpeg",
			sha256 = "abcdef1234567890abcdef1234567890abcdef1234567890abcdef1234567890",
			fileSize = 2048576,
			importedBy = KSIdGenerator.uuidInLowercaseHex(),
			fileName = "test_image.jpg"
		}
	}

end

--============================================================================--

-- @mark Real Oz Integration Tests (Nightly)

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestRealOzBasicFeedback_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local params = {
		rating = 1,
		feature = "ai-culling",
		categories = nil,
		optDescription = nil,
		optFeedbackId = KSIdGenerator.uuid(),
		optDeviceInfo = nil,
		optModelInfo = nil,
		opt640PreviewPath = nil,
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback( 
			catalog, nil, nil, params.rating, params.feature, 
			params.categories, params.optDescription, params.optFeedbackId, 
			params.optDeviceInfo, params.optModelInfo, params.opt640PreviewPath
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestRealOzFeedbackNonSyncedAsset_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )
	local testDir = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), 'assets' )

	local params = {
		rating = 1,
		feature = "ai-culling",
		categories = nil,
		optDescription = nil,
		optFeedbackId = KSIdGenerator.uuid(),
		optDeviceInfo = nil,
		optModelInfo = nil,
		opt640PreviewPath = KSPathUtils.child( testDir, 'small.DNG' ),
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback( 
			catalog, nil, nil, params.rating, params.feature, 
			params.categories, params.optDescription, params.optFeedbackId, 
			params.optDeviceInfo, params.optModelInfo, params.opt640PreviewPath
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTest_AI_Culling_NonSyncedAsset_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local testDir = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), 'assets' )

	local rendition640 = KSPathUtils.child( testDir, 'small.DNG' )

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling",
		categories = nil,
		description = nil,
		feedbackId = KSIdGenerator.uuid(),
		deviceInfo = nil,
		modelInfo = nil
	}

	local target = {
		type = "asset",
		files = {
			renditions = {
				[ '640' ] = {
					path = rendition640
				}
			}
		}
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback_v2( 
			catalog:ozUser(), target, feedbackInfo
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTest_AI_Culling_SyncedAsset_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling",
		categories = nil,
		description = nil,
		feedbackId = KSIdGenerator.uuid(),
		deviceInfo = nil,
		modelInfo = nil
	}

	local target = {
		type = "asset",
		id = KSIdGenerator.uuidInLowercaseHex(),
		catalogId = catalog:ozCatalogId(),
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback_v2( 
			catalog:ozUser(), target, feedbackInfo
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTest_Asset_MinimalTarget_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling",
		categories = nil,
		description = nil,
		feedbackId = KSIdGenerator.uuid(),
		deviceInfo = nil,
		modelInfo = nil
	}

	local target = {
		type = "asset"
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback_v2(
			catalog:ozUser(), target, feedbackInfo
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTest_Version_Feedback_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local feedbackInfo = {
		rating = 1,
		feature = "select-subject",
		categories = nil,
		description = nil,
		feedbackId = KSIdGenerator.uuid(),
		deviceInfo = nil,
		modelInfo = nil
	}

	local target = {
		type = "version",
		id = KSIdGenerator.uuidInLowercaseHex(),
		assetId = KSIdGenerator.uuidInLowercaseHex(),
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback_v2( 
			catalog:ozUser(), target, feedbackInfo
		)
	)

	rxTest:expectEqual( true, success )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.DISABLED_OZ_BUG_rxTestRealOzAssetFeedback_testNightly( rxTest )

	rxTest:setTimeLimit( 45 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	-- Create a test asset in the real catalog
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local versionId = KSIdGenerator.uuidInLowercaseHex()
	local assetDoc = WFUserFeedbackTestUtils.createTestAssetDocument( assetId )
	
	rxTest:waitFor(
		catalog:docStore():setDocValue( assetDoc )
	)

	local params = {
		rating = -1,
		feature = "advanced_feature", 
		categories = { "bug", "performance" },
		optDescription = "Test feedback description with detailed comments",
		optFeedbackId = "feedback_" .. KSIdGenerator.uuidInLowercaseHex(),
		optDeviceInfo = {
			deviceType = "desktop",
			os = "macOS",
			version = "14.0"
		},
		optModelInfo = {
			{
				id = "model_123",
				version = "1.0.0"
			}
		},
		opt640PreviewPath = nil,
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedback( 
			catalog, assetId, versionId, params.rating, params.feature, 
			params.categories, params.optDescription, params.optFeedbackId, 
			params.optDeviceInfo, params.optModelInfo, params.opt640PreviewPath
		)
	)

	rxTest:expectEqual( true, success )

end

--==============================================================================

-- @mark createFeedbackPayload Unit Tests

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_AssetMinimal( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )

	local target = {
		type = "asset"
	}

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling"
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify target.id was auto-generated
	rxTest:expectNotEqual( nil, target.id )

	-- Verify standard fields
	rxTest:expectEqual( "1", payload.protocol_version )
	rxTest:expectNotEqual( nil, payload.id )
	rxTest:expectNotEqual( nil, payload.ts )
	rxTest:expectEqual( "test-user-id", payload.created_by )
	rxTest:expectEqual( "ai-culling", payload.feature )
	rxTest:expectEqual( "1", payload.feature_version )
	rxTest:expectEqual( "simple", payload.type )
	rxTest:expectEqual( 1, payload.rating )

	-- Verify targets table is empty/nil for minimal assets
	rxTest:expectEqual( nil, payload.targets )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_AssetWithCatalogId( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )
	local assetId = "test-asset-id"
	local catalogId = "test-catalog-id"

	local target = {
		type = "asset",
		id = assetId,
		catalogId = catalogId
	}

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling"
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify href is constructed correctly
	local expectedHref = "/v2/catalogs/test-catalog-id/assets/test-asset-id"
	rxTest:expectEqual( expectedHref, payload.targets[ assetId ].href )
	rxTest:expectEqual( "asset", payload.targets[ assetId ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_AssetWithFiles( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )

	local target = {
		type = "asset",
		files = {
			renditions = {
				[ '640' ] = { path = "/some/path" }
			}
		}
	}

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling"
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify href is nil when files are present (even with catalogId)
	rxTest:expectEqual( nil, payload.targets[ target.id ].href )
	rxTest:expectEqual( "asset", payload.targets[ target.id ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_VersionTarget( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )
	local versionId = "test-version-id"
	local assetId = "test-asset-id"
	local catalogId = "test-catalog-id"

	local target = {
		type = "version",
		id = versionId,
		assetId = assetId,
		catalogId = catalogId
	}

	local feedbackInfo = {
		rating = -1,
		feature = "select-subject"
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify href is constructed correctly for version
	local expectedHref = "/v2/catalogs/test-catalog-id/assets/test-asset-id/versions/test-version-id"
	rxTest:expectEqual( expectedHref, payload.targets[ versionId ].href )
	rxTest:expectEqual( "version", payload.targets[ versionId ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_WithCategories( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )

	local target = {
		type = "asset"
	}

	local feedbackInfo = {
		rating = 1,
		feature = "ai-culling",
		categories = { "quality", "accuracy" }
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify categories are included
	rxTest:expectNotEqual( nil, payload.categories )
	rxTest:expectEqual( 2, #payload.categories )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayload_AllOptionalFields( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )

	local target = {
		type = "asset"
	}

	local feedbackInfo = {
		rating = 0,
		feature = "ai-culling",
		description = "Test description",
		feedbackId = "custom-feedback-id",
		device = { deviceType = "desktop", os = "macOS" },
		models = { { id = "model-1", version = "1.0" } },
		requestId = "test-request-id-123"
	}

	local payload = WFUserFeedback.createFeedbackPayload( mockUser, target, feedbackInfo )

	-- Verify optional fields are populated
	rxTest:expectEqual( "Test description", payload.description )
	rxTest:expectEqual( "custom-feedback-id", payload.feedback_id )
	rxTest:expectNotEqual( nil, payload.device )
	rxTest:expectEqual( "desktop", payload.device.deviceType )
	rxTest:expectNotEqual( nil, payload.models )
	rxTest:expectEqual( 1, #payload.models )
	rxTest:expectEqual( "test-request-id-123", payload.request_id )

end

--==============================================================================

-- @mark createFeedbackPayloadMultiTarget Unit Tests

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayloadMultiTarget_Versions( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )
	local catalogId = "test-catalog-id"

	local targets = {
		{
			type = "version",
			id = "version-1",
			assetId = "asset-1",
			catalogId = catalogId
		},
		{
			type = "version",
			id = "version-2",
			assetId = "asset-2",
			catalogId = catalogId
		},
		{
			type = "version",
			id = "version-3",
			assetId = "asset-3",
			catalogId = catalogId
		},
	}

	local feedbackInfo = {
		rating = -1,
		feature = "semantic-search",
		categories = { "fal-pos" }
	}

	local payload = WFUserFeedback.createFeedbackPayloadMultiTarget(
		mockUser, targets, feedbackInfo )

	rxTest:expectEqual( "1", payload.protocol_version )
	rxTest:expectNotEqual( nil, payload.id )
	rxTest:expectEqual( "test-user-id", payload.created_by )
	rxTest:expectEqual( "semantic-search", payload.feature )
	rxTest:expectEqual( -1, payload.rating )
	rxTest:expectNotEqual( nil, payload.categories )
	rxTest:expectEqual( 1, #payload.categories )

	rxTest:expectNotEqual( nil, payload.targets )
	rxTest:expectNotEqual( nil, payload.targets[ "version-1" ] )
	rxTest:expectNotEqual( nil, payload.targets[ "version-2" ] )
	rxTest:expectNotEqual( nil, payload.targets[ "version-3" ] )

	local expectedHref1 = "/v2/catalogs/test-catalog-id/assets/asset-1/versions/version-1"
	rxTest:expectEqual( expectedHref1, payload.targets[ "version-1" ].href )
	rxTest:expectEqual( "version", payload.targets[ "version-1" ].type )

	local expectedHref2 = "/v2/catalogs/test-catalog-id/assets/asset-2/versions/version-2"
	rxTest:expectEqual( expectedHref2, payload.targets[ "version-2" ].href )
	rxTest:expectEqual( "version", payload.targets[ "version-2" ].type )

	local expectedHref3 = "/v2/catalogs/test-catalog-id/assets/asset-3/versions/version-3"
	rxTest:expectEqual( expectedHref3, payload.targets[ "version-3" ].href )
	rxTest:expectEqual( "version", payload.targets[ "version-3" ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayloadMultiTarget_Assets( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )

	local targets = {
		{
			type = "asset",
			id = "asset-1",
			files = {
				renditions = {
					[ '640' ] = { path = "/path/to/rendition1.jpg" }
				}
			}
		},
		{
			type = "asset",
			id = "asset-2",
			files = {
				renditions = {
					[ '640' ] = { path = "/path/to/rendition2.jpg" }
				}
			}
		},
	}

	local feedbackInfo = {
		rating = -1,
		feature = "semantic-search"
	}

	local payload = WFUserFeedback.createFeedbackPayloadMultiTarget(
		mockUser, targets, feedbackInfo )

	rxTest:expectNotEqual( nil, payload.targets )
	rxTest:expectNotEqual( nil, payload.targets[ "asset-1" ] )
	rxTest:expectNotEqual( nil, payload.targets[ "asset-2" ] )

	rxTest:expectEqual( nil, payload.targets[ "asset-1" ].href )
	rxTest:expectEqual( "asset", payload.targets[ "asset-1" ].type )
	rxTest:expectEqual( nil, payload.targets[ "asset-2" ].href )
	rxTest:expectEqual( "asset", payload.targets[ "asset-2" ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTestCreateFeedbackPayloadMultiTarget_AssetsWithCatalogId( rxTest )

	local mockUser = createMockWfUser( "test-user-id" )
	local catalogId = "test-catalog-id"

	local targets = {
		{
			type = "asset",
			id = "asset-1",
			catalogId = catalogId
		},
		{
			type = "asset",
			id = "asset-2",
			catalogId = catalogId
		},
	}

	local feedbackInfo = {
		rating = -1,
		feature = "semantic-search"
	}

	local payload = WFUserFeedback.createFeedbackPayloadMultiTarget(
		mockUser, targets, feedbackInfo )

	rxTest:expectNotEqual( nil, payload.targets )

	local expectedHref1 = "/v2/catalogs/test-catalog-id/assets/asset-1"
	rxTest:expectEqual( expectedHref1, payload.targets[ "asset-1" ].href )
	rxTest:expectEqual( "asset", payload.targets[ "asset-1" ].type )

	local expectedHref2 = "/v2/catalogs/test-catalog-id/assets/asset-2"
	rxTest:expectEqual( expectedHref2, payload.targets[ "asset-2" ].href )
	rxTest:expectEqual( "asset", payload.targets[ "asset-2" ].type )

end

--------------------------------------------------------------------------------

function WFUserFeedbackTest.rxTest_SemanticSearch_MultiTarget_testNightly( rxTest )

	rxTest:setTimeLimit( 45 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local assetId1 = KSIdGenerator.uuidInLowercaseHex()
	local assetId2 = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor(
		catalog:docStore():setDocValue(
			WFUserFeedbackTestUtils.createTestAssetDocument( assetId1 ) ) )
	rxTest:waitFor(
		catalog:docStore():setDocValue(
			WFUserFeedbackTestUtils.createTestAssetDocument( assetId2 ) ) )

	local catalogId = catalog:ozCatalogId()
	local targets = {
		{
			type = "asset",
			id = assetId1,
			catalogId = catalogId,
		},
		{
			type = "asset",
			id = assetId2,
			catalogId = catalogId,
		},
	}

	local feedbackInfo = {
		rating = -1,
		feature = "semantic-search",
		categories = { "fal-pos" },
		description = "Multi-target feedback test",
		feedbackId = KSIdGenerator.uuid(),
	}

	local success = rxTest:getFirstValue(
		WFUserFeedback.postUserFeedbackMultiTarget(
			catalog:ozUser(), targets, feedbackInfo
		)
	)

	rxTest:expectEqual( true, success )

end

--==============================================================================

return WFRxTestCase.wrapSuite( 'WFUserFeedbackTest', WFUserFeedbackTest )