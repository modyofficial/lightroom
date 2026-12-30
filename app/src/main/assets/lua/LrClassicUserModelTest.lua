--[[----------------------------------------------------------------------------

LrClassicUserModelTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2016 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

--------------------------------------------------------------------------------]]

	-- WF.core.logging
local WFLogger = require 'WFLogger'

	-- WF.core.lua.threading
local WFWorkerThread = require 'WFWorkerThread'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'
local WFTestModelClient = require 'WFTestModelClient'

	-- WF.core.utils
local KSPathUtils = require 'KSPathUtils'
local WFFileUtils = require 'WFFileUtils'
local WFUnknown = require 'WFUnknown'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.core.lua
local KSData = require 'KSData'

	-- WF.core.utils
local WFConfiguration = require 'WFConfiguration'

	-- WF.oz_client.managed_catalog
local WFCatUser = require 'WFCatUser'
local WFCatSpec = require 'WFCatSpec'

	-- WF.oz_client.user
local WFOzUserTestSession = require 'WFOzUserTestSession'

	-- WF.oz_client.services
local WFFireflyService = require 'WFFireflyService'

--------------------------------------------------------------------------------

local KSIdGenerator = require 'KSIdGenerator'
local Rx = require 'Rx'

--------------------------------------------------------------------------------

local kGlobalDocumentId = '00000000000000000000000000000000'

--============================================================================--

-- @mark LrClassicUserModelTest

local LrClassicUserModelTest = {}

--------------------------------------------------------------------------------

local coveragePath

local logger = WFLogger 'LrClassicUserModelTest'
--	:setLevel 'debug'

--------------------------------------------------------------------------------

function LrClassicUserModelTest.setUp( inCoveragePath )

	coveragePath = inCoveragePath

end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestGetImsAuthUrl_testNightly( rxTest )

	rxTest:setTimeLimit( 60 )

	local factory = WFTestModelClient.makeModelFactory( WFWorkerThread( 'WFModelsTest_Server.lua' ) )
	local model = factory:openModel( 'LrClassicUserModel.makeUserModel',
									 'https://photos-stage.adobe.io',
									 ':memory:' )
									 
	if coveragePath then
		model:postEvent( 'DEBUG_dumpCoverage', coveragePath )
	end
	
	model:postEvent( "logout" )

	local isLoggedIn = rxTest:observe( model:value():pluck( 'isLoggedIn' ) )
	isLoggedIn:expectDataWithinTime( 5, false )

	if coveragePath then
		model:postEvent( 'DEBUG_dumpCoverage', coveragePath )
	end

	local imsAuthUrlModel = model:subModel( 'getImsAuthUrl' )
	local urlModelValue = rxTest:observe( imsAuthUrlModel:value()
		:map( function( authUrl, baseUrl )
			return authUrl:gsub( 'client_id=[^&]+', 'client_id=blah' ), baseUrl
		end ) )

	urlModelValue:expectDataWithinTime( 10,
		"https://ims-na1-stg1.adobelogin.com/ims/authorize?client_id=blah&locale=en_US&redirect_uri=air-auth%3A%2F%2Fcarousel&scope=openid%2CAdobeID",
		"https://ims-na1-stg1.adobelogin.com/ims" )

end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestGenerateFireflyDeeplinkUrl_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	WFConfiguration.Tools = WFConfiguration.Tools or {}
	local originalForceStageRedirection = WFConfiguration.Tools.ForceStageRedirection
	WFConfiguration.Tools.ForceStageRedirection = true

	package.loaded[ 'WFImageStorageService' ] = nil
	package.loaded[ 'LrClassicUserModel' ] = nil

	local LrClassicUserModel = require 'LrClassicUserModel'

	rxTest:finally( function()

		WFConfiguration.Tools = WFConfiguration.Tools or {}
		WFConfiguration.Tools.ForceStageRedirection = originalForceStageRedirection

		package.loaded[ 'WFImageStorageService' ] = nil
		package.loaded[ 'LrClassicUserModel' ] = nil

	end )

	local userTestSession = WFOzUserTestSession( rxTest )

	rxTest:getFirstValue( userTestSession:getCleanOzAccount() )

	local baseServerUrl = userTestSession:ozServerBaseUrl()
	local accessToken, refreshToken = userTestSession:accessAndRefreshTokens()
	local userModel = LrClassicUserModel.makeUserModel( baseServerUrl, ':memory:' )

	rxTest:finally( function()

		userModel:close()

	end )

	userModel.events.loginFromTokens( nil, baseServerUrl, accessToken, refreshToken )

	local isUserModelLoggedIn = rxTest:observe( userModel.value.isLoggedIn )
	isUserModelLoggedIn:expectDataWithinTime( 60, true )
	isUserModelLoggedIn:dispose()

	local jpegPath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), 'assets/12MB.jpg' )
	local jpegData = KSData.memoryMappedContentsOfFile( jpegPath )

	rxTest:expectTrue( KSData.isData( jpegData ) )

	local sawProgressEmission = false
	local sawFinalEmission = false
	local sawNumericPercentComplete = false

	local lastProgress = rxTest:getLastValue(
		userModel.models.generateFireflyDeeplinkUrl(
			nil,
			jpegData,
			WFFireflyService.Modules.ImageEdit ).value

			:map( function( progress )

				if type( progress.percentComplete ) == 'number' then
					sawNumericPercentComplete = true
				end

				if progress.fireflyDeeplinkUrl then
					sawFinalEmission = true
				else
					sawProgressEmission = true
				end

				return progress

			end ) )

	rxTest:expectTrue( sawProgressEmission )
	rxTest:expectTrue( sawFinalEmission )
	rxTest:expectTrue( sawNumericPercentComplete )
	rxTest:expectEqual( 'string', type( lastProgress.fireflyDeeplinkUrl ) )
	rxTest:expectNotEqual( '', lastProgress.fireflyDeeplinkUrl )

end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestGenerateBoardsFireflyDeeplinkUrl_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	WFConfiguration.Tools = WFConfiguration.Tools or {}
	local originalForceStageRedirection = WFConfiguration.Tools.ForceStageRedirection
	WFConfiguration.Tools.ForceStageRedirection = true

	package.loaded[ 'WFImageStorageService' ] = nil
	package.loaded[ 'LrClassicUserModel' ] = nil

	local LrClassicUserModel = require 'LrClassicUserModel'

	rxTest:finally( function()

		WFConfiguration.Tools = WFConfiguration.Tools or {}
		WFConfiguration.Tools.ForceStageRedirection = originalForceStageRedirection

		package.loaded[ 'WFImageStorageService' ] = nil
		package.loaded[ 'LrClassicUserModel' ] = nil

	end )

	local userTestSession = WFOzUserTestSession( rxTest )

	rxTest:getFirstValue( userTestSession:getCleanOzAccount() )

	local baseServerUrl = userTestSession:ozServerBaseUrl()
	local accessToken, refreshToken = userTestSession:accessAndRefreshTokens()
	local userModel = LrClassicUserModel.makeUserModel( baseServerUrl, ':memory:' )

	rxTest:finally( function()

		userModel:close()

	end )

	userModel.events.loginFromTokens( nil, baseServerUrl, accessToken, refreshToken )

	local isUserModelLoggedIn = rxTest:observe( userModel.value.isLoggedIn )
	isUserModelLoggedIn:expectDataWithinTime( 60, true )
	isUserModelLoggedIn:dispose()

	local jpegPath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), 'assets/12MB.jpg' )
	local jpegData = KSData.memoryMappedContentsOfFile( jpegPath )

	rxTest:expectTrue( KSData.isData( jpegData ) )

	local sawProgressEmission = false
	local sawFinalEmission = false
	local sawNumericPercentComplete = false

	local lastProgress = rxTest:getLastValue(
		userModel.models.generateFireflyDeeplinkUrl(
			nil,
			{ jpegData, jpegData },
			WFFireflyService.Modules.Boards ).value

			:map( function( progress )

				if type( progress.percentComplete ) == 'number' then
					sawNumericPercentComplete = true
				end

				if progress.fireflyDeeplinkUrl then
					sawFinalEmission = true
				else
					sawProgressEmission = true
				end

				return progress

			end ) )

	rxTest:expectTrue( sawProgressEmission )
	rxTest:expectTrue( sawFinalEmission )
	rxTest:expectTrue( sawNumericPercentComplete )
	rxTest:expectEqual( 'string', type( lastProgress.fireflyDeeplinkUrl ) )
	rxTest:expectNotEqual( '', lastProgress.fireflyDeeplinkUrl )
	rxTest:expectNotEqual( nil, string.find( lastProgress.fireflyDeeplinkUrl, 'import%-adobe%-storage=' ) )
	rxTest:expectNotEqual( nil, string.find( lastProgress.fireflyDeeplinkUrl, ',' ) )

end

--------------------------------------------------------------------------------

local function getBaseCatStruct()
	return {
		"Managed Catalog.mcat",
		"Managed Catalog.mcat-wal",
		"Managed Catalog.wfindex",
		"Managed Catalog.wfindex-wal",
		"Managed Catalog.mru",
		"previews.db",
		"settings",
		"cr_settings",
		"cr_defaults",
		"cr_cameraprofiles",
		"people",
		"previews",
		"xmp",
		"originals"
	}
end
--------------------------------------------------------------------------------

local function populateCatalogFolder( catalogBasePath, useBaseStructure, itemsToAdd, itemsToRemove )

	local baseStruct = getBaseCatStruct()
	
	if not WFFileUtils.exists(catalogBasePath) then
		WFFileUtils.mkdir( catalogBasePath )
	end
	
	if useBaseStructure then
		for _, itemName in ipairs ( baseStruct ) do
			local itemPath = KSPathUtils.child( catalogBasePath, itemName)
			if not WFFileUtils.exists( itemPath ) then
				WFFileUtils.mkdir( itemPath )
			end
		end
	end
	
	if itemsToAdd and type(itemsToAdd) == 'table' then
		for _, itemName in ipairs ( itemsToAdd ) do
			local itemPath = KSPathUtils.child( catalogBasePath, itemName)
			if not WFFileUtils.exists( itemPath ) then
				WFFileUtils.mkdir( itemPath )
			end
		end
	end
	
	if itemsToRemove and type(itemsToRemove) == 'table' then
		for _, itemName in ipairs ( itemsToRemove ) do
			local itemPath = KSPathUtils.child( catalogBasePath, itemName)
			if WFFileUtils.exists( itemPath ) then
				WFFileUtils.delete ( itemPath )
			end
		end
	end


end

--------------------------------------------------------------------------------

local function testMigrationStatus(localCatBasePath, ozCatBasePath, additionalItems)

	local catItemStatusResults = {
		-- Files -- 
		["Managed Catalog.mcat"] = "",
		["Managed Catalog.mcat-wal"] = "",
		["Managed Catalog.wfindex"] = "",
		["Managed Catalog.wfindex-wal"] = "",
		["Managed Catalog.mru"] = "",
		["previews.db"] = "",
		-- Folders --
		["settings"] = "",
		["cr_settings"] = "",
		["cr_defaults"] = "",
		["cr_cameraprofiles"] = "",
		["people"] = "",
		["previews"] = "",
		["xmp"] = "",
		["originals"] = ""
	}
	
	if additionalItems and type( additionalItems ) == 'table' then 
		for _, itemName in ipairs( additionalItems ) do
			catItemStatusResults[itemName] = ""
		end
	end
	
	-- Go through and check the items
	-- Status can be one of the following:
	-- "NotMoved", "Moved", "Deleted", "BackedUp","Copied"
	
	for itemName, status in pairs( catItemStatusResults ) do
		local localCatItemPath = KSPathUtils.child( localCatBasePath, itemName )
		local ozCatItemPath = KSPathUtils.child( ozCatBasePath, itemName )
		local catBackupItemPath =  KSPathUtils.child( KSPathUtils.child( localCatBasePath, "backup" ), itemName )
		
		if WFFileUtils.exists(  ozCatItemPath ) then
			if WFFileUtils.exists(  localCatItemPath ) then
				catItemStatusResults[itemName] = "Copied"
			else
				catItemStatusResults[itemName] = "Moved"
			end
			
		else
			if WFFileUtils.exists( localCatItemPath ) then
				catItemStatusResults[itemName] = "NotMoved"
			else
				-- Maybe it was backed up
				if WFFileUtils.exists( catBackupItemPath ) then
					catItemStatusResults[itemName] = "BackedUp"
				else
					catItemStatusResults[itemName] = "Deleted"
				end
				
			end

		end
	end

	return catItemStatusResults
end

--------------------------------------------------------------------------------
if WFPlatformInfo.isDesktop then

local LrClassicUserModel = require 'LrClassicUserModel'

function LrClassicUserModelTest.rxTestFreemiumMigrationExistingLocalCatAndNoOzCat( rxTest )

	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	populateCatalogFolder(
		localCatalogBasePath,
		true,
		nil,
		nil
	)
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	-- Run Migration Code
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath )
	
	-- Check if file transfers were successful
	local testResults = testMigrationStatus( localCatalogBasePath, catalogBasePath)
	local expectedTestResults = {
		-- Files -- 
		["Managed Catalog.mcat"] = "Moved",
		["Managed Catalog.mcat-wal"] = "Moved",
		["Managed Catalog.wfindex"] = "Moved",
		["Managed Catalog.wfindex-wal"] = "Moved",
		["Managed Catalog.mru"] = "Moved",
		["previews.db"] = "Deleted",
		-- Folders --
		["settings"] = "Moved",
		["cr_settings"] = "Moved",
		["cr_defaults"] = "Moved",
		["cr_cameraprofiles"] = "Moved",
		["people"] = "Moved",
		["previews"] = "Moved",
		["xmp"] = "Moved",
		["originals"] = "NotMoved"
	}
	
	rxTest:expectEqual( testResults, expectedTestResults)
	rxTest:expectEqual( didMigrate, true )
	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )
end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestFreemiumMigrationExistingLocalCatAndExistingOzCat( rxTest )
	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	populateCatalogFolder(
		localCatalogBasePath,
		true,
		nil,
		nil
	)
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	populateCatalogFolder(
		catalogBasePath,
		true,
		nil,
		nil
	)
	
	-- Run Migration Code
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath )
	
	rxTest:expectEqual( didMigrate, false )

	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )
end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestFreemiumMigrationNoLocalCatAndNoOzCat( rxTest )
	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	-- Run Migration Code
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath )
	
	rxTest:expectEqual( didMigrate, false )
	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )
end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestFreemiumMigrationNoLocalCatAndExistingOzCat( rxTest )
	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	populateCatalogFolder(
		catalogBasePath,
		true,
		nil,
		nil
	)
	
	-- Run Migration Code
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath )
	
	rxTest:expectEqual( didMigrate, false )
	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )

end
--------------------------------------------------------------------------------
function LrClassicUserModelTest.rxTestFreemiumMigrationExistingEmptyLocalCatAndNoOzCat( rxTest )

	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	populateCatalogFolder(
		localCatalogBasePath,
		false,
		nil,
		nil
	)
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	-- Run Migration Code
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath )
	
	-- Check if file transfers were successful
	local testResults = testMigrationStatus( localCatalogBasePath, catalogBasePath)
	
	-- Expected report "Deleted" when there were no files to begin with
	local expectedTestResults = {
		-- Files -- 
		["Managed Catalog.mcat"] = "Deleted",
		["Managed Catalog.mcat-wal"] = "Deleted",
		["Managed Catalog.wfindex"] = "Deleted",
		["Managed Catalog.wfindex-wal"] = "Deleted",
		["Managed Catalog.mru"] = "Deleted",
		["previews.db"] = "Deleted",
		-- Folders --
		["settings"] = "Deleted",
		["cr_settings"] = "Deleted",
		["cr_defaults"] = "Deleted",
		["cr_cameraprofiles"] = "Deleted",
		["people"] = "Deleted",
		["previews"] = "Deleted",
		["xmp"] = "Deleted",
		["originals"] = "Deleted"
	}
	
	rxTest:expectEqual( testResults, expectedTestResults)
	rxTest:expectEqual( didMigrate, true )
	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )
end

--------------------------------------------------------------------------------

function LrClassicUserModelTest.rxTestFreemiumMigrationFileMoveError( rxTest )

	rxTest:setTimeLimit( 60 )
	local testName = 'localCatalogMigration'
	local basePath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ), testName )
	
	local userInfoCachePath = KSPathUtils.child( basePath, 'user' )
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local wfCatUser = WFCatUser( 'https://photos-stage.adobe.io', userId, userInfoCachePath )
	
	-- Create Local Catalog
	local globalDocumentId = kGlobalDocumentId
	local localCatalogBasePath = KSPathUtils.child( basePath, globalDocumentId )
	
	populateCatalogFolder(
		localCatalogBasePath,
		true,
		nil,
		nil
	)
	
	-- Create Oz Catalog
	local catalogId = KSIdGenerator.uuidInLowercaseHex()
	local catalogBasePath = KSPathUtils.child( basePath, catalogId )
	local wfCatalogSpec = WFCatSpec( wfCatUser, catalogId )
	
	-- Run Migration Code
	local simulateMoveError = true
	local didMigrate = LrClassicUserModel.maybeMigrateFreemiumCatalog ( wfCatalogSpec, basePath, simulateMoveError )
	
	-- Check if file transfers were successful
	local testResults = testMigrationStatus( localCatalogBasePath, catalogBasePath)
	
	-- Expected report "Deleted" when there were no files to begin with
	local expectedTestResults = {
		-- Files -- 
		["Managed Catalog.mcat"] = "BackedUp",
		["Managed Catalog.mcat-wal"] = "BackedUp",
		["Managed Catalog.wfindex"] = "BackedUp",
		["Managed Catalog.wfindex-wal"] = "BackedUp",
		["Managed Catalog.mru"] = "BackedUp",
		["previews.db"] = "Deleted", -- This file is still under the deleted flag for maybeMigrateFreemiumCatalog
		-- Folders --
		["settings"] = "BackedUp",
		["cr_settings"] = "BackedUp",
		["cr_defaults"] = "BackedUp",
		["cr_cameraprofiles"] = "BackedUp",
		["people"] = "BackedUp",
		["previews"] = "BackedUp",
		["xmp"] = "BackedUp",
		["originals"] = "NotMoved" -- originals should never be moved. Only thing that should touch this folder is NMBFileMover
	}
	
	rxTest:expectEqual( testResults, expectedTestResults)
	rxTest:expectEqual( didMigrate, true )
	rxTest:finally( function()
		WFFileUtils.delete( catalogBasePath )
		WFFileUtils.delete( localCatalogBasePath )
	end )
end

--------------------------------------------------------------------------------
-- getCurrentSyncStatusStream regression tests (LRD-4224657)
-- Verifies that catalogValidationStatus maps to the correct callback param.
-- A prior bug left 3 dead params in the combineLatest callback, shifting
-- catalogValidationStatus to always receive nil -> SyncDisconnectedInvalidCatalog.

local function makeMockSyncModelData( catalogValid )
	return {
		_isSyncPausedStream                         = Rx.BehaviorSubject( false ),
		_isOnlineStream                             = Rx.BehaviorSubject( true ),
		_isLoggedInStream                           = Rx.BehaviorSubject( true ),
		_isSyncPendingStream                        = Rx.BehaviorSubject( false ),
		_isInitialSyncStream                        = Rx.BehaviorSubject( false ),
		_isSyncUploadingMetadataStream              = Rx.BehaviorSubject( false ),
		_isSyncDownloadingMetadataStream            = Rx.BehaviorSubject( false ),
		_isSyncUploadingBinariesStream              = Rx.BehaviorSubject( false ),
		_isSyncDownloadingOriginalsOrProxiesStream  = Rx.BehaviorSubject( false ),
		_isSyncDownloadingStylesStream              = Rx.BehaviorSubject( false ),
		_isOutOfOzStorageStream                     = Rx.BehaviorSubject( false ),
		_isLowOnOzStorageStream                     = Rx.BehaviorSubject( false ),
		_isUpdateRequiredStream                     = Rx.BehaviorSubject( false ),
		_havePersistentSyncErrorStream              = Rx.BehaviorSubject( false ),
		_catalogValidationStatusStream              = Rx.BehaviorSubject( catalogValid ),
		_isOutageOccurringStream                    = Rx.BehaviorSubject( false ),
	}
end

function LrClassicUserModelTest.rxTestGetCurrentSyncStatus_validCatalog( rxTest )
	rxTest:setTimeLimit( 10 )
	local status = rxTest:getFirstValue(
		LrClassicUserModel._getCurrentSyncStatusStream( makeMockSyncModelData( true ) ):take( 1 ) )
	rxTest:expectNotEqual( status, 'SyncDisconnectedInvalidCatalog' )
end

function LrClassicUserModelTest.rxTestGetCurrentSyncStatus_invalidCatalog( rxTest )
	rxTest:setTimeLimit( 10 )
	local status = rxTest:getFirstValue(
		LrClassicUserModel._getCurrentSyncStatusStream( makeMockSyncModelData( false ) ):take( 1 ) )
	rxTest:expectEqual( status, 'SyncDisconnectedInvalidCatalog' )
end

function LrClassicUserModelTest.rxTestGetCurrentSyncStatus_outageOccurring( rxTest )
	rxTest:setTimeLimit( 10 )
	local mockData = makeMockSyncModelData( true )
	mockData._isOutageOccurringStream = Rx.BehaviorSubject( true )
	local status = rxTest:getFirstValue(
		LrClassicUserModel._getCurrentSyncStatusStream( mockData ):take( 1 ) )
	rxTest:expectEqual( status, 'SyncPausedForOutage' )
end

end

--------------------------------------------------------------------------------

if WFPlatformInfo.isDesktop then
	return WFRxTestCase.wrapSuite( 'LrClassicUserModelTest', LrClassicUserModelTest )
else
	return {}
end
