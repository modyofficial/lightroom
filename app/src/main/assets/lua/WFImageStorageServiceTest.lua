--[[----------------------------------------------------------------------------

WFImageStorageServiceTest.lua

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

	-- WF.core.lua
local KSData = require 'KSData'
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core.os
local KSPathUtils = require 'KSPathUtils'
local WFFileUtils = require 'WFFileUtils'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local WFConfiguration = require 'WFConfiguration'

	-- WF.oz_client.managed_catalog
local WFCatTestSession = require 'WFCatTestSession'
local WFCatUser = require 'WFCatUser'

--------------------------------------------------------------------------------

local WFImageStorageServiceTest = {}
local WFImageStorageService = false
local originalForceStageRedirection = false
local originalUuidInLowercaseHex = KSIdGenerator.uuidInLowercaseHex
local originalUploadInputs = false

--------------------------------------------------------------------------------

local kMB = 1024 * 1024

--------------------------------------------------------------------------------

local function restorePatchedDependencies()

	KSIdGenerator.uuidInLowercaseHex = originalUuidInLowercaseHex

	if WFImageStorageService and originalUploadInputs then
		WFImageStorageService.uploadInputs = originalUploadInputs
	end

end

--------------------------------------------------------------------------------

local function makeStubWFCatUser()

	return WFCatUser(
		'app://server-base',
		'00000000000000000000000000000000',
		':memory:' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.setUpClass()

	WFConfiguration.Tools = WFConfiguration.Tools or {}
	originalForceStageRedirection = WFConfiguration.Tools.ForceStageRedirection
	WFConfiguration.Tools.ForceStageRedirection = true

	package.loaded[ 'WFImageStorageService' ] = nil
	WFImageStorageService = require 'WFImageStorageService'
	originalUploadInputs = WFImageStorageService.uploadInputs

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.setUp()

	restorePatchedDependencies()

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.tearDown()

	restorePatchedDependencies()

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.tearDownClass()

	restorePatchedDependencies()

	WFConfiguration.Tools = WFConfiguration.Tools or {}
	WFConfiguration.Tools.ForceStageRedirection = originalForceStageRedirection

	package.loaded[ 'WFImageStorageService' ] = nil
	WFImageStorageService = require 'WFImageStorageService'

end

--------------------------------------------------------------------------------

local function seekWriteBigFile( fileHandle, offset )

	local maxInt32 = 2 ^ 31

	fileHandle:seek( 'set', math.min( offset, maxInt32 - 1 ) )
	fileHandle:write( 'A' )

	local remainingOffset = offset - maxInt32

	while remainingOffset > 0 do
		fileHandle:seek( 'end', math.min( remainingOffset, maxInt32 - 1 ) )
		fileHandle:write( 'A' )
		remainingOffset = remainingOffset - maxInt32
	end

end

--------------------------------------------------------------------------------

local function createTempFolder( rxTest )

	local folderPath = KSPathUtils.child(
		KSPathUtils.getStandardFilePath( 'temp' ),
		string.format( '%s_%s', rxTest:testName(), KSIdGenerator.uuidInLowercaseHex() ) )

	WFFileUtils.mkdir( folderPath )

	rxTest:finally( function()
		WFFileUtils.delete( folderPath )
	end )

	return folderPath

end

--------------------------------------------------------------------------------

local function makeFileOfSize( rxTest, folderPath, fileName, fileSize )

	local filePath = KSPathUtils.child( folderPath, fileName )
	local fileHandle = io.open( filePath, 'w' )

	rxTest:expectEqual( true, fileHandle ~= nil )
	seekWriteBigFile( fileHandle, fileSize - 1 )
	fileHandle:close()

	rxTest:expectEqual( fileSize, WFFileUtils.fileAttributes( filePath ).fileSize )

	return filePath

end

--------------------------------------------------------------------------------

local function createCatalogForTest( rxTest )

	local catalogTestSession = WFCatTestSession( rxTest )
	local wfCatalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	rxTest:finally( function()
		catalogTestSession:close()
	end )

	return wfCatalog

end

--------------------------------------------------------------------------------

local function makeInputsFromPaths( filePaths )

	local inputs = {}
	local inputIdLookup = {}

	for _, filePath in ipairs( filePaths ) do

		local inputId = KSIdGenerator.uuidInLowercaseHex()
		local fileSize = WFFileUtils.fileAttributes( filePath ).fileSize

		inputs[ #inputs + 1 ] = {
			path = filePath,
			length = fileSize,
			id = inputId
		}

		inputIdLookup[ inputId ] = true

	end

	return inputs, inputIdLookup

end

--------------------------------------------------------------------------------

local function expectUploadedUrlPair( rxTest, uploadedPair, expectedPath, expectedId )

	rxTest:expectEqual( expectedPath, uploadedPair.path )
	rxTest:expectEqual( expectedId, uploadedPair.id )
	rxTest:expectEqual( 'string', type( uploadedPair.get ) )
	rxTest:expectEqual( true, uploadedPair.get ~= '' )
	rxTest:expectEqual( 'string', type( uploadedPair.put ) )
	rxTest:expectEqual( true, uploadedPair.put ~= '' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromDataListUsesOrderedFinalOutputs( rxTest )

	local dataA = KSData.make( 'A' )
	local dataB = KSData.make( 'BB' )
	local observedProgress = false
	local finalOutputs = nil
	local nextId = 0
	local wfCatUser = makeStubWFCatUser()

	rxTest:finally( function()
		dataA:close()
		dataB:close()
		wfCatUser:close()
		restorePatchedDependencies()
	end )

	KSIdGenerator.uuidInLowercaseHex = function()
		nextId = nextId + 1
		return string.format( 'input-id-%d', nextId )
	end

	WFImageStorageService.uploadInputs = function( _, inputs )

		rxTest:expectEqual( 2, #inputs )
		rxTest:expectEqual( dataA, inputs[ 1 ].data )
		rxTest:expectEqual( dataB, inputs[ 2 ].data )

		return Observable.create( function( observer )
			observer:onNext( {}, { percentComplete = 0.5 } )
			observer:onNext( {
				[ inputs[ 2 ].id ] = {
					data = dataB,
					length = KSData.length( dataB ),
					id = inputs[ 2 ].id,
					get = 'https://storage.example.com/b',
					put = 'https://upload.example.com/b',
				},
				[ inputs[ 1 ].id ] = {
					data = dataA,
					length = KSData.length( dataA ),
					id = inputs[ 1 ].id,
					get = 'https://storage.example.com/a',
					put = 'https://upload.example.com/a',
				},
			} )
			observer:onCompleted()
		end )

	end

	rxTest:waitFor( WFImageStorageService.uploadFromDataList( wfCatUser, { dataA, dataB } )
		:map( function( uploadOutputs, progress )

			if progress ~= nil then

				observedProgress = true
				rxTest:expectEqual( 0.5, progress.percentComplete )

			else

				finalOutputs = uploadOutputs

			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( true, observedProgress )
	rxTest:expectEqual( 2, #finalOutputs )
	rxTest:expectEqual( dataA, finalOutputs[ 1 ].data )
	rxTest:expectEqual( dataB, finalOutputs[ 2 ].data )
	rxTest:expectEqual( 'input-id-1', finalOutputs[ 1 ].id )
	rxTest:expectEqual( 'input-id-2', finalOutputs[ 2 ].id )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromDataDelegatesToUploadFromDataList( rxTest )

	local data = KSData.make( 'delegation' )
	local observedProgress = false
	local finalOutput = nil
	local capturedWfCatUser = nil
	local capturedDataList = nil
	local expectedOutput = {
		data = data,
		length = KSData.length( data ),
		id = 'delegated-id',
		get = 'https://storage.example.com/delegated',
		put = 'https://upload.example.com/delegated'
	}
	local wfCatUser = makeStubWFCatUser()
	local originalUploadFromDataList = WFImageStorageService.uploadFromDataList

	rxTest:finally( function()
		WFImageStorageService.uploadFromDataList = originalUploadFromDataList
		data:close()
		wfCatUser:close()
	end )

	WFImageStorageService.uploadFromDataList = function( receivedWfCatUser, dataList )

		capturedWfCatUser = receivedWfCatUser
		capturedDataList = dataList

		return Observable.create( function( observer )
			observer:onNext( {}, { percentComplete = 0.25 } )
			observer:onNext( { expectedOutput } )
			observer:onCompleted()
		end )

	end

	rxTest:waitFor( WFImageStorageService.uploadFromData( wfCatUser, data )
		:map( function( uploadOutput, progress )

			if progress ~= nil then
				observedProgress = true
			else
				finalOutput = uploadOutput
			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( wfCatUser, capturedWfCatUser )
	rxTest:expectEqual( 1, #capturedDataList )
	rxTest:expectEqual( data, capturedDataList[ 1 ] )
	rxTest:expectEqual( true, observedProgress )
	rxTest:expectEqual( expectedOutput, finalOutput )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromDataListThrowsOnMissingOrderedOutput( rxTest )

	local dataA = KSData.make( 'A' )
	local dataB = KSData.make( 'BB' )
	local nextId = 0
	local wfCatUser = makeStubWFCatUser()

	rxTest:finally( function()
		dataA:close()
		dataB:close()
		wfCatUser:close()
		restorePatchedDependencies()
	end )

	KSIdGenerator.uuidInLowercaseHex = function()
		nextId = nextId + 1
		return string.format( 'input-id-%d', nextId )
	end

	WFImageStorageService.uploadInputs = function( _, inputs )

		return Observable.just( {
			[ inputs[ 1 ].id ] = {
				data = dataA,
				length = KSData.length( dataA ),
				id = inputs[ 1 ].id,
				get = 'https://storage.example.com/a',
				put = 'https://upload.example.com/a'
			}
		} )

	end

	rxTest:expectOnlyError(
		WFImageStorageService.uploadFromDataList( wfCatUser, { dataA, dataB } ),
		'Storage upload result missing output for input 2' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromFilePath_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )

	local folderPath = createTempFolder( rxTest )
	local filePath = makeFileOfSize( rxTest, folderPath, 'single-upload.jpg', 512 * 1024 )
	local wfCatalog = createCatalogForTest( rxTest )

	local uploadedPair = rxTest:getLastValue(
		WFImageStorageService.uploadFromFilePath( wfCatalog:ozUser(), filePath ) )

	rxTest:expectEqual( filePath, uploadedPair.path )
	rxTest:expectEqual( 'string', type( uploadedPair.id ) )
	rxTest:expectEqual( true, uploadedPair.id ~= '' )
	rxTest:expectEqual( 'string', type( uploadedPair.get ) )
	rxTest:expectEqual( true, uploadedPair.get ~= '' )
	rxTest:expectEqual( 'string', type( uploadedPair.put ) )
	rxTest:expectEqual( true, uploadedPair.put ~= '' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadInputs_MultipleFiles_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )

	local folderPath = createTempFolder( rxTest )
	local filePathA = makeFileOfSize( rxTest, folderPath, 'multi-a.jpg', 256 * 1024 )
	local filePathB = makeFileOfSize( rxTest, folderPath, 'multi-b.jpg', 384 * 1024 )
	local wfCatalog = createCatalogForTest( rxTest )

	local inputs = {
		{
			path = filePathA,
			length = WFFileUtils.fileAttributes( filePathA ).fileSize,
			id = KSIdGenerator.uuidInLowercaseHex()
		},
		{
			path = filePathB,
			length = WFFileUtils.fileAttributes( filePathB ).fileSize,
			id = KSIdGenerator.uuidInLowercaseHex()
		}
	}

	local uploadOutputs = rxTest:getLastValue(
		WFImageStorageService.uploadInputs( wfCatalog:ozUser(), inputs ) )

	rxTest:expectEqual( true, uploadOutputs[ inputs[ 1 ].id ] ~= nil )
	rxTest:expectEqual( true, uploadOutputs[ inputs[ 2 ].id ] ~= nil )

	expectUploadedUrlPair( rxTest, uploadOutputs[ inputs[ 1 ].id ], filePathA, inputs[ 1 ].id )
	expectUploadedUrlPair( rxTest, uploadOutputs[ inputs[ 2 ].id ], filePathB, inputs[ 2 ].id )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadInputs_BatchSizeOverFive_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	local folderPath = createTempFolder( rxTest )
	local sourcePath = makeFileOfSize( rxTest, folderPath, 'batch-source.jpg', 192 * 1024 )
	local wfCatalog = createCatalogForTest( rxTest )

	local filePaths = {
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
	}

	local inputs, inputIdLookup = makeInputsFromPaths( filePaths )
	local uploadOutputs = rxTest:getLastValue(
		WFImageStorageService.uploadInputs( wfCatalog:ozUser(), inputs ) )

	local numUploaded = 0

	for inputId in pairs( inputIdLookup ) do

		local uploadedPair = uploadOutputs[ inputId ]

		rxTest:expectEqual( true, uploadedPair ~= nil )
		rxTest:expectEqual( sourcePath, uploadedPair.path )
		rxTest:expectEqual( inputId, uploadedPair.id )
		rxTest:expectEqual( true, type( uploadedPair.get ) == 'string' and uploadedPair.get ~= '' )
		rxTest:expectEqual( true, type( uploadedPair.put ) == 'string' and uploadedPair.put ~= '' )

		numUploaded = numUploaded + 1

	end

	rxTest:expectEqual( #inputs, numUploaded )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromFilePath_EmitsProgress_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	local folderPath = createTempFolder( rxTest )
	local filePath = makeFileOfSize( rxTest, folderPath, 'progress-single.jpg', 4 * kMB )
	local wfCatalog = createCatalogForTest( rxTest )

	local events = {}
	local progressCount = 0
	local progressWithPercentCount = 0
	local previousPercent = 0

	rxTest:waitFor( WFImageStorageService.uploadFromFilePath( wfCatalog:ozUser(), filePath )
		:map( function( uploadOutput, progress )

			events[ #events + 1 ] = {
				uploadOutput = uploadOutput,
				progress = progress
			}

			if progress ~= nil then

				progressCount = progressCount + 1

				local percentComplete = progress.percentComplete
				rxTest:expectEqual( 'number', type( percentComplete ) )
				rxTest:expectEqual( true, percentComplete >= 0 )
				rxTest:expectEqual( true, percentComplete <= 1 )
				rxTest:expectEqual( true, percentComplete >= previousPercent )
				previousPercent = percentComplete

				progressWithPercentCount = progressWithPercentCount + 1

			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( true, #events > 0 )
	rxTest:expectEqual( true, progressCount > 0 )
	rxTest:expectEqual( true, progressWithPercentCount > 0 )

	local lastEvent = events[ #events ]

	rxTest:expectEqual( nil, lastEvent.progress )
	rxTest:expectEqual( filePath, lastEvent.uploadOutput.path )
	rxTest:expectEqual( 'string', type( lastEvent.uploadOutput.id ) )
	rxTest:expectEqual( true, lastEvent.uploadOutput.id ~= '' )
	rxTest:expectEqual( 'string', type( lastEvent.uploadOutput.get ) )
	rxTest:expectEqual( true, lastEvent.uploadOutput.get ~= '' )
	rxTest:expectEqual( 'string', type( lastEvent.uploadOutput.put ) )
	rxTest:expectEqual( true, lastEvent.uploadOutput.put ~= '' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadInputs_MultipleFiles_EmitsAggregateProgress_testNightly( rxTest )

	rxTest:setTimeLimit( 300 )

	local folderPath = createTempFolder( rxTest )
	local sourcePath = makeFileOfSize( rxTest, folderPath, 'progress-multi.jpg', 3 * kMB )
	local wfCatalog = createCatalogForTest( rxTest )

	local filePaths = {
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
		sourcePath,
	}

	local inputs, inputIdLookup = makeInputsFromPaths( filePaths )
	local finalMapEvents = 0
	local finalMapValue = nil
	local sawAnyProgress = false
	local previousPercent = 0
	local progressEvents = 0

	rxTest:waitFor( WFImageStorageService.uploadInputs( wfCatalog:ozUser(), inputs )
		:map( function( uploadOutput, progress )

			if progress ~= nil then

				sawAnyProgress = true
				progressEvents = progressEvents + 1

				local percentComplete = progress.percentComplete
				rxTest:expectEqual( 'number', type( percentComplete ) )
				rxTest:expectEqual( true, percentComplete >= 0 )
				rxTest:expectEqual( true, percentComplete <= 1 )
				rxTest:expectEqual( true, percentComplete >= previousPercent )
				previousPercent = percentComplete

			elseif type( uploadOutput ) == 'table' and uploadOutput.id == nil then

				finalMapEvents = finalMapEvents + 1
				finalMapValue = uploadOutput

			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( true, sawAnyProgress )
	rxTest:expectEqual( true, progressEvents > 0 )
	rxTest:expectEqual( 1, finalMapEvents )
	rxTest:expectEqual( true, finalMapValue ~= nil )

	for inputId in pairs( inputIdLookup ) do

		local uploadedPair = finalMapValue[ inputId ]

		rxTest:expectEqual( true, uploadedPair ~= nil )
		rxTest:expectEqual( sourcePath, uploadedPair.path )
		rxTest:expectEqual( inputId, uploadedPair.id )
		rxTest:expectEqual( true, type( uploadedPair.get ) == 'string' and uploadedPair.get ~= '' )
		rxTest:expectEqual( true, type( uploadedPair.put ) == 'string' and uploadedPair.put ~= '' )

	end

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromDataListUsesOrderedFinalOutputs_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )

	local dataA = KSData.make( 'A' )
	local dataB = KSData.make( 'BB' )
	local observedProgress = false
	local finalOutputs = nil
	local wfCatalog = createCatalogForTest( rxTest )

	rxTest:finally( function()
		dataA:close()
		dataB:close()
	end )

	rxTest:waitFor( WFImageStorageService.uploadFromDataList( wfCatalog:ozUser(), { dataA, dataB } )
		:map( function( uploadOutputs, progress )

			if progress ~= nil then
				observedProgress = true
			else
				finalOutputs = uploadOutputs
			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( true, observedProgress )
	rxTest:expectEqual( 2, #finalOutputs )
	rxTest:expectEqual( dataA, finalOutputs[ 1 ].data )
	rxTest:expectEqual( dataB, finalOutputs[ 2 ].data )
	rxTest:expectEqual( KSData.length( dataA ), finalOutputs[ 1 ].length )
	rxTest:expectEqual( KSData.length( dataB ), finalOutputs[ 2 ].length )
	rxTest:expectEqual( 'string', type( finalOutputs[ 1 ].id ) )
	rxTest:expectEqual( true, finalOutputs[ 1 ].id ~= '' )
	rxTest:expectEqual( 'string', type( finalOutputs[ 2 ].id ) )
	rxTest:expectEqual( true, finalOutputs[ 2 ].id ~= '' )
	rxTest:expectEqual( 'string', type( finalOutputs[ 1 ].get ) )
	rxTest:expectEqual( true, finalOutputs[ 1 ].get ~= '' )
	rxTest:expectEqual( 'string', type( finalOutputs[ 2 ].get ) )
	rxTest:expectEqual( true, finalOutputs[ 2 ].get ~= '' )
	rxTest:expectEqual( 'string', type( finalOutputs[ 1 ].put ) )
	rxTest:expectEqual( true, finalOutputs[ 1 ].put ~= '' )
	rxTest:expectEqual( 'string', type( finalOutputs[ 2 ].put ) )
	rxTest:expectEqual( true, finalOutputs[ 2 ].put ~= '' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestUploadFromData_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )

	local data = KSData.make( 'delegation' )
	local observedProgress = false
	local finalOutput = nil
	local wfCatalog = createCatalogForTest( rxTest )

	rxTest:finally( function()
		data:close()
	end )

	rxTest:waitFor( WFImageStorageService.uploadFromData( wfCatalog:ozUser(), data )
		:map( function( uploadOutput, progress )

			if progress ~= nil then
				observedProgress = true
			else
				finalOutput = uploadOutput
			end

			return true

		end )
		:takeLast( 0 ) )

	rxTest:expectEqual( true, observedProgress )
	rxTest:expectEqual( data, finalOutput.data )
	rxTest:expectEqual( KSData.length( data ), finalOutput.length )
	rxTest:expectEqual( 'string', type( finalOutput.id ) )
	rxTest:expectEqual( true, finalOutput.id ~= '' )
	rxTest:expectEqual( 'string', type( finalOutput.get ) )
	rxTest:expectEqual( true, finalOutput.get ~= '' )
	rxTest:expectEqual( 'string', type( finalOutput.put ) )
	rxTest:expectEqual( true, finalOutput.put ~= '' )

end

--------------------------------------------------------------------------------

function WFImageStorageServiceTest.rxTestInvalidArgsThrow( rxTest )

	local validData = KSData.make( 'abc' )
	local wfCatUser = makeStubWFCatUser()

	rxTest:finally( function()
		validData:close()
		wfCatUser:close()
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadInputs( nil, {} )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromData( {}, 'not-ksdata' )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromDataList( wfCatUser, validData )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromDataList( wfCatUser, {} )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromDataList( wfCatUser, { 'not-ksdata' } )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromFilePath( {}, 12345 )
	end )

	rxTest:expectError( function()
		WFImageStorageService.uploadFromData( nil, validData )
	end )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFImageStorageServiceTest', WFImageStorageServiceTest )
