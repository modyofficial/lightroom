--[[----------------------------------------------------------------------------

LrmLibraryReviewModelImpTest.lua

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

if WFPlatformInfo.isDesktop then
	return {}
end

local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'
local LrmCatalogTestHelper = require 'LrmCatalogTestHelper'
local LrmLibraryReviewModelImp = require 'LrmLibraryReviewModelImp'

--------------------------------------------------------------------------------

local derefOpt = KSTableUtils.derefOpt

--------------------------------------------------------------------------------

local LrmLibraryReviewModelImpTest = {}

--------------------------------------------------------------------------------

local function createAsset( rxTest, catalog )

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( catalog:docStore():applyOverlay {
		type = 'asset',
		subtype = 'image',
		_id = assetId,
		importSource = {
			originalWidth = 100,
			originalHeight = 100,
		},
	} )

	return assetId

end

--------------------------------------------------------------------------------

-- WF-2939: Asset title is a single-line field and caption maps to a
-- multi-line field. setAssetMetadata must strip control characters from the
-- title (all controls) and caption (all controls except tab/newline) before
-- writing xmp.dc.title and xmp.dc.description.

function LrmLibraryReviewModelImpTest.rxTestSetAssetMetadataSanitizesTitleAndCaption( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = LrmCatalogTestHelper.makeCatalogService( rxTest )

	rxTest:finally( function()
		catalog:close()
	end )

	local fakeModel = {
		catalog = catalog,
	}

	local assetId = createAsset( rxTest, catalog )

	local rawTitle = "ti\1tle"
	local expectedTitle = "title"

	local rawCaption = "line1\1\r\nline2\ttab"
	local expectedCaption = "line1\nline2\ttab"

	local optCopyright = nil
	local optRating = nil
	local optFlagStatus = nil

	rxTest:waitFor(
		LrmLibraryReviewModelImp.setAssetMetadata(
			fakeModel, { assetId }, rawTitle, rawCaption, optCopyright, optRating, optFlagStatus ).value )

	rxTest:expectEqual( expectedTitle,
		rxTest:getFirstValue( catalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'title' )
			end ) ) )

	rxTest:expectEqual( expectedCaption,
		rxTest:getFirstValue( catalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'description' )
			end ) ) )

end

--------------------------------------------------------------------------------

-- WF-2940: setAssetMetadata truncates the asset title (xmp.dc.title) to 1024
-- code points and the caption (xmp.dc.description) to 5000, after control
-- characters are stripped. Length is counted in Unicode code points, so an
-- emoji (4 bytes) counts as one; asserting the persisted value equals exactly
-- cap emoji confirms the code-point count.

function LrmLibraryReviewModelImpTest.rxTestSetAssetMetadataTruncatesTitleAndCaption( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = LrmCatalogTestHelper.makeCatalogService( rxTest )

	rxTest:finally( function()
		catalog:close()
	end )

	local fakeModel = {
		catalog = catalog,
	}

	local assetId = createAsset( rxTest, catalog )

	local maxTitleCodePoints = 1024
	local maxCaptionCodePoints = 5000

	local emoji = '\240\159\152\128'
	local rawTitle = string.rep( emoji, maxTitleCodePoints + 10 )
	local rawCaption = string.rep( emoji, maxCaptionCodePoints + 10 )

	local optCopyright = nil
	local optRating = nil
	local optFlagStatus = nil

	rxTest:waitFor(
		LrmLibraryReviewModelImp.setAssetMetadata(
			fakeModel, { assetId }, rawTitle, rawCaption, optCopyright, optRating, optFlagStatus ).value )

	rxTest:expectEqual( string.rep( emoji, maxTitleCodePoints ),
		rxTest:getFirstValue( catalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'title' )
			end ) ) )

	rxTest:expectEqual( string.rep( emoji, maxCaptionCodePoints ),
		rxTest:getFirstValue( catalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'description' )
			end ) ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmLibraryReviewModelImpTest', LrmLibraryReviewModelImpTest )
