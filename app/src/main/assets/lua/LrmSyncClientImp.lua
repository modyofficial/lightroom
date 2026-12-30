--[[----------------------------------------------------------------------------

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

----------------------------------------------------------------------------]]--

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.utils
local WFCloseSupport = require 'WFCloseSupport'
local WFArguments = require 'WFArguments'
local KSTableUtils = require 'KSTableUtils'
local WFDeviceInfo = require "WFDeviceInfo"
local WFAnalytics = require "WFAnalytics"
local WFCapabilities = require 'WFCapabilities'
local WFProgressReporter = require 'WFProgressReporter'
local WFRxScheduler = require 'WFRxScheduler'
local WFRxThrottledBatchedApplyOverlayToIds = require 'WFRxThrottledBatchedApplyOverlayToIds'

	-- WF.core.rxlua
local WFRxRunUntilDone = require 'WFRxRunUntilDone'

	-- WF.oz_client.managed_catalog
local WFCatBinaryUploader = require 'WFCatBinaryUploader'
local WFCatConflictResolver = require 'WFCatConflictResolver'
local WFCatErrorHandler = require 'WFCatErrorHandler'
local WFCatOzMaintenanceTracker = require 'WFCatOzMaintenanceTracker'
local WFCatStorage = require 'WFCatStorage'
local WFCatStuckSyncUtils = require 'WFCatStuckSyncUtils'
local WFCatSyncClientBase = require 'WFCatSyncClientBase'
local WFCatUserSynchronizer = require 'WFCatUserSynchronizer'
local WFCatVideo = require 'WFCatVideo'

	-- WF.oz_client.lrmobile
local WFOzSyncConstants = require 'WFOzSyncConstants'
local OzSyncMetadataMapper = require 'OzSyncMetadataMapper'
local LrmCatSyncStatus = require 'LrmCatSyncStatus'
local LrmCatXmpDevelop = require 'LrmCatXmpDevelop'

	-- WF.sqlite.doc_store
local WFRxDocStoreMessageProcessor = require "WFRxDocStoreMessageProcessor"

	-- WF.oz_client.doc_store
 local OzCatalogServiceViaWFCatalog = require "OzCatalogServiceViaWFCatalog"

	-- WF trash
local WFCatTrash = require 'WFCatTrash'

local LrmConfig = require "LrmConfig"

local LrmCatAlbum = require "LrmCatAlbum"

local WFLogger = require 'WFLogger'

local logger = WFLogger( 'LrmSyncClientImp' )
--	:setLevel( 'debug' )

--------------------------------------------------------------------------------

LrmConfig.registerBinaryStrategyCheck()

local runUntilDone = assert( WFRxRunUntilDone )
local check = assert( WFArguments.check)
local derefOpt = assert( KSTableUtils.derefOpt )

local Observable = Rx.Observable

-- The kinds of sync which can be run off this class
local kStoppedSync = 'stopped' -- This is only set when the client does it
local kStandardSync = 'standard'
local kStandardNoUploaderSync = 'standardNoUploader'
local kAccountsSync = 'accounts'
local kFreemiumSharingModeSync = 'freemiumSharing'
local kSpaceNoOzCatalogSync = 'spaceNoOzCatalog'

--------------------------------------------------------------------------------

local function trackDocStoreSyncInitError()

    local errorEvent = {
	[ 'event.appWorkflow' ] = 'LAUNCH',
	[ 'event.subcategory' ] = 'SyncClient:init',
	[ 'event.error_type' ] = 'DocStore:SchemaConflict'
    }

    WFAnalytics.trackEvent( errorEvent )

end

--------------------------------------------------------------------------------

local function trackSha256MasterUploadError( puller, docValue )

	if docValue then

		local docType = derefOpt( docValue, 'type' )

		if docType == 'asset' then

			local hasSha256Error = derefOpt( docValue, 'importSource', 'status', 'error', 'all', 'reason', 'sha256' ) == "does not match"

			if hasSha256Error then

				local uniqueDeviceId = derefOpt( docValue, 'importSource', 'uniqueDeviceId' )

				if uniqueDeviceId and ( uniqueDeviceId == WFDeviceInfo.uniqueDeviceId() ) then

					local errorEvent = {}

					errorEvent['event.type'] = 'error'
					errorEvent['event.appWorkflow'] = 'SYNC'
					errorEvent['event.subcategory'] = 'Error_handler'
					errorEvent['event.error_type'] = 'Sha256MismatchError'

					errorEvent['content.id'] = docValue._id
					errorEvent['content.type'] = derefOpt( docValue, 'subtype' )
					errorEvent['content.mimetype'] = derefOpt( docValue, 'importSource', 'contentType' )
					errorEvent['content.size'] = derefOpt( docValue, 'importSource', 'fileSize' )
					errorEvent['event.error_desc'] = derefOpt( docValue, 'importSource', 'sha256' )

					WFAnalytics.trackEvent( errorEvent )

				end

			end

		end

	end


end

--------------------------------------------------------------------------------

local function albumAssetsForFilteredAssetsQueryFn( catalog, assetIds )

	return catalog:indexStore():queryOnce {
				sql = [[SELECT album_asset.docId, album_asset.assetId FROM album_asset WHERE album_asset.assetId IN CARRAY(?, ?, 'char*') ]],

				assetIds,
				#assetIds
		}

end

--------------------------------------------------------------------------------

local function deleteAssets( catalog, assetIds )

	local overlay = {
		docType = 'asset',
		_deleted = true
	}

	return WFRxThrottledBatchedApplyOverlayToIds( "deleteAssets", catalog:docStore(), overlay, assetIds, 100, 10 )
		:call( runUntilDone )

end
--==============================================================================

-- @mark LrmSyncClientImp namespace

--------------------------------------------------------------------------------

local syncClientImpMethods = {

	_syncClientBase = false,
		-- (WFCatSyncClientBase)

	_userId = false,
		--(string)

	_storageMonitor = false,
		-- (WFCatStorage)

	_binaryUploader = false,
		-- (WFCatBinaryUploader)

	_progressReporter = false,
		-- (WFProgressReporter) Reports back processed and total bytes of files
		-- currently being uploaded.

	_errorHandler = false,
		-- (WFCatErrorHandler)

	_userSynchronizer = false,
		-- (WFCatUserSynchronizer)

	_conflictResolver = false,
		-- (WFCatConflictResolver)

	_catalogServiceViaWFCatalog = false,
		-- (OzCatalogServiceViaWFCatalog)

	_autoPurgeSubscription = false,
		-- (Rx Disposable)

	_videoGenerateProxiesForStoreLocallySubscription = false,
		-- (Rx Disposable)

	_checkOzForCatalogUpdatesSubscription = false,
		-- (Disposable) A subscription that monitors for binary upload completions and triggers
		-- the puller to check for Oz catalog updates.

	_ozMaintenanceNotificationStream = false,
		-- (Rx Subject) A stream that fires with Oz outage/maintenance updates for both the
		-- users own account and all shared-with-you spaces.

	_isNormalSyncRunningStream = false,
		-- (BehaviorSubject) A stream that fires true when sync is running, false otherwise.
		-- Note that this only fires true when sync is running it's normal mode; not in
		-- residual mode, when paused, or when there's no Oz catalog.

	_docsStuckSyncingMetadataSubscription = false,
		-- (Rx Disposable) A subscription that monitors and reports metadata related stuck syncs.

	_clientSyncAction = false,
		-- (string) Simple label to determine what the sync strategy has been specified by client interaction

	_lockedByWFAction = false,
		-- (sring) When set, the value of this property is the name of the lock source,
		--         either "client" or "wf". Locks the transiton from sync-off to sync-on.

	attachMessageHandlers = false,

	WFCloseSupport.addCloseSupportMethods,

}

--------------------------------------------------------------------------------

function syncClientImpMethods:__init( options )

	check( 'LrmSyncClientImp', 'table' )

	-- Additional options for WFCatSyncClientBase

	options.noCatalogSearch = true
	options.pullerPrefetch = true
	options.pusherDelayBeforeSendingUpdates = 3
	options.albumAssetsForFilteredAssetsQueryFn = albumAssetsForFilteredAssetsQueryFn

	local syncClientBase = WFCatSyncClientBase( options )

	local catalog = syncClientBase:getCatalog()

	-- ConflictResolver

	local conflictResolver = WFCatConflictResolver( catalog:docStore(), catalog:indexStore() )

	-- Error Handler

	local errorHandler = WFCatErrorHandler( catalog, {
			externalizeSettings = LrmCatXmpDevelop.externalizeDevelopSettings,
			deleteAssets = deleteAssets,
			deleteIndividualAlbum = LrmCatAlbum.deleteAlbum,
			getSyncStatusOfAssetsOfAlbumAssets = LrmCatSyncStatus.getSyncStatusOfAssetsOfAlbumAssets,
			getSyncStatusOfAlbumsOfAlbumAssets = LrmCatSyncStatus.getSyncStatusOfAlbumsOfAlbumAssets,
			getSyncStatusOfParentCollectionOfAlbums = LrmCatSyncStatus.getSyncStatusOfParentCollectionOfAlbums,
			getSyncStatusOfAssetsOfVersions = LrmCatSyncStatus.getSyncStatusOfAssetsOfVersions,
			getSyncStatusOfAssetsOfComments = LrmCatSyncStatus.getSyncStatusOfAssetsOfComments,
			getSyncStatusOfAssetsOfFavorites = LrmCatSyncStatus.getSyncStatusOfAssetsOfFavorites,
		},
		syncClientBase:getSelectiveSyncDocIdsStream() )

	-- Custom doc handling

	local catalogPuller = syncClientBase:getCatalogPuller()

	catalogPuller:addAssetTypeHandler( 'asset', trackSha256MasterUploadError )

	local catalogPusher = syncClientBase:getCatalogPusher()

	self._userId = assert( options.userId )

	local function remapAssetDocForUpdate( _, localDoc, payload )

		OzSyncMetadataMapper.remapGlobalDocumentId( self._userId, payload )

	end

	if catalogPusher then
		catalogPusher:addUpdateDocRemapFunction( 'asset', remapAssetDocForUpdate )
	end

	-- Cloud Trash Auto-Purge

	local isAuthenticatedUser = self._userId ~= WFOzSyncConstants.kGlobalDocumentId

	local catalogId = assert( options.catalogId )

	local user = catalog:ozUser()

	local hasValidConnectionToOz = (isAuthenticatedUser and
									catalogId ~= WFOzSyncConstants.kGlobalDocumentId) and	-- CatalogId check is needed for Created users as they have valid connection to Oz but no catalog on Oz.
									user:hasValidConnectionToOz() or
									Rx.Observable.just( false )

	self._autoPurgeSubscription = Rx.Observable.combineLatest(

			function( isSubscriptionExpired, hasValidConnectionToOz )

				if isSubscriptionExpired or not hasValidConnectionToOz then
					return true
				end

				return false

			end,
			user:isSubscriptionExpired(), hasValidConnectionToOz
		)
		:distinctUntilChanged()
		:flatMap( function( autoPurgeAll )

			local autoPurgeOnlyIfNotOnOz = not autoPurgeAll
			return WFCatTrash.autoPurge( catalog, autoPurgeOnlyIfNotOnOz )

		end )
		:subscribe()

	self._isNormalSyncRunningStream = Rx.BehaviorSubject( false )

	-- Stuck Sync Analytics

	local kStuckSyncAnalyticsInterval = 600 -- seconds

	self._docsStuckSyncingMetadataSubscription =
			WFCatStuckSyncUtils.getDocsStuckSyncingMetadataStream( catalog, self._isNormalSyncRunningStream )

				:calm( kStuckSyncAnalyticsInterval, WFRxScheduler.sharedScheduler() )

				:flatMapLatest( function( stuckDocIds )

					return WFCatStuckSyncUtils.resolveStuckSync( catalog, stuckDocIds )

				end )

				:subscribe()

	-- User Synchronizer

	local userSynchronizer = WFCatUserSynchronizer( user )

	-- Binary Uploader

	local ozCatalog = OzCatalogServiceViaWFCatalog( Rx.Observable.just( catalog ) )

	local progressReporter = WFProgressReporter( "Binary Upload Progress Report" )
	self._progressReporter = progressReporter

	local uploadOptions = {
		deriveCatalogBasePath = true,
		progressReporter = progressReporter,
	}

	local catSpec = syncClientBase:getCatSpec()

	-- Binary Uploader
	local binaryUploader = WFCatBinaryUploader( catalog, nil, nil, catSpec, uploadOptions )

	-- WF-357: Reset Catalog MetadataPuller polling frequency after uploading a binary.

	self._checkOzForCatalogUpdatesSubscription = binaryUploader:binaryUploadCompletionStream()
		:subscribe( function()
			syncClientBase:checkOzForUpdates()
		end )

	-- Quota Monitoring

	local storageMonitor = WFCatStorage( catalog )
	
	if catalogPusher then

		-- monitor quota

		local quotaMonitorSubscription = storageMonitor:isOverStorage()
			:distinctUntilChanged()
			:subscribe( function( isOverStorage )
				catalogPusher:setUserIsOverQuota( isOverStorage )
			end )

		-- monitor expiration

		local userExpiredSubscription = user:isSubscriptionExpired()
			:distinctUntilChanged()
			:subscribe( function( isExpired )
				catalogPusher:setUserIsExpired( isExpired )
			end )

		ozCatalog:addCloseAction( function()

			quotaMonitorSubscription:dispose()
			userExpiredSubscription:dispose()

		end )

	end

	self:setOwned {
		_syncClientBase = syncClientBase,
		_storageMonitor = storageMonitor,
		_binaryUploader = binaryUploader,
		_errorHandler = errorHandler,
		_userSynchronizer = userSynchronizer,
		_conflictResolver = conflictResolver,
		_catalogServiceViaWFCatalog = ozCatalog,
	}

	-- Register a tracking event for schema conflicts
	WFRxDocStoreMessageProcessor.onSchemaConflictWFRxDocStoreImp( trackDocStoreSyncInitError )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:__index( k )

	-- When code attempts to call an undefined method on a LrmSyncClientImp object,
	-- this function is called instead. If the below code determines that the
	-- WFCatSyncClientBase class has such a method, then that method is called. With
	-- this, all the class methods defined within WFCatSyncClientBase are automatically
	-- exposed as class methods of LrmSyncClientImp.

	-- Some of the WFCatSyncClientBase methods, such as startSync, require
	-- special handling within LrmSyncClientImp. You'll see these methods
	-- defined later in this file. All manually-defined methods take precedent
	-- over the metamethod mappings below.

	if not k then
		return
	end

	if self._syncClientBase:hasMethod( k ) then

		local syncClientBaseFn = function( _, ... )

			logger:infof( "Now calling WFCatSyncClientBase:%s via LrmSyncClientImp", k )

			return self._syncClientBase[ k ]( self._syncClientBase, ... )

		end

		return syncClientBaseFn

	else

		local errorFn = function( _, ... )

			local warning = string.format( "Unable to call unknown method: %s", k  )

			logger:warn( warning )

			return Rx.Observable.throw( warning )

		end

		return errorFn

	end

end

--------------------------------------------------------------------------------

function syncClientImpMethods:getSyncClientBaseMethodList()

	check( 'LrmSyncClientImp' )

	-- This function returns a list of methods on the WFCatSyncClientBase object.
	-- It is used to build up the message handlers within LrmSyncClientMessageProcessor.

	return self._syncClientBase.listMethods()

end

--------------------------------------------------------------------------------

function syncClientImpMethods:close()

	check( 'LrmSyncClientImp' )

	if self._autoPurgeSubscription then

		self._autoPurgeSubscription:dispose()
		self._autoPurgeSubscription = nil

	end

	if self._checkOzForCatalogUpdatesSubscription then

		self._checkOzForCatalogUpdatesSubscription:dispose()
		self._checkOzForCatalogUpdatesSubscription = nil

	end

	if self._videoGenerateProxiesForStoreLocallySubscription then

		self._videoGenerateProxiesForStoreLocallySubscription:dispose()
		self._videoGenerateProxiesForStoreLocallySubscription = nil

	end

	if self._isNormalSyncRunningStream then
		self._isNormalSyncRunningStream:dispose()
		self._isNormalSyncRunningStream = nil
	end

	if self._docsStuckSyncingMetadataSubscription then
		self._docsStuckSyncingMetadataSubscription:dispose()
		self._docsStuckSyncingMetadataSubscription = nil
	end

end

--------------------------------------------------------------------------------

local function startVideoGenerateProxyForStoreLocally( self )

	local enableVideoStoreLocally = WFCapabilities.getCapability( "WFCatVideo.enableVideoStoreLocally" ) == 'true'

	if enableVideoStoreLocally and not self._videoGenerateProxiesForStoreLocallySubscription then

		local wfCatalog = self._syncClientBase:getCatalog()

		self._videoGenerateProxiesForStoreLocallySubscription =
			WFCatVideo.generateProxiesForStoreLocally( wfCatalog )
			:subscribe()

	end

end

--------------------------------------------------------------------------------

local function stopVideoGenerateProxyForStoreLocally( self )

	if self._videoGenerateProxiesForStoreLocallySubscription then

		-- self._videoGenerateProxiesForStoreLocallySubscription is set to false
		-- because if it's nil, self._videoGenerateProxiesForStoreLocallySubscription will
		-- return errorFn at line 537

		self._videoGenerateProxiesForStoreLocallySubscription:dispose()
		self._videoGenerateProxiesForStoreLocallySubscription = false

	end

end
--------------------------------------------------------------------------------

function syncClientImpMethods:isPushingMetadata()

	-- Though this method calls a WFCatSyncClientBase method directly without
	-- any special handling, we must define it manually because the method
	-- names don't match. This is also true for isPullingMetadata.

	check( 'LrmSyncClientImp' )

	return self._syncClientBase:isUploadingMetadata()

end

--------------------------------------------------------------------------------

function syncClientImpMethods:isPullingMetadata()

	check( 'LrmSyncClientImp' )

	return self._syncClientBase:isDownloadingMetadata()

end

--------------------------------------------------------------------------------

function syncClientImpMethods:startSync()

	check( 'LrmSyncClientImp' )

	self._clientSyncAction = kStandardSync

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	self._isNormalSyncRunningStream:onNext( true )

	self._binaryUploader:startContinuousUploads()

	startVideoGenerateProxyForStoreLocally( self )

	return self._syncClientBase:startSync():concat( Observable.just( true ) )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:startSyncWithoutUploader()

	check( 'LrmSyncClientImp' )

	self._clientSyncAction = kStandardNoUploaderSync

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	self._isNormalSyncRunningStream:onNext( false )

	startVideoGenerateProxyForStoreLocally( self )

	return self._syncClientBase:startSync():concat( Observable.just( true ) )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:startSyncInFreemiumSharingMode()

	check( 'LrmSyncClientImp' )

	self._clientSyncAction = kFreemiumSharingModeSync

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	self._isNormalSyncRunningStream:onNext( false )

	self._binaryUploader:startContinuousUploads()

	startVideoGenerateProxyForStoreLocally( self )

	return self._syncClientBase:startMetadataSyncInFreemiumSharingMode():concat( Observable.just( true ) )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:startAccountsSync()

	check( 'LrmSyncClientImp' )

	self._clientSyncAction = kAccountsSync

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	local isAuthenticatedUser = self._userId ~= WFOzSyncConstants.kGlobalDocumentId

	if isAuthenticatedUser then
		self._userSynchronizer:startContinuousUpdates()
	end

	return Observable.just( true )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:stopSync_INTERNAL()

	check( 'LrmSyncClientImp' )

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	self._isNormalSyncRunningStream:onNext( false )

	self._binaryUploader:stopContinuousUploads()

	stopVideoGenerateProxyForStoreLocally( self )

	return self._syncClientBase:stopSync()
end

--------------------------------------------------------------------------------

function syncClientImpMethods:stopSync()

	check( 'LrmSyncClientImp' )

	-- Set the client directed action - this is the exernal API
	self._clientSyncAction = kStoppedSync

	return self:stopSync_INTERNAL()
end


--------------------------------------------------------------------------------

function syncClientImpMethods:stopAccountsSync()

	check( 'LrmSyncClientImp' )

	self._userSynchronizer:stopContinuousUpdates()

	return Observable.just( true )

end

------------------------------------------------------------------------

function syncClientImpMethods:startSpaceSyncWithoutOzCatalog()

	check( 'LrmSyncClientImp' )

	self._clientSyncAction = kSpaceNoOzCatalogSync

	if self._lockedByWFAction then

		return Observable.just( false )

	end

	self._isNormalSyncRunningStream:onNext( false )

	self._binaryUploader:startContinuousUploadOfOnlySpaceAssets()

	startVideoGenerateProxyForStoreLocally( self )

	return self._syncClientBase:startSpaceMetadataSyncInFreemiumMode()

end

--------------------------------------------------------------------------------

function syncClientImpMethods:enableBackgroundUpload( enable )

	check( 'LrmSyncClientImp', '?boolean' )

	enable = enable or false
	self._binaryUploader:enableBackgroundUpload( enable )

	return Observable.just( true )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:getDetailedUploadProgress()

	check( 'LrmSyncClientImp' )

	local function distinctTableCompare( _, tbl1, _, tbl2 )
		return KSTableUtils.deepEquals( tbl1, tbl2 )
	end

	return self._progressReporter:status()

		:distinctUntilChanged( nil, distinctTableCompare )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:getOzMaintenanceNotificationStream( optArgs )

	check( 'LrmSyncClientImp', '?table' )

	if not self._ozMaintenanceNotificationStream then

		local catalog = self._syncClientBase:getCatalog()

		local catalogOzMaintenanceNotificationStream
				= WFCatOzMaintenanceTracker.getOzMaintenanceNotificationStream( catalog, optArgs )

		local spaceFeedsMaintenanceNotificationStream
				= self._syncClientBase:spaceFeedsMaintenanceNotificationStream()

		self:addCloseAction( function()

			catalogOzMaintenanceNotificationStream:dispose()

		end )

		self._ozMaintenanceNotificationStream =
				catalogOzMaintenanceNotificationStream
					:merge( spaceFeedsMaintenanceNotificationStream )

	end

	return self._ozMaintenanceNotificationStream

end

--------------------------------------------------------------------------------

--[[!
	\brief This API that can be used gather real-time sync diagnostic data.

	\param optCalm (optional number) The maximum frequency at which the stream will
		fire with updates.

	\return Observable< table > An Observable whose value tracks a table of
		sync diagnostic data.
--]]

function syncClientImpMethods:syncDiagnostics( optCalm )

	check( 'LrmSyncClientImp', '?number' )

	return Observable.combineLatest(
			self._syncClientBase:syncDiagnostics( optCalm ),
			self._binaryUploader:syncDiagnostics( optCalm )
		)

		:map( function( metadataSyncDiagnostics,
						binaryUploaderSyncDiagnostics )

			return {

				metadataSyncDiagnostics = metadataSyncDiagnostics,
				binaryUploaderSyncDiagnostics = binaryUploaderSyncDiagnostics,

			}

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Fetch a stream that fires true when sync is running, false otherwise.

	\return Observable< boolean >
--]]

function syncClientImpMethods:isNormalSyncRunningStream()

	check( 'LrmSyncClientImp' )

	return self._isNormalSyncRunningStream

end

--------------------------------------------------------------------------------

--[[!
	\brief This API provides an estimation -- in seconds -- for the time remaining
		to upload any outstanding binaries. -1 is returned in the event there is
		nothing to upload.

	\return Observable< number > An Observable that fires with numbers representing
		the time remaining in seconds.
--]]

function syncClientImpMethods:getEstimatedTimeRemainingForUploads()

	return self._binaryUploader:getEstimatedTimeRemaining()

end

--------------------------------------------------------------------------------

--[[

	\brief Resumes the sync client to continue whatever sync
	action was in progress when the sync client was last
	stopped. If there was no previous action, start standard sync.

]]
function syncClientImpMethods:resume()

	check( 'LrmSyncClientImp' )

	if self._clientSyncAction == kStandardNoUploaderSync then
		return self:startSyncWithoutUploader()
	end

	if self._clientSyncAction == kAccountsSync then
		return self:startAccountsSync()
	end

	if self._clientSyncAction == kSpaceNoOzCatalogSync then
		return self:startSpaceSyncWithoutOzCatalog()
	end

	if self._clientSyncAction == kFreemiumSharingModeSync then
		return self:startSyncInFreemiumSharingMode()
	end

	if self._clientSyncAction == kStoppedSync then
		-- if previously stopped, stay stopped
		return Observable.just( false )
	end

	-- Base case kStandardSync

	return self:startSync()

end

--------------------------------------------------------------------------------

function syncClientImpMethods:lockSync()

	self._lockedByWFAction = true

	return Observable.just( self._lockedByWFAction )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:unlockSync()

	self._lockedByWFAction = false

	return Observable.just( self._lockedByWFAction )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:_DEBUG_SyncClientReturnsFoo()

	check( 'LrmSyncClientImp' )

	return Observable.just( 'foo' )

end

--------------------------------------------------------------------------------

function syncClientImpMethods:_DEBUG_getClientSyncAction()

	check( 'LrmSyncClientImp' )

	return self._clientSyncAction

end

--------------------------------------------------------------------------------

return Rx.Class( 'LrmSyncClientImp', syncClientImpMethods )
