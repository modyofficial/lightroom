--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2019 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]--

	-- RxLua
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core.utils
local WFArguments = require 'WFArguments'
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require 'KSPathUtils'
local KSTableUtils = require 'KSTableUtils'
local WFRxScheduler = require 'WFRxScheduler'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog.sync
local WFCatSyncClientBase = require 'WFCatSyncClientBase'
local WFOzUserTestSession = require 'WFOzUserTestSession'
local WFCatUser = require 'WFCatUser'
local WFCatalog = require 'WFCatalog'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'

	-- WF.web.json
local KSJsonEncoder = require 'KSJsonEncoder'
local KSJsonDecoder = require 'KSJsonDecoder'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )

--------------------------------------------------------------------------------

-- Common setup function for space prioritization tests
local function setupSpacePrioritizationTest( rxTest )
	
	-- Create a simple mock catalog without complex HTTP responses
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local optIndexSpecScript = wfCatalog:indexStore():indexSpecScript() or 'WFCatIndexDefinitions.lua'
	
	local syncClientOptions = {
		serverBase = wfCatalog:ozUser():serverBaseUrl(),
		userId = wfCatalog:ozUserId(),
		userInfoCacheFolder = wfCatalog:ozUser():userInfoCacheFolder(),
		catalogId = wfCatalog:ozCatalogId(),
		rootCatalogPath = wfCatalog:fileSpec():rootPath(),
		docStorePath = wfCatalog:fileSpec():docStorePath(),
		indexSpecScript = optIndexSpecScript,
		testMode = true -- Only used by unit tests
	}

	local syncClientBase = WFCatSyncClientBase( syncClientOptions )

	-- Access the space feeds manager and catalog puller for verification
	local spaceFeedsManager = syncClientBase:getSpaceFeedsManager()
	local catalogPuller = syncClientBase:getCatalogPuller()

	-- Verify that space feeds manager is available
	rxTest:expectNotEqual( spaceFeedsManager, false )
	rxTest:expectNotEqual( catalogPuller, false )

	-- Test space IDs
	local spaceId1 = KSIdGenerator.uuidInLowercaseHex()
	local spaceId2 = KSIdGenerator.uuidInLowercaseHex()
	
	-- Return all the objects needed for testing
	return {
		syncClientBase = syncClientBase,
		spaceFeedsManager = spaceFeedsManager,
		catalogPuller = catalogPuller,
		spaceId1 = spaceId1,
		spaceId2 = spaceId2
	}
end

--==============================================================================

-- @mark WFCatSyncClientBaseTest namespace

--------------------------------------------------------------------------------

local WFCatSyncClientBaseTest = {}

--------------------------------------------------------------------------------

local function stripWobblyBits( changedDocsResult )

	changedDocsResult.continueFrom = '<number>'

	for i, doc in ipairs( changedDocsResult ) do
	
		doc._serverProvidedMetadata = nil
		
		if doc.type ~= 'asset' then
			doc._revId = nil
		end
		
		if type( doc ) == 'table' then
		
			for key, value in pairs( doc ) do
			
				if key == '_changeCounter' then
				
					doc[ key ] = '<number>'
				
				end
			
			end
		
		end
		
	end

	return changedDocsResult

end

--------------------------------------------------------------------------------

local function sortByDocId( docs )

	table.sort( docs, function( a, b ) return a._id < b._id end )
	return docs
	
end

--------------------------------------------------------------------------------

local function observeIsOnOz( rxTest, catalog, docId )

	return rxTest:observe( catalog:docStore():ongoingDocValue( docId )
		:map( function( docValue )

			local isLabeledOz = not not ( docValue._labels and docValue._labels.oz )
			
			return isLabeledOz

		end )
	)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestSyncInfrastructureSetup_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )
	rxTest:makeVerbose()
	
	local userTestSession = WFOzUserTestSession( rxTest, { 
											suppressStoreTokens = true,
											v2 = true 
								} )
	
	local user
	local catSpec
	local catalog
	
	local userInfoCachePath = KSPathUtils.child( KSPathUtils.getStandardFilePath 'temp', 'userCache' )
	local docStoreRootPath = KSPathUtils.getStandardFilePath 'temp'
	
	rxTest:expectSingleValue( userTestSession:getCleanOzAccount()
		
		:flatMapLatest( function( userId )
		
			check( 'uuid' )
			
			user = WFCatUser( userTestSession:ozServerBaseUrl(), userId, userInfoCachePath )
			
			rxTest:finally( function()
			
				local userDocStore = user:userInfoCache()
				
				userDocStore:haltAndDelete()
				
			end )
			
			local accessToken, refreshToken = userTestSession:accessAndRefreshTokens()
			
			return user:storeTokens( accessToken, refreshToken )
				:concat( Rx.Observable.just( true ) )
				:flatMapLatest( function()
				
					return user:createCatalog( 'lightroom' )
					
				end )
			
		end )
		
		:map( function( catalogSpec )
		
			check( 'WFCatSpec' )
			
			catSpec = catalogSpec
			
			catalog = WFCatalog( catalogSpec, docStoreRootPath, { } )
			
			rxTest:finally( function()
			
				catalog:docStore():haltAndDelete()
				catalog:indexStore():haltAndDelete()
				
			end )
			
			return true
			
		end ), true )
		
	
	rxTest:expectSingleValue(

		catalog:docStore():changedDocs { fromChangeCounter = 0 },

		{
			continueFrom = 1,
		} )
		
	-- push album doc ...

	local albumId = KSIdGenerator.uuidInLowercaseHex()

	local albumDocUrl = string.format( '%s/albums/%s',
										  catSpec:catalogHref(),
										  albumId )

	local albumDocContent = KSJsonEncoder.encodeOzUploadJson {
		subtype = 'collection',
		payload = {
			name = "WFCatSyncClientBaseTest album",
			
		},
	}

	local albumDocPutArgs = {
		requestHeaders = {
			{ header = 'Content-Type', value = 'application/json' },
			{ header = 'Accept', value = 'application/json' },
		},
	}

	rxTest:expectOnlyCompleted(
		catSpec:put( albumDocUrl, albumDocContent, albumDocPutArgs )
			:filter( function() return false end ) )
	
	local optIndexSpecScript = catalog:indexStore():indexSpecScript() 
								or 'WFCatIndexDefinitions.lua'
								
	local optSyncClientImpName = 'WFCatSyncClientImp'
	
	local options = {
		syncClientImpName = optSyncClientImpName,
		serverBase = catalog:ozUser():serverBaseUrl(),
		userId = catalog:ozUserId(),
		userInfoCacheFolder = catalog:ozUser():userInfoCacheFolder(),
		catalogId = catalog:ozCatalogId(),
		catalogDoc = catalog:ozCatalogSpec():catalogDoc(),
		indexSpecScript = optIndexSpecScript,
		rootCatalogPath = catalog:fileSpec():rootPath(),
		docStorePath = catalog:fileSpec():docStorePath(),
		testMode = true -- Only used by unit tests.
	}
	
	local syncClientBase = WFCatSyncClientBase( options )
	
	rxTest:expectOnlyCompleted( syncClientBase:startSync( true ) )
	
	-- check that we got the value from Oz
	
	local expectedDocUpdates = 
		{
			{
				_changeCounter = "<number>",
				_id = catalog:ozCatalogId(),
				_labels = {
					oz = true,
				},
				_localId = 2,
				name = "lightroom",
				subtype = "lightroom",
				type = "catalog",
			},
			{
				_changeCounter = '<number>',
				_id = albumId,
				_labels = {
					oz = true,
				},
				_localId = 1,
				name = "WFCatSyncClientBaseTest album",
				subtype = "collection",
				type = "album",
			},
			continueFrom = '<number>',
		}
	
	local docUpdates = {}
	
	local changedDocsObserver = rxTest:observe(
			catalog:docStore():scannedFilteredMappedChangesFeedSince( "WFCatMetadataPullerTest" , "reportAllChanges", {}, 2 )
		:map( function( doc )
			docUpdates[ #docUpdates + 1 ] = KSTableUtils.shallowcopy( doc )
			return sortByDocId( docUpdates )
		end )
		:map( stripWobblyBits ) )

	changedDocsObserver:expectDataWithinTime( 40, sortByDocId( expectedDocUpdates ) )

	changedDocsObserver:dispose()
	
	-- update album locally so it can sync
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
			_id = albumId,
			name = "WFCatSyncClientBaseTest album 2",
		} )
		
	-- verify local change is up on Oz
	
	local observeAlbumIsOnOz = observeIsOnOz( rxTest, catalog, albumId )
	observeAlbumIsOnOz:expectDataWithinTime( 40, true )
	
	rxTest:expectSingleValue(
		catSpec:get( albumDocUrl )
			:map( KSJsonDecoder.decodeWebSafeJson )
			:map( function( docValue )
			
				return KSTableUtils.derefOpt( docValue, 'payload', 'name' )
				
			end ),
		'WFCatSyncClientBaseTest album 2' )
	
	-- stop sync so local changes don't get up to Oz
	
	rxTest:expectOnlyCompleted( syncClientBase:stopSync() )
	
	rxTest:sleep( 5 )

	-- change local value
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
			_id = albumId,
			name = "WFCatSyncClientBaseTest reverted",
		} )
		
	rxTest:sleep( 5 )
	
	-- run request again to verify that the local change hasn't made it to Oz
	
	rxTest:expectSingleValue(
		catSpec:get( albumDocUrl )
			:map( KSJsonDecoder.decodeWebSafeJson )
			:map( function( docValue )
			
				return KSTableUtils.derefOpt( docValue, 'payload', 'name' )
				
			end ),
		'WFCatSyncClientBaseTest album 2' )
		
	syncClientBase:close()
	
end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestPrioritizeSpaceSync( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test the complete WFCatSyncClientBase:prioritizeSpaceSync functionality:
	-- 1. Pause catalog puller
	-- 2. Delegate to space feeds manager
	-- 3. Set up 2-second auto-resume timer
	-- 4. Verify prioritization state management
	-- 5. Test 2-second timeout behavior

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1

	-- Note: We don't start the catalog puller with getUpdatesOnce() because it requires
	-- authentication tokens that aren't available in the mock catalog.
	-- Instead, we simulate the catalog puller running by manually starting it.

	syncClientBase:startSync()
	
	-- Verify catalog puller is running initially
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Test 1: Call WFCatSyncClientBase:prioritizeSpaceSync
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )

	-- Verify the method returns an Observable that emits true
	rxTest:expectSingleValue( prioritizeResult, true )

	-- Test 2: Verify catalog puller was paused immediately
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 3: Verify space feeds manager prioritization state
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )

	-- Test 4: Verify state persists for a short time
	rxTest:waitFor( Observable.timer( 1, WFRxScheduler.sharedScheduler() ) )
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 5: Wait for 2-second timeout and verify auto-resume behavior
	-- Note: We use a slightly longer wait to account for timing variations
	rxTest:waitFor( Observable.timer( 2, WFRxScheduler.sharedScheduler() ) )

	-- After 2 seconds, the timer should have fired and:
	-- 1. Catalog puller should be resumed (since it was running before)
	-- 2. Space prioritization should be stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )  -- Should be resumed
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Should be cleared

	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestPrioritizeSpaceSyncFast( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test the immediate effects of WFCatSyncClientBase:prioritizeSpaceSync functionality
	-- without waiting for the 2-second timeout (for faster test execution)

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1
	local spaceId2 = testData.spaceId2
	
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Test 1: Call WFCatSyncClientBase:prioritizeSpaceSync
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )

	-- Verify the method returns an Observable that emits true
	rxTest:expectSingleValue( prioritizeResult, true )

	-- Test 2: Verify catalog puller was paused
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 3: Verify space feeds manager prioritization state
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )

	-- Test 4: Verify that timer is set up and state persists
	rxTest:waitFor( Observable.timer( 0.1, WFRxScheduler.sharedScheduler() ) )
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 5: Test prioritization of a different space
	local prioritizeResult2 = syncClientBase:prioritizeSpaceSync( spaceId2 )
	rxTest:expectSingleValue( prioritizeResult2, true )

	-- Should switch to the new space
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId2 )

	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestPrioritizeSpaceSyncWhenCatalogPullerStopped( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test the prioritizeSpaceSync behavior when catalog puller is initially stopped
	-- In this case, the catalog puller should remain stopped after the timeout

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1

	-- Ensure catalog puller is stopped initially (default state)
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 1: Call WFCatSyncClientBase:prioritizeSpaceSync
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )

	-- Verify the method returns an Observable that emits true
	rxTest:expectSingleValue( prioritizeResult, true )

	-- Test 2: Verify catalog puller remains stopped (it was already stopped)
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Test 3: Verify space feeds manager prioritization state
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )

	-- Test 4: Wait for 2-second timeout and verify behavior
	rxTest:waitFor( Observable.timer( 2, WFRxScheduler.sharedScheduler() ) )

	-- After 2 seconds, the timer should have fired and:
	-- 1. Catalog puller should remain stopped (since it wasn't running before)
	-- 2. Space prioritization should be stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )  -- Should remain stopped
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Should be cleared

	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestStartStopSyncNormalCase( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test that startSync and stopSync work normally when there is no
	-- space prioritization active (no harm from handleSyncCallDuringSpacePrioritization)

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	
	-- Verify initial state
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )
	
	-- Verify initial state - no prioritization active
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Test startSync works normally
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Verify flag state hasn't changed
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Test stopSync works normally
	syncClientBase:stopSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify flag state still hasn't changed
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Test multiple calls work normally
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Verify flag state remains unchanged
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	syncClientBase:stopSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify flag state still remains unchanged
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestStartSyncInterruptsPrioritization( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test that startSync during space prioritization interrupts the prioritization
	-- and calls stopPrioritizeSpaceSync without calling resumeNormalSyncBehavior

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1
	
	-- Start with catalog puller stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify initial state
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Start space prioritization
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )
	rxTest:expectSingleValue( prioritizeResult, true )
	
	-- Verify prioritization is active
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	
	-- Verify prioritization state was properly set
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Call startSync during prioritization - this should interrupt
	syncClientBase:startSync()
	
	-- Verify prioritization was interrupted
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Cleared
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )  -- Resumed by startSync
	
	-- Verify prioritization was interrupted and flags were cleared
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	
	-- Wait to ensure timeout doesn't trigger
	rxTest:waitFor( Observable.timer( 3, WFRxScheduler.sharedScheduler() ) )
	
	-- Verify state remains as expected (no additional changes from timeout)
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestStopSyncInterruptsPrioritization( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test that stopSync during space prioritization interrupts the prioritization
	-- and calls stopPrioritizeSpaceSync without calling resumeNormalSyncBehavior

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1
	
	-- Start with catalog puller running
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Verify initial state
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Start space prioritization
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )
	rxTest:expectSingleValue( prioritizeResult, true )
	
	-- Verify prioritization is active and puller is stopped
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify prioritization state was properly set
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Call stopSync during prioritization - this should interrupt
	syncClientBase:stopSync()
	
	-- Verify prioritization was interrupted
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Cleared
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )  -- Stopped by stopSync
	
	-- Verify prioritization was interrupted and flags were cleared
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	
	-- Wait to ensure timeout doesn't trigger
	rxTest:waitFor( Observable.timer( 3, WFRxScheduler.sharedScheduler() ) )
	
	-- Verify state remains as expected (no additional changes from timeout)
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify flags remain cleared
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	
	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestPrioritizationTimeoutCompletesNaturally( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test that when no sync calls interrupt prioritization, the timeout
	-- completes naturally and calls resumeNormalSyncBehavior

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1
	
	-- Start with catalog puller running
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	
	-- Verify initial state
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Start space prioritization
	local prioritizeResult = syncClientBase:prioritizeSpaceSync( spaceId1 )
	rxTest:expectSingleValue( prioritizeResult, true )
	
	-- Verify prioritization is active and puller is stopped
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	
	-- Verify prioritization state was properly set
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	
	-- Wait for timeout to complete naturally (2 seconds in unit tests)
	rxTest:waitFor( Observable.timer( 3, WFRxScheduler.sharedScheduler() ) )
	
	-- Verify timeout completed and normal sync behavior resumed
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Cleared
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )  -- Resumed to original state
	
	-- Verify flags were cleared after natural timeout completion
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )
	
	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestPrioritizeSpaceSyncRepeatedlyResumesProperly( rxTest )

	rxTest:setTimeLimit( 8 )

	-- Test that calling prioritizeSpaceSync() twice with the same space ID
	-- correctly preserves the original catalog running state and resumes sync properly.
	-- This tests the fix for the issue where repeated calls would always result in
	-- catalogWasRunning being false, preventing normal sync from resuming.

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local spaceFeedsManager = testData.spaceFeedsManager
	local catalogPuller = testData.catalogPuller
	local spaceId1 = testData.spaceId1

	-- Start with catalog puller running
	syncClientBase:startSync()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Verify initial state - no prioritization active
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )
	rxTest:expectEqual( syncClientBase._originalCatalogWasRunning, false )

	-- Test 1: First call to prioritizeSpaceSync
	local prioritizeResult1 = syncClientBase:prioritizeSpaceSync( spaceId1 )
	rxTest:expectSingleValue( prioritizeResult1, true )

	-- Verify catalog puller was paused and original state was captured
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )  -- Paused
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )
	rxTest:expectEqual( syncClientBase._originalCatalogWasRunning, true )  -- Original state preserved
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )

	-- Test 2: Second call to prioritizeSpaceSync with the same space ID
	-- This should preserve the original catalog running state
	local prioritizeResult2 = syncClientBase:prioritizeSpaceSync( spaceId1 )
	rxTest:expectSingleValue( prioritizeResult2, true )

	-- Verify that:
	-- 1. Catalog puller remains paused
	-- 2. Space prioritization continues with the same space
	-- 3. Original catalog running state is still preserved (this is the key fix)
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )  -- Still paused
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, spaceId1 )  -- Same space
	rxTest:expectEqual( syncClientBase._originalCatalogWasRunning, true )  -- CRITICAL: Still true
	rxTest:expectNotEqual( syncClientBase._spacePrioritizationTimeoutSubscription, false )

	-- Test 3: Wait for natural timeout completion (2 seconds in unit tests)
	rxTest:waitFor( Observable.timer( 3, WFRxScheduler.sharedScheduler() ) )

	-- Test 4: Verify that normal sync behavior is properly resumed
	-- This is the key verification - because we preserved _originalCatalogWasRunning = true,
	-- the catalog puller should be resumed even after multiple prioritization calls
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )  -- CRITICAL: Should be resumed
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )  -- Prioritization cleared
	rxTest:expectEqual( syncClientBase._spacePrioritizationTimeoutSubscription, nil )  -- Timeout cleared
	rxTest:expectEqual( syncClientBase._originalCatalogWasRunning, nil )  -- Original state cleared

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestIsSyncingDocumentNoSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	rxTest:finally( function()
		if wfCatalog then
			wfCatalog:close()
		end
	end )

	-- Create test asset documents using WFCatAssetTestUtils

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog )
	assetDoc2._serverProvidedMetadata = nil

	-- Save the documents to the catalog

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2 } ) )

	local optIndexSpecScript = wfCatalog:indexStore():indexSpecScript() or 'WFCatIndexDefinitions.lua'

	local syncClientOptions = {
		serverBase = wfCatalog:ozUser():serverBaseUrl(),
		userId = wfCatalog:ozUserId(),
		userInfoCacheFolder = wfCatalog:ozUser():userInfoCacheFolder(),
		catalogId = wfCatalog:ozCatalogId(),
		rootCatalogPath = wfCatalog:fileSpec():rootPath(),
		docStorePath = wfCatalog:fileSpec():docStorePath(),
		indexSpecScript = optIndexSpecScript,
		testMode = true
	}

	local syncClientBase = WFCatSyncClientBase( syncClientOptions )

	rxTest:finally( function()
		if syncClientBase then
			syncClientBase:close()
		end
	end )

	-- When no selective sync helper is configured, all documents should return true

	local result1 = rxTest:getFirstValue( syncClientBase:isSyncingDocument( assetDoc1._id ) )
	rxTest:expectEqual( true, result1 )

	local result2 = rxTest:getFirstValue( syncClientBase:isSyncingDocument( assetDoc2._id ) )
	rxTest:expectEqual( true, result2 )

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestIsSyncingDocumentWithSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	rxTest:finally( function()
		if wfCatalog then
			wfCatalog:close()
		end
	end )

	-- Create test asset documents using WFCatAssetTestUtils

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog ) -- Will be in selective sync
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog ) -- Not in selective sync, has server metadata
	local assetDoc3 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog ) -- Not in selective sync, no server metadata
	assetDoc3._serverProvidedMetadata = nil

	-- Save the documents to the catalog

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2, assetDoc3 } ) )

	-- Setup selective sync with assetDoc1 in the selective sync set

	local selectiveSyncDocIds = {}
	selectiveSyncDocIds[ assetDoc1._id ] = true

	-- Create a mock selective sync helper

	local mockSelectiveSyncHelper = {
		getSelectiveSyncDocIdsStream = function()
			return Observable.just( selectiveSyncDocIds )
		end
	}

	local optIndexSpecScript = wfCatalog:indexStore():indexSpecScript() or 'WFCatIndexDefinitions.lua'

	local syncClientOptions = {
		serverBase = wfCatalog:ozUser():serverBaseUrl(),
		userId = wfCatalog:ozUserId(),
		userInfoCacheFolder = wfCatalog:ozUser():userInfoCacheFolder(),
		catalogId = wfCatalog:ozCatalogId(),
		rootCatalogPath = wfCatalog:fileSpec():rootPath(),
		docStorePath = wfCatalog:fileSpec():docStorePath(),
		indexSpecScript = optIndexSpecScript,
		testMode = true
	}

	local syncClientBase = WFCatSyncClientBase( syncClientOptions )
	syncClientBase._selectiveSyncHelper = mockSelectiveSyncHelper
	syncClientBase._catalog = wfCatalog

	rxTest:finally( function()
		if syncClientBase then
			syncClientBase:close()
		end
	end )

	-- Document in selective sync set should return true

	local result1 = rxTest:getFirstValue( syncClientBase:isSyncingDocument( assetDoc1._id ) )
	rxTest:expectEqual( true, result1 )

	-- Document not in selective sync but with server metadata should return true

	local result2 = rxTest:getFirstValue( syncClientBase:isSyncingDocument( assetDoc2._id ) )
	rxTest:expectEqual( true, result2 )

	-- Document not in selective sync and no server metadata should return false

	local result3 = rxTest:getFirstValue( syncClientBase:isSyncingDocument( assetDoc3._id ) )
	rxTest:expectEqual( false, result3 )

	-- Test edge case - selective sync helper returns nil docIdsMap

	local mockSelectiveSyncHelperEmpty = {
		getSelectiveSyncDocIdsStream = function()
			return Observable.just( nil )
		end
	}

	local syncClientBase2 = WFCatSyncClientBase( syncClientOptions )
	syncClientBase2._selectiveSyncHelper = mockSelectiveSyncHelperEmpty
	syncClientBase2._catalog = wfCatalog

	rxTest:finally( function()
		if syncClientBase2 then
			syncClientBase2:close()
		end
	end )

	-- When docIdsMap is nil, should return true (fallback behavior)

	local result4 = rxTest:getFirstValue( syncClientBase2:isSyncingDocument( assetDoc1._id ) )
	rxTest:expectEqual( true, result4 )

end

--------------------------------------------------------------------------------

--[[
Test that the state machine correctly tracks sync mode transitions.
]]

function WFCatSyncClientBaseTest.rxTestStateMachineIntegration( rxTest )

	rxTest:setTimeLimit( 5 )

	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Setup test data
	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase

	-- Verify initial state is stopped (false)
	local initialState = syncClientBase:getCurrentSyncModeState()
	rxTest:expectEqual( false, initialState )
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ) )

	-- Transition to normal mode
	syncClientBase:startSync()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.normal ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.stopped ) )

	-- Transition to stopped mode
	syncClientBase:stopSync()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.normal ) )

	-- Transition to residual mode
	syncClientBase:startSyncInResidualMode()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.residual ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.stopped ) )

	-- Transition back to normal mode
	syncClientBase:startSync()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.normal ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.residual ) )

	-- Transition to space metadata freemium mode
	syncClientBase:startSpaceMetadataSyncInFreemiumMode()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.spaceMetadataFreemium ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.normal ) )

	-- Transition to freemium sharing mode
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.freemiumSharing ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.spaceMetadataFreemium ) )

	-- Transition back to stopped
	syncClientBase:stopMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ) )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.freemiumSharing ) )

	-- Clean up
	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test suite for state machine action validation.
Each test validates that an action function properly configures sync components.
]]

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_FullShutdown( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local spaceFeedsManager = testData.spaceFeedsManager

	-- Start in normal mode first
	syncClientBase:fullStartupNormal()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Execute full shutdown action directly
	syncClientBase:fullShutdown()

	-- Verify all components are stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Verify spaceFeedsManager is stopped (no prioritized space)
	rxTest:expectEqual( spaceFeedsManager._prioritizedSpaceId, false )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_FullStartupNormal( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller

	-- Initial state should be stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Execute full startup normal action directly
	syncClientBase:fullStartupNormal()

	-- Verify catalog puller is running
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_FullStartupResidual( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag so pusher will respond to commands
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Initial state should be stopped
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )

	-- Execute full startup residual action directly
	syncClientBase:fullStartupResidual()

	-- Verify catalog puller is running
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Verify catalog pusher is stopped (residual mode = no pusher)
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, true )
	end

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_NormalToResidualTransition( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag so pusher will respond to commands
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Start in normal mode (pusher enabled)
	syncClientBase:fullStartupNormal()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, false )
	end

	-- Execute disable pusher action directly (normal to residual transition)
	syncClientBase:disablePusher()

	-- Verify catalog puller is still running
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Verify catalog pusher is now stopped
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, true )
	end

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_ResidualToNormalTransition( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag so pusher will respond to commands
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Start in residual mode (pusher disabled)
	syncClientBase:fullStartupResidual()
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, true )
	end

	-- Execute enable full pusher action directly (residual to normal transition)
	syncClientBase:enableFullPusher()

	-- Verify catalog puller is still running
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Verify catalog pusher is now running
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, false )
	end

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_SpaceMetadataFreemiumMode( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag so pusher will respond to commands
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Execute full startup space metadata freemium action directly
	syncClientBase:fullStartupSpaceMetadataFreemium()

	-- Verify catalog sync is disabled (no catalog puller or pusher)
	rxTest:expectEqual( catalogPuller._syncIsStopped, true )
	if catalogPusher then
		rxTest:expectEqual( catalogPusher._syncIsStopped, true )
	end

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_FreemiumSharingMode( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPuller = testData.catalogPuller
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag so pusher will actually start
	-- This simulates a properly initialized catalog associated with the current account
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Execute full startup freemium sharing action directly
	syncClientBase:fullStartupFreemiumSharing()

	-- Verify catalog puller is running
	rxTest:expectEqual( catalogPuller._syncIsStopped, false )

	-- Verify selective sync helper was created
	rxTest:expectNotEqual( syncClientBase._selectiveSyncHelper, nil )
	rxTest:expectNotEqual( syncClientBase._selectiveSyncHelper, false )

	-- Verify catalog pusher is running (in freemium/selective mode)
	rxTest:expectNotEqual( catalogPusher, nil )
	rxTest:expectNotEqual( catalogPusher, false )
	rxTest:expectEqual( catalogPusher._syncIsStopped, false )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

function WFCatSyncClientBaseTest.rxTestAction_StateRemainsOnActionFailure( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Start in stopped state
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ) )

	-- Simulate an action that might fail by making puller throw
	-- Use rawset to bypass the class system's metatable protection
	local originalGetUpdatesContinuously = syncClientBase._catalogPuller.getUpdatesContinuously
	rawset( syncClientBase._catalogPuller, 'getUpdatesContinuously', function()
		error( "Simulated action failure" )
	end )

	-- Attempt to start sync (should fail)
	syncClientBase:startSync()

	-- Verify state remains stopped (not updated to normal)
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ) )

	-- Restore original function
	rawset( syncClientBase._catalogPuller, 'getUpdatesContinuously', originalGetUpdatesContinuously )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test that selective sync is enabled for freemium sharing mode transitions.
]]

function WFCatSyncClientBaseTest.rxTestAction_SelectiveSyncEnabled( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPusher = syncClientBase:getCatalogPusher()
	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Mock: Set the catalog association flag so pusher will actually start
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Test 1: FULL_STARTUP_FREEMIUM_SHARING enables selective sync
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"FULL_STARTUP_FREEMIUM_SHARING should enable selective sync" )

	-- Test 2: NORMAL_TO_FREEMIUM_SWITCH_TO_SELECTIVE_PUSHER enables selective sync
	syncClientBase:startSync() -- Transition to normal (cleans up helper)
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Transition to normal should disable selective sync" )

	syncClientBase:startMetadataSyncInFreemiumSharingMode() -- Transition to freemium
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"NORMAL_TO_FREEMIUM_SWITCH_TO_SELECTIVE_PUSHER should enable selective sync" )

	-- Test 3: RESIDUAL_TO_FREEMIUM_START_SELECTIVE_PUSHER enables selective sync
	syncClientBase:startSyncInResidualMode() -- Transition to residual (cleans up helper)
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Transition to residual should disable selective sync" )

	syncClientBase:startMetadataSyncInFreemiumSharingMode() -- Transition to freemium
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"RESIDUAL_TO_FREEMIUM_START_SELECTIVE_PUSHER should enable selective sync" )

	-- Test 4: SPACE_TO_FREEMIUM_START_CATALOG_SYNC_SELECTIVE_PUSHER enables selective sync
	syncClientBase:startSpaceMetadataSyncInFreemiumMode() -- Transition to space metadata (cleans up helper)
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Transition to space metadata should disable selective sync" )

	syncClientBase:startMetadataSyncInFreemiumSharingMode() -- Transition to freemium
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"SPACE_TO_FREEMIUM_START_CATALOG_SYNC_SELECTIVE_PUSHER should enable selective sync" )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test that selective sync is disabled when transitioning away from freemium sharing mode.
]]

function WFCatSyncClientBaseTest.rxTestAction_SelectiveSyncDisabled( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPusher = syncClientBase:getCatalogPusher()
	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Mock: Set the catalog association flag so pusher will actually start
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Test 1: FREEMIUM_TO_NORMAL_SWITCH_TO_FULL_PUSHER disables selective sync
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"Freemium mode should enable selective sync" )

	syncClientBase:startSync() -- Transition to normal
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"FREEMIUM_TO_NORMAL_SWITCH_TO_FULL_PUSHER should disable selective sync" )

	-- Test 2: STOP_PUSHER disables selective sync
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"Freemium mode should enable selective sync" )

	syncClientBase:startSyncInResidualMode() -- Transition to residual (disables pusher)
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"STOP_PUSHER should disable selective sync" )

	-- Test 3: STOP_CATALOG_SYNC_KEEP_SPACES disables selective sync
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"Freemium mode should enable selective sync" )

	syncClientBase:startSpaceMetadataSyncInFreemiumMode() -- Transition to space metadata (disables catalog sync)
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"STOP_CATALOG_SYNC_KEEP_SPACES should disable selective sync" )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test that selective sync is never enabled for non-freemium modes.
]]

function WFCatSyncClientBaseTest.rxTestAction_SelectiveSyncNeverEnabled( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPusher = syncClientBase:getCatalogPusher()
	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Mock: Set the catalog association flag so pusher will actually start
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Test 1: FULL_STARTUP_NORMAL does not enable selective sync
	syncClientBase:startSync()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"FULL_STARTUP_NORMAL should not enable selective sync" )

	syncClientBase:stopSync()

	-- Test 2: FULL_STARTUP_RESIDUAL does not enable selective sync
	syncClientBase:startSyncInResidualMode()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"FULL_STARTUP_RESIDUAL should not enable selective sync" )

	syncClientBase:stopSync()

	-- Test 3: FULL_STARTUP_SPACE_METADATA_FREEMIUM does not enable selective sync
	syncClientBase:startSpaceMetadataSyncInFreemiumMode()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"FULL_STARTUP_SPACE_METADATA_FREEMIUM should not enable selective sync" )

	syncClientBase:stopSync()

	-- Test 4: RESIDUAL_TO_NORMAL_START_FULL_PUSHER does not enable selective sync
	syncClientBase:startSyncInResidualMode()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Residual mode should not have selective sync" )

	syncClientBase:startSync() -- Transition to normal
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"RESIDUAL_TO_NORMAL_START_FULL_PUSHER should not enable selective sync" )

	syncClientBase:stopSync()

	-- Test 5: SPACE_TO_NORMAL_START_CATALOG_SYNC_FULL_PUSHER does not enable selective sync
	syncClientBase:startSpaceMetadataSyncInFreemiumMode()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Space metadata mode should not have selective sync" )

	syncClientBase:startSync() -- Transition to normal
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"SPACE_TO_NORMAL_START_CATALOG_SYNC_FULL_PUSHER should not enable selective sync" )

	syncClientBase:stopSync()

	-- Test 6: SPACE_TO_RESIDUAL_START_PULLER_ONLY does not enable selective sync
	syncClientBase:startSpaceMetadataSyncInFreemiumMode()
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Space metadata mode should not have selective sync" )

	syncClientBase:startSyncInResidualMode() -- Transition to residual
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"SPACE_TO_RESIDUAL_START_PULLER_ONLY should not enable selective sync" )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test negative cases: action failure handling.
Verifies that state remains unchanged when actions fail.
]]

function WFCatSyncClientBaseTest.rxTestAction_FailureHandling( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Verify initial state is stopped
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ),
		"Should start in stopped mode" )

	-- Simulate an action failure by making the puller throw an error
	local originalGetUpdatesContinuously = syncClientBase._catalogPuller.getUpdatesContinuously
	rawset( syncClientBase._catalogPuller, 'getUpdatesContinuously', function()
		error( "Simulated puller failure" )
	end )

	-- Attempt to start sync (action will fail)
	syncClientBase:startSync()

	-- Verify state remains stopped (not updated to normal) despite calling startSync
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.stopped ),
		"State should remain stopped when action fails" )
	rxTest:expectFalse( syncClientBase:isInSyncMode( kSyncModes.normal ),
		"State should not transition to normal when action fails" )

	-- Restore original function
	rawset( syncClientBase._catalogPuller, 'getUpdatesContinuously', originalGetUpdatesContinuously )

	-- Verify normal operation works after restoration
	syncClientBase:startSync()
	rxTest:expectTrue( syncClientBase:isInSyncMode( kSyncModes.normal ),
		"State should transition to normal when action succeeds" )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

--[[
Test negative cases: selective sync helper lifecycle.
Verifies helper is properly cleaned up even in error scenarios.
]]

function WFCatSyncClientBaseTest.rxTestAction_SelectiveSyncCleanupOnError( rxTest )

	rxTest:setTimeLimit( 5 )

	local testData = setupSpacePrioritizationTest( rxTest )
	local syncClientBase = testData.syncClientBase
	local catalogPusher = syncClientBase:getCatalogPusher()

	-- Mock: Set the catalog association flag
	if catalogPusher then
		catalogPusher._catalogIsAssociatedWithThisAccount = true
	end

	-- Start in freemium mode (creates helper)
	syncClientBase:startMetadataSyncInFreemiumSharingMode()
	rxTest:expectTrue( syncClientBase:isSelectiveSyncRunning(),
		"Helper should be created in freemium mode" )

	-- Simulate failure during transition to normal mode
	local originalSendUpdatesContinuously = catalogPusher.sendUpdatesContinuously
	local callCount = 0
	rawset( catalogPusher, 'sendUpdatesContinuously', function( self, freemiumMode )
		callCount = callCount + 1
		-- Only fail on the call to switch to full pusher (non-freemium)
		if not freemiumMode and callCount > 1 then
			error( "Simulated pusher failure during mode switch" )
		end
		-- Otherwise succeed
	end )

	-- Attempt to transition to normal (will fail)
	syncClientBase:startSync()

	-- Despite the failure, helper should still be cleaned up properly
	-- Note: The cleanup happens BEFORE the action that fails, so helper is already gone
	rxTest:expectFalse( syncClientBase:isSelectiveSyncRunning(),
		"Helper should be cleaned up even when subsequent action fails" )

	-- Restore original function
	rawset( catalogPusher, 'sendUpdatesContinuously', originalSendUpdatesContinuously )

	rxTest:finally(function() syncClientBase:close() end)

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSyncClientBaseTest', WFCatSyncClientBaseTest )
