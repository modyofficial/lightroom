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
local Observable = Rx.Observable

	-- WF.core
local KSDate = require 'KSDate'
local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'
local WFCloseSupport = require 'WFCloseSupport'
local WFLogger = require 'WFLogger'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFRxContinuousTask = require 'WFRxContinuousTask'
local WFRxDocValueWatcher = require 'WFRxDocValueWatcher'
local WFRxScheduler = require 'WFRxScheduler'
local WFRxThrottledBatchedBulkApplyOverlay = require 'WFRxThrottledBatchedBulkApplyOverlay'

	-- WF.oz_client.shared.utils
local LrAssetUtils = require 'LrAssetUtils'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )
local logger = WFLogger( 'WFCatSelectiveSyncHelper' )

local kMaxChangeCounterIncrementInterval = WFPlatformInfo.isUnitTest() and 0.0001 or 3
local kQueryCalm = WFPlatformInfo.isUnitTest() and 0.0001 or 1

-- Platform-specific table and column names

local kIsDesktop = WFPlatformInfo.isDesktop
local kAlbumIdColumnName = kIsDesktop and 'albumId' or 'docId'
local kAssetTableName = kIsDesktop and 'assets' or 'coreInfo'
local kAssetIdColumnName = kIsDesktop and 'assetId' or 'docId'
local kAlbumAssetTable = kIsDesktop and 'album_asset_v2' or 'album_asset'
local kAlbumAssetDocIdColumn = kIsDesktop and 'fullDocId' or 'docId'

--------------------------------------------------------------------------------

local function wrapFnForClass( fn )

	return function( _, ... )
		return fn( ... )
	end

end

--------------------------------------------------------------------------------
--@mark Album Labeling
--------------------------------------------------------------------------------

--[[!
	\brief Automatically marks user's own shared albums for selective sync
	
	This function identifies albums that the current user has shared publicly and automatically
	marks them for selective synchronization.
	
	\param catalog (WFCatalog) The catalog instance to operate on
	
	\return Observable Fires with true when albums are updated. Ongoing query, never
		completes.

	\note Applied Overlay Structure:
		_localOnly.universal.selectiveSync.status = 'syncing'
		_localOnly.universal.selectiveSync.lastUpdated = ISO8601 timestamp
--]]

local function markSelectiveSyncForSharingAlbum( catalog )

	-- The following `albums.spaceId IS NULL` check is to make sure we only
	-- apply this logic to albums owned by the user, and not SWY albums.

	local sqlQuery = string.format( [[
			SELECT albums.docId
			FROM albums
				JOIN space_album ON albums.%s = space_album.albumId
				JOIN space ON space_album.spaceId = space.docId
			WHERE albums.spaceId IS NULL
				AND ( albums.selectiveSyncStatus IS NULL OR albums.selectiveSyncStatus != 'syncing' )
		]], kAlbumIdColumnName )

	return catalog:indexStore():query {
			sql = sqlQuery,
			calm = kQueryCalm,
			quiesceUntilUpToDate = true,
			singleColumnQuery = true
		}

		:flatMap( function( albumDocIds )

			-- Check if albumDocIds is empty, if so, skip overlay application

			if #albumDocIds == 0 then
				return Observable.empty()
			end

			-- Create a single overlay to apply to all album documents

			local overlay = {}
			KSTableUtils.setNested( overlay, 'syncing', '_localOnly', 'universal', 'selectiveSync', 'status' )

			local now = KSDate.timeInIso8601Format()
			KSTableUtils.setNested( overlay, now, '_localOnly', 'universal', 'selectiveSync', 'lastUpdated' )

			return catalog:docStore():applyOverlayToIds( overlay, albumDocIds )
				:takeLast( 1 )
				:map( function()
					return true -- Return true to indicate that work was done
				end )

		end )
	
end

--------------------------------------------------------------------------------

--[[!
	\brief Start the subscription for marking albums for selective sync
	
	This sets up a background task that automatically detects when users share
	albums publicly and marks those albums for selective synchronization.
--]]

local function startAlbumLabelingTask( self, continuousTaskDelays )

	check( 'WFCatSelectiveSyncHelper' )

	if self._albumLabelingTask then
		return
	end

	-- Create the continuous task function

	local function albumLabelingTaskFunction( continuousTask )

		return markSelectiveSyncForSharingAlbum( self._catalog )

			:map( function( didWork )

				continuousTask:taskDidWork( didWork )
				return didWork

			end )

			:catch( function( error )

				logger:warnf( "Error in selective sync album marking: %s", tostring( error ) )
				continuousTask:taskDidWork( false )

				-- Return empty to complete the observable without error

				return Observable.empty()

			end )

	end

	self._albumLabelingTask = WFRxContinuousTask(
		"WFCatSelectiveSyncHelper_AlbumLabeling",
		albumLabelingTaskFunction,
		continuousTaskDelays
	)

	self._albumLabelingTask:startContinuousTask()

end

--------------------------------------------------------------------------------
--@mark Query Helpers
--------------------------------------------------------------------------------

-- NOTE: space_relatives_table has been moved to WFCatSelectiveSyncIndexSchema.lua
-- to avoid circular dependency issues during module loading

--------------------------------------------------------------------------------

--[[!
	\brief Get album document IDs for selective sync, including parent collection sets

	This query finds all albums marked for selective sync and recursively includes
	their parent collection sets (folders). This ensures that when an album is shared
	and synced, its parent folders are also synced to maintain the folder hierarchy.

	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of album document UUIDs
--]]

local function getAlbumDocsForSelectiveSync( catalog )

	-- Use a recursive CTE to find all parent collection sets
	-- https://sqlite.org/syntax/recursive-cte.html
	-- 1. Base case: Get albums marked for selective sync
	-- 2. Recursive case: For each album/collection_set, find its parent if it exists

	local sqlQuery = string.format( [[
		WITH RECURSIVE album_hierarchy AS (
			-- Base case: albums marked for selective sync
			SELECT %s, parentId
			FROM albums
			WHERE selectiveSyncStatus = 'syncing'

			UNION

			-- Recursive case: get parent collection sets
			SELECT albums.%s, albums.parentId
			FROM albums
			INNER JOIN album_hierarchy ON albums.%s = album_hierarchy.parentId
			WHERE albums.subtype = 'collection_set'
		)
		SELECT DISTINCT %s FROM album_hierarchy
	]], kAlbumIdColumnName, kAlbumIdColumnName, kAlbumIdColumnName, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get album_asset document IDs for selective sync albums
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of album_asset document UUIDs
--]]

local function getAlbumAssetDocsForSelectiveSync( catalog )

	local sqlQuery = string.format( [[
		SELECT aa.%s
		FROM %s AS aa
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetDocIdColumn, kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get asset IDs for selective sync albums
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of asset IDs
--]]

local function getAssetDocsForSelectiveSync( catalog )

	local sqlQuery = string.format( [[
		SELECT DISTINCT aa.assetId
		FROM %s AS aa
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get version document IDs for assets in selective sync albums
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of version document UUIDs
--]]

local function getVersionDocsForAlbumAssets( catalog )

	local sqlQuery = string.format( [[
		SELECT DISTINCT versions.docId
		FROM versions
		INNER JOIN %s AS aa ON versions.assetId = aa.assetId
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get stack_asset document IDs for selective sync albums (desktop only)
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of stack_asset document UUIDs (empty on mobile)
--]]

local function getStackAssetDocsForSelectiveSync( catalog )

	-- Stacks are only supported on desktop
	if not kIsDesktop then
		return Observable.just( {} )
	end

	local sqlQuery = string.format( [[
		SELECT DISTINCT stack_assets.fullDocId
		FROM stack_assets
		INNER JOIN stacks ON stack_assets.stackId = stacks.stackId
		INNER JOIN %s AS aa ON stacks.stackId = aa.assetId
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get asset IDs for stack content in selective sync albums (desktop only)
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of asset IDs from stack contents (empty on mobile)
--]]

local function getStackContentAssetIdsForSelectiveSync( catalog )

	-- Stacks are only supported on desktop
	if not kIsDesktop then
		return Observable.just( {} )
	end

	local sqlQuery = string.format( [[
		SELECT DISTINCT stack_assets.assetId
		FROM stack_assets
		INNER JOIN stacks ON stack_assets.stackId = stacks.stackId
		INNER JOIN %s AS aa ON stacks.stackId = aa.assetId
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get version document IDs for stack content in selective sync albums (desktop only)
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of version document UUIDs (empty on mobile)
--]]

local function getVersionDocsForStackContent( catalog )

	-- Stacks are only supported on desktop
	if not kIsDesktop then
		return Observable.just( {} )
	end

	local sqlQuery = string.format( [[
		SELECT DISTINCT versions.docId
		FROM versions
		INNER JOIN stack_assets ON versions.assetId = stack_assets.assetId
		INNER JOIN stacks ON stack_assets.stackId = stacks.stackId
		INNER JOIN %s AS aa ON stacks.stackId = aa.assetId
		INNER JOIN albums ON aa.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumAssetTable, kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get space document IDs for selective sync albums
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of space document IDs
--]]

local function getSpaceDocsForSelectiveSync( catalog )

	local sqlQuery = string.format( [[
		SELECT DISTINCT space_album.spaceId
		FROM space_album
		INNER JOIN albums ON space_album.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get space relative document IDs for selective sync albums
	
	Returns space-related documents (space_album, space_user, spaceinvite, etc.)
	
	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of space relative document IDs
--]]

local function getSpaceRelativeDocsForSelectiveSync( catalog )

	local sqlQuery = string.format( [[
		SELECT DISTINCT spaceRelatives.docId
		FROM spaceRelatives
		INNER JOIN space_album ON spaceRelatives.spaceId = space_album.spaceId
		INNER JOIN albums ON space_album.albumId = albums.%s
		WHERE albums.selectiveSyncStatus = 'syncing'
	]], kAlbumIdColumnName )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get version document IDs for assets that have server provided metadata

	When an asset has SPM (exists on Oz), new versions should also sync even if the
	asset is no longer in a shared album.

	\param catalog (WFCatalog) The catalog instance
	\return Observable<table> Array of version document IDs
--]]

local function getVersionDocsForAssetsWithServerProvidedMetadata( catalog )

	local whereClause = kIsDesktop and 'assetTable.serverCreated IS NOT NULL' or 'assetTable.isOnOz = 1'

	local sqlQuery = string.format( [[
		SELECT DISTINCT versions.docId
		FROM versions
		INNER JOIN %s AS assetTable ON versions.assetId = assetTable.%s
		WHERE %s
	]], kAssetTableName, kAssetIdColumnName, whereClause )

	return catalog:indexStore():query{
		sql = sqlQuery,
		quiesceUntilUpToDate = true,
		singleColumnQuery = true
	}

end

--------------------------------------------------------------------------------

--[[!

	\brief Get all document IDs that should be included in selective sync

	The function collects two categories of documents:

	1. Documents from shared albums (selectiveSyncDocIds):
	   - Albums marked with selectiveSyncStatus = 'syncing'
	   - Album-asset relationships (album_asset documents)
	   - Assets within those albums (including stacks)
	   - All versions of assets within albums
	   - Stack-asset relationships (stack_asset documents) for any stacks in the albums
	   - Individual assets contained within stacks
	   - All versions of individual assets contained within stacks
	   - Spaces associated with the albums (via space_album relationships)
	   - Space-related documents (space_album, space_user, spaceinvite, comments, favorites)

	2. Versions for assets with server provided metadata (versionDocsForAssetsWithSpm):
	   - Version documents for assets that have _serverProvidedMetadata
	   - These are kept separate because the assets themselves already sync via the
	     _serverProvidedMetadata check in shouldPushDocument

	\param catalog (WFCatalog) The catalog instance to query from
	\param selectiveSyncDocIdsStream (ReplaySubject) Optional stream to publish results to

	\return Observable Emits two values:
		1. selectiveSyncDocIds (table) - Map of document IDs from shared albums: { [docId] = true, ... }
		2. versionDocsForAssetsWithSpm (table) - Map of version doc IDs for assets with SPM: { [docId] = true, ... }

--]]

local function getSelectiveSyncDocIds( catalog, selectiveSyncDocIdsStream )

	-- Documents from shared albums

	local albumDocsObs = getAlbumDocsForSelectiveSync( catalog )
	local albumAssetDocsObs = getAlbumAssetDocsForSelectiveSync( catalog )
	local assetDocsObs = getAssetDocsForSelectiveSync( catalog )
	local versionDocsObs = getVersionDocsForAlbumAssets( catalog )
	local stackAssetDocsObs = getStackAssetDocsForSelectiveSync( catalog )
	local stackContentAssetIdsObs = getStackContentAssetIdsForSelectiveSync( catalog )
	local stackContentVersionDocsObs = getVersionDocsForStackContent( catalog )
	local spaceDocsObs = getSpaceDocsForSelectiveSync( catalog )
	local spaceRelativeDocsObs = getSpaceRelativeDocsForSelectiveSync( catalog )

	-- Versions for assets with server provided metadata (kept separate conceptually)

	local versionDocsForAssetsWithSpmObs = getVersionDocsForAssetsWithServerProvidedMetadata( catalog )

	return Observable.combineLatest(
			albumDocsObs,
			albumAssetDocsObs,
			assetDocsObs,
			versionDocsObs,
			stackAssetDocsObs,
			stackContentAssetIdsObs,
			stackContentVersionDocsObs,
			spaceDocsObs,
			spaceRelativeDocsObs,
			versionDocsForAssetsWithSpmObs
		)

		:calm( kQueryCalm, WFRxScheduler.sharedScheduler() )

		:map( function( albumDocs, albumAssetDocs, assetDocs, versionDocs,
						stackAssetDocs, stackContentAssetIds, stackContentVersionDocs,
						spaceDocs, spaceRelativeDocs,
						versionDocsForAssetsWithSpm )

			-- Build map of documents from shared albums

			local selectiveSyncDocIds = {}

			local function addDocsToMap( docs )
				for _, docId in ipairs( docs ) do
					selectiveSyncDocIds[ docId ] = true
				end
			end

			addDocsToMap( albumDocs )
			addDocsToMap( albumAssetDocs )
			addDocsToMap( assetDocs )
			addDocsToMap( versionDocs )
			addDocsToMap( stackAssetDocs )
			addDocsToMap( stackContentAssetIds )
			addDocsToMap( stackContentVersionDocs )
			addDocsToMap( spaceDocs )
			addDocsToMap( spaceRelativeDocs )

			local versionDocsForAssetsWithSpmMap = KSTableUtils.mapArrayToSet( versionDocsForAssetsWithSpm )

			-- Publish to stream if provided (emit both values)

			if selectiveSyncDocIdsStream then
				selectiveSyncDocIdsStream:onNext( selectiveSyncDocIds, versionDocsForAssetsWithSpmMap )
			end

			return selectiveSyncDocIds, versionDocsForAssetsWithSpmMap

		end )

end

--------------------------------------------------------------------------------
--@mark Change Counter Incrementer
--------------------------------------------------------------------------------

--[[!

	\brief Find selective sync documents with change counters behind the catalog pusher

	This function identifies documents that are in the selective sync set but have change counters
	that are behind the current catalog pusher's continueFrom value. These documents need their
	change counters bumped up to ensure they will be picked up by the pusher's change feed.

	\param catalog (WFCatalog) The catalog instance
	\param catalogPusherContinueFrom (number) The current continueFrom change counter of the catalog pusher

	\return Observable<table> An observable that emits an array of document IDs that need change counter bumping

--]]

local function incrementChangeCountersForLaggingDocuments( catalog, catalogPusher, selectiveSyncDocIdsStream )

	local selectiveSyncStream = getSelectiveSyncDocIds( catalog, selectiveSyncDocIdsStream )

	local docStore = catalog:docStore()

	-- Convert the map of selective sync doc ids to an array so that it can be passed
	-- to the doc value watcher.

	local selectiveSyncDocIdsArrayStream = selectiveSyncStream

		:map( function( selectiveSyncDocIds )
			return KSTableUtils.extractKeys( selectiveSyncDocIds )
		end )

	-- Set up a doc value watcher to monitor the selective sync doc ids.
	-- Accumulate all docValues in a map so we can re-evaluate all of them
	-- whenever the pusher's continueFrom changes.

	local selectiveSyncDocValues = selectiveSyncDocIdsArrayStream

		:call( WFRxDocValueWatcher.make, docStore, 'WFCatSelectiveSyncHelper_incrementChangeCountersForLaggingDocuments' )

		:scan( function( docValuesById, docValue )

			if docValue and docValue._id then
				docValuesById[ docValue._id ] = docValue
			end

			return docValuesById

		end, {} )

	local processedLaggingRevisionsIds = {} -- Used to prevent reprocessing of revisions

	return Observable.combineLatest(
			selectiveSyncDocValues:startWith( {} ),
			catalogPusher:getCurrentContinueFromStream()
		)

	:calm( kMaxChangeCounterIncrementInterval, WFRxScheduler.sharedScheduler() )

	:map( function( docValuesById, catalogPusherContinueFrom )

		local overlays = {}

		for _, docValue in pairs( docValuesById ) do

			-- Note that this logic is very similar to the logic within WFCatMetadataPusher.doSendUpdatesOnce

			local docChangeCounter = docValue._changeCounter or 0
			local hasNonSyncingLabel = LrAssetUtils.hasNonSyncingLabel( docValue )
			local isInConflict = docValue._conflict
			local revisionAlreadySent = catalogPusher:hasRevisionBeenSent( docValue._id, docValue._revId )

			-- Check if the current revision was already generated by this method
			-- to prevent infinite loops (similar to WFCatStuckSyncUtils)

			local lastLaggingDocumentGeneratedRevisionId =
					KSTableUtils.derefOpt( docValue, '_localOnly', 'universal', 'selectiveSync', 'lastLaggingDocumentGeneratedRevisionId' )

			local currentRevisionWasGenerated = docValue._revId == lastLaggingDocumentGeneratedRevisionId

			if docChangeCounter < catalogPusherContinueFrom
					and not hasNonSyncingLabel
					and not isInConflict
					and not revisionAlreadySent
					and not currentRevisionWasGenerated
					and not processedLaggingRevisionsIds[ docValue._revId ] then

				-- Generate a new revision to increment the change counter

				local newRevId = KSIdGenerator.uuidInLowercaseHex()
				local now = KSDate.timeInIso8601Format()

				local overlay = {
					_id = docValue._id,
					_newRevId = newRevId,
					_localOnly = {
						universal = {
							selectiveSync = {
								lastUpdated = now, -- Just for debugging/testing purposes
								lastLaggingDocumentGeneratedRevisionId = newRevId
							}
						}
					}
				}

				processedLaggingRevisionsIds[ docValue._revId ] = true

				overlays[ #overlays + 1 ] = overlay

			end

		end

		if #overlays == 0 then
			return Observable.just( false )
		end

		return WFRxThrottledBatchedBulkApplyOverlay(
				"WFCatSelectiveSyncHelper_incrementChangeCounters",
				catalog:docStore(), overlays, 100, 10 )

			:takeLast( 1 )

			:map( function()
				return true
			end )

	end )

	:flatMerge( 1 )

end

--------------------------------------------------------------------------------

--[[!
	\brief Start the shared content change counter incrementer task
	
	This sets up a continuous task that ensures selective sync documents don't
	fall behind the pusher's change counter by periodically incrementing their counters.
--]]

local function startSharedContentChangeCounterIncrementerTask( self, continuousTaskDelays )

	check( 'WFCatSelectiveSyncHelper' )

	if self._sharedContentChangeCounterIncrementerTask then
		return
	end

	-- Create the continuous task function

	local function changeCounterIncrementerTaskFunction( continuousTask )

		return incrementChangeCountersForLaggingDocuments(
					self._catalog, self._catalogPusher, self._selectiveSyncDocIdsStream )

			:map( function( didWork )

				continuousTask:taskDidWork( didWork )
				return didWork

			end )

			:catch( function( error )

				logger:warnf( "Error in selective sync change counter sync: %s", tostring( error ) )
				continuousTask:taskDidWork( false )

				-- Return empty to complete the observable without error

				return Observable.empty()

			end )

	end

	self._sharedContentChangeCounterIncrementerTask = WFRxContinuousTask(
		"WFCatSelectiveSyncHelper_ChangeCounterIncrementer",
		changeCounterIncrementerTaskFunction,
		continuousTaskDelays
	)

	self._sharedContentChangeCounterIncrementerTask:startContinuousTask()
	
end

--------------------------------------------------------------------------------
--@mark WFCatSelectiveSyncHelper
--------------------------------------------------------------------------------

local WFCatSelectiveSyncHelper = {

	_catalog = false,
		-- (WFCatalog)

	_catalogPusher = false,
		-- (WFCatMetadataPusher) The pusher to coordinate with

	_albumLabelingTask = false,
		-- (WFRxContinuousTask) Continuous task for marking albums for selective sync

	_sharedContentChangeCounterIncrementerTask = false,
		-- (WFRxContinuousTask) Continuous task for incrementing change counters of selective sync documents

	_selectiveSyncDocIdsStream = false,
		-- (Rx.ReplaySubject) Stream of selective sync document IDs

	class = {

		getAssetDocsForSelectiveSync = wrapFnForClass( getAssetDocsForSelectiveSync ),

		_TEST_markSelectiveSyncForSharingAlbum = wrapFnForClass( markSelectiveSyncForSharingAlbum ),
		_TEST_getSelectiveSyncDocIds = wrapFnForClass( getSelectiveSyncDocIds ),
		_TEST_incrementChangeCountersForLaggingDocuments = wrapFnForClass( incrementChangeCountersForLaggingDocuments ),

		-- Query helpers for shared albums

		_TEST_getAlbumDocsForSelectiveSync = wrapFnForClass( getAlbumDocsForSelectiveSync ),
		_TEST_getAlbumAssetDocsForSelectiveSync = wrapFnForClass( getAlbumAssetDocsForSelectiveSync ),
		_TEST_getVersionDocsForAlbumAssets = wrapFnForClass( getVersionDocsForAlbumAssets ),
		_TEST_getStackAssetDocsForSelectiveSync = wrapFnForClass( getStackAssetDocsForSelectiveSync ),
		_TEST_getStackContentAssetIdsForSelectiveSync = wrapFnForClass( getStackContentAssetIdsForSelectiveSync ),
		_TEST_getVersionDocsForStackContent = wrapFnForClass( getVersionDocsForStackContent ),
		_TEST_getSpaceDocsForSelectiveSync = wrapFnForClass( getSpaceDocsForSelectiveSync ),
		_TEST_getSpaceRelativeDocsForSelectiveSync = wrapFnForClass( getSpaceRelativeDocsForSelectiveSync ),

		-- Query helpers for documents with server provided metadata

		_TEST_getVersionDocsForAssetsWithServerProvidedMetadata = wrapFnForClass( getVersionDocsForAssetsWithServerProvidedMetadata )

	},

	WFCloseSupport.addCloseSupportMethods,

}

--------------------------------------------------------------------------------

--[[!

	\brief Constructor for WFCatSelectiveSyncHelper

	Creates a new selective sync helper that manages selective sync functionality
	for the given catalog and pusher. Automatically starts continuous tasks for
	marking albums and synchronizing change counters.

	\param catalog (WFCatalog) The catalog to manage selective sync for
	\param catalogPusher (WFCatMetadataPusher) The pusher to coordinate with

	\return WFCatSelectiveSyncHelper instance

--]]

function WFCatSelectiveSyncHelper:__init( catalog, catalogPusher )

	check( 'WFCatSelectiveSyncHelper', 'WFCatalog', 'WFCatMetadataPusher' )

	self._catalog = catalog
	self._catalogPusher = catalogPusher

	self._selectiveSyncDocIdsStream = Rx.ReplaySubject( 1 )

	catalogPusher:setSelectiveSyncDocIdsStream( self._selectiveSyncDocIdsStream )

	-- Setup continuous tasks

	local delay = WFPlatformInfo.isUnitTest() and 0.1 or 5

	local continuousTaskDelays = {
		progressiveBackoff = false,
		noWorkDelay = delay,
		errorDelay = delay,
		maxNoWorkDelay = delay,
		maxDelay = delay
	}

	-- Start marking albums for selective sync 

	startAlbumLabelingTask( self, continuousTaskDelays )

	-- Start shared content change counter incrementer task

	startSharedContentChangeCounterIncrementerTask( self, continuousTaskDelays )

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelper:close()

	check( 'WFCatSelectiveSyncHelper' )

	if self._albumLabelingTask then
		self._albumLabelingTask:stopContinuousTask()
		self._albumLabelingTask:close()
		self._albumLabelingTask = nil
	end

	if self._sharedContentChangeCounterIncrementerTask then
		self._sharedContentChangeCounterIncrementerTask:stopContinuousTask()
		self._sharedContentChangeCounterIncrementerTask:close()
		self._sharedContentChangeCounterIncrementerTask = nil
	end

	if self._selectiveSyncDocIdsStream then
		self._selectiveSyncDocIdsStream:onCompleted()
		self._selectiveSyncDocIdsStream = nil
	end

end

--------------------------------------------------------------------------------

function WFCatSelectiveSyncHelper:getSelectiveSyncDocIdsStream()

	check( 'WFCatSelectiveSyncHelper' )

	return self._selectiveSyncDocIdsStream

end

--------------------------------------------------------------------------------

return Rx.Class( 'WFCatSelectiveSyncHelper', WFCatSelectiveSyncHelper )
