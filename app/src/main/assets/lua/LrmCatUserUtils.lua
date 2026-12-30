--[[----------------------------------------------------------------------------

LrmCatUserUtils.lua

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

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'

	-- WF.oz_client.managed_catalog
local WFCatSpec = require 'WFCatSpec'
local WFCatUtils = require 'WFCatUtils'
local WFCatUser = require 'WFCatUser'

	-- WF.core.os
local KSPathUtils = require 'KSPathUtils'
local WFFileUtils = require 'WFFileUtils'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.sync_engine.user
local WFCatUserSynchronizer = require 'WFCatUserSynchronizer'

	-- WF.oz_client.catalog
local OzCatalogUrls = require 'OzCatalogUrls'

	-- WF.core.logging
local WFLogger = require "WFLogger"

--------------------------------------------------------------------------------

local setNested = KSTableUtils.setNested

--------------------------------------------------------------------------------

local LrmCatUserUtils = {}

--------------------------------------------------------------------------------

local logger = WFLogger "LrmCatUserUtils"
--	:setLevel 'debug'

local Observable = Rx.Observable
local derefOpt = KSTableUtils.derefOpt
local check = WFArguments.check

--------------------------------------------------------------------------------

--[[!
	\brief Try to find existing catalog for sync or freemium sharing user

	\param wfCatUser (WFCatUser) 

	\return Observable< string / nil > Oz catalogId if found. Otherwise, nil
]]--
function LrmCatUserUtils.maybeRetrieveCatalogId( wfCatUser )

	check( 'WFCatUser|table' )

	local userDocStore = wfCatUser:userInfoCache()

	if WFCatUtils.isGlobalDocumentId( wfCatUser:userId() ) then
		return Observable.just( nil )
	end

	return userDocStore:docValue( wfCatUser:userId() )

		:flatMapLatest( function( userDocValue )

			local catalogId = derefOpt( userDocValue, '_localOnly', 'managedCatalogId' )

			if catalogId then
				return Observable.just( catalogId )

			else
				local optAllAccountState = true

				return wfCatUser:findFirstLightroomCatalog( optAllAccountState )

					:catch( function()
						return Observable.just( nil )
					end )

					:flatMap( function( wfCatSpec )

						if not wfCatSpec then
							return Observable.just( nil )
						end 

						return wfCatUser:userInfoCache():applyOverlay
							{
								_id = wfCatUser:userId(),
								_localOnly = {
									managedCatalogId = wfCatSpec:catalogId()
								}
							}
							:map( function()
								return wfCatSpec:catalogId()
							end )

					end )
			end

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Try to find existing catalog or createe one for sync user 
		NOTE: Freemium sharing catalog won't be returned

	\param wfCatUser (WFCatUser) 

	\return Observable< WFCatSpec >
]]--
function LrmCatUserUtils.getWFCatSpec( wfCatUser, optAllAccountState, optLocalCatalogId )

	check( 'WFCatUser', '?boolean', '?+string' )

	logger:infof( "Got new user %s, creating / finding catalog",
								wfCatUser
									and tostring( wfCatUser )
									or ":unknown:" )


	return wfCatUser:userInfoCache():docValue( wfCatUser:userId() )

		:pluck( '_localOnly', 'managedCatalogId' )

		:flatMapLatest( function( catalogId )

			if catalogId then

				return Rx.Observable.just( WFCatSpec( wfCatUser, catalogId, optLocalCatalogId ) )

			else

				return wfCatUser:findOrCreateCatalog( "Lightroom catalog", nil, optAllAccountState, optLocalCatalogId )

					:flatMapLatest( function( catalogSpec )

						return wfCatUser:userInfoCache():applyOverlay
							{
								_id = wfCatUser:userId(),
								_localOnly = {
									managedCatalogId = catalogSpec:catalogId()
								}
							}

							:map( function()

								return catalogSpec

							end )

					end )

			end

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Update user document with endpoint data and catalog ID
	
	Updates the user document with endpoint information and sets the appropriate
	catalog ID field based on whether the user is freemium or regular sync user.
	
	\param userDoc (table) User document to update
	\param endpointDoc (table) Endpoint document with server information
	\param ozCatalogId (string) Oz catalog ID to associate with user
	
	\return (table) Updated user document
]]--
function LrmCatUserUtils.updateUserDoc( userDoc, endpointDoc, ozCatalogId )

	check( '?table', '?table', '?string' )

	if userDoc then

		if endpointDoc and not endpointDoc._empty then
			userDoc._endpoint = endpointDoc
		end
		
		local isFreemiumUser = derefOpt( userDoc, 'entitlement', 'status' ) == 'created'

		if not isFreemiumUser then

			userDoc._catalogId = ozCatalogId
		
		else

			setNested( userDoc, nil, '_localOnly', 'managedCatalogId' )
			userDoc._catalogId = nil
			userDoc._ozCatalogId = ozCatalogId
		
		end

	end

	return userDoc

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the user info cache directory path
	
	Returns the platform-appropriate path for storing user information cache.
	Creates the directory structure if it doesn't exist.
	On Android, uses caches/Adobe/user. On iOS, uses adobeAppData/user.
	
	\return (string) Path to user info cache directory
]]--
function LrmCatUserUtils.getUserInfoCachePath()

	local userInfoCachePath
	
	if WFPlatformInfo.isAndroid then
		userInfoCachePath = KSPathUtils.child( KSPathUtils.getStandardFilePath 'caches',
											 'Adobe' )
	else
		userInfoCachePath = KSPathUtils.getStandardFilePath 'adobeAppData'

	end

	WFFileUtils.mkdir( userInfoCachePath )

	userInfoCachePath = KSPathUtils.child( userInfoCachePath,
						   'user' )

	WFFileUtils.mkdir( userInfoCachePath )

	return userInfoCachePath

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the user info cache directory path (deprecated version)
	
	DEPRECATED: Use getUserInfoCachePath() instead.
	Returns the old user info cache path location (caches/Adobe/user).
	This function is kept for backward compatibility during migration.
	
	\return (string) Path to deprecated user info cache directory
]]--
function LrmCatUserUtils.getUserInfoCachePath_deprecated()

	local userInfoCachePath = KSPathUtils.child( KSPathUtils.getStandardFilePath 'caches',
											 'Adobe' )

	userInfoCachePath = KSPathUtils.child( userInfoCachePath,
						   'user' )

	return userInfoCachePath

end

--------------------------------------------------------------------------------

--[[!
	\brief Create and return a user synchronizer instance
	
	Returns a WFCatUserSynchronizer for the given user ID,
	using the standard server base URL and user info cache folder.
	
	Note: userSynchronizer is a singleton and will be reused
	if the same user ID is passed in.
	
	\param userId (uuid) User ID to create synchronizer for
	
	\return (WFCatUserSynchronizer) User synchronizer instance
]]--
function LrmCatUserUtils.getUserSynchronizer( userId )

	check( '+string' )

	local serverBase = OzCatalogUrls.baseServerUrl
	local userInfoCacheFolder = LrmCatUserUtils.getUserInfoCachePath()

	local user = WFCatUser( serverBase, userId, userInfoCacheFolder )

	local userSynchronizer = WFCatUserSynchronizer( user )

	return userSynchronizer

end
--------------------------------------------------------------------------------

return LrmCatUserUtils
