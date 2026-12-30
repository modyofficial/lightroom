--[[----------------------------------------------------------------------------

LrmCatLibraryModelUtils.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe.

----------------------------------------------------------------------------]]--

	-- RxLua
local Rx = require 'Rx'

	-- WF.oz_client.managed_catalog
local WFCatSpec = require 'WFCatSpec'
local WFCatUtils = require 'WFCatUtils'
local WFCatCollaboration = require 'WFCatCollaboration'

	-- WF.lrmobile
local LrmCatUserUtils = require 'LrmCatUserUtils'

--------------------------------------------------------------------------------

local LrmCatLibraryModelUtils = {}

--------------------------------------------------------------------------------

local Observable = Rx.Observable

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.setNewCatSpec( wfCatalog, ozCatalogService, newCatSpec )

	local newCatSpecContent = newCatSpec:getContent()

	wfCatalog:ozCatalogSpec():setContent( newCatSpecContent )

	local setSyncClientWFCatSpecContentObs = Observable.just( true )

	local syncClient = ozCatalogService:getSyncClient()

	if syncClient then

		setSyncClientWFCatSpecContentObs = syncClient:setWFCatSpecWithContent( newCatSpecContent )

	end

	return setSyncClientWFCatSpecContentObs

end

--------------------------------------------------------------------------------

local function verifyIsValidCatalog ( wfCatalog, isValidCatalogObs )

	local ozCatalogId = wfCatalog:ozCatalogId()

	return wfCatalog:docStore():localDocValue( 'Oz-nextUpdateFeedLink' )
		:map( function( maybeNextFeedLinkTbl )

			local isValid = true

			if ozCatalogId and type( maybeNextFeedLinkTbl ) == 'table'  then
				if maybeNextFeedLinkTbl.ozCatalogId then
					isValid = maybeNextFeedLinkTbl.ozCatalogId == ozCatalogId
				elseif maybeNextFeedLinkTbl.link then
					isValid = not not string.find( maybeNextFeedLinkTbl.link, ozCatalogId )
				end
			end

			if not isValid then
				isValidCatalogObs:onError( "ozCatalogId does not match local database" )
			end

		end )
end

LrmCatLibraryModelUtils._DEBUG_verifyIsValidCatalog = verifyIsValidCatalog

--------------------------------------------------------------------------------

local function attemptFetchingOzCatalogId( wfCatalog, syncManagerActivityControlObs )

	return syncManagerActivityControlObs

		:flatMapLatest( function()

			local ozUserId = wfCatalog:ozUserId()
			local ozCatalogId = wfCatalog:ozCatalogId()

			if WFCatUtils.isGlobalDocumentId( ozUserId ) then
				return Observable.just( nil )
			end
			
			if not WFCatUtils.isGlobalDocumentId( ozCatalogId ) then
				return Observable.just( ozCatalogId )
			end

			-- Fetch ozCatalogId if it exists

			return LrmCatUserUtils.maybeRetrieveCatalogId( wfCatalog:ozUser() )
				:catch( function()
					return Observable.just( nil )
				end )

		end )

end

LrmCatLibraryModelUtils._DEBUG_attemptFetchingOzCatalogId = attemptFetchingOzCatalogId

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.maybeFetchAndVerifyOzCatalogId( wfCatalog, ozCatalogService, syncManagerActivityControlObs, ozCatalogIdStream, isValidCatalogObs )

	return attemptFetchingOzCatalogId( wfCatalog, syncManagerActivityControlObs )

		:filter( function( maybeOzCatalogId )

			return maybeOzCatalogId
				and not WFCatUtils.isGlobalDocumentId( maybeOzCatalogId )
				or false

		end )

		:take( 1 )

		:flatMap( function( newOzCatalogId )

			local newCatSpec = WFCatSpec( wfCatalog:ozUser(), newOzCatalogId, wfCatalog:localCatalogId() )
			return LrmCatLibraryModelUtils.setNewCatSpec( wfCatalog, ozCatalogService, newCatSpec )
				:map( function()
					ozCatalogIdStream:onNext( newOzCatalogId )
				end )

		end )

		:flatMap( function()

			-- If local database is synced before, it should match ozCatalogId

			return verifyIsValidCatalog ( wfCatalog, isValidCatalogObs )

		end )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.createBasicObservables( binaryPreference, isSyncEnabled )

	local binaryDownloadStrategy = Rx.ReplaySubject( 1 )
	binaryDownloadStrategy:onNext( binaryPreference )

	local systemSyncEnabled = Rx.ReplaySubject( 1 )
	local clientSyncEnabled = Rx.ReplaySubject( 1 )
	
	local syncEnabled = Observable.combineLatest( systemSyncEnabled, clientSyncEnabled )
		:map( function( isSystemSyncEnabled, isClientSyncEnabled )
			return isSystemSyncEnabled and isClientSyncEnabled
		end )

	systemSyncEnabled:onNext( isSyncEnabled )
	clientSyncEnabled:onNext( true )

	local ozCatalogIdStream = Rx.ReplaySubject( 1 )
	local syncManagerActivityControlObs = Rx.ReplaySubject( 1 )
	syncManagerActivityControlObs:onNext( false )

	local isWiFiOnlySync = Rx.ReplaySubject( 1 )
	isWiFiOnlySync:onNext( true )

	local isInLoupe = Rx.ReplaySubject( 1 )
	isInLoupe:onNext( false )

	local isAppInBackground = Rx.ReplaySubject( 1 )
	isAppInBackground:onNext( false )

	local forceUpgrade = Rx.ReplaySubject( 1 )
	forceUpgrade:onNext( false )

	local updateAcrProfileDatabase = Rx.ReplaySubject( 1 )
	local isValidCatalog = Rx.ReplaySubject( 1 )

	local isReachable = Rx.ReplaySubject( 1 )

	return {
		binaryDownloadStrategy = binaryDownloadStrategy,
		systemSyncEnabled = systemSyncEnabled,
		clientSyncEnabled = clientSyncEnabled,
		syncEnabled = syncEnabled,
		ozCatalogIdStream = ozCatalogIdStream,
		syncManagerActivityControlObs = syncManagerActivityControlObs,
		isWiFiOnlySync = isWiFiOnlySync,
		isInLoupe = isInLoupe,
		isAppInBackground = isAppInBackground,
		forceUpgrade = forceUpgrade,
		updateAcrProfileDatabase = updateAcrProfileDatabase,
		isValidCatalog = isValidCatalog,
		isReachable = isReachable,
	}

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.createEntitlementStream( user, wfCatalogStream )

	local entitlementStream = Observable.combineLatest( user, wfCatalogStream )
		:flatMapLatest( function( wfCatUser, wfCatalogObj )

			if WFCatUtils.isGlobalDocumentId( wfCatUser:userId() ) then
				return Observable.just( nil )
			end

			-- If wfCatUser is updated to real Oz userId, we should update WFCatSpec
			-- with new wfCatUser
			if WFCatUtils.isGlobalDocumentId( wfCatalogObj:ozUserId() )
				and wfCatalogObj:ozUserId() ~= wfCatUser:userId() then

				wfCatalogObj:ozCatalogSpec():setWfCatUser( wfCatUser )	
			end

			return wfCatUser:entitlement()

		end )

	return entitlementStream
		:shareReplay( 1 )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.createHasValidConnectionToOz( user )

	return user
		:flatMapLatest( function( wfCatUser )
			local userId = wfCatUser:userId()
			if userId == WFCatUtils.kGlobalDocumentId then
				return Observable.just( false )
			end
			return wfCatUser:hasValidConnectionToOz()
		end )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.createIsFreemiumUserStream( entitlementStatusStream )

	return entitlementStatusStream
		:map( function( entitlementStatus )
			local isFreemiumUser = false

			if not entitlementStatus
					or entitlementStatus == WFCatCollaboration.kEntitlementStatusTrialExpired
					or entitlementStatus == WFCatCollaboration.kEntitlementStatusSubscriptionExpired
					or entitlementStatus == WFCatCollaboration.kEntitlementStatusCreated then
				isFreemiumUser = true
			end

			return isFreemiumUser
		end )
		:shareReplay( 1 )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtils.createIsFreemiumSharingEnabledStream( isFreemiumUserStream, ozCatalogIdStream )

	return Observable.combineLatest( isFreemiumUserStream, ozCatalogIdStream )
		:map( function( isFreemiumUser, ozCatalogId )
			return isFreemiumUser and not WFCatUtils.isGlobalDocumentId( ozCatalogId )
		end )

end

--------------------------------------------------------------------------------

return LrmCatLibraryModelUtils
