--[[----------------------------------------------------------------------------

WFCatUserTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and are protected by all applicable
intellectual property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.os
local KSPathUtils = require 'KSPathUtils'
local KSIdGenerator = require "KSIdGenerator"
local WFFileUtils = require 'WFFileUtils'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog
local WFCatUser = require 'WFCatUser'

	-- WF.sqlite.doc_store
local WFRxDocStore = require 'WFRxDocStore'

	-- WF.oz_client.managed_catalog
local WFCatTestSession = require 'WFCatTestSession'

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'

--============================================================================--

local WFCatUserTest = {}

--------------------------------------------------------------------------------

local kUser1 = string.rep( '1', 32 )
local kUser2 = string.rep( '2', 32 )
local kUser3 = string.rep( '3', 32 )
local kUser4 = string.rep( '4', 32 )

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestBasic( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )

	rxTest:expectEqual( 'app://server-base', user1:serverBaseUrl() )
	rxTest:expectEqual( kUser1, user1:userId() )
	rxTest:expectEqual( ':memory:' .. kUser1, user1:userInfoCachePath() )

	local userInfoCache = user1:userInfoCache()

	rxTest:expectEqual( true, WFRxDocStore:isClassOf( userInfoCache ) )
	rxTest:expectEqual( 'string', type( tostring( user1 ) ) )

	-- Non-memory one for boosting coverage in WFCatUser:userInfoCachePath.
	local tempSubFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'temp' ),
		KSIdGenerator.uuidInLowercaseHex() )

	print( tempSubFolder )

	WFFileUtils.mkdir( tempSubFolder )
	
	local user2 = WFCatUser( 'app://server-base', kUser2, tempSubFolder )

	rxTest:expectEqual( true, not not user2:userInfoCachePath() )
	
	rxTest:expectEqual( tempSubFolder, user2:userInfoCacheFolder() )
	
	local user3 = WFCatUser( 'app://server-base', kUser3, ':memory:' )

	rxTest:expectEqual( kUser3, user3:userId() )
	
	rxTest:finally( function()
		user1:close()
		user2:close()
		user3:close()
		pcall( WFFileUtils.delete, tempSubFolder )
	end )
	
end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestInitValidatesArguments( rxTest )

	rxTest:expectError( function()

		return WFCatUser( 'app:', 'invalid' )

	end )

end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestDynamicEndpoint( rxTest )

	rxTest:setTimeLimit( 50 )
	
	local endpointIndexDocId = 'Oz-EndpointIndexDocument'
	
	local user = WFCatUser( 'app://server-base', kUser4, ':memory:' )
	
	local oauthSessionMock = Rx.Class( 'WFOAuth2Session', {
	
		get = function( self, url )
			return Rx.Observable.just( url )
		end,
		
		put = function( self, url )
			return Rx.Observable.just( url )
		end,
		
	} )()
	
	
	rawset( user._sharedInstance, '_oAuth2Session', oauthSessionMock )
	
	rxTest:expectEqual( 'app://server-base', user:serverBaseUrl() )
	
	rxTest:expectSingleValue( user:get( '/catalogs' ), 'app://server-base/catalogs' )
	
	rxTest:expectSingleValue( user:userInfoCache():applyOverlayLocalDocValue( {
		_id = endpointIndexDocId,
		base = 'app://server-base-v2',
	} ), true )
	
	rxTest:expectSingleValue( user:get( '/catalogs' ), 'app://server-base-v2/catalogs' )
	
	rxTest:expectEqual( 'app://server-base-v2', user:serverBaseUrl() )
	
	rxTest:expectSingleValue( user:userInfoCache():applyOverlayLocalDocValue( {
		_id = endpointIndexDocId,
		base = 'app://server-base-v2',
		links = {
			[ '/rels/storage' ] = {
				base = 'app://binary-base',
			}
		}
	} ), true )
	
	rxTest:expectSingleValue( user:get( '/catalogs' ), 'app://server-base-v2/catalogs' )
	
	rxTest:expectSingleValue( user:getBinary( '/master' ), 'app://binary-base/master' )
	
	rxTest:expectSingleValue( user:userInfoCache():applyOverlayLocalDocValue( {
		_id = endpointIndexDocId,
		base = 'app://server-base-v2',
		links = {
			[ '/rels/storage' ] = {
				base = 'app://binary-base-v2',
			}
		}
	} ), true )
	
	rxTest:expectSingleValue( user:getBinary( '/master' ), 'app://binary-base-v2/master' )
	
	rxTest:expectSingleValue( user:put( '/catalogs' ), 'app://server-base-v2/catalogs' )
	
	rxTest:expectSingleValue( user:getBinary( '/master' ), 'app://binary-base-v2/master' )
	
	rxTest:expectSingleValue( user:putBinary( '/master' ), 'app://binary-base-v2/master' )
	
end

----------------------------------------------------------------------------------

function WFCatUserTest.rxTestUpdateCommPrefOnOz_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local wfCatUser = rxTest:getFirstValue( catalogTestSession:wfCatUser() )

	-- Set the language preference to spanish

	local locale = 'es-ES'

	rxTest:expectSingleValue( wfCatUser:updateCommunicationPreference( locale ), locale )

	-- Verify that the communication preference was updated correctly.

	rxTest:expectSingleValue( 

		wfCatUser:getAccountDocSettingsFromOz()
			:map( function( userAccountSettings )
				local communicationPreference = KSTableUtils.derefOpt( userAccountSettings,
													'universal', 
													'communication_preference' )
				return communicationPreference
			end ), 

		locale )

	-- Try updating the locale now that it is already set

	local newLocale = 'en-US'

	rxTest:waitFor( wfCatUser:updateCommunicationPreference( newLocale ) )

	-- Verify that the communication preference was not updated.

	rxTest:expectSingleValue( 

		wfCatUser:getAccountDocSettingsFromOz()
			:map( function( userAccountSettings )
				local communicationPreference = KSTableUtils.derefOpt( userAccountSettings,
													'universal', 
													'communication_preference' )
				return communicationPreference
			end ), 

		locale )

end

--------------------------------------------------------------------------------------------------

function WFCatUserTest.rxTestUpdateCommPrefOnOzNoLocaleArg_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local wfCatUser = rxTest:getFirstValue( catalogTestSession:wfCatUser() )

	-- Verify that the communication preference is not set on Oz

	rxTest:expectSingleValue( 

		wfCatUser:getAccountDocSettingsFromOz()
			:map( function( userAccountSettings )
				local communicationPreference = KSTableUtils.derefOpt( userAccountSettings, 
													'universal', 
													'communication_preference' )
				return communicationPreference
			end ), 

		nil )

	-- Do not explicitly pass locale as an argument
	-- Expected to derive from device settings and update on Oz

	local locale = rxTest:getFirstValue( wfCatUser:updateCommunicationPreference() )

	-- Verify that the communication preference updated with locale

	rxTest:expectSingleValue( 

		wfCatUser:getAccountDocSettingsFromOz()
			:map( function( userAccountSettings )
				local communicationPreference = KSTableUtils.derefOpt( userAccountSettings, 
													'universal', 
													'communication_preference' )
				return communicationPreference
			end ),

		locale )

end

----------------------------------------------------------------------------------

function WFCatUserTest.rxTestGetCountryCodeForUser_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local wfCatUser = rxTest:getFirstValue( catalogTestSession:wfCatUser() )

	rxTest:expectSingleValue( wfCatUser:getCountryCodeForUser(), 'US' )

end

----------------------------------------------------------------------------------

function WFCatUserTest.rxTestPredictionRequestUrlTimeout_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local wfCatUser = rxTest:getFirstValue( catalogTestSession:catalog():ozUser() )

	local requestTimeout = wfCatUser:predictionRequestUrlTimeout() 
	
	local obs = rxTest:observe( requestTimeout 
				:map( function( timeout, timeoutComesFromAccountDocument)
					
					return type( timeout ), timeoutComesFromAccountDocument
					
				end ) )
	
	obs:expectData( 'number', true )

end


----------------------------------------------------------------------------------

function WFCatUserTest.rxTestSharingPolicies_testNightly( rxTest )

	rxTest:setTimeLimit( 60 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local wfCatalog = rxTest:getFirstValue( catalogTestSession:catalog()
		:map( function( _catalog )
			WFArguments.check( 'WFCatalog' )
			return _catalog
		end ) )
		
	rxTest:finally( function()
		wfCatalog:indexStore():close()
	end )

	rxTest:waitFor( wfCatalog:ozUser():enableFeature( 'invitationSharingAllowDomains' ) )
	
	rxTest:sleep( 10 )
	
	rxTest:waitFor( wfCatalog:ozUser():getAccountDocFromOz() )
	
	rxTest:expectSingleValue( wfCatalog:ozUser():sharingPolicies(),
		{
			invitationSharingDisallowed = false,
			invitationSharingAllowDomains = true,
			publicSharingDisallowed = false,
			requestAccessSharingDisallowed = false,
			anyoneCanUploadDisallowed = false,
			allowDomains = {
				'adobetest.com',
				'gmail.com'
			},
			feedbackDisallowed = false,
			communityPostingDisallowed = false,
			freeStorageDisallowed = true, -- this is because of user agent allow list check on Oz
			contentAuthenticityDisallowed = false,
			thirdPartyModelsDisallowed = false,
		})

end

-------------------------------------------------------------------------------------------------

function WFCatUserTest.rxTestIsFreemiumSharingEnabled( rxTest )

	local user = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	local userInfoCache = user:userInfoCache()

	rxTest:waitFor( 
		userInfoCache:applyOverlay( {
			_id = kUser1,
			payload = {}
		} )
	)

	local obs = rxTest:observe( user:isMobileFreemiumSharingEnabled() )

	-- Test case 1: enableFreemiumSharing is not set (should return false)
	obs:expectData( false )

	-- Test case 2: enableFreemiumSharing is set to true
	rxTest:waitFor( 
		userInfoCache:applyOverlay( {
			_id = kUser1,
			payload = {
				lightroom_mobile = {
					enable_freemium_sharing = true
				}
			}
		} ) 
	)

	obs:expectDataWithinTime( 2, true )
		:dispose()

	rxTest:finally( function()
		user:close()
	end )

end

-------------------------------------------------------------------------------------------------

function WFCatUserTest.rxTestIsFreemiumSharingEnabledForResidualUser( rxTest )

	local user = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	local userInfoCache = user:userInfoCache()

	rxTest:waitFor(
		userInfoCache:applyOverlay( {
			_id = kUser1,
			entitlement = {
				status = 'subscription_expired'
			}
		} )
	)

	local obs = rxTest:observe( user:isMobileFreemiumSharingEnabled() )

	obs:expectDataWithinTime( 2, true )
		:dispose()

	rxTest:finally( function()
		user:close()
	end )

end

--------------------------------------------------------------------------------------------------

-- NOTE: WFCatUser:createCatalog is tested via 
-- WFCatTestSessionTest.rxTestOzUserConstruction_testNightly

--------------------------------------------------------------------------------------------------

function WFCatUserTest.rxTestSemanticSearchFeatureFlags_NoFlags( rxTest )
	
	-- Test getSemanticSearchFeatureFlags with no feature flags
	
	-- Use unique user ID to avoid WFObjectProxy caching issues
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local user = WFCatUser( 'app://server-base', userId, ':memory:' )
	
	rxTest:finally( function()
		user:close()
	end )
	
	-- Initially, user has no feature flags
	local observer = rxTest:observe( user:getSemanticSearchFeatureFlags() )
	
	observer:expectData( {
		isMigrationStarted = false,
		isIndexing = false,
		isMigrationComplete = false
	} )
	
end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestSemanticSearchFeatureFlags_MigrationStarted( rxTest )
	
	-- Test getSemanticSearchFeatureFlags with migration_start flag
	
	-- Use unique user ID to avoid WFObjectProxy caching issues
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local user = WFCatUser( 'app://server-base', userId, ':memory:' )
	
	rxTest:finally( function()
		user:close()
	end )
	
	-- Set config with semantic_search_migration_start flag
	rxTest:waitFor(
		user:userInfoCache():applyOverlay( {
			_id = userId,
			config = {
				semantic_search_migration_start = true
			}
		} )
	)
	
	local observer = rxTest:observe( user:getSemanticSearchFeatureFlags() )
	
	observer:expectData( {
		isMigrationStarted = true,
		isIndexing = false,
		isMigrationComplete = false
	} )
	
end

--------------------------------------------------------------------------------------------------

-- Returns true if optOptions carries a request header named headerName. Request
-- headers are a list of { header = ..., value = ... } tables.

local function hasRequestHeader( optOptions, headerName )

	local requestHeaders = optOptions and optOptions.requestHeaders
	if not requestHeaders then
		return false
	end

	for _, headerInfo in ipairs( requestHeaders ) do
		if headerInfo.header == headerName then
			return true
		end
	end

	return false

end

--------------------------------------------------------------------------------

-- Builds a user whose Oz session is mocked. The catalog-lookup GET returns
-- optCatalogListJson, and every GET and PUT is recorded (URL plus request
-- options) rather than sent, so tests can assert which requests were made and
-- with which headers.

local function createUserWithMockedSession( rxTest, optCatalogListJson )

	local userId = KSIdGenerator.uuidInLowercaseHex()
	local user = WFCatUser( 'app://server-base', userId, ':memory:' )

	local noCatalogsJson = [[{ "base": "app://server-base/v2/", "resources": [] }]]
	local catalogListJson = optCatalogListJson or noCatalogsJson

	local getCalls = {}
	local putUrls = {}

	local sessionMock = Rx.Class( 'WFOAuth2Session', {

		get = function( _, url, options )
			table.insert( getCalls, { url = url, options = options } )
			return Rx.Observable.just( catalogListJson )
		end,

		put = function( _, url )
			table.insert( putUrls, url )
			local emptyResponseBody = '{}'
			return Rx.Observable.just( emptyResponseBody, { status_code = '200' } )
		end,

	} )()

	rawset( user._sharedInstance, '_oAuth2Session', sessionMock )

	rxTest:finally( function()
		user:close()
	end )

	return user, userId, getCalls, putUrls

end

--------------------------------------------------------------------------------

local function catalogListJsonForCatalogId( catalogId )

	return string.format( [[
{
    "base": "app://server-base/v2/",
    "resources": [
        {
            "id": "%s",
            "subtype": "lightroom",
            "links": {
                "self": { "href": "catalogs/%s" },
                "/rels/updates": { "href": "catalogs/%s/updates" }
            }
        }
    ]
}
]], catalogId, catalogId, catalogId )

end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestCheckAndOptInSemanticSearchSkipsUserWithNoCatalog( rxTest )

	-- WF-3086: freemium accounts in the "created" state have no catalog, so
	-- there is nothing to migrate and Oz rejects the migration. Search is a
	-- premium feature, so no migration should be initiated at all.

	local user, _, getCalls, putUrls = createUserWithMockedSession( rxTest )

	rxTest:expectSingleValue( user:checkAndOptInSemanticSearch(), false )

	-- The guard makes exactly one catalog-lookup GET, and it must omit the
	-- X-All-Account-States header so that created-state accounts fall out of
	-- the result and are treated as having no catalog.

	rxTest:expectEqual( 1, #getCalls )
	rxTest:expectEqual( false,
		hasRequestHeader( getCalls[ 1 ].options, 'X-All-Account-States' ) )

	rxTest:expectEqual( 0, #putUrls )

end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestCheckAndOptInSemanticSearchStartsForUserWithCatalog( rxTest )

	local catalogId = KSIdGenerator.uuidInLowercaseHex()

	local user, userId, getCalls, putUrls = createUserWithMockedSession( rxTest,
		catalogListJsonForCatalogId( catalogId ) )

	rxTest:expectSingleValue( user:checkAndOptInSemanticSearch(), true )

	-- The catalog lookup runs (still without X-All-Account-States) and, since a
	-- catalog exists, migration is started with exactly one PUT.

	rxTest:expectEqual( 1, #getCalls )
	rxTest:expectEqual( false,
		hasRequestHeader( getCalls[ 1 ].options, 'X-All-Account-States' ) )

	rxTest:expectEqual( 1, #putUrls )

	rxTest:expectEqual(
		'https://admin.adbephotos-stage.com/v2/accounts/' .. userId ..
			'/feature_classes/semantic_search_migration_start',
		putUrls[ 1 ] )

end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestCheckAndOptInSemanticSearchSkipsCatalogLookupWhenComplete( rxTest )

	-- The catalog lookup is a network round trip, so it must stay off the path
	-- taken by the overwhelming majority of launches: migration already done.

	local user, userId, getCalls, putUrls = createUserWithMockedSession( rxTest )

	rxTest:waitFor(
		user:userInfoCache():applyOverlay( {
			_id = userId,
			config = {
				semantic_search_migration_complete = true
			}
		} )
	)

	rxTest:expectSingleValue( user:checkAndOptInSemanticSearch(), true )

	-- No catalog lookup (GET) and no migration (PUT) on the already-complete path.

	rxTest:expectEqual( 0, #getCalls )
	rxTest:expectEqual( 0, #putUrls )

end

--------------------------------------------------------------------------------

function WFCatUserTest.rxTestCheckAndOptInSemanticSearchSkipsCatalogLookupWhenStarted( rxTest )

	local user, userId, getCalls, putUrls = createUserWithMockedSession( rxTest )

	rxTest:waitFor(
		user:userInfoCache():applyOverlay( {
			_id = userId,
			config = {
				semantic_search_migration_start = true
			}
		} )
	)

	rxTest:expectSingleValue( user:checkAndOptInSemanticSearch(), true )

	-- No catalog lookup (GET) and no migration (PUT) on the already-started path.

	rxTest:expectEqual( 0, #getCalls )
	rxTest:expectEqual( 0, #putUrls )

end

--------------------------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatUserTest', WFCatUserTest )
