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

	-- WF.core.rxlua
local WFRxRunUntilDone = require 'WFRxRunUntilDone'

	-- WF.core.os
local KSPrefs = require 'KSPrefs'
local KSPathUtils = require 'KSPathUtils'
local WFFileUtils = require 'WFFileUtils'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFDeviceInfo = require 'WFDeviceInfo'

	-- WF.core.utils
local WFArguments = require 'WFArguments'
local WFCapabilities = require 'WFCapabilities'

	-- libs.json
local KSJsonDecoder = require 'KSJsonDecoder'

	-- services.keychain_store
local KSKeychainService = require 'KSKeychainService'

	-- WF.oz_client.catalog
local OzCatalogUrls = require 'OzCatalogUrls'

	-- WF.oz_client.sync_engine.user
local WFOzUserLogin = require 'WFOzUserLogin'
local WFOzUserDeviceManagement = require 'WFOzUserDeviceManagement'

	-- WF.oz_client.managed_catalog
local WFCatUser = require 'WFCatUser'
local WFCatSpec = require 'WFCatSpec'
local WFCatUtils = require 'WFCatUtils'
local WFInputSanitizer = require 'WFInputSanitizer'

	-- WF.core.logging
local WFLogger = require "WFLogger"

	-- WF.lrmobile
local LrmConfig = require 'LrmConfig'
local LrmCatUserUtils = require 'LrmCatUserUtils'

	-- WF.core.utils
local WFSessionId = require 'WFSessionId'

--------------------------------------------------------------------------------

WFArguments.unregisterChecker( 'binaryStrategy' )

WFArguments.registerChecker( 'binaryStrategy', function( strategy )
	return type( strategy ) == 'string' and
		strategy == LrmConfig.StrategyPreferMaster or
		strategy == LrmConfig.StrategyPreferProxy
end )
--------------------------------------------------------------------------------

local LrmUserSubModel = {}
local LrmCatUserModel = {}

--------------------------------------------------------------------------------

local logger = WFLogger "LrmCatUserModel"
--	:setLevel 'debug'

local Observable = Rx.Observable

local runUntilDone = WFRxRunUntilDone

--------------------------------------------------------------------------------

local function getValidWfCatUser( self )

	return self._currentUser
		:filter( function( catUser )

			return catUser ~= nil

		end )
		
end
--------------------------------------------------------------------------------

local function registerDeviceToken( currentUser, token )

	WFOzUserDeviceManagement.registerDeviceToken( currentUser, token )
		:tapOnError( function ( message )
			logger:warnf( "Error Registering Token: %s", message )
		end )
		:call( runUntilDone )

end

--------------------------------------------------------------------------------

function LrmUserSubModel:getAccountDocSettingsFromOz()

	local returnValue = getValidWfCatUser( self )

		:flatMapLatest(function( wfCatUser )

			return wfCatUser:getAccountDocSettingsFromOz()

		end )

	return {
		value = returnValue
	}

end

--------------------------------------------------------------------------------

function LrmUserSubModel:updateAccountDocSettings( payload )

	local returnValue = getValidWfCatUser( self )

		:flatMapLatest(function( wfCatUser )

			return wfCatUser:updateAccountDocSettings( payload )

		end )

	return {
		value = returnValue
	}

end

--------------------------------------------------------------------------------

function LrmUserSubModel:UpdateSharedAuthorPreference( sharedAuthorDefaultName )

	local returnValue = getValidWfCatUser( self )

	:flatMapLatest(function( wfCatUser )

		local payload = {
			universal = {
				-- share_author_default is the user-supplied default story author
				-- display name (a single-line field).
				share_author_default = WFInputSanitizer.sanitizeSingleLineShareAuthorName( sharedAuthorDefaultName ),
			}
		}

		return wfCatUser:updateAccountDocSettings( payload )
			:map( function()
				return true
			end )
	end)

	return {
		value = returnValue
	}
end

--------------------------------------------------------------------------------

function LrmUserSubModel:enablePeopleFeature( enable )

	enable = not not enable

	local returnValue = getValidWfCatUser( self )

	:flatMapLatest(function( wfCatUser )

		local updateFaceDetection

		if enable then
			updateFaceDetection = wfCatUser:allowFaceDetection()
		else
			updateFaceDetection = wfCatUser:disallowFaceDetection()
		end

		return updateFaceDetection
			:map( function()
				return true
			end )
	end)

	return {
		value = returnValue
	}
end

--------------------------------------------------------------------------------

function LrmUserSubModel:userInfoModel()

	local endpointIndexDocId = 'Oz-EndpointIndexDocument'

	local userInfo = getValidWfCatUser( self )

		:flatMapLatest( function( wfCatUser )

			local userId = wfCatUser:userId()
			if WFCatUtils.isGlobalDocumentId( userId ) then
				return Observable.just( {
					_id = userId
				} )
			end

			local userDocStore = wfCatUser:userInfoCache()

			return Rx.Observable.combineLatest( function( userDoc, endpointDoc, ozCatalogId )

					local updatedUserDoc = LrmCatUserUtils.updateUserDoc( userDoc, endpointDoc, ozCatalogId )
					
					return updatedUserDoc

				end,
				userDocStore:ongoingDocValue( userId ),
				userDocStore:ongoingLocalDocValue( endpointIndexDocId ),
				LrmCatUserUtils.maybeRetrieveCatalogId( wfCatUser )
					:catch(
						function()
							return Observable.just( nil )
						end )
			)

		end )

	return {
		value = userInfo
	}
end

--------------------------------------------------------------------------------

function LrmUserSubModel:userSynchronizer( userId )

	WFArguments.check( 'table', 'uuid' )

	local userSynchronizer = LrmCatUserUtils.getUserSynchronizer( userId )

	userSynchronizer:startContinuousUpdates()

	return {
		_userSynchronizer = userSynchronizer,

		value = Rx.BehaviorSubject( false ),

		events = {

			updateUserAccountDocument = function( self )

				if self._userSynchronizer then

					self._userSynchronizer:updateUserAccountDocumentOnce()
						:call( runUntilDone )

				end

			end,

			pause = function( self )

				if self._userSynchronizer then
					self._userSynchronizer:stopContinuousUpdates()
				end

			end,

			resume = function( self )

				if self._userSynchronizer then
					self._userSynchronizer:startContinuousUpdates()
				end

			end,

		},

		close = function( self )

			self._userSynchronizer:close()
			self._userSynchronizer = nil

		end
	}

end

--------------------------------------------------------------------------------

function LrmUserSubModel:forceUpgrade()

	error(' ForceUpgrade model no longer supported in UserModel. Moved to LrmCatLibraryModel.' )

end

--------------------------------------------------------------------------------

function LrmUserSubModel:hasValidConnection()

	local o = getValidWfCatUser( self )

		:flatMapLatest( function( catUser )

			if catUser:userId() == WFCatUtils.kGlobalDocumentId then
				return Rx.Observable.just( false )
			end

			return catUser:hasValidConnectionToOz()

		end )

	return {
		value = o
	}
end

--------------------------------------------------------------------------------

function LrmUserSubModel:isLoggedOut()

	return {
		value = self._loggedOut
	}
end

--------------------------------------------------------------------------------

function LrmUserSubModel:setUserAuthenticated( accessToken, optRefreshToken, optDeviceToken )

	WFArguments.check( 'table', 'string', '?string', '?string' )
		-- The deviceToken is not mandatory as for chinese locales, as IMS does not provide
		-- deviceToken.
		--
		-- https://wiki.corp.adobe.com/display/ims/IM-204+Policy+Based+Authentication
		-- With the switch to policy-based-authentication (PBA), the device token offers
		-- more flexibility, which removes the need for the refresh token. This is
		-- why the refreshToken is now optional.

	self._loggedOut:onNext( false )
	self._accessTokenSubject:onNext( accessToken )

	if optRefreshToken and optRefreshToken == '' then
		optRefreshToken = nil
	end

	if optDeviceToken and optDeviceToken == '' then
		optDeviceToken = nil
	end

	local userId = self._userId

	local result = WFOzUserLogin.loginFromTokens( LrmCatUserUtils.getUserInfoCachePath(),
									OzCatalogUrls.baseServerUrl,
									accessToken,
									optRefreshToken,
									optDeviceToken )

		:flatMapLatest( function( wfCatUser, userInfo, accessToken, optRefreshToken, optDeviceToken )

				logger:debugf( "Storing tokens for new user \n%s\n\n%s", wfCatUser, userInfo )

				return wfCatUser:storeTokens( accessToken, optRefreshToken, optDeviceToken )
					:concat( Observable.just( wfCatUser ) )

		end )

		:tapOnError( function( message )

				logger:warnf( "Failed to log in to Oz: %s", message )

				userId:onNext( nil )
				self._loggedOut:onNext( true )
				self._accessTokenSubject:onNext( nil )

				-- TODO [pkamin 2016-02-10]: evaluate the error value from Oz
				-- we might have a locked account that we need to pass through to
				-- the client

			end	)

	:flatMapLatest( function( wfCatUser )

			local _userId = wfCatUser:userId()

			KSPrefs.currentUserId = _userId

			-- Generate new session UUID on successful login
			local sessionId = WFSessionId.setSessionId()
			logger:infof( "Generated new session ID %s on login for user %s",
						  sessionId, _userId )

			userId:onNext( _userId )

			wfCatUser:close()

			return Observable.just( { userId = _userId } )
		end )


	return {
		value = result,
	}
end

--------------------------------------------------------------------------------

function LrmCatUserModel:logout()

	if not self._currentUser then return end

	self._currentUser

		:take( 1 )

		:flatMapLatest( function( wfCatUser )

			return WFOzUserDeviceManagement.deleteDeviceToken( wfCatUser )
			:catch( Rx.Observable.just( wfCatUser ) )

		end )

		:flatMapLatest(function( wfCatUser )

			self._loggedOut:onNext( true )

			return wfCatUser:logout()
			:catch( Rx.Observable.just( wfCatUser ) )

		end )

		:tap( function ()

			KSPrefs.currentUserId = nil
			self._userId:onNext( WFCatUtils.kGlobalDocumentId )
			self._accessTokenSubject:onNext( nil )

			collectgarbage( "collect" )
			collectgarbage( "collect" )
			collectgarbage( "collect" )

		end )

		:call( runUntilDone )

end

--------------------------------------------------------------------------------

function LrmCatUserModel:simulateForcedLogout()

	if not self._currentUser then return end

	self._currentUser

		:take( 1 )

		:tap( function( wfCatUser )

			wfCatUser:simulateForcedLogout()

		end )

		:call( runUntilDone )

end

--------------------------------------------------------------------------------

--[[!

	\brief Creates a new Lightroom library model.

	\param catalogId (uuid): catalog ID
	\param syncEnabled (boolean): enable sync or not
	\param binaryPreference (binaryStrategy): binaryStrategy
	\param locale (string): current locale
	\param optArgs (table) Optional arguments:
		Both:
			enableVideoStoreLocally: optional feature flag to enable video stored locally
		LrAndroid:
			enablePDL: optional feature flag to enable platform indexStore
			enableDirectDownload: feature flag to enable direct download for LrA
		LriOS:
			enableHttpResponseLog: optional feature flag to enable HTTP response log

	\return Library model.

--]]

function LrmUserSubModel:catalogModel( catalogId, syncEnabled, binaryPreference,
		locale, optArgs )

	WFArguments.check( 'table', 'uuid', 'boolean', 'binaryStrategy', 'string', '?table' )

	optArgs = optArgs or {}

	local optOzCatalogId = optArgs.optOzCatalogId

	if WFPlatformInfo.isAndroid then

		-- Make `nil` to `true` so default enableDirectDownload is enabled
		local enableDirectDownload = optArgs.enableDirectDownload == nil and true or optArgs.enableDirectDownload

		WFCapabilities.setCapability( "LrmCatLibraryModel.enablePlatformIndexStore", optArgs.enablePDL and "true" or nil )
		WFCapabilities.setCapability( "LrmCatLibraryModel.enableDirectDownload", enableDirectDownload and "true" or "false" )

	else

		WFCapabilities.setCapability( "WFRxHttpClientImp.enableHttpResponseLog", optArgs.enableHttpResponseLog and "true" or nil )

	end

	WFCapabilities.setCapability( "WFCatVideo.enableVideoStoreLocally", optArgs.enableVideoStoreLocally and "true" or nil )

	local catSpec = self._currentUser
		:take( 1 )
		:map( function( wfCatUser )

			local ozCatalogId = catalogId
			local localCatalogId = catalogId

			if optOzCatalogId and not WFCatUtils.isGlobalDocumentId( optOzCatalogId ) then
				ozCatalogId = optOzCatalogId
			end

			return WFCatSpec( wfCatUser, ozCatalogId, localCatalogId )

		end )
		:shareReplay( 1 )

	local userStream = self._currentUser
		:take( 1 )
		:shareReplay( 1 )
	
	if optArgs.skipResetIfPossible then

		userStream = self._currentUser
			:takeUntil( self._userBecomesUnauth )
			:shareReplay( 1 )

	end

	return require 'LrmCatLibraryModel'.makeLibraryModel( userStream, catSpec, syncEnabled, binaryPreference, locale )

end

--------------------------------------------------------------------------------

local function queryAccessToken( currentUser )

	return currentUser

		:where( function( wfCatUser ) return wfCatUser ~= nil end )

		:flatMapLatest( function( wfCatUser )

			return KSKeychainService.read( wfCatUser:userId() )

		end )

		:map( function( userJson )

			local decodedJson = KSJsonDecoder.decodeWebSafeJson_stripNull( userJson )

			if decodedJson and decodedJson.access_token then
				return decodedJson.access_token
			end

			return nil

		end )

		:catch( Rx.Observable.just( nil ) )

end

--------------------------------------------------------------------------------

function LrmUserSubModel:defaultCatalog()

	local catalogId = self._currentUser

		:where( function( wfCatUser )

			return wfCatUser and not WFCatUtils.isGlobalDocumentId( wfCatUser:userId() )

		end )

		:flatMapLatest( function( wfCatUser )

			return LrmCatUserUtils.getWFCatSpec( wfCatUser )

		end )

		:map( function( catSpec )

			local catalogId = catSpec:catalogId()

			return {
				catalogId = catalogId,
				ozUserId = catSpec:ozUserId(),
				deviceId = WFDeviceInfo.uniqueDeviceId()
			}

		end )

		:catch( function( errorDesc )

			-- Specific to LRMA, For created users, Oz throws an error while catalog creation happens, which we are capturing here

			if WFPlatformInfo.isAndroid and (string.find(tostring(errorDesc), '"code":4300'))
					and (string.find(tostring(errorDesc), 'Access is forbidden')) then

				return Observable.just(
					{
						error = 'No Catalog on Oz',
						catalogId = WFCatUtils.kGlobalDocumentId
					})
			else
				Observable.throw( errorDesc )
			end

		end )

	return {
		value = catalogId
	}

end

--------------------------------------------------------------------------------

function LrmUserSubModel:maybeExistingOzCatalog()

	local catalogId = getValidWfCatUser( self )

		:flatMapLatest( function( wfCatUser )

			return LrmCatUserUtils.maybeRetrieveCatalogId( wfCatUser )

				:catch( function()
					return Observable.just( nil )
				end )

				:map( function( ozCatalogId )

					return {
						ozCatalogId = ozCatalogId,
						ozUserId = wfCatUser:userId(),
						deviceId = WFDeviceInfo.uniqueDeviceId()
					}
				
				end )

		end )

	return {
		value = catalogId
	}

end

--------------------------------------------------------------------------------

function LrmCatUserModel.getUserInfoCachePath()

	return LrmCatUserUtils.getUserInfoCachePath()

end

--------------------------------------------------------------------------------

local function migrateUserDocStoreToNewLocation()

	local userInfoCachePathDeprecated = LrmCatUserUtils.getUserInfoCachePath_deprecated()

	local userInfoCachePathNew = KSPathUtils.child( KSPathUtils.getStandardFilePath 'adobeAppData',
						   'user' )

	if WFFileUtils.exists( userInfoCachePathDeprecated ) and
		not WFFileUtils.exists( userInfoCachePathNew ) then
			WFFileUtils.move( userInfoCachePathDeprecated, userInfoCachePathNew )
	end

end

--------------------------------------------------------------------------------

if WFPlatformInfo.isiOS then
	LrmCatUserModel.migrateUserDocStoreToNewLocation = migrateUserDocStoreToNewLocation
end

--------------------------------------------------------------------------------

local function closeUser( closingUser )

	closingUser:close()

end

--------------------------------------------------------------------------------

--[[!

	\brief Closes the previous user and cached global user when switching to a new user.
	This ensures proper cleanup of user resources during user transitions.

	\param newUser: The new user being switched to (can be nil or globalDocId when logging out)
	\param previousUser: The user that was previously active (can be nil, authenticated user, or globalDocId user)
	\param cachedGlobalUser: The cached most recent globalDocId user (can be nil or the globalDocId user)

	Note: The globalDocumentId (kGlobalDocumentId) represents the special catalog used for
	unauthenticated/local-only content, separate from authenticated user catalogs.

	Cases handled:
	1. previousUser is nil: No previous user to close
	2. previousUser is globalDocumentId: Global user not closed during normal user switch.
	   This is to support Delayed SUSI which would continue to use globalDocId user
	3. previousUser is authenticated user different from newUser (which should be nil or globalDocId user):
	   This means log-out
	   - Close previousUser
	   - Also close cachedGlobalUser if it exists and differs from newUser
	4. newUser is nil (logout): Close both previousUser and cachedGlobalUser
	   - Handles the case where previousUser and cachedGlobalUser may be the same or different

	cachedGlobalUser cases:
	- nil: No global user cached
	- Same as previousUser: Already closed, don't close again
	- Different from both previousUser and newUser: Close it separately

--]]

local function maybeClosePreviousUser( newUser, previousUser, cachedGlobalUser )

	if previousUser
		and previousUser:userId() ~= WFCatUtils.kGlobalDocumentId
		and previousUser ~= newUser then

		closeUser( previousUser )

		if cachedGlobalUser and cachedGlobalUser ~= newUser then
			closeUser( cachedGlobalUser )
		end

	elseif previousUser and newUser == nil then

		if cachedGlobalUser and previousUser ~= cachedGlobalUser then
			closeUser( previousUser )
			closeUser( cachedGlobalUser )
		else
			closeUser( previousUser )
		end

	end

end

--------------------------------------------------------------------------------

function LrmCatUserModel.makeModel( optArgs )

	if optArgs and optArgs.imsClientId then
		require 'WFImsAppIdentity'.setClientId( optArgs.imsClientId )
	end

	local accessTokenSubject = Rx.ReplaySubject( 1 )
	accessTokenSubject:onNext( nil )

	local serverBase = OzCatalogUrls.baseServerUrl
	local serverBaseUrl = Rx.ReplaySubject( 1 )
	serverBaseUrl:onNext( serverBase )

	local currentUserId = KSPrefs.currentUserId
	local userId = Rx.ReplaySubject( 1 )
	if currentUserId then
		userId:onNext( currentUserId )
	else
		userId:onNext( WFCatUtils.kGlobalDocumentId )
	end

	local loggedOut = Rx.ReplaySubject( 1 )
	loggedOut:onNext( false )

	local userBecomesUnauth = Rx.ReplaySubject( 0 )
	
	local previousUser, cachedGlobalUser
	local deviceIdB

	if WFPlatformInfo.isAndroid then
		local deviceId = require 'WFImsAppIdentity'.getImsDeviceId()
		deviceIdB = Rx.ReplaySubject( 1 )
		deviceIdB:onNext( deviceId )
	end

	local currentUser = Observable.combineLatest(

		function( serverBaseUrl, userId )

			logger:debugf( "currentUser from serverBaseUrl %s, userId %s via %s",
						   serverBaseUrl, userId, ':traceback:' )

			-- If userid is changing from real userId to globalDocId, we should emit 
			-- userBecomesUnauth to avoid new wfCatUser emits to catalogModel
			if previousUser and previousUser:userId() ~= WFCatUtils.kGlobalDocumentId
				and ( not userId or userId == WFCatUtils.kGlobalDocumentId ) then

				userBecomesUnauth:onNext( true )
			end

			local newUser

			if serverBaseUrl and userId then

				local isLoggedOut = WFCatUtils.isGlobalDocumentId( userId )

				local userInfoCachePath = ':memory:'

				if not isLoggedOut then

					userInfoCachePath = LrmCatUserUtils.getUserInfoCachePath()

				end

				newUser = WFCatUser( serverBaseUrl, userId, userInfoCachePath )

			end

			maybeClosePreviousUser( newUser, previousUser, cachedGlobalUser )

			previousUser = newUser
			
			if newUser == nil or userId == WFCatUtils.kGlobalDocumentId then 
				cachedGlobalUser = newUser
			end

			return newUser

		end, serverBaseUrl, userId )

		:shareReplay( 1 )

	local currentUserSubscription = currentUser
		:subscribe( function( wfCatUser )

			-- IMPORTANT ! READ BELOW

			-- INFO [pkamin 2015-04-22]: if we move the logic to update the communication preference
			-- to some other app state, please notify the Oz team as they built logic around this
			-- to send email communication out to the user
			-- See https://www.pivotaltracker.com/n/projects/933778/stories/92597188 for further details
			if wfCatUser and not WFCatUtils.isGlobalDocumentId( wfCatUser:userId() ) then

				 wfCatUser:updateCommunicationPreference()
					:call( runUntilDone )

			end

		end )

	local accessToken = Rx.Observable.combineLatest( function( tokenFromSubject, tokenFromKeychain )

		return tokenFromSubject or tokenFromKeychain

	end, accessTokenSubject, queryAccessToken( currentUser ) )

	local userSynchronizer

	local androidOnlyVariable = function( ... )
		if WFPlatformInfo.isAndroid then
			return ...
		end
		return nil
	end

	return {
		_userId = userId,
		_currentUser = currentUser,
		_accessTokenSubject = accessTokenSubject,
		_loggedOut = loggedOut,
		_userBecomesUnauth = userBecomesUnauth,

		_currentUserSubscription = currentUserSubscription,

		value = {
			user = userId,
			accessToken = accessToken,
			deviceId = deviceIdB,
		},

		models = LrmUserSubModel,

		events = {

			logout = function( self )

				if WFPlatformInfo.isAndroid and userSynchronizer then
					userSynchronizer:close()
					userSynchronizer = nil
				end

				LrmCatUserModel.logout( self )
			end,

			simulateForcedLogout = function( self )
				LrmCatUserModel.simulateForcedLogout( self )
			end,

			registerDeviceToken = function( self, deviceToken )

				registerDeviceToken( currentUser, deviceToken )

			end,

			resetOzCatalog = function( self )

				currentUser
					:take( 1 )
					:flatMap( function( user )

						return user:userInfoCache():applyOverlay {
							_id = user:userId(),
							_localOnly = {
								managedCatalogId = { _delete = true },
							}
						}

					end )

					:call( runUntilDone )

			end,

			updateUserAccountDocument = androidOnlyVariable( function( self, userId )

				logger:debugf('updateUserAccountDocument is getting called')

				userSynchronizer = LrmCatUserUtils.getUserSynchronizer( userId )
				userSynchronizer:updateUserAccountDocumentOnce()
					:call( runUntilDone )

			end ),

		}
	}
end

--------------------------------------------------------------------------------

-- Test hook: exposes the submodel table so tests can drive individual submodel
-- methods (with a fake self) without standing up the full makeModel() machinery.

LrmCatUserModel._submodelForTesting = LrmUserSubModel

--------------------------------------------------------------------------------

return LrmCatUserModel
