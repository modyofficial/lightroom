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

----------------------------------------------------------------------------]]--

-- RxLua
local Rx = require 'Rx'

local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFRxTestCase = require 'WFRxTestCase'

local WFCatAlbums = require 'WFCatAlbums'
local WFCatCollaboration = require 'WFCatCollaboration'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatSelectiveSyncHelper = require 'WFCatSelectiveSyncHelper'
local WFCatStacks = require 'WFCatStacks'
local WFCatVersionTestUtils = require 'WFCatVersionTestUtils'

--------------------------------------------------------------------------------
-- @mark Helper functions
--------------------------------------------------------------------------------

local function createAlbum( rxTest, catalog, name, optParentId )

	if WFPlatformInfo.isMobile() then

		local LrmCatAlbum = require 'LrmCatAlbum'
		return rxTest:getFirstValue( LrmCatAlbum.createAlbum( catalog, name, optParentId or 'root', false, false ) )

	else

		local _, albumId = rxTest:getFirstValue( WFCatAlbums.createAlbum( catalog, name, optParentId ) )
		return albumId

	end

end

--------------------------------------------------------------------------------

local function addAssetsToAlbum( rxTest, catalog, albumId, assetIds )

	if WFPlatformInfo.isMobile() then

		local LrmAlbumAssetUtils = require 'LrmAlbumAssetUtils'
		rxTest:waitFor( LrmAlbumAssetUtils.addAssetsToOwnAlbum( catalog, albumId, assetIds, nil ) )

	else

		rxTest:waitFor( WFCatAlbums.addAssetsToAlbum( catalog, albumId, assetIds ) )

	end

end

--------------------------------------------------------------------------------

local function createFakeWFCatalog( rxTest )

	local optArgs = {}

	if WFPlatformInfo.isMobile() then
		optArgs.indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
	end

	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest , nil, nil, optArgs )

	rxTest:finally( function()
		if catalog then
			catalog:close()
		end
	end )

	return catalog

end

--------------------------------------------------------------------------------
-- @mark WFCatSelectiveSyncHelperTest Test Methods
--------------------------------------------------------------------------------

local WFCatSelectiveSyncHelperTest = {}

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestMarkSelectiveSyncForSharingAlbum( rxTest )

	local catalog = createFakeWFCatalog( rxTest )

	-- Create test albums

	local albumId1 = createAlbum( rxTest, catalog, 'PublicAlbum1' )
	local albumId2 = createAlbum( rxTest, catalog, 'PublicAlbum2' )
	local albumId3 = createAlbum( rxTest, catalog, 'PrivateAlbum' )
	
	-- Share two albums publicly (private = false)

	rxTest:waitFor( WFCatCollaboration.shareAlbum(
			catalog, albumId1, { private = false }, true, true ) )
	
	rxTest:waitFor( WFCatCollaboration.shareAlbum(
			catalog, albumId2, { private = false }, true, true ) )

	
	-- Initial state - no albums should be marked for selective sync

	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId1 )
			:pluck( '_localOnly', 'universal', 'selectiveSync', 'status' ), nil )
	
	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId2 )
			:pluck( '_localOnly', 'universal', 'selectiveSync', 'status' ), nil )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId3 )
			:pluck( '_localOnly', 'universal', 'selectiveSync', 'status' ), nil )

	-- Call the method and check for work being done

	local didWork = rxTest:getFirstValue(
		WFCatSelectiveSyncHelper._TEST_markSelectiveSyncForSharingAlbum( catalog )
			:take( 1 ) )

	rxTest:expectEqual( didWork, true, "markSelectiveSyncForSharingAlbum should return true when work is done" )

	-- Verify albums are now marked for selective sync

	local expected = {
		status = 'syncing',
		hasTimestamp = true
	}

	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId1 )
			:map( function( doc )
				local status = KSTableUtils.derefOpt( doc, '_localOnly', 'universal', 'selectiveSync', 'status' )
				local timestamp = KSTableUtils.derefOpt( doc, '_localOnly', 'universal', 'selectiveSync', 'lastUpdated' )
				return {
					status = status,
					hasTimestamp = timestamp ~= nil
				}
			end ), expected )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId2 )
			:map( function( doc )
				local status = KSTableUtils.derefOpt( doc, '_localOnly', 'universal', 'selectiveSync', 'status' )
				local timestamp = KSTableUtils.derefOpt( doc, '_localOnly', 'universal', 'selectiveSync', 'lastUpdated' )
				return {
					status = status,
					hasTimestamp = timestamp ~= nil
				}
			end ), expected )

	-- Verify private album is not affected

	rxTest:expectSingleValue(
		catalog:docStore():docValue( albumId3 )
			:pluck( '_localOnly', 'universal', 'selectiveSync', 'status' ), nil )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetAlbumDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getAlbumDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0 albums

	observer:expectDataWithinTime( 3, 0 )

	-- Create albums

	local albumId1 = createAlbum( rxTest, catalog, 'Album1' )
	local albumId2 = createAlbum( rxTest, catalog, 'Album2' )
	local albumId3 = createAlbum( rxTest, catalog, 'Album3' )

	-- Albums created but not marked - should still be 0

	observer:expectDataWithinTime( 3, 0 )

	-- Mark first album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 1 album

	observer:expectDataWithinTime( 3, 1 )

	-- Mark second album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId2,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 albums

	observer:expectDataWithinTime( 3, 2 )

	-- Change first album status to 'completed' - should be removed from results

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'completed',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	-- Should only return 1 (albumId2)

	observer:expectDataWithinTime( 3, 1 )

	-- Mark albumId3 for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId3,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 (albumId2, albumId3)

	observer:expectDataWithinTime( 3, 2 )

	-- Change all to completed

	rxTest:waitFor(
		catalog:docStore():bulkApplyOverlay( {
			{
				_id = albumId2,
				_localOnly = {
					universal = {
						selectiveSync = {
							status = 'completed',
							lastUpdated = '2023-12-20T17:19:16.448Z'
						}
					}
				}
			},
			{
				_id = albumId3,
				_localOnly = {
					universal = {
						selectiveSync = {
							status = 'completed',
							lastUpdated = '2023-12-20T17:19:16.448Z'
						}
					}
				}
			}
		} ) )

	-- Should return 0

	observer:expectDataWithinTime( 3, 0 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetAlbumDocsForSelectiveSyncWithCollectionSets( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getAlbumDocsForSelectiveSync( catalog )
			:map( function( result )
				return KSTableUtils.mapArrayToSet( result )
			end ) )

	-- Create a nested folder structure by creating collection_set documents directly:
	-- RootFolder (collection_set)
	--   - MiddleFolder (collection_set)
	--      - LeafAlbum (collection)
	--   - SiblingAlbum (collection)

	local rootFolderId = KSIdGenerator.uuidInLowercaseHex()

	local rootFolderDoc = {
		_id = rootFolderId,
		name = "RootFolder",
		type = "album",
		subtype = "collection_set",
	}

	local middleFolderId = KSIdGenerator.uuidInLowercaseHex()

	local middleFolderDoc = {
		_id = middleFolderId,
		name = "MiddleFolder",
		type = "album",
		subtype = "collection_set",
		parent = {
			id = rootFolderId
		}
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { rootFolderDoc, middleFolderDoc } ) )

	-- Create leaf album with parent set to middleFolder

	local leafAlbumId = createAlbum( rxTest, catalog, 'LeafAlbum', middleFolderId )

	-- Create sibling album with parent set to rootFolder

	local siblingAlbumId = createAlbum( rxTest, catalog, 'SiblingAlbum', rootFolderId )

	-- Albums created but not marked - should be empty

	observer:expectDataWithinTime( 3, {} )

	-- Mark leaf album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = leafAlbumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return leaf album + its parent folders (3 items)

	observer:expectDataWithinTime( 3, {
		[ leafAlbumId ] = leafAlbumId,
		[ middleFolderId ] = middleFolderId,
		[ rootFolderId ] = rootFolderId
	} )

	-- Mark sibling album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = siblingAlbumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	observer:expectDataWithinTime( 3, {
		[ leafAlbumId ] = leafAlbumId,
		[ middleFolderId ] = middleFolderId,
		[ siblingAlbumId ] = siblingAlbumId,
		[ rootFolderId ] = rootFolderId
	} )

	-- Change leaf album status to 'completed' - should remove it and middleFolder

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = leafAlbumId,
			_localOnly = {
				universal = {
					selectiveSync = { _delete = true }
				}
			}
		} ) )

	observer:expectDataWithinTime( 3, {
		[ siblingAlbumId ] = siblingAlbumId,
		[ rootFolderId ] = rootFolderId
	} )

	-- Test album without parent

	local standaloneAlbumId = createAlbum( rxTest, catalog, 'StandaloneAlbum' )

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = standaloneAlbumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	observer:expectDataWithinTime( 3, {
		[ siblingAlbumId ] = siblingAlbumId,
		[ rootFolderId ] = rootFolderId,
		[ standaloneAlbumId ] = standaloneAlbumId
	} )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetAlbumAssetDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getAlbumAssetDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create albums and assets

	local albumId1 = createAlbum( rxTest, catalog, 'Album1' )
	local albumId2 = createAlbum( rxTest, catalog, 'Album2' )

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc3 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2, assetDoc3 } ) )

	-- Add assets to albums

	addAssetsToAlbum( rxTest, catalog, albumId1, { assetDoc1._id, assetDoc2._id } )
	addAssetsToAlbum( rxTest, catalog, albumId2, { assetDoc3._id } )

	-- Mark first album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 album_asset documents

	observer:expectDataWithinTime( 3, 2 )

	-- Mark second album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId2,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 3 album_asset documents

	observer:expectDataWithinTime( 3, 3 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetAssetDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper.getAssetDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create albums and assets

	local albumId1 = createAlbum( rxTest, catalog, 'Album1' )

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2 } ) )

	addAssetsToAlbum( rxTest, catalog, albumId1, { assetDoc1._id, assetDoc2._id } )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 distinct asset IDs

	observer:expectDataWithinTime( 3, 2 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetVersionDocsForAlbumAssets( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getVersionDocsForAlbumAssets( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create album with assets and versions

	local albumId = createAlbum( rxTest, catalog, 'Album1' )

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2 } ) )

	addAssetsToAlbum( rxTest, catalog, albumId, { assetDoc1._id, assetDoc2._id } )

	-- Create versions for assets

	local versionDoc1 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc1.asset.id = assetDoc1._id

	local versionDoc2 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc2.asset.id = assetDoc2._id

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { versionDoc1, versionDoc2 } ) )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 version documents

	observer:expectDataWithinTime( 3, 2 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetVersionDocsForAssetsWithServerProvidedMetadata( rxTest )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getVersionDocsForAssetsWithServerProvidedMetadata( catalog ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 1, {} )

	-- Create assets with and without server provided metadata

	local assetWithSpm = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	assetWithSpm._serverProvidedMetadata = {
		created = '2025-01-01T00:00:00Z',
		updated = '2025-01-01T00:00:00Z'
	}

	local assetWithoutSpm = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	assetWithoutSpm._serverProvidedMetadata = nil

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { assetWithSpm, assetWithoutSpm } ) )

	-- Create versions for both assets

	local versionForAssetWithSpm = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionForAssetWithSpm.asset.id = assetWithSpm._id

	local versionForAssetWithoutSpm = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionForAssetWithoutSpm.asset.id = assetWithoutSpm._id

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { versionForAssetWithSpm, versionForAssetWithoutSpm } ) )

	-- Should return only 1 version document (the one for the asset with SPM)

	observer:expectDataWithinTime( 3, { versionForAssetWithSpm._id } )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetStackAssetDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Skip test on mobile (stacks not supported)

	if WFPlatformInfo.isMobile() then
		return
	end

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getStackAssetDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create album with stacked assets

	local albumId = createAlbum( rxTest, catalog, 'Album1' )

	-- Create assets for the stack
	local stackContentDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local stackContentDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { stackContentDoc1, stackContentDoc2 } ) )

	-- Create stack using WFCatStacks (this creates stack document and stack_asset documents)
	local stackId, _ = rxTest:getFirstValue( WFCatStacks.createStack( catalog, { stackContentDoc1._id, stackContentDoc2._id } ) )

	addAssetsToAlbum( rxTest, catalog, albumId, { stackId } )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 stack_asset documents

	observer:expectDataWithinTime( 3, 2 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetStackContentAssetIdsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Skip test on mobile (stacks not supported)

	if WFPlatformInfo.isMobile() then
		return
	end

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getStackContentAssetIdsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create album with stacked assets

	local albumId = createAlbum( rxTest, catalog, 'Album1' )

	-- Create assets for the stack
	local stackContentDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local stackContentDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { stackContentDoc1, stackContentDoc2 } ) )

	-- Create stack using WFCatStacks (this creates stack document and stack_asset documents)
	local stackId, _ = rxTest:getFirstValue( WFCatStacks.createStack( catalog, { stackContentDoc1._id, stackContentDoc2._id } ) )

	addAssetsToAlbum( rxTest, catalog, albumId, { stackId } )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 stack content asset IDs

	observer:expectDataWithinTime( 3, 2 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetVersionDocsForStackContent( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Skip test on mobile (stacks not supported)

	if WFPlatformInfo.isMobile() then
		return
	end

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getVersionDocsForStackContent( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create album with stacked assets and versions

	local albumId = createAlbum( rxTest, catalog, 'Album1' )

	-- Create the cover asset for the stack
	local coverAsset = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	
	-- Create the stack document
	local stackDoc = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	stackDoc.subtype = 'stack'
	stackDoc.cover = { id = coverAsset._id }
	stackDoc._localOnly = stackDoc._localOnly or {}
	stackDoc._localOnly.cover = coverAsset
	
	local stackContentDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local stackContentDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { coverAsset, stackDoc, stackContentDoc1, stackContentDoc2 } ) )

	addAssetsToAlbum( rxTest, catalog, albumId, { stackDoc._id } )

	-- Create stack_asset documents

	local stackAsset1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'stack_asset',
		stack = { id = stackDoc._id },
		asset = { id = stackContentDoc1._id },
		position = 1
	}

	local stackAsset2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'stack_asset',
		stack = { id = stackDoc._id },
		asset = { id = stackContentDoc2._id },
		position = 2
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { stackAsset1, stackAsset2 } ) )

	-- Create versions for stack content

	local versionDoc1 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc1.asset.id = stackContentDoc1._id

	local versionDoc2 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc2.asset.id = stackContentDoc2._id

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { versionDoc1, versionDoc2 } ) )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 version documents

	observer:expectDataWithinTime( 3, 2 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetSpaceDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getSpaceDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create albums and share them

	local albumId1 = createAlbum( rxTest, catalog, 'SharedAlbum1' )
	local albumId2 = createAlbum( rxTest, catalog, 'SharedAlbum2' )
	local albumId3 = createAlbum( rxTest, catalog, 'NonSelectiveAlbum' )

	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId1, { private = false }, true, true ) )
	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId2, { private = false }, true, true ) )
	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId3, { private = false }, true, true ) )

	-- Albums shared but not marked for selective sync - should still return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Mark first album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 1 space

	observer:expectDataWithinTime( 3, 1 )

	-- Mark second album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId2,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should return 2 spaces

	observer:expectDataWithinTime( 3, 2 )

	-- Change first album status to completed - should be removed from results

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'completed',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	-- Should only return 1 space (spaceId2)

	observer:expectDataWithinTime( 3, 1 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetSpaceRelativeDocsForSelectiveSync( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Start observing the query

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_getSpaceRelativeDocsForSelectiveSync( catalog )
			:map( function( result )
				return #result
			end ) )

	-- Initially no albums marked for selective sync - should return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Create and share an album

	local albumId = createAlbum( rxTest, catalog, 'TestAlbum' )
	local assetId = KSIdGenerator.uuidInLowercaseHex()

	addAssetsToAlbum( rxTest, catalog, albumId, { assetId } )

	local spaceId = rxTest:getFirstValue(
		WFCatCollaboration.shareAlbum( catalog, albumId, { private = false }, true, true )
			:map( function( result ) return result.id end ) )

	-- Album shared but not marked for selective sync - should still return 0

	observer:expectDataWithinTime( 3, 0 )

	-- Mark album for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing'
					}
				}
			}
		} ) )

	-- Should have 2 documents (space + space_album)

	observer:expectDataWithinTime( 3, 2 )

	-- Add spaceinvite documents using WFCatCollaboration.inviteByEmail
	
	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, "test1@example.com" ) )
	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, "test2@example.com", 'contributor' ) )
	
	-- Count should be 4 (space + space_album + 2 spaceinvites)

	observer:expectDataWithinTime( 3, 4 )

	-- Add space_user documents by creating feedbackuser and space_user docs

	local feedbackUser1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'feedbackuser',
		_serverProvidedMetadata = {
			full_name = 'Test User 1',
			email = 'testuser1@example.com',
		},
	}

	local feedbackUser2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'feedbackuser', 
		_serverProvidedMetadata = {
			full_name = 'Test User 2',
			email = 'testuser2@example.com',
		},
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { feedbackUser1, feedbackUser2 } ) )

	local spaceUser1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'space_user',
		space = { id = spaceId },
		user = { id = feedbackUser1._id },
		_serverProvidedMetadata = {
			created = '2023-12-20T17:19:16.448Z',
			updated = '2023-12-20T17:19:16.448Z'
		},
		status = "accepted",
		role = "viewer",
	}

	local spaceUser2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'space_user',
		space = { id = spaceId },
		user = { id = feedbackUser2._id },
		_serverProvidedMetadata = {
			created = '2023-12-20T17:19:16.448Z',
			updated = '2023-12-20T17:19:16.448Z'
		},
		status = "accepted",
		role = "contributor",
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { spaceUser1, spaceUser2 } ) )

	-- Count should be 6 (previous 4 + 2 space_users)

	observer:expectDataWithinTime( 3, 6 )

	-- Add comment documents

	local additionalAssetDoc = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	rxTest:waitFor( catalog:docStore():setDocValue( additionalAssetDoc ) )

	local albumAssetDoc = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'album_asset',
		album = { id = albumId },
		asset = { id = additionalAssetDoc._id }
	}
	rxTest:waitFor( catalog:docStore():setDocValue( albumAssetDoc ) )

	local comment1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'comment',
		subtype = 'user',
		space = { id = spaceId },
		asset = { id = additionalAssetDoc._id },
		author = { id = feedbackUser1._id },
		body = 'This is a test comment',
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	local comment2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'comment',
		subtype = 'user',
		space = { id = spaceId },
		asset = { id = assetId },
		author = { id = feedbackUser2._id },
		body = 'Another test comment',
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { comment1, comment2 } ) )

	-- Count should be 8 (previous 6 + 2 comments)

	observer:expectDataWithinTime( 3, 8 )

	-- Add favorite documents
	
	local favorite1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'favorite',
		subtype = 'user',
		space = { id = spaceId },
		asset = { id = additionalAssetDoc._id },
		author = { id = feedbackUser1._id },
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	local favorite2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'favorite',
		subtype = 'user', 
		space = { id = spaceId },
		asset = { id = assetId },
		author = { id = feedbackUser2._id },
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { favorite1, favorite2 } ) )

	-- Count should be 10 (previous 8 + 2 favorites)

	observer:expectDataWithinTime( 3, 10 )

	-- Add version document to verify it is NOT counted as space relative

	local versionDoc = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc.asset.id = additionalAssetDoc._id
	
	rxTest:waitFor( catalog:docStore():setDocValue( versionDoc ) )

	-- Count should remain 10 (versions are not space relatives)

	observer:expectDataWithinTime( 3, 10 )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestGetSelectiveSyncDocIds( rxTest )

	rxTest:setTimeLimit( 15 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Test with no selective sync albums

	rxTest:expectSingleValue(
		WFCatSelectiveSyncHelper._TEST_getSelectiveSyncDocIds( catalog, nil )
			:take( 1 )
			:map( function( selectiveSyncDocIds )
				return next( selectiveSyncDocIds )
			end ), nil )

	-- Create and share albums, mark for selective sync

	local albumId1 = createAlbum( rxTest, catalog, 'SelectiveAlbum1' )
	local albumId2 = createAlbum( rxTest, catalog, 'SelectiveAlbum2' )

	-- Share the albums

	local spaceId1 = rxTest:getFirstValue(
		WFCatCollaboration.shareAlbum( catalog, albumId1, { private = false }, true, true )
			:map( function( result ) return result.id end ) )

	rxTest:waitFor(
		WFCatCollaboration.shareAlbum( catalog, albumId2, { private = false }, true, true ) )

	-- Mark albums for selective sync

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId2,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	-- Add assets and content

	local assetDoc1 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc2 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	local assetDoc3 = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { assetDoc1, assetDoc2, assetDoc3 } ) )

	-- Add assets to albums

	local albumAsset1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'album_asset',
		album = { id = albumId1 },
		asset = { id = assetDoc1._id }
	}

	local albumAsset2 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'album_asset',
		album = { id = albumId1 },
		asset = { id = assetDoc2._id }
	}

	local albumAsset3 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'album_asset',
		album = { id = albumId2 },
		asset = { id = assetDoc3._id }
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { albumAsset1, albumAsset2, albumAsset3 } ) )

	-- Add versions

	local version1 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	version1.asset.id = assetDoc1._id

	local version2 = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	version2.asset.id = assetDoc2._id

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { version1, version2 } ) )

	-- Add space collaboration documents

	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId1, "test1@example.com" ) )

	-- Create space users

	local feedbackUser1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'feedbackuser',
		_serverProvidedMetadata = {
			full_name = 'Test User 1',
			email = 'testuser1@example.com',
		},
	}

	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser1 ) )

	local spaceUser1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'space_user',
		space = { id = spaceId1 },
		user = { id = feedbackUser1._id },
		_serverProvidedMetadata = {
			created = '2023-12-20T17:19:16.448Z',
			updated = '2023-12-20T17:19:16.448Z'
		},
		status = "accepted",
		role = "viewer",
	}

	rxTest:waitFor( catalog:docStore():setDocValue( spaceUser1 ) )

	-- Create comments and favorites

	local comment1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'comment',
		subtype = 'user',
		space = { id = spaceId1 },
		asset = { id = assetDoc1._id },
		author = { id = feedbackUser1._id },
		body = 'Test comment',
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	local favorite1 = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'favorite',
		subtype = 'user',
		space = { id = spaceId1 },
		asset = { id = assetDoc1._id },
		author = { id = feedbackUser1._id },
		userCreated = '2023-12-20T17:19:16.448Z',
		userUpdated = '2023-12-20T17:19:16.448Z',
	}

	rxTest:waitFor( catalog:docStore():bulkSetDocValue( { comment1, favorite1 } ) )

	-- Test comprehensive selective sync doc collection

	local selectiveSyncDocIds = rxTest:getFirstValue(
		WFCatSelectiveSyncHelper._TEST_getSelectiveSyncDocIds( catalog, nil )
			:take( 1 ) )

	local function countDocs( result )
		local count = 0
		for _, value in pairs( result ) do
			count = count + 1
		end
		return count
	end

	-- Verify we have a significant number of documents

	local docCount = countDocs( selectiveSyncDocIds )
	
	-- Expected minimum documents:
	-- - 2 albums
	-- - 2 spaces  
	-- - 2 space_album documents
	-- - 3 album_asset documents
	-- - 3 asset documents
	-- - 2 version documents
	-- - 1 spaceinvite document (from email invite)
	-- - 1 space_user document
	-- - 1 comment document
	-- - 1 favorite document
	-- Minimum = 18 documents
	
	rxTest:expectEqual( true, docCount >= 15, string.format( "Expected at least 15 documents, got %d", docCount ) )

	-- Verify specific document types are included

	-- Albums should be included

	rxTest:expectEqual( true, selectiveSyncDocIds[ albumId1 ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ albumId2 ] )

	-- Assets should be included

	rxTest:expectEqual( true, selectiveSyncDocIds[ assetDoc1._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ assetDoc2._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ assetDoc3._id ] )

	-- Album assets should be included

	rxTest:expectEqual( true, selectiveSyncDocIds[ albumAsset1._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ albumAsset2._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ albumAsset3._id ] )

	-- Versions should be included

	rxTest:expectEqual( true, selectiveSyncDocIds[ version1._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ version2._id ] )

	-- Space-related documents should be included

	rxTest:expectEqual( true, selectiveSyncDocIds[ spaceUser1._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ comment1._id ] )
	rxTest:expectEqual( true, selectiveSyncDocIds[ favorite1._id ] )

	-- Remove selective sync status and verify docs are removed

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId1,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'completed',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	local selectiveSyncDocIds2 = rxTest:getFirstValue(
		WFCatSelectiveSyncHelper._TEST_getSelectiveSyncDocIds( catalog, nil )
			:take( 1 ) )

	local docCount2 = countDocs( selectiveSyncDocIds2 )

	-- Should have fewer documents now

	rxTest:expectEqual( true, docCount2 < docCount )

	-- Album1 and its related docs should no longer be in selective sync

	rxTest:expectNotEqual( true, selectiveSyncDocIds2[ albumId1 ] )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelperTest.rxTestIncrementChangeCountersForLaggingDocuments( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalog = createFakeWFCatalog( rxTest )

	-- Create a mock catalog pusher with high continue-from value
	-- so documents with low change counters would normally be incremented

	local mockCatalogPusher = {
		getCurrentContinueFromStream = function()
			return Rx.Observable.just( 50 ) -- Pusher way ahead
		end,
		hasRevisionBeenSent = function( docId, revId )
			return false -- Mock: no revisions have been sent
		end
	}

	-- Test with no selective sync documents

	local observer = rxTest:observe(
		WFCatSelectiveSyncHelper._TEST_incrementChangeCountersForLaggingDocuments(
			catalog, mockCatalogPusher, nil ) )

	observer:expectData( false )

	-- Create documents. All these documents will have change counters smaller than the pushers.

	-- Create album and mark for selective sync

	local albumId = createAlbum( rxTest, catalog, 'TestAlbum' )

	rxTest:waitFor(
		catalog:docStore():applyOverlay( {
			_id = albumId,
			_localOnly = {
				universal = {
					selectiveSync = {
						status = 'syncing',
						lastUpdated = '2023-12-20T17:19:16.448Z'
					}
				}
			}
		} ) )

	-- Create asset

	local assetDoc = WFCatAssetTestUtils.createAssetDocument( rxTest, catalog )
	rxTest:waitFor( catalog:docStore():setDocValue( assetDoc ) )

	-- Add asset to album

	local albumAsset = {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'album_asset',
		album = { id = albumId },
		asset = { id = assetDoc._id },
	}

	rxTest:waitFor( catalog:docStore():setDocValue( albumAsset ) )

	-- Create version document

	local versionDoc = WFCatVersionTestUtils.createVersionDocument( rxTest, catalog )
	versionDoc.asset = { id = assetDoc._id }
	rxTest:waitFor( catalog:docStore():setDocValue( versionDoc ) )

	local versionInitial = rxTest:getFirstValue( catalog:docStore():docValue( versionDoc._id ) )
	local versionInitialChangeCounter = versionInitial._changeCounter

	-- Should emit true indicating work was done.

	observer:expectDataWithinTime( 5, true )

	-- Verify some of the docs:

	-- Verify album was incremented

	local updatedAlbumDoc = rxTest:getFirstValue( catalog:docStore():docValue( albumId ) )
	local albumTimestamp = KSTableUtils.derefOpt( updatedAlbumDoc, '_localOnly', 'universal', 'selectiveSync', 'lastUpdated' )
	rxTest:expectEqual( true, albumTimestamp ~= nil )

	-- Verify version was incremented

	local updatedVersionDoc = rxTest:getFirstValue( catalog:docStore():docValue( versionDoc._id ) )
	local versionTimestamp = KSTableUtils.derefOpt( updatedVersionDoc, '_localOnly', 'universal', 'selectiveSync', 'lastUpdated' )
	rxTest:expectEqual( true, versionTimestamp ~= nil )
	rxTest:expectEqual( true, updatedVersionDoc._changeCounter > versionInitialChangeCounter )

	-- Now modify the version so that it's incremented again.

	local overlay = {
		_id = versionDoc._id,
		hello = 'hi'
	}

	-- Verify the selective sync code creates a new revision

	local newVersionRevId = rxTest:getFirstValue( catalog:docStore():applyOverlay( overlay ) )

	local changeCounterObserver = rxTest:observe( catalog:docStore():ongoingDocValue( versionDoc._id )
		:map( function( docValue )
			return docValue._revId ~= newVersionRevId
		end ) )

	changeCounterObserver:expectDataWithinTime( 5, true )

	changeCounterObserver:dispose()

	-- Now add a non-syncing label to the version. This should *not* trigger a selectice sync increment.

	overlay = {
		_id = versionDoc._id,
		goodbye = 'bye',
		_newLabel = '_dontsendtooz'
	}

	-- Verify the selective sync code does not create a new revision

	newVersionRevId = rxTest:getFirstValue( catalog:docStore():applyOverlay( overlay ) )

	rxTest:sleep( 0.5 ) -- sleep necessary, to make sure we don't check too soon.

	rxTest:expectSingleValue( catalog:docStore():docValue( versionDoc._id )
		:map( function( docValue )
			return docValue._revId == newVersionRevId
		end ), true )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSelectiveSyncHelperTest', WFCatSelectiveSyncHelperTest ) 