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

----------------------------------------------------------------------------]]
--

-- RxLua
local Rx = require( 'Rx' )

-- WF.testing
local WFRxTestCase = require( 'WFRxTestCase' )

-- WF.lrmobile.models.source
local LrmSyncStatusUtils = require( 'LrmSyncStatusUtils' )
local WFCatAssetTestUtils = require( 'WFCatAssetTestUtils' )
local LrmCatalogTestHelper = require( 'LrmCatalogTestHelper' )
local LrmSyncStatusModel = require( 'LrmSyncStatusModel' )

local WFCatAlbumTestUtils = require( 'WFCatAlbumTestUtils' )
	
--------------------------------------------------------------------------------

local LrmSyncStatusUtilsTest = {}

--------------------------------------------------------------------------------

function LrmSyncStatusUtilsTest.rxTestGetUploadProgress( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create real catalog service with sync client

	local catalogService, wfCatalog = LrmCatalogTestHelper.makeCatalogService( rxTest )

	rxTest:finally( function()
		catalogService:close()
	end )

	-- Create sync status model to trigger upload detection

	local isFreemiumSharingEnabledStream = Rx.ReplaySubject( 1 )

	local uploadProgressObservable = LrmSyncStatusUtils.getUploadProgress( catalogService, isFreemiumSharingEnabledStream )

	local getUploadProgressObs = rxTest:observe(
		uploadProgressObservable
	)

	rxTest:finally( function()
		getUploadProgressObs:dispose()
	end )

	-- Initially should be 0 uploads

	isFreemiumSharingEnabledStream:onNext( true )
	getUploadProgressObs:expectDataWithinTime( 2, {} )

	isFreemiumSharingEnabledStream:onNext( false )
	getUploadProgressObs:expectDataWithinTime( 2, {} )

	-- Create test data

	local albumId = 'test-album-id'
	local assetId1 = 'asset-id-1'
	local assetId2 = 'asset-id-2'
	local assetId3 = 'asset-id-3'

	-- Create assets with noMasterLink=true so they need upload

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId1 )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId2 )
	local assetDoc3 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId3 )

	assetDoc1._serverProvidedMetadata = nil
	assetDoc2._serverProvidedMetadata = nil
	assetDoc3._serverProvidedMetadata = nil

	-- Insert assets into doc store

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2, assetDoc3 } ) )

	-- Create album using test utils

	local albumDoc = WFCatAlbumTestUtils.createEmptyAlbumDoc( rxTest, albumId )
	rxTest:waitFor( wfCatalog:docStore():setDocValue( albumDoc ) )

	-- Create 2 album-asset relationships using test utils

	local albumAssetDoc1 = WFCatAlbumTestUtils.createAlbumAsset( rxTest, albumId, assetId1 )
	local albumAssetDoc2 = WFCatAlbumTestUtils.createAlbumAsset( rxTest, albumId, assetId2 )

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { albumAssetDoc1, albumAssetDoc2 } ) )

	-- Wait for upload detection to trigger (should detect 3 assets needing upload)

	local receivedAssetIds = {}

	local countObs = rxTest:observe(
		uploadProgressObservable
			:map( function( assetIds )
				receivedAssetIds = assetIds
				return #assetIds
			end )
	)

	rxTest:finally( function()
		countObs:dispose()
	end )

	countObs:expectDataWithinTime( 2, 3 )

	-- Verify the asset IDs

	local assetIdSet = {}

	for _, id in ipairs( receivedAssetIds ) do
		assetIdSet[ id ] = true
	end

	rxTest:expectTrue( assetIdSet[ assetId1 ], "Should contain assetId1" )
	rxTest:expectTrue( assetIdSet[ assetId2 ], "Should contain assetId2" )
	rxTest:expectTrue( assetIdSet[ assetId3 ], "Should contain assetId3" )

	-- set isFreemiumSharingEnabled to true, count should become 0 becuase album is not shared

	isFreemiumSharingEnabledStream:onNext( true )
	countObs:expectDataWithinTime( 2, 0 )

	-- update album to selectuve sync enabled, 2 assets in the album should be considered pending

	rxTest:waitFor( wfCatalog:docStore():applyOverlay{
		_id = albumId,
		_localOnly = {
			universal= {
				selectiveSync = {
					status = 'syncing'
				}
			}
		}
	} )

	countObs:expectDataWithinTime( 2, 2 )

	-- Verify the asset IDs

	assetIdSet = {}

	for _, id in ipairs( receivedAssetIds ) do
		assetIdSet[ id ] = true
	end

	rxTest:expectTrue( assetIdSet[ assetId1 ], "Should contain assetId1" )
	rxTest:expectTrue( assetIdSet[ assetId2 ], "Should contain assetId2" )

	-- Back to isFreemiumSharingEnabled false should have pending count 3

	isFreemiumSharingEnabledStream:onNext( false )

	countObs:expectDataWithinTime( 2, 3 )

	-- Verify the asset IDs

	assetIdSet = {}

	for _, id in ipairs( receivedAssetIds ) do
		assetIdSet[ id ] = true
	end

	rxTest:expectTrue( assetIdSet[ assetId1 ], "Should contain assetId1" )
	rxTest:expectTrue( assetIdSet[ assetId2 ], "Should contain assetId2" )
	rxTest:expectTrue( assetIdSet[ assetId3 ], "Should contain assetId3" )

end

--------------------------------------------------------------------------------

function LrmSyncStatusUtilsTest.rxTestGetUploadProgress_space( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create real catalog service with sync client

	local catalogService, wfCatalog = LrmCatalogTestHelper.makeCatalogService( rxTest )

	rxTest:finally( function()
		catalogService:close()
	end )

	-- Create sync status model to trigger upload detection

	local isFreemiumSharingEnabledStream = Rx.ReplaySubject( 1 )

	local uploadProgressObservable = LrmSyncStatusUtils.getUploadProgress( catalogService, isFreemiumSharingEnabledStream )

	local getUploadProgressObs = rxTest:observe(
		uploadProgressObservable
	)

	rxTest:finally( function()
		getUploadProgressObs:dispose()
	end )

	-- Initially should be 0 uploads

	isFreemiumSharingEnabledStream:onNext( true )
	getUploadProgressObs:expectDataWithinTime( 2, {} )

	isFreemiumSharingEnabledStream:onNext( false )
	getUploadProgressObs:expectDataWithinTime( 2, {} )
	
	-- Create test data
	local assetId1 = 'asset-id-1'
	local assetId2 = 'asset-id-2'
		
	-- Create assets with noMasterLink=true so they need upload
	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId1 )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId2, { isSpaceAsset = true } )

	assetDoc1._serverProvidedMetadata = nil
	assetDoc2._serverProvidedMetadata = nil

	-- Insert assets into doc store

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2 } ) )

	-- Wait for upload detection to trigger (should detect 2 assets needing upload)

	local receivedAssetIds = {}

	local countObs = rxTest:observe(
		uploadProgressObservable
			:map( function( assetIds )
				receivedAssetIds = assetIds
				return #assetIds
			end )
	)

	rxTest:finally( function()
		countObs:dispose()
	end )

	countObs:expectDataWithinTime( 2, 2 )

	-- Verify the asset IDs

	local assetIdSet = {}

	for _, id in ipairs( receivedAssetIds ) do
		assetIdSet[ id ] = true
	end

	rxTest:expectTrue( assetIdSet[ assetId1 ], "Should contain assetId1" )
	rxTest:expectTrue( assetIdSet[ assetId2 ], "Should contain assetId2" )

	-- set isFreemiumSharingEnabled to true, count should become 1 becuase only space asset can be uploaded

	isFreemiumSharingEnabledStream:onNext( true )

	countObs:expectDataWithinTime( 2, 1 )

	rxTest:expectEqual( #receivedAssetIds, 1, "Should have 1 asset pending upload (space asset only)" )
	rxTest:expectEqual( receivedAssetIds[ 1 ], assetId2, "Should contain only the space asset" )

end

--------------------------------------------------------------------------------

function LrmSyncStatusUtilsTest.rxTestGetUploadProgress_assetOnOz( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create real catalog service with sync client

	local catalogService, wfCatalog = LrmCatalogTestHelper.makeCatalogService( rxTest )
	
	rxTest:finally( function()
		catalogService:close()
	end )
	
	-- Create sync status model to trigger upload detection

	local isFreemiumSharingEnabledStream = Rx.ReplaySubject( 1 )

	local uploadProgressObservable = LrmSyncStatusUtils.getUploadProgress( catalogService, isFreemiumSharingEnabledStream )

	local getUploadProgressObs = rxTest:observe(
		uploadProgressObservable
	)
	
	rxTest:finally( function()
		getUploadProgressObs:dispose()
	end )
	
	-- Initially should be 0 uploads

	isFreemiumSharingEnabledStream:onNext( true )
	getUploadProgressObs:expectDataWithinTime( 2, {} )

	isFreemiumSharingEnabledStream:onNext( false )
	getUploadProgressObs:expectDataWithinTime( 2, {} )
	
	-- Create test data

	local assetId1 = 'asset-id-1'
	local assetId2 = 'asset-id-2'
		
	-- Create assets with noMasterLink=true so they need upload

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId1, { noMasterLink = true } )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId2 )
	assetDoc2._serverProvidedMetadata = nil

	-- Insert assets into doc store

	rxTest:waitFor( wfCatalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2 } ) )
	
	-- Wait for upload detection to trigger (should detect 2 assets needing upload)

	local receivedAssetIds = {}

	local countObs = rxTest:observe(
		uploadProgressObservable
			:map( function( assetIds )
				receivedAssetIds = assetIds
				return #assetIds
			end )
	)

	rxTest:finally( function()
		countObs:dispose()
	end )

	countObs:expectDataWithinTime( 2, 2 )

	-- Verify the asset IDs

	local assetIdSet = {}

	for _, id in ipairs( receivedAssetIds ) do
		assetIdSet[ id ] = true
	end

	rxTest:expectTrue( assetIdSet[ assetId1 ], "Should contain assetId1" )
	rxTest:expectTrue( assetIdSet[ assetId2 ], "Should contain assetId2" )

	-- set isFreemiumSharingEnabled to true, count should become 1
	-- becuase only assets with _serverProvidedMetadata that is ready to upload

	isFreemiumSharingEnabledStream:onNext( true )

	countObs:expectDataWithinTime( 2, 1 )

	rxTest:expectEqual( #receivedAssetIds, 1, "Should have 1 asset pending upload (asset on OZ only)" )
	rxTest:expectEqual( receivedAssetIds[ 1 ], assetId1, "Should contain only the asset ready to upload" )

end

--------------------------------------------------------------------------------

function LrmSyncStatusUtilsTest.rxTestGetAlbumUploadProgress( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create real catalog service with sync client
	local catalogService, catalog = LrmCatalogTestHelper.makeCatalogService( rxTest )
	
	rxTest:finally( function()
		catalogService:close()
	end )
	
	-- Create sync status model to trigger upload detection
	local isFreemiumSharingEnabledStream = Rx.Observable.just( false )
	local syncStatusModel = LrmSyncStatusModel.makeModel( catalogService, isFreemiumSharingEnabledStream )
	
	rxTest:finally( function()
		syncStatusModel:close()
	end )
	
	-- Monitor upload progress to ensure the system is working
	local uploadProgressStream = syncStatusModel.value.pendingUploadsToOz
	local obs = rxTest:observe( uploadProgressStream )
	
	rxTest:finally( function()
		obs:dispose()
	end )
	
	-- Initially should be 0 uploads
	obs:expectDataWithinTime( 2, 0 )
	
	-- Create test data
	local albumId = 'test-album-id'
	local assetId1 = 'asset-id-1'
	local assetId2 = 'asset-id-2'
	local assetId3 = 'asset-id-3'
		
	-- Create assets with noMasterLink=true so they need upload
	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog, assetId1, { noMasterLink = true } )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog, assetId2, { noMasterLink = true } )
	local assetDoc3 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog, assetId3, { noMasterLink = true } )
	
	-- Insert assets into doc store
	rxTest:waitFor( catalog:docStore():setDocValue( assetDoc1 ) )
	rxTest:waitFor( catalog:docStore():setDocValue( assetDoc2 ) )
	rxTest:waitFor( catalog:docStore():setDocValue( assetDoc3 ) )
	
	-- Create album using test utils
	local albumDoc = WFCatAlbumTestUtils.createEmptyAlbumDoc( rxTest, albumId )
	rxTest:waitFor( catalog:docStore():setDocValue( albumDoc ) )
	
	-- Create album-asset relationships using test utils
	local albumAssetDoc1 = WFCatAlbumTestUtils.createAlbumAsset( rxTest, albumId, assetId1 )
	local albumAssetDoc2 = WFCatAlbumTestUtils.createAlbumAsset( rxTest, albumId, assetId2 )
	local albumAssetDoc3 = WFCatAlbumTestUtils.createAlbumAsset( rxTest, albumId, assetId3 )
	
	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { albumAssetDoc1, albumAssetDoc2, albumAssetDoc3 } ) )
	
	-- Wait for upload detection to trigger (should detect 3 assets needing upload)
	obs:expectDataWithinTime( 5, 3 )

	local albumProgress = LrmSyncStatusUtils.getAlbumUploadProgress( catalog, albumId )
	
	local ap = rxTest:observe( albumProgress )
	
	ap:expectDataWithinTime( 5, 3 )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmSyncStatusUtilsTest', LrmSyncStatusUtilsTest )
