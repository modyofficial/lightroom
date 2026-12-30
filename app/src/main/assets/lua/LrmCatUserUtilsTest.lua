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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local KSIdGenerator = require 'KSIdGenerator'

	-- WF.lrmobile.models.source
local LrmCatUserUtils = require 'LrmCatUserUtils'

--------------------------------------------------------------------------------

local LrmCatUserUtilsTest = {}

--------------------------------------------------------------------------------

function LrmCatUserUtilsTest.rxTestMaybeRetrieveCatalogIdWithFindFirstLightroomCatalogError( rxTest )

	-- Test that when findFirstLightroomCatalog throws an error,
	-- maybeRetrieveCatalogId should catch the error and return nil observable

	local function createMockWFCatUser() 
		local WFCatUserMock = {
			userId = function() return string.rep( '1', 32 ) end,
			userInfoCache = function()
				-- Return a mock DocStore for userInfoCache using instance-level cache (like production WFCatUser)
				local userInfoCachePath = ':memory:' .. tostring( require('KSIdGenerator').localCounter() )
				return require 'WFRxDocStore'( userInfoCachePath )
			end,
			findFirstLightroomCatalog = function( _ )
				return Observable.throw( "Fail to find catalog" )
			end
		}
		local wfCatUserMock = Rx.Class 'WFCatUser'( WFCatUserMock )
		
		return wfCatUserMock()

	end

	local mockWFCatUser = createMockWFCatUser()

	rxTest:expectSingleValue(
		LrmCatUserUtils.maybeRetrieveCatalogId( mockWFCatUser ),
		nil
	)

end

--------------------------------------------------------------------------------

function LrmCatUserUtilsTest.rxTestUpdateUserDocWithRegularUser( rxTest )

	-- Test updateUserDoc with a regular (non-freemium) user
	
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local ozCatalogId = KSIdGenerator.uuidInLowercaseHex()

	local userDoc = {
		_id = userId,
		entitlement = {
			status = 'trial'
		},
		_localOnly = {
			managedCatalogId = ozCatalogId
		}
	}
	
	local endpointDoc = {
		url = 'https://example.com',
		region = 'us'
	}
	
	local updatedDoc = LrmCatUserUtils.updateUserDoc( userDoc, endpointDoc, ozCatalogId )
	
	-- Verify endpoint was set
	rxTest:expectEqual( endpointDoc, updatedDoc._endpoint )
	
	-- Verify catalogId was set for regular user
	rxTest:expectEqual( ozCatalogId, updatedDoc._catalogId )
	
	-- Verify _ozCatalogId is not set for regular user
	rxTest:expectEqual( nil, updatedDoc._ozCatalogId )

end

--------------------------------------------------------------------------------

function LrmCatUserUtilsTest.rxTestUpdateUserDocWithFreemiumUser( rxTest )

	-- Test updateUserDoc with a freemium user (status = 'created')
	
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local ozCatalogId = KSIdGenerator.uuidInLowercaseHex()

	local userDoc = {
		_id = userId,
		entitlement = {
			status = 'created'
		},
		_localOnly = {
			managedCatalogId = ozCatalogId
		}
	}
	
	local endpointDoc = {
		url = 'https://example.com',
		region = 'eu'
	}
	
	local updatedDoc = LrmCatUserUtils.updateUserDoc( userDoc, endpointDoc, ozCatalogId )
	
	-- Verify endpoint was set
	rxTest:expectEqual( endpointDoc, updatedDoc._endpoint )
	
	-- Verify _ozCatalogId was set for freemium user
	rxTest:expectEqual( ozCatalogId, updatedDoc._ozCatalogId )
	
	-- Verify _catalogId is nil for freemium user
	rxTest:expectEqual( nil, updatedDoc._catalogId )
	
	-- Verify managedCatalogId was cleared
	rxTest:expectEqual( nil, KSTableUtils.derefOpt( updatedDoc, '_localOnly', 'managedCatalogId' ) )

end

--------------------------------------------------------------------------------

function LrmCatUserUtilsTest.rxTestUpdateUserDocWithEmptyEndpoint( rxTest )

	-- Test updateUserDoc with empty endpoint document
	
	local userId = KSIdGenerator.uuidInLowercaseHex()
	local ozCatalogId = KSIdGenerator.uuidInLowercaseHex()

	local userDoc = {
		_id = userId,
		entitlement = {
			status = 'trial'
		}
	}
	
	local endpointDoc = {
		_empty = true
	}

	local updatedDoc = LrmCatUserUtils.updateUserDoc( userDoc, endpointDoc, ozCatalogId )
	
	-- Verify endpoint was not set when _empty is true
	rxTest:expectEqual( nil, updatedDoc._endpoint )
	
	-- Verify catalogId was still set
	rxTest:expectEqual( ozCatalogId, updatedDoc._catalogId )

end

--------------------------------------------------------------------------------

if WFPlatformInfo.isiOS then

function LrmCatUserUtilsTest.rxTestGetUserInfoCachePathDeprecated( rxTest )

	-- Test getUserInfoCachePath_deprecated returns a valid path
	
	local deprecatedPath = LrmCatUserUtils.getUserInfoCachePath_deprecated()
	
	-- Verify path is not nil and is a string
	rxTest:expectTrue( type( deprecatedPath ) == 'string' )
	rxTest:expectTrue( #deprecatedPath > 0 )
	
	-- Verify path
	local matchedPath = deprecatedPath:match( '/Caches/Adobe/user$' )
	rxTest:expectEqual( matchedPath, '/Caches/Adobe/user' )

end

end
--------------------------------------------------------------------------------

if WFPlatformInfo.isDesktop then
	return {}
else
	return WFRxTestCase.wrapSuite( 'LrmCatUserUtilsTest',  LrmCatUserUtilsTest )
end
