--[[----------------------------------------------------------------------------

WFCatFireflyIntegrationTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe and its suppliers
and are protected by all applicable intellectual property laws, including trade
secret and copyright laws. Dissemination of this information or reproduction of
this material is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

	-- Rx
local Rx = require 'Rx'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'

	-- WF.core.os
local WFFileUtils = require 'WFFileUtils'

	-- WF.oz_client.services
local WFImageStorageService = require 'WFImageStorageService'
local WFFireflyService = require 'WFFireflyService'

	-- WF.oz_client
local WFCatFireflyIntegration = require 'WFCatFireflyIntegration'

--==============================================================================

local WFCatFireflyIntegrationTest = {}

--------------------------------------------------------------------------------

local originalExists = WFFileUtils.exists
local originalFileAttributes = WFFileUtils.fileAttributes
local originalUuid = KSIdGenerator.uuidInLowercaseHex
local originalUploadInputs = WFImageStorageService.uploadInputs
local originalGenerateDeeplinkUrl = WFFireflyService.generateDeeplinkUrl

--------------------------------------------------------------------------------

local function createCatalogStreamForTest()

	local wfCatalog = {}
	local ozUser = {}

	function wfCatalog:ozUser()
		return ozUser
	end

	return Rx.Observable.just( wfCatalog ), ozUser

end

--------------------------------------------------------------------------------

local function restoreOriginals()

	WFFileUtils.exists = originalExists
	WFFileUtils.fileAttributes = originalFileAttributes
	KSIdGenerator.uuidInLowercaseHex = originalUuid
	WFImageStorageService.uploadInputs = originalUploadInputs
	WFFireflyService.generateDeeplinkUrl = originalGenerateDeeplinkUrl

end

--------------------------------------------------------------------------------

local function setDeterministicDefaults()

	local idCounter = 0

	WFFileUtils.exists = function()
		return true
	end

	WFFileUtils.fileAttributes = function()
		return { fileSize = 100 }
	end

	KSIdGenerator.uuidInLowercaseHex = function()
		idCounter = idCounter + 1
		return string.format( 'input-id-%d', idCounter )
	end

	WFImageStorageService.uploadInputs = function( _, inputs )

		local outputs = {}

		for i, input in ipairs( inputs ) do
			outputs[ input.id ] = {
				get = string.format( 'https://storage.example.com/%d', i )
			}
		end

		return Rx.Observable.just( outputs )

	end

	WFFireflyService.generateDeeplinkUrl = function()
		return 'deeplink://default'
	end

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.setUp()

	restoreOriginals()
	setDeterministicDefaults()

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.tearDown()

	restoreOriginals()

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestGenerateDeeplinkWithMultipleLocalRenditionPaths( rxTest )

	local receivedUrls
	local receivedModule
	local receivedConfig

	WFImageStorageService.uploadInputs = function( _, inputs )
		return Rx.Observable.create( function( observer )
			observer:onNext( { id = inputs[ 1 ].id }, { percentComplete = 0.25 } )
			observer:onNext( { id = inputs[ 2 ].id }, { percentComplete = 1.0 } )
			observer:onNext( {
				[ inputs[ 1 ].id ] = { get = 'https://storage.example.com/one' },
				[ inputs[ 2 ].id ] = { get = 'https://storage.example.com/two' },
			} )
			observer:onCompleted()
		end )
	end

	WFFireflyService.generateDeeplinkUrl = function( uploadedUrls, fireflyModule, config )
		receivedUrls = uploadedUrls
		receivedModule = fireflyModule
		receivedConfig = config
		return 'deeplink://boards'
	end

	local wfCatalogStream = createCatalogStreamForTest()
	local config = { customField = 'customValue' }

	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/rendition-one.jpg', '/tmp/rendition-two.jpg' },
		WFFireflyService.Modules.Boards,
		config )

	local observer = rxTest:observe( model )
	observer:expectData( {
		percentComplete = 0.25
	} )
	observer:expectData( {
		percentComplete = 1.0
	} )
	observer:expectData( {
		percentComplete = 1.0,
		fireflyDeeplinkUrl = 'deeplink://boards'
	} )
	observer:expectCompleted()

	rxTest:expectEqual( WFFireflyService.Modules.Boards, receivedModule )
	rxTest:expectEqual( 'customValue', receivedConfig.customField )
	rxTest:expectEqual( 2, #receivedUrls )
	rxTest:expectEqual( 'https://storage.example.com/one', receivedUrls[ 1 ] )
	rxTest:expectEqual( 'https://storage.example.com/two', receivedUrls[ 2 ] )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestNonBoardsUsesFirstUploadedUrl( rxTest )

	local receivedUrl

	WFImageStorageService.uploadInputs = function( _, inputs )
		return Rx.Observable.just( {
			[ inputs[ 1 ].id ] = { get = 'https://storage.example.com/first' },
			[ inputs[ 2 ].id ] = { get = 'https://storage.example.com/second' },
		} )
	end

	WFFireflyService.generateDeeplinkUrl = function( uploadedUrl )
		receivedUrl = uploadedUrl
		return 'deeplink://image-edit'
	end

	local wfCatalogStream = createCatalogStreamForTest()

	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/rendition-one.jpg', '/tmp/rendition-two.jpg' },
		WFFireflyService.Modules.ImageEdit )

	local result = rxTest:getLastValue( model )

	rxTest:expectEqual( 'deeplink://image-edit', result.fireflyDeeplinkUrl )
	rxTest:expectEqual( 'https://storage.example.com/first', receivedUrl )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestUploadsAllFilePathsViaUploadInputs( rxTest )

	local capturedWfCatUser
	local capturedInputs

	WFFileUtils.fileAttributes = function( filePath )
		if filePath == '/tmp/a.jpg' then
			return { fileSize = 100 }
		elseif filePath == '/tmp/b.jpg' then
			return { fileSize = 200 }
		else
			return { fileSize = 300 }
		end
	end

	WFImageStorageService.uploadInputs = function( wfCatUser, inputs )
		capturedWfCatUser = wfCatUser
		capturedInputs = inputs
		return Rx.Observable.just( {
			[ inputs[ 1 ].id ] = { get = 'https://storage.example.com/a' },
			[ inputs[ 2 ].id ] = { get = 'https://storage.example.com/b' },
			[ inputs[ 3 ].id ] = { get = 'https://storage.example.com/c' },
		} )
	end

	WFFireflyService.generateDeeplinkUrl = function()
		return 'deeplink://generated'
	end

	local wfCatalogStream, ozUser = createCatalogStreamForTest()

	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg', '/tmp/b.jpg', '/tmp/c.jpg' },
		WFFireflyService.Modules.ImageEdit )

	local lastValue = rxTest:getLastValue( model )

	rxTest:expectEqual( 'deeplink://generated', lastValue.fireflyDeeplinkUrl )
	rxTest:expectEqual( ozUser, capturedWfCatUser )
	rxTest:expectEqual( 3, #capturedInputs )
	rxTest:expectEqual( '/tmp/a.jpg', capturedInputs[ 1 ].path )
	rxTest:expectEqual( '/tmp/b.jpg', capturedInputs[ 2 ].path )
	rxTest:expectEqual( '/tmp/c.jpg', capturedInputs[ 3 ].path )
	rxTest:expectEqual( 100, capturedInputs[ 1 ].length )
	rxTest:expectEqual( 200, capturedInputs[ 2 ].length )
	rxTest:expectEqual( 300, capturedInputs[ 3 ].length )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestFailsOnEmptyFilePaths( rxTest )

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{},
		WFFireflyService.Modules.ImageEdit )

	rxTest:expectOnlyError( model, 'filePaths must contain at least one local path' )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestFailsOnNonStringFilePathEntry( rxTest )

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg', 12345 },
		WFFireflyService.Modules.ImageEdit )

	rxTest:expectOnlyError( model, 'filePaths[2] must be a string' )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestFailsOnMissingFilePath( rxTest )

	WFFileUtils.exists = function( filePath )
		return filePath ~= '/tmp/missing.jpg'
	end

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg', '/tmp/missing.jpg' },
		WFFireflyService.Modules.ImageEdit )

	rxTest:expectOnlyError( model, 'filePaths[2] does not exist: /tmp/missing.jpg' )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestPropagatesStorageUploadError( rxTest )

	WFImageStorageService.uploadInputs = function()
		return Rx.Observable.throw( 'upload failure' )
	end

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg' },
		WFFireflyService.Modules.ImageEdit )

	rxTest:expectOnlyError( model, 'upload failure' )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestPropagatesFireflyGenerationError( rxTest )

	WFImageStorageService.uploadInputs = function( _, inputs )
		return Rx.Observable.just( {
			[ inputs[ 1 ].id ] = { get = 'https://storage.example.com/a' }
		} )
	end

	WFFireflyService.generateDeeplinkUrl = function()
		error( 'firefly generation failed' )
	end

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg' },
		WFFireflyService.Modules.ImageEdit )

	rxTest:expectOnlyError( model, ':ignore:' )

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegrationTest.rxTestConfigIsForwardedToFireflyService( rxTest )

	local receivedConfig

	WFImageStorageService.uploadInputs = function( _, inputs )
		return Rx.Observable.just( {
			[ inputs[ 1 ].id ] = { get = 'https://storage.example.com/a' }
		} )
	end

	WFFireflyService.generateDeeplinkUrl = function( _, _, config )
		receivedConfig = config
		return 'deeplink://with-config'
	end

	local config = {
		customFlag = true,
		quality = 'high'
	}

	local wfCatalogStream = createCatalogStreamForTest()
	local model = WFCatFireflyIntegration.generateFireflyDeeplinkUrl(
		wfCatalogStream,
		{ '/tmp/a.jpg' },
		WFFireflyService.Modules.VideoGeneration,
		config )

	rxTest:expectSingleValue( model, {
		percentComplete = nil,
		fireflyDeeplinkUrl = 'deeplink://with-config'
	} )

	rxTest:expectEqual( true, receivedConfig.customFlag )
	rxTest:expectEqual( 'high', receivedConfig.quality )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatFireflyIntegrationTest', WFCatFireflyIntegrationTest )
