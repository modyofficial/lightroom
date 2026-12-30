--[[----------------------------------------------------------------------------

LrmCatOriginalsTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.rxlua
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.reactive
local KSPromises = require 'KSPromises'

	-- WF.core.lua
local KSData = require 'KSData'
local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'

	-- WF.core.os
local KSPathUtils = require 'KSPathUtils'
local KSPrefs = require 'KSPrefs'
local WFFileUtils = require 'WFFileUtils'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.managed_catalog
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'

	-- Lrmobile_models
local LrmCatalogTestHelper = require 'LrmCatalogTestHelper'
local LrmCatOriginals = require 'LrmCatOriginals'

--============================================================================--

local LrmCatOriginalsTest = {}

local TEST_TIMEOUT = 15

local kFakeFileContent = 'fake original file content for testing'

--------------------------------------------------------------------------------

-- Converts a KSPromise to an Rx.Observable so it can be used with rxTest
-- methods like getFirstValue and waitFor which require Rx.Observable.

local function promiseToObservable( promiseP )

	return Rx.Observable.create( function( observer )

		promiseP:mapP( function( status, ... )

			if status == 'data' then
				observer:onNext( ... )
				observer:onCompleted()
			elseif status == 'error' then
				observer:onError( ... )
			else
				observer:onCompleted()
			end

			return status, ...

		end ):runUntilDone()

	end )

end

--------------------------------------------------------------------------------

-- Creates a catalog service with getBinaryP and getOriginalsDocumentsFolderP
-- stubbed out for unit testing, so no real HTTP or file system paths are needed.
--
-- getBinaryP stub: when options.filePath is set (Android streaming path),
-- writes fake content to that path and resolves with the path string.
-- When options.filePath is not set (non-Android path), resolves with a KSData.
--
-- Returns: catalogService, wfCatalog, tempFolder (caller must clean up tempFolder)

local function createCatalogServiceWithStubs( rxTest )

	local catalogService, wfCatalog = LrmCatalogTestHelper.makeCatalogService( rxTest )

	-- A temp folder that acts as the originals documents folder.
	local tempFolder = KSPathUtils.child(
		KSPathUtils.getStandardFilePath( 'temp' ),
		KSIdGenerator.uuidInLowercaseHex() )

	WFFileUtils.mkdir( tempFolder )

	-- Stub getOriginalsDocumentsFolderP to return our temp folder.
	rawset( catalogService, 'getOriginalsDocumentsFolderP', function()
		return KSPromises.resolvedPromiseP( 'data', tempFolder )
	end )

	-- Stub getBinaryP: when options.filePath is set, write fake data to that
	-- path and resolve with the path string (mimics the HTTP layer streaming
	-- to disk). Otherwise resolve with a KSData object (non-Android path).
	rawset( catalogService, 'getBinaryP', function( _, _, options )

		if options and options.filePath then

			-- Streaming path: write content to the requested path and return it.
			local data = KSData.make( kFakeFileContent )
			local writtenPath = KSData.saveToUniquelyNamedFile( data, options.filePath )
			data:close()
			return KSPromises.resolvedPromiseP( 'data', writtenPath )

		else

			-- In-memory path: return a KSData object.
			local data = KSData.make( kFakeFileContent )
			return KSPromises.resolvedPromiseP( 'data', data )

		end

	end )

	rxTest:finally( function()
		catalogService:close()
		pcall( WFFileUtils.delete, tempFolder )
	end )

	return catalogService, wfCatalog, tempFolder

end

--------------------------------------------------------------------------------

-- Inserts a minimal asset doc with the fields needed to trigger a download.
-- originalDataPathP requires _serverProvidedMetadata.links["/rels/master"].href
-- to be present to proceed with the download rather than returning an error.

local function insertDownloadableAsset( rxTest, wfCatalog, assetId )

	local docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId )

	-- Ensure a master link is present so originalDataPathP proceeds to download.
	if not ( KSTableUtils.derefOpt( docValue, '_serverProvidedMetadata', 'links', '/rels/master' ) ) then

		local masterHref = '/v2/catalogs/abc/assets/' .. assetId .. '/master'
		KSTableUtils.setNested( docValue, masterHref, '_serverProvidedMetadata', 'links', '/rels/master', 'href' )

	end

	-- Ensure no existing local path so the download path is taken.
	if docValue._localOnly then
		docValue._localOnly.originalFilePath = nil
		docValue._localOnly.latestOriginal = nil
	end

	rxTest:waitFor( wfCatalog:docStore():applyOverlay( docValue ) )

	return docValue

end

--------------------------------------------------------------------------------
--[[!
	\brief On Android, verifies that originalDataPathP streams the download
	directly to disk (options.filePath is set on getBinaryP) rather than
	loading the file into memory, and that the resulting path is stored in
	the asset doc overlay.
]]--

function LrmCatOriginalsTest.rxTestAndroidStreamingDownloadWritesToDisk_testSerially( rxTest )

	if not WFPlatformInfo.isAndroid then
		return
	end

	rxTest:setTimeLimit( TEST_TIMEOUT )

	KSPrefs[ 'DownloadOriginals' ] = true

	local catalogService, wfCatalog, tempFolder = createCatalogServiceWithStubs( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	insertDownloadableAsset( rxTest, wfCatalog, assetId )

	-- Track what path getBinaryP was called with.
	local capturedFilePath = false
	local originalGetBinaryP = rawget( catalogService, 'getBinaryP' )
	rawset( catalogService, 'getBinaryP', function( self, url, options )
		capturedFilePath = options and options.filePath
		return originalGetBinaryP( self, url, options )
	end )

	local resultP = LrmCatOriginals.originalDataPathP( catalogService, assetId, false, 0 )
	local destPath = rxTest:getFirstValue( promiseToObservable( resultP ) )

	-- The HTTP layer must have been called with a filePath (streaming to disk).
	rxTest:expectNotEqual( nil, capturedFilePath )

	-- The returned path must exist on disk.
	rxTest:expectNotEqual( false, WFFileUtils.exists( destPath ) )

	-- The file must be inside our temp originals folder.
	rxTest:expectEqual( true, destPath:sub( 1, #tempFolder ) == tempFolder )

	-- The asset doc overlay must record the file path.
	local updatedDoc = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):take( 1 ) )

	rxTest:expectNotEqual( nil, updatedDoc._localOnly )
	rxTest:expectNotEqual( nil, updatedDoc._localOnly.originalFilePath )
	rxTest:expectEqual( destPath, updatedDoc._localOnly.originalFilePath )

end

--------------------------------------------------------------------------------
--[[!
	\brief On Android, verifies that the file size recorded in the doc overlay
	is read from disk (via WFFileUtils.fileAttributes) rather than from a
	KSData object in memory.
]]--

function LrmCatOriginalsTest.rxTestAndroidStreamingDownloadRecordsCorrectFileSize_testSerially( rxTest )

	if not WFPlatformInfo.isAndroid then
		return
	end

	rxTest:setTimeLimit( TEST_TIMEOUT )

	KSPrefs[ 'DownloadOriginals' ] = true

	local catalogService, wfCatalog = createCatalogServiceWithStubs( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	insertDownloadableAsset( rxTest, wfCatalog, assetId )

	local resultP = LrmCatOriginals.originalDataPathP( catalogService, assetId, false, 0 )
	local destPath = rxTest:getFirstValue( promiseToObservable( resultP ) )

	local updatedDoc = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):take( 1 ) )

	-- File size must be a positive number derived from the file on disk.
	local recordedSize = KSTableUtils.derefOpt( updatedDoc, '_localOnly', 'original', 'size' )

	rxTest:expectNotEqual( nil, recordedSize )
	rxTest:expectEqual( true, recordedSize > 0 )

	-- Cross-check: must match the actual file size on disk.
	local attrs = WFFileUtils.fileAttributes( destPath )
	rxTest:expectEqual( attrs.fileSize, recordedSize )

end

--------------------------------------------------------------------------------
--[[!
	\brief On non-Android platforms, verifies that the in-memory KSData
	download path is unchanged - getBinaryP is NOT called with options.filePath,
	and the result is still stored correctly in the doc overlay.
]]--

function LrmCatOriginalsTest.rxTestNonAndroidInMemoryPathUnchanged( rxTest )

	if WFPlatformInfo.isAndroid then
		return
	end

	rxTest:setTimeLimit( TEST_TIMEOUT )

	KSPrefs[ 'DownloadOriginals' ] = true

	local catalogService, wfCatalog, tempFolder = createCatalogServiceWithStubs( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	insertDownloadableAsset( rxTest, wfCatalog, assetId )

	-- Verify getBinaryP is NOT called with options.filePath on non-Android.
	local capturedFilePath = false
	local originalGetBinaryP = rawget( catalogService, 'getBinaryP' )
	rawset( catalogService, 'getBinaryP', function( self, url, options )
		capturedFilePath = options and options.filePath
		return originalGetBinaryP( self, url, options )
	end )

	local resultP = LrmCatOriginals.originalDataPathP( catalogService, assetId, false, 0 )
	local destPath = rxTest:getFirstValue( promiseToObservable( resultP ) )

	-- Non-Android must NOT set filePath on the download request.
	rxTest:expectEqual( nil, capturedFilePath )

	-- The file must still have been written to disk correctly.
	rxTest:expectNotEqual( false, WFFileUtils.exists( destPath ) )

	-- The file must be inside our temp originals folder.
	rxTest:expectEqual( true, destPath:sub( 1, #tempFolder ) == tempFolder )

	local updatedDoc = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):take( 1 ) )

	rxTest:expectNotEqual( nil, updatedDoc._localOnly )
	rxTest:expectNotEqual( nil, updatedDoc._localOnly.originalFilePath )
	rxTest:expectEqual( destPath, updatedDoc._localOnly.originalFilePath )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmCatOriginalsTest', LrmCatOriginalsTest )
