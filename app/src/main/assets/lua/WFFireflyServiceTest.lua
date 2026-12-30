--[[----------------------------------------------------------------------------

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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSJsonDecoder = require 'KSJsonDecoder'

	-- WF.web
local WFURI = require 'WFURI'

	-- WF.oz_client.services
local WFFireflyService = require 'WFFireflyService'

--==============================================================================

local WFFireflyServiceTest = {}

--------------------------------------------------------------------------------

local function startsWith( str, prefix )
	return string.sub( str, 1, #prefix ) == prefix
end

--------------------------------------------------------------------------------

local function extractHDataFromUrl( url )

	local queryStart = string.find( url, '?hData=' )
	if not queryStart then
		return nil
	end

	local encodedHData = string.sub( url, queryStart + 7 )
	local decodedHData = WFURI.unescape( encodedHData )
	return KSJsonDecoder.decodeWebSafeJson_stripNull( decodedHData )

end

--------------------------------------------------------------------------------

local function extractImportUrlsFromBoardsUrl( url )

	local _, queryEnd = string.find( url, '%?import%-adobe%-storage=' )
	if not queryEnd then
		return nil
	end

	local encodedUrls = string.sub( url, queryEnd + 1 )
	local urls = {}

	for encodedUrl in string.gmatch( encodedUrls, '[^,]+' ) do
		local normalizedEncodedUrl = string.replace( encodedUrl, '+', ' ' )
		urls[ #urls + 1 ] = WFURI.unescape( normalizedEncodedUrl )
	end

	return urls

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestModulesConstant( rxTest )

	rxTest:expectEqual( 'ImageEdit', WFFireflyService.Modules.ImageEdit )
	rxTest:expectEqual( 'VideoGeneration', WFFireflyService.Modules.VideoGeneration )
	rxTest:expectEqual( 'Boards', WFFireflyService.Modules.Boards )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestGenerateDeeplinkUrlForVideoGeneration( rxTest )

	local presignedUrl = 'https://example.com/asset.jpg'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.VideoGeneration )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/hub?hData=' ) )

	local hData = extractHDataFromUrl( url )

	rxTest:expectEqual( '1.1', hData.version )
	rxTest:expectEqual( 'VideoGeneration', hData.module )
	rxTest:expectEqual( 'asset', hData.config.type )
	rxTest:expectEqual( 'videoFrame', hData.config.action )
	rxTest:expectEqual( 'presignedUrl', hData.config.origin )
	rxTest:expectEqual( 1, #hData.config.frames )
	rxTest:expectEqual( presignedUrl, hData.config.frames[1].fileId )
	rxTest:expectEqual( 0, hData.config.frames[1].t )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestGenerateDeeplinkUrlForImageEdit( rxTest )

	local presignedUrl = 'https://example.com/photo.png'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/hub?hData=' ) )

	local hData = extractHDataFromUrl( url )

	rxTest:expectEqual( '1.1', hData.version )
	rxTest:expectEqual( 'ImageEdit', hData.module )
	rxTest:expectEqual( 'asset', hData.config.type )
	rxTest:expectEqual( 'open', hData.config.action )
	rxTest:expectEqual( 'presignedUrl', hData.config.origin )
	rxTest:expectEqual( presignedUrl, hData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestGenerateDeeplinkUrlForUnknownModuleFallsBackToImageEdit( rxTest )

	local presignedUrl = 'https://example.com/image.jpg'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, 'UnknownModule' )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/hub?hData=' ) )

	local hData = extractHDataFromUrl( url )

	-- Unknown module should fall back to ImageEdit payload structure
	rxTest:expectEqual( '1.1', hData.version )
	rxTest:expectEqual( 'ImageEdit', hData.module )
	rxTest:expectEqual( 'asset', hData.config.type )
	rxTest:expectEqual( 'open', hData.config.action )
	rxTest:expectEqual( presignedUrl, hData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestVideoGenerationPayloadStructure( rxTest )

	local presignedUrl = 'https://storage.example.com/video/frame001.jpg?token=abc123'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.VideoGeneration )

	local hData = extractHDataFromUrl( url )

	-- Verify complete payload structure for video generation
	rxTest:expectEqual( true, hData.config.frames ~= nil )
	rxTest:expectEqual( 'table', type( hData.config.frames ) )
	rxTest:expectEqual( true, hData.config.frames[1] ~= nil )
	rxTest:expectEqual( true, hData.config.frames[1].fileId ~= nil )
	rxTest:expectEqual( true, hData.config.frames[1].t ~= nil )

	local listInputUrl = WFFireflyService.generateDeeplinkUrl( {
		'https://storage.example.com/video/first.jpg',
		'https://storage.example.com/video/second.jpg'
	}, WFFireflyService.Modules.VideoGeneration )
	local listInputHData = extractHDataFromUrl( listInputUrl )

	rxTest:expectEqual( 'https://storage.example.com/video/first.jpg', listInputHData.config.frames[ 1 ].fileId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestImageEditPayloadStructure( rxTest )

	local presignedUrl = 'https://storage.example.com/images/photo.png?sig=xyz789'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit )

	local hData = extractHDataFromUrl( url )

	-- Verify complete payload structure for image editing
	rxTest:expectEqual( true, hData.config.assetId ~= nil )
	rxTest:expectEqual( nil, hData.config.frames )

	local listInputUrl = WFFireflyService.generateDeeplinkUrl( {
		'https://storage.example.com/images/first.png',
		'https://storage.example.com/images/second.png'
	}, WFFireflyService.Modules.ImageEdit )
	local listInputHData = extractHDataFromUrl( listInputUrl )

	rxTest:expectEqual( 'https://storage.example.com/images/first.png', listInputHData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestUrlEscaping( rxTest )

	-- Test with a URL containing special characters that need escaping
	local presignedUrl = 'https://example.com/path?param=value&other=test'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit )

	-- URL should be properly formed
	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/hub?hData=' ) )

	-- The hData should be extractable and decodable
	local hData = extractHDataFromUrl( url )
	rxTest:expectEqual( true, hData ~= nil )
	rxTest:expectEqual( presignedUrl, hData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestInvalidArgumentsThrowError( rxTest )

	-- Test with nil presignedUrlOrUrls
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( nil, WFFireflyService.Modules.ImageEdit )
	end )

	-- Test with number presignedUrlOrUrls
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( 12345, WFFireflyService.Modules.ImageEdit )
	end )

	-- Test with empty url table
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( {}, WFFireflyService.Modules.ImageEdit )
	end )

	-- Test with invalid url list entry
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( { 'https://example.com/asset.jpg', 123 }, WFFireflyService.Modules.ImageEdit )
	end )

	-- Test with nil module
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( 'https://example.com/asset.jpg', nil )
	end )

	-- Test with number module
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( 'https://example.com/asset.jpg', 123 )
	end )

	-- Test with table module
	rxTest:expectError( function()
		WFFireflyService.generateDeeplinkUrl( 'https://example.com/asset.jpg', {} )
	end )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestConfigOverridesPayloadForImageEdit( rxTest )

	local presignedUrl = 'https://example.com/photo.png'
	local config = { customField = "customValue" }
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit, config )

	local hData = extractHDataFromUrl( url )

	-- Verify custom field is merged into config
	rxTest:expectEqual( 'customValue', hData.config.customField )

	-- Verify default fields are still present
	rxTest:expectEqual( 'open', hData.config.action )
	rxTest:expectEqual( presignedUrl, hData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestConfigOverridesPayloadForVideoGeneration( rxTest )

	local presignedUrl = 'https://example.com/video.jpg'
	local config = { customField = "videoCustomValue" }
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.VideoGeneration, config )

	local hData = extractHDataFromUrl( url )

	-- Verify custom field is merged into config
	rxTest:expectEqual( 'videoCustomValue', hData.config.customField )

	-- Verify default fields are still present
	rxTest:expectEqual( 'videoFrame', hData.config.action )
	rxTest:expectEqual( 1, #hData.config.frames )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestConfigCanOverrideExistingFields( rxTest )

	local presignedUrl = 'https://example.com/photo.png'
	local config = { action = "customAction", origin = "customOrigin" }
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit, config )

	local hData = extractHDataFromUrl( url )

	-- Verify existing fields are overridden
	rxTest:expectEqual( 'customAction', hData.config.action )
	rxTest:expectEqual( 'customOrigin', hData.config.origin )

	-- Verify other default fields are still present
	rxTest:expectEqual( presignedUrl, hData.config.assetId )
	rxTest:expectEqual( 'asset', hData.config.type )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestNilConfigWorksForImageEdit( rxTest )

	local presignedUrl = 'https://example.com/photo.png'
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.ImageEdit, nil )

	local hData = extractHDataFromUrl( url )

	-- Verify default payload structure is preserved
	rxTest:expectEqual( '1.1', hData.version )
	rxTest:expectEqual( 'ImageEdit', hData.module )
	rxTest:expectEqual( 'open', hData.config.action )
	rxTest:expectEqual( presignedUrl, hData.config.assetId )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestGenerateDeeplinkUrlForBoards( rxTest )

	local presignedUrls = {
		'https://example.com/asset-one.jpg',
		'https://example.com/asset-two.jpg'
	}
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrls, WFFireflyService.Modules.Boards )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/boards/new?import-adobe-storage=' ) )

	local extractedUrls = extractImportUrlsFromBoardsUrl( url )
	rxTest:expectEqual( 2, #extractedUrls )
	rxTest:expectEqual( presignedUrls[ 1 ], extractedUrls[ 1 ] )
	rxTest:expectEqual( presignedUrls[ 2 ], extractedUrls[ 2 ] )

	local singlePresignedUrl = 'https://example.com/single-asset.jpg'
	local singleUrl = WFFireflyService.generateDeeplinkUrl( singlePresignedUrl, WFFireflyService.Modules.Boards )
	local extractedSingleUrls = extractImportUrlsFromBoardsUrl( singleUrl )

	rxTest:expectEqual( 1, #extractedSingleUrls )
	rxTest:expectEqual( singlePresignedUrl, extractedSingleUrls[ 1 ] )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestBoardsUrlEscaping( rxTest )

	local presignedUrls = {
		'https://example.com/path?param=value&other=test',
		'https://example.com/next path#fragment'
	}
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrls, WFFireflyService.Modules.Boards )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/boards/new?import-adobe-storage=' ) )

	local extractedUrls = extractImportUrlsFromBoardsUrl( url )
	rxTest:expectEqual( 2, #extractedUrls )
	rxTest:expectEqual( presignedUrls[ 1 ], extractedUrls[ 1 ] )
	rxTest:expectEqual( presignedUrls[ 2 ], extractedUrls[ 2 ] )

	local _, commaStart = string.find( url, ',' )
	rxTest:expectEqual( true, commaStart ~= nil )

end

--------------------------------------------------------------------------------

function WFFireflyServiceTest.rxTestConfigIsIgnoredForBoards( rxTest )

	-- Boards module uses a different URL format without JSON payload,
	-- so the config parameter has no effect.
	local presignedUrl = 'https://example.com/asset.jpg'
	local config = { customField = "shouldBeIgnored" }
	local url = WFFireflyService.generateDeeplinkUrl( presignedUrl, WFFireflyService.Modules.Boards, config )

	rxTest:expectEqual( true, startsWith( url, 'https://firefly.adobe.com/boards/new?import-adobe-storage=' ) )

	local extractedUrls = extractImportUrlsFromBoardsUrl( url )
	rxTest:expectEqual( 1, #extractedUrls )
	rxTest:expectEqual( presignedUrl, extractedUrls[ 1 ] )

end

--==============================================================================

return WFRxTestCase.wrapSuite( 'WFFireflyServiceTest', WFFireflyServiceTest )
