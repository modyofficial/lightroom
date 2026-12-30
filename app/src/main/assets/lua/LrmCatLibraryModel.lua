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

	-- WF.web.http_client
local WFReachability = require "WFReachability"

	-- WF.oz_client.catalog
local WFOzRenditionServer = require "WFOzRenditionServer"
local OzCatalogServiceViaWFCatalog = require 'OzCatalogServiceViaWFCatalog'

	-- WF.oz_client.managed_catalog
local WFCatalog = require 'WFCatalog'
local WFCatUtils = require "WFCatUtils"

	-- WF.core.utils
local KSLuaUtils = require "KSLuaUtils"
local KSPathUtils = require 'KSPathUtils'
local WFArguments = require 'WFArguments'

	-- WF.core.os
local WFFileUtils = require "WFFileUtils"

	-- WF.lrmobile
local LrmOzBinaryDownloader = require 'LrmOzBinaryDownloader'
local LrmOzBinaryDownloaderUtils = require "LrmOzBinaryDownloaderUtils"
local LrmSyncManager = require "LrmSyncManager"
local LrmLibraryModelFactory = require 'LrmLibraryModelFactory'
local LrmWFOzProfileUtils = require 'LrmWFOzProfileUtils'
local LrmSyncClient = require 'LrmSyncClient'
local LrmCatLibraryModelUtils = require 'LrmCatLibraryModelUtils'
local LrmLocalClient = require 'LrmLocalClient'

local WFPlatformInfo = require 'WFPlatformInfo'
local WFCapabilities = require 'WFCapabilities'
local WFCatSearchAndSortConstants = require 'WFCatSearchAndSortConstants'

--------------------------------------------------------------------------------
local LrmTHLibraryLoaded

if not WFPlatformInfo.isAndroid then
    LrmTHLibraryLoaded = KSLuaUtils.requireIfExists 'LrmTHLibrary'
end

local runUntilDone = require 'WFRxRunUntilDone'

local logger = require 'WFLogger' 'LrmCatLibraryModel'
--logger:enable( 'print' )

--==============================================================================

local LrmCatLibraryModel = {}

--------------------------------------------------------------------------------

local currentWFCatalog
local currentRenditionServer

--------------------------------------------------------------------------------

local function androidOnlyVariable( ... )
	if WFPlatformInfo.isAndroid then
		return ...
	end
	return nil
end

--------------------------------------------------------------------------------

function LrmCatLibraryModel.makeLibraryModel( user, catSpec, isSyncEnabled, binaryPreference, locale )

	WFArguments.check( 'table', 'table', 'boolean', 'binaryStrategy', 'string' )

	local indexSpecScript = 'LrmCatalogIndexDefinitions.lua'
	
	local wfCatalogStream = catSpec
		:take( 1 )
		:map( function( wfCatSpec )

			local databasePath, enablePDL

			if WFPlatformInfo.isAndroid then
				-- Reason for having this block is android has different paths for database and preview database
				local rootDir = KSPathUtils.getStandardFilePath 'carouselDocumentsInternal'
				local path = KSPathUtils.child( rootDir, wfCatSpec:localCatalogId() )
				databasePath = KSPathUtils.child( path, "Managed Catalog.mcat" )

				enablePDL = WFCapabilities.getCapability( "LrmCatLibraryModel.enablePlatformIndexStore" ) == "true"
			end

			local catalogOptions = {
				indexSpecScript = indexSpecScript,
				noCatalogSearch = true,
				indexStoreReadThreads = 2,
				docStoreInitProgressRequested = true,
				docStorePath = androidOnlyVariable( databasePath ),
				enablePlatformIndexStore = androidOnlyVariable( enablePDL )
			}
			
			local rootCatalogPath = KSPathUtils.getStandardFilePath 'carouselDocuments'
	
			local cat = WFCatalog( wfCatSpec, rootCatalogPath, catalogOptions )
			
			if currentWFCatalog then
				currentWFCatalog:close()
			end

			cat:getSimpleDocStoreUpdater():start()

			currentWFCatalog = cat
			
			return cat
		
		end )
		:shareReplay( 1 )
	
	
	local catalog = OzCatalogServiceViaWFCatalog( wfCatalogStream )

	-- Create entitlement streams using helper function
	local entitlementStream = LrmCatLibraryModelUtils.createEntitlementStream( user, wfCatalogStream )
	
	-- Create hasValidConnectionToOz using helper function
	local hasValidConnectionToOz = LrmCatLibraryModelUtils.createHasValidConnectionToOz( user )

	-- Create basic observables using helper function
	local basicObs = LrmCatLibraryModelUtils.createBasicObservables( binaryPreference, isSyncEnabled )
	
	local isValidCatalog = basicObs.isValidCatalog
	local binaryDownloadStrategy = basicObs.binaryDownloadStrategy
	local systemSyncEnabled = basicObs.systemSyncEnabled
	local clientSyncEnabled = basicObs.clientSyncEnabled
	local syncEnabled = basicObs.syncEnabled
	local ozCatalogIdStream = basicObs.ozCatalogIdStream
	local syncManagerActivityControlObs = basicObs.syncManagerActivityControlObs
	local isWiFiOnlySync = basicObs.isWiFiOnlySync
	local isInLoupe = basicObs.isInLoupe
	local isAppInBackground = basicObs.isAppInBackground
	local forceUpgrade = basicObs.forceUpgrade
	local updateAcrProfileDatabase = basicObs.updateAcrProfileDatabase
	local isReachable = basicObs.isReachable
	
	-- Android only
	local setIsUploading
	local updateAcrPresetProfileDatabase
	local renditionServer
	local binaryDownloaderSubscription

	-- iOS only
	local isGeoRestrictedAccountStream

	if WFPlatformInfo.isAndroid then

		setIsUploading = Rx.ReplaySubject( 1 )
		setIsUploading:onNext( true )

		isReachable = user
			:flatMapLatest( function( wfCatUser )
				return WFReachability.hostIsReachable( wfCatUser:serverVersionUrl() or wfCatUser:serverBaseUrl() )
			end )
			:shareReplay( 1 )

		updateAcrPresetProfileDatabase = Rx.ReplaySubject( 1 )

		renditionServer = Rx.Observable.combineLatest( function( wfCatalog, dataCache )
		
				local ozRenditionServer = WFOzRenditionServer( catalog,
											wfCatalog:ozUser(),
											wfCatalog:localCatalogId(),
											dataCache, wfCatalog )
						
				currentRenditionServer = ozRenditionServer
				
				return ozRenditionServer
				
			end, wfCatalogStream, catalog:getDataCache() )
		
			:shareReplay( 1 )

		-- Defer binaryDownloader initialization until systemSyncEnabled is emitted true
		binaryDownloaderSubscription = Rx.Observable.combineLatest( renditionServer, systemSyncEnabled )

			:filter( function( _, isSystemSyncEnabled )
				return isSystemSyncEnabled
			end )

			:take( 1 )
			
			:flatMap( function( ozRenditionServer )

				local enableDirectDownload = WFCapabilities.getCapability( "LrmCatLibraryModel.enableDirectDownload" ) ~= "false"

				-- Create binaryDownloader now that sync is enabled
				local binaryDownloader = LrmOzBinaryDownloader {
					catalogService = catalog,
					renditionServer = ozRenditionServer,
					updateAcrProfileDatabase = updateAcrProfileDatabase,
					updateAcrPresetProfileDatabase = updateAcrPresetProfileDatabase,
					LrmOzProfileModule = LrmWFOzProfileUtils,
					binaryStrategy = binaryPreference,
					enableDirectDownload = enableDirectDownload,
				}

				catalog:setBinaryDownloader( binaryDownloader )

				local enableBinaryDownloader = LrmOzBinaryDownloaderUtils.makeBinaryDownloaderManager {
					catalog = catalog,
					binaryDownloader = binaryDownloader,
					isReachable = isReachable,
					isWiFiOnlySync = isWiFiOnlySync,
					isSyncEnabled = syncEnabled,
					isInLoupe = isInLoupe,
					isAuthenticatedUser = hasValidConnectionToOz,
					forceUpgrade = forceUpgrade,
					binaryDownloadStrategy = binaryDownloadStrategy,
					isAppInBackground = isAppInBackground,
					entitlement = entitlementStream,
				}

				return enableBinaryDownloader

			end )
			:subscribe( function( downloadBinaries, strategy, downloadPresetBinaries )

				local binaryDownloader = catalog:getBinaryDownloader()
				if binaryDownloader then
					if downloadBinaries then
						binaryDownloader:startDownloading( strategy )
					else
						binaryDownloader:stopDownloading()
					end

					if downloadPresetBinaries then
						binaryDownloader:startDownloadingPresets(strategy)
					else
						binaryDownloader:stopDownloadingPresets()
						binaryDownloader:stopDownloadingDcps()
					end
				end

			end )

		-- INFO [pkamin 2014-09-22]: do not backup the previewCache as it can also become very large
		-- INFO [jrechtie 2017-06-27]: Freemium case: we want to backup the previewCache, because renditions can't be recreated.
		Rx.Observable.combineLatest( function( path, wfCatUser )

			if wfCatUser:userId() == WFCatUtils.kGlobalDocumentId then
				-- old installations up to release 2.7.4 might have the backup flag disabled
				-- explicitly re-enable it here for the Freemium case.
					WFFileUtils.removeDoNotBackUpFlag( path )
					WFFileUtils.removeDoNotBackUpFlag( path .. '-shm' )
					WFFileUtils.removeDoNotBackUpFlag( path .. '-wal' )
				else
					WFFileUtils.setDoNotBackUpFlag( path )
					WFFileUtils.setDoNotBackUpFlag( path .. '-shm' )
					WFFileUtils.setDoNotBackUpFlag( path .. '-wal' )
				end
				return path
			end,
			catalog:getDataCachePath(), user )
			:take(1)
			:call( runUntilDone )
	
	else

		isGeoRestrictedAccountStream = user
			:flatMapLatest( function( wfCatUser )
				return wfCatUser:getCountryCodeForUser()
			end )
			:map( function( countryCode )
				local chinaCountryCode = 'CN'
				return countryCode == chinaCountryCode
			end )

	end

	local verifyOzCatalogIdSubscription = wfCatalogStream

		:flatMap( function( wfCatalogObj )

			return LrmCatLibraryModelUtils.maybeFetchAndVerifyOzCatalogId( 
					wfCatalogObj, catalog, syncManagerActivityControlObs, ozCatalogIdStream, isValidCatalog )

		end ):subscribe()
	
	local entitlementStatusStream = entitlementStream
		:map( function( entitlement )
			return entitlement and entitlement.status
		end )
		:distinctUntilChanged()
		:map( function( entitlementStatus )
			-- update created accounts to enable space or freemium sharing sync
			if entitlementStatus == 'created' then
				systemSyncEnabled:onNext( true )
				isWiFiOnlySync:onNext( false )
			end
			return entitlementStatus
		end )

	-- Create isFreemiumUserStream using helper function
	-- Fires with true if the user is a freemium user. Note that residual users are
	-- considered freemium users.
	local isFreemiumUserStream = LrmCatLibraryModelUtils.createIsFreemiumUserStream( 
		entitlementStatusStream )

	-- Create isFreemiumSharingEnabledStream using helper function
	local isFreemiumSharingEnabledStream = LrmCatLibraryModelUtils.createIsFreemiumSharingEnabledStream(
		isFreemiumUserStream, ozCatalogIdStream )

	-- Set up local and sync subscription
	-- localClient would always be set, independent of sync

	local dependentDisposible = Rx.CompositeDisposable()

	local localAndSyncSubscription = wfCatalogStream

		:flatMap( function( wfCatalogObj )

			local ozCatalogId = wfCatalogObj:ozCatalogId()
			ozCatalogIdStream:onNext( ozCatalogId )
      
			local localClient = catalog:getLocalClient()

			if not localClient then
				localClient = LrmLocalClient( wfCatalogObj, indexSpecScript )

				localClient:setBinaryStrategy( binaryPreference ):call( runUntilDone )

				if WFPlatformInfo.isAndroid then

					dependentDisposible:add( localClient:getDeleteFeedCallback()

						:subscribe( function( status )

							updateAcrPresetProfileDatabase:onNext( status )

						end ) )

				end

				catalog:setLocalClient( localClient )

			end

			-- Only proceed to init syncClient when sync is enabled

			return Rx.Observable.combineLatest( systemSyncEnabled, isFreemiumUserStream )
				:filter( function( isSystemSyncEnabled )
					return isSystemSyncEnabled
				end )
				:take( 1 )
				:map( function()
					return wfCatalogObj, localClient
				end )

		end )

		:flatMap( function( wfCatalogObj, localClient )

			local syncManager = LrmSyncManager {
				catalog = catalog,
				catalogId = ozCatalogIdStream,
				isWiFiOnlySync = isWiFiOnlySync,
				isReachable = isReachable,
				forceUpgrade = forceUpgrade,
				isAuthenticatedUser = hasValidConnectionToOz,
				entitlement = entitlementStream,
				syncEnabled = syncEnabled,
				isAppInBackground = isAppInBackground,
				isFreemiumSharing = isFreemiumSharingEnabledStream,
				setIsUploading = setIsUploading, -- Android only
				isGeoRestrictedAccountStream = isGeoRestrictedAccountStream, -- iOS only
			}

			local syncClient = catalog:getSyncClient()

			if not syncClient then

				local optSyncClientImpName = nil
				local optDataCache = nil

				syncClient = LrmSyncClient(
						wfCatalogObj, indexSpecScript, locale, optSyncClientImpName, optDataCache )

				catalog:setSyncClient( syncClient )

			end

			local accountIsUnderMaintenanceStream = syncClient:getOzMaintenanceNotificationStream()

				:filter( function( ozMaintenanceInfo )

					return ozMaintenanceInfo and ozMaintenanceInfo.id == 'catalog'

				end )

				:map( function( ozMaintenanceInfo )

					return ozMaintenanceInfo.isUnderMaintenance

				end )

			return Rx.Observable.combineLatest( function( strategy, isFreemiumUser, accountIsUnderMaintenance,
						shouldSync, hasOzCatalog, isFreemiumSharingMode, isBinaryUploading, isAppInBackground )

					logger:infof('syncSubscription %s shouldSync: %s, hasOzCatalog: %s, isFreemiumSharingMode: %s, isAppInBackground: %s, isBinaryUploading: %s, accountIsUnderMaintenance: %s',
						wfCatalogObj:ozCatalogId(), tostring(shouldSync), tostring(hasOzCatalog), tostring(isFreemiumSharingMode),
						tostring(isAppInBackground), tostring(isBinaryUploading), tostring(accountIsUnderMaintenance) )

					syncManagerActivityControlObs:onNext( shouldSync, hasOzCatalog, isFreemiumSharingMode, isBinaryUploading, isAppInBackground )

					dependentDisposible:add(syncClient:setFreemiumMode( isFreemiumUser ):subscribe())

					if hasOzCatalog and not isFreemiumSharingMode then
						dependentDisposible:add( localClient:startContinuousPurge():subscribe() )
					end

					shouldSync = shouldSync and not accountIsUnderMaintenance

					local modifySyncObservable = LrmSyncManager.syncClientManager( syncClient, shouldSync, hasOzCatalog,
						isFreemiumSharingMode, isBinaryUploading, isAppInBackground )

					return modifySyncObservable, wfCatalogObj, strategy

				end,
				binaryDownloadStrategy,
				isFreemiumUserStream,
				accountIsUnderMaintenanceStream:startWith( false ),
				syncManager:getSyncActivityControl() )

				:flatMapLatest( function( modifySyncObservable, wfCatalogObj, strategy )

					local accountSyncAction = Rx.Observable.just( nil )

					if WFPlatformInfo.isAndroid then
						if not isAppInBackground then
							accountSyncAction = syncClient:startAccountsSync()
						else
							accountSyncAction = syncClient:stopAccountsSync()
						end
					end

					return modifySyncObservable

						:merge( localClient:setBinaryStrategy( strategy ) )

						:merge( accountSyncAction )

						:map( function()
							return wfCatalogObj, strategy
						end )

				end )

		end ):subscribe()

	-- Initialize document observer
		
	local documentObserver

	if LrmTHLibraryLoaded then

		local docStoreFromCatalog = wfCatalogStream
			:map( function( wfCatalogObj )
				return wfCatalogObj:docStore()
			end )
			:shareReplay( 1 )

		documentObserver = docStoreFromCatalog
			:flatMap( function( docStore )
				return docStore:scannedFilteredMappedChangesFeed( 'LrmTHLibrary', 'scanFilterMap', 'THLibrary-scanToken' )
			end )
			:subscribe()

	end

	--------------------------------------------------------------------------------

	-- Monitor semantic search migration status and update USS v3 usage
	-- Only activate if the useUSSV3 capability is set and sync is enabled

	local semanticSearchManagementSubscription

	if WFCapabilities.getCapability( "useUSSV3" ) == "true" then

		semanticSearchManagementSubscription = Rx.Observable.combineLatest(
				user,
				systemSyncEnabled
			)
			:filter( function( _, isSystemSyncEnabled )
				return isSystemSyncEnabled
			end )
			:flatMap( function( wfCatUser, _ )

				if wfCatUser then

					return wfCatUser:checkAndOptInSemanticSearch()

						:flatMap( function()
							return wfCatUser:getSemanticSearchFeatureFlags()
						end )

						:map( function( flags )

							local canUseV3 = not not flags.isMigrationComplete
							WFCatSearchAndSortConstants.setCanUseUSSV3( canUseV3 )

							return flags

						end )

				end

				return Rx.Observable.just( true )

			end )

			:subscribe()

	end

	--------------------------------------------------------------------------------

	local closeAndClear		-- defined below to minimize the Git diff

	local result = {
		-- catalog
		catalog = catalog,
		_wfCatalog = currentWFCatalog,
		_wfCatalogStream = wfCatalogStream,

		-- oz catalog id
		_ozCatalogIdStream = ozCatalogIdStream,
		_verifyOzCatalogIdSubscription = verifyOzCatalogIdSubscription,

		-- syncing
		_localAndSyncSubscription = localAndSyncSubscription,
		_syncManagerActivityControlObs = syncManagerActivityControlObs,
		_isWiFiOnlySync = isWiFiOnlySync,
		_isReachable = isReachable,
		_binaryDownloadStrategy = binaryDownloadStrategy,
		_systemSyncEnabled = systemSyncEnabled,
		_clientSyncEnabled = clientSyncEnabled,
		_syncEnabled = syncEnabled,
		_isAppInBackground = isAppInBackground,
		_isFreemiumSharingEnabled = isFreemiumSharingEnabledStream,
		_isInLoupe = isInLoupe,
		_setIsUploading = androidOnlyVariable( setIsUploading ), -- android only
		
		-- binary
		_binaryDownloaderSubscription = androidOnlyVariable( binaryDownloaderSubscription ), -- android only
		_renditionServer = androidOnlyVariable( renditionServer ), -- android only
		
		-- acr profile
		_updateAcrProfileDatabase = updateAcrProfileDatabase,
		_updateAcrPresetProfileDatabase = androidOnlyVariable( updateAcrPresetProfileDatabase ), -- android only
		
		-- document observer
		_documentObserver = documentObserver,

		-- semantic search management
		_semanticSearchManagementSubscription = semanticSearchManagementSubscription,

		-- dependent disposible
		_dependentDisposible = dependentDisposible,

		_avatarServer = nil, -- lazily initialized
		
		value = isValidCatalog,
		
		models = LrmLibraryModelFactory.makeLibrarySubModels(),
		
		events = {
			init = function()
				
			end,
			
			shutdownDatabases = function( self )
			
				if WFPlatformInfo.isAndroid then
					catalog:docStore():halt()
					catalog:indexStore():halt()
				else
					closeAndClear( self )
				end

			end,
			
			-- android only
			purgeAllEligible = androidOnlyVariable( function( self, binaryStrategy )

				catalog:getLocalClient():purgeImmediately():call( runUntilDone )

			end ),

-- Note: freemium opt-in is now handled through applicationStateModel.events.setIsFreemiumSharing(true)

			applyOverlayToDocument = function( parent, docType, docId, overlay )
			
				overlay.type = docType
				overlay._id = docId
			
				parent.catalog:docStore():applyOverlay( overlay )

				:call( runUntilDone )
				
			end,
			
			applyOverlay = function( parent, overlay )
			
				parent.catalog:docStore():applyOverlay( overlay )
					:call( runUntilDone )
				
			end,
			
			bulkApplyOverlay = function( parent, overlay )
			
				parent.catalog:docStore():bulkApplyOverlay( overlay )
					:call( runUntilDone )
					
			end,
			
			setSyncEnabled = function( self, isEnabled )
			
				self._clientSyncEnabled:onNext( isEnabled )
				
			end,
			
			-- android only
			setSyncIsPaused = androidOnlyVariable( function( self, isPaused )

				local syncEnable = not isPaused

				self._clientSyncEnabled:onNext( syncEnable )

			end ),
		},
		
		close = function( self )


			closeAndClear( self )

		end,

	}
			
	closeAndClear = function( self )

		if self._ozCatalogIdStream then
			self._ozCatalogIdStream:dispose()
			self._ozCatalogIdStream = nil
		end

		if self._verifyOzCatalogIdSubscription then
			self._verifyOzCatalogIdSubscription:dispose()
			self._verifyOzCatalogIdSubscription = nil
		end

		if self._localAndSyncSubscription then
			self._localAndSyncSubscription:dispose()
			self._localAndSyncSubscription = nil
		end

		if self._syncManagerActivityControlObs then
			self._syncManagerActivityControlObs:dispose()
			self._syncManagerActivityControlObs = nil
		end

		if self._isWiFiOnlySync then
			self._isWiFiOnlySync:dispose()
			self._isWiFiOnlySync = nil
		end

		if self._isReachable then
			self._isReachable:dispose()
			self._isReachable = nil
		end

		if self._binaryDownloadStrategy then
			self._binaryDownloadStrategy:dispose()
			self._binaryDownloadStrategy = nil
		end

		if self._clientSyncEnabled then
			self._clientSyncEnabled:dispose()
			self._clientSyncEnabled = nil
		end

		if self._isAppInBackground then
			self._isAppInBackground:dispose()
			self._isAppInBackground = nil
		end

		if self._isInLoupe then
			self._isInLoupe:dispose()
			self._isInLoupe = nil
		end

		if self._setIsUploading then
			self._setIsUploading:dispose()
			self._setIsUploading = nil
		end

		if self._binaryDownloaderSubscription then
			self._binaryDownloaderSubscription:dispose()
			self._binaryDownloaderSubscription = nil
		end

		if currentRenditionServer then
			currentRenditionServer:close()
			currentRenditionServer = nil
		end

		if self._updateAcrProfileDatabase then
			self._updateAcrProfileDatabase:dispose()
			self._updateAcrProfileDatabase = nil
		end

		if self._updateAcrPresetProfileDatabase then
			self._updateAcrPresetProfileDatabase:dispose()
			self._updateAcrPresetProfileDatabase = nil
		end

		if self._documentObserver then
			self._documentObserver:dispose()
			self._documentObserver = nil
		end

		if self._semanticSearchManagementSubscription then
			self._semanticSearchManagementSubscription:dispose()
			self._semanticSearchManagementSubscription = nil
		end

		if self._dependentDisposible then
			self._dependentDisposible:dispose()
			self._dependentDisposible = nil
		end

		if self._avatarServer then
			self._avatarServer:close()
			self._avatarServer = nil
		end

		if currentWFCatalog then
			currentWFCatalog:close()
			currentWFCatalog = nil
			self._wfCatalog = nil
		end

		if catalog then
			catalog:close()
			catalog = nil
			self.catalog = nil
		end
		
		collectgarbage( "collect" )
		collectgarbage( "collect" )
		collectgarbage( "collect" )
		
	end

	return result

end

--------------------------------------------------------------------------------

return LrmCatLibraryModel
