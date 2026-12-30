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

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'

	-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatUtils = require 'WFCatUtils'

	-- WF.lrmobile.models.source
local LrmCatLibraryModelUtils = require 'LrmCatLibraryModelUtils'

--------------------------------------------------------------------------------

local LrmCatLibraryModelUtilsTest = {}

--------------------------------------------------------------------------------

local function createMockWFCatalog( rxTest, isGlobalOzCatalogId, ozUserId )

	local catalogOptions = {
		indexDefinitions = 'LrmCatalogIndexDefinitions.lua',
		isGlobalOzCatalogId = isGlobalOzCatalogId,
		ozUserId = ozUserId
	}

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	return wfCatalog

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestfetchOzCatalogId_withValidCatalogId( rxTest )

	-- Test when catalog already has a valid (non-global) catalog ID

	local wfCatalog = createMockWFCatalog( rxTest )
	local validCatalogId = wfCatalog:ozCatalogId()

	local syncManagerActivityControlObs = Observable.just( true )

	-- Execute the function
	rxTest:observe(
			LrmCatLibraryModelUtils._DEBUG_attemptFetchingOzCatalogId( wfCatalog, syncManagerActivityControlObs )
		)
		:expectData( validCatalogId )
		:dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestfetchOzCatalogId_withGlobalUserId( rxTest )

	-- Test when catalog already has a valid (non-global) catalog ID

	local isGlobalOzCatalogId = true
	local globalUserId = WFCatUtils.kGlobalDocumentId

	local wfCatalog = createMockWFCatalog( rxTest, isGlobalOzCatalogId, globalUserId )

	local syncManagerActivityControlObs = Observable.just( true )

	-- Execute the function
	rxTest:observe(
			LrmCatLibraryModelUtils._DEBUG_attemptFetchingOzCatalogId( wfCatalog, syncManagerActivityControlObs )
		)
		:expectData( nil )
        :dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestfetchOzCatalogId_withGlobalCatalogIdAndValidRetrieve( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Test when catalog has global catalog ID and we successfully retrieve a valid one

    local isGlobalOzCatalogId = true
	local wfCatalog = createMockWFCatalog( rxTest, isGlobalOzCatalogId )
	local globalOzCatalogId = wfCatalog:ozCatalogId()

	rxTest:expectEqual( globalOzCatalogId, WFCatUtils.kGlobalDocumentId )

	local syncManagerActivityControlObs = Observable.just( true )

	-- Execute the function
	rxTest:observe(
			LrmCatLibraryModelUtils._DEBUG_attemptFetchingOzCatalogId( wfCatalog, syncManagerActivityControlObs )
				:map( function( newOzCatalogId )
					return newOzCatalogId and newOzCatalogId ~= WFCatUtils.kGlobalDocumentId
				end )
		)
		:expectData( true )
		:dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestVerifyIsValidCatalog_withMismatchedOzCatalogId( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Test when feed link contains mismatched ozCatalogId (should fail validation)

	local wfCatalog = createMockWFCatalog( rxTest )
	local validCatalogId = wfCatalog:ozCatalogId()
	local mismatchedCatalogId = KSIdGenerator.uuidInLowercaseHex()
	
    rxTest:expectNotEqual( mismatchedCatalogId, validCatalogId )

    local isValidCatalogObs = Rx.ReplaySubject( 1 )

	rxTest:finally( function()
		isValidCatalogObs:dispose()
	end )

	-- Mock the docStore to return mismatched catalog ID in feed link
    rxTest:waitFor( wfCatalog:docStore():setLocalDocValue( {
        _id = 'Oz-nextUpdateFeedLink',
        ozCatalogId = mismatchedCatalogId
    } ) )

	-- Observe the validation error
	local validationObserver = rxTest:observe( isValidCatalogObs )

	-- Execute the function - should complete but trigger validation error
	rxTest:waitFor(
		LrmCatLibraryModelUtils._DEBUG_verifyIsValidCatalog( wfCatalog, isValidCatalogObs )
	)

	-- Should have emitted validation error
	validationObserver:expectError( "ozCatalogId does not match local database" )
	validationObserver:dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestVerifyIsValidCatalog_withMismatchedLinkUrl( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Test when feed link contains a URL without matching catalog ID (should fail validation)
	local wfCatalog = createMockWFCatalog( rxTest )
	local validCatalogId = wfCatalog:ozCatalogId()
    local differentCatalogId = KSIdGenerator.uuidInLowercaseHex()

    rxTest:expectNotEqual( differentCatalogId, validCatalogId )

	local isValidCatalogObs = Rx.ReplaySubject( 1 )

	rxTest:finally( function()
		isValidCatalogObs:dispose()
	end )

	-- Mock the docStore to return URL containing different catalog ID
    rxTest:waitFor( wfCatalog:docStore():setLocalDocValue( {
        _id = 'Oz-nextUpdateFeedLink',
        link = "https://api.oz.com/catalogs/" .. differentCatalogId .. "/feed"
    } ) )

	-- Observe the validation error
	local validationObserver = rxTest:observe( isValidCatalogObs )

	-- Execute the function - should complete but trigger validation error
	rxTest:waitFor(
		LrmCatLibraryModelUtils._DEBUG_verifyIsValidCatalog( wfCatalog, isValidCatalogObs )
	)

	-- Should have emitted validation error
	validationObserver:expectError( "ozCatalogId does not match local database" )
	validationObserver:dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateBasicObservables( rxTest )

	-- Test that createBasicObservables initializes all observables with correct initial values

	local binaryPreference = 'allRenditions'
	local isSyncEnabled = true

	local observables = LrmCatLibraryModelUtils.createBasicObservables( binaryPreference, isSyncEnabled )

	-- Verify all observables are created
	rxTest:expectTrue( observables.binaryDownloadStrategy ~= nil )
	rxTest:expectTrue( observables.systemSyncEnabled ~= nil )
	rxTest:expectTrue( observables.clientSyncEnabled ~= nil )
	rxTest:expectTrue( observables.syncEnabled ~= nil )
	rxTest:expectTrue( observables.ozCatalogIdStream ~= nil )
	rxTest:expectTrue( observables.syncManagerActivityControlObs ~= nil )
	rxTest:expectTrue( observables.isWiFiOnlySync ~= nil )
	rxTest:expectTrue( observables.isInLoupe ~= nil )
	rxTest:expectTrue( observables.isAppInBackground ~= nil )
	rxTest:expectTrue( observables.forceUpgrade ~= nil )
	rxTest:expectTrue( observables.updateAcrProfileDatabase ~= nil )
	rxTest:expectTrue( observables.isValidCatalog ~= nil )
	rxTest:expectTrue( observables.isReachable ~= nil )

	-- Verify initial values
	rxTest:observe( observables.binaryDownloadStrategy )
		:expectData( binaryPreference )

	rxTest:observe( observables.syncEnabled )
		:expectData( true )

	rxTest:observe( observables.isWiFiOnlySync )
		:expectData( true )

	rxTest:observe( observables.isInLoupe )
		:expectData( false )

	rxTest:observe( observables.isAppInBackground )
		:expectData( false )

	rxTest:observe( observables.forceUpgrade )
		:expectData( false )

	-- Test syncEnabled logic
	observables.clientSyncEnabled:onNext( false )
	rxTest:observe( observables.syncEnabled )
		:expectData( false )

	-- Cleanup
	rxTest:finally( function()
		observables.binaryDownloadStrategy:dispose()
		observables.systemSyncEnabled:dispose()
		observables.clientSyncEnabled:dispose()
		observables.ozCatalogIdStream:dispose()
		observables.syncManagerActivityControlObs:dispose()
		observables.isWiFiOnlySync:dispose()
		observables.isInLoupe:dispose()
		observables.isAppInBackground:dispose()
		observables.forceUpgrade:dispose()
		observables.updateAcrProfileDatabase:dispose()
		observables.isValidCatalog:dispose()
		observables.isReachable:dispose()
	end )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateBasicObservables_withSyncDisabled( rxTest )

	-- Test with sync initially disabled

	local binaryPreference = 'smartPreviews'
	local isSyncEnabled = false

	local observables = LrmCatLibraryModelUtils.createBasicObservables( binaryPreference, isSyncEnabled )

	-- Verify syncEnabled is false
	rxTest:observe( observables.syncEnabled )
		:expectData( false )

	-- Cleanup
	rxTest:finally( function()
		observables.binaryDownloadStrategy:dispose()
		observables.systemSyncEnabled:dispose()
		observables.clientSyncEnabled:dispose()
		observables.ozCatalogIdStream:dispose()
		observables.syncManagerActivityControlObs:dispose()
		observables.isWiFiOnlySync:dispose()
		observables.isInLoupe:dispose()
		observables.isAppInBackground:dispose()
		observables.forceUpgrade:dispose()
		observables.updateAcrProfileDatabase:dispose()
		observables.isValidCatalog:dispose()
		observables.isReachable:dispose()
	end )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateEntitlementStream( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create mock catalog
	local wfCatalog = createMockWFCatalog( rxTest )

	local wfCatalogStream = Observable.just( wfCatalog )
	local userStream = Observable.just( wfCatalog:ozUser() )

	-- Create entitlement streams
	local entitlementStream = LrmCatLibraryModelUtils.createEntitlementStream( userStream, wfCatalogStream )

	-- Verify entitlement stream emits entitlement
	rxTest:expectSingleValue( entitlementStream, { status = 'subscription' } )
	rxTest:expectSingleValue( wfCatalog:ozUser():entitlement(),  { status = 'subscription' } )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateHasValidConnectionToOz_withGlobalUserId( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create mock catalog with global user ID
	local globalUserId = WFCatUtils.kGlobalDocumentId
	local wfCatalog = createMockWFCatalog( rxTest, false, globalUserId )

	local userStream = Observable.just( wfCatalog:ozUser() )

	-- Create hasValidConnectionToOz stream
	local hasValidConnectionToOz = LrmCatLibraryModelUtils.createHasValidConnectionToOz( userStream )

	-- Should return false for global user ID
	rxTest:expectSingleValue( hasValidConnectionToOz, false )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateHasValidConnectionToOz_withValidUserId( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create mock catalog with valid user ID
	local wfCatalog = createMockWFCatalog( rxTest )

	local userStream = Observable.just( wfCatalog:ozUser() )

	-- Create hasValidConnectionToOz stream
	local hasValidConnectionToOz = LrmCatLibraryModelUtils.createHasValidConnectionToOz( userStream )

	-- Verify it emits a boolean value
	rxTest:expectSingleValue( hasValidConnectionToOz, true )

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateIsFreemiumUserStream_withTrialExpired( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create mock entitlement status stream (just the status string)
	local entitlementStatusStream = Rx.ReplaySubject( 1 )
	entitlementStatusStream:onNext( 'created' )

	-- Create isFreemiumUserStream
	local isFreemiumUserStream = LrmCatLibraryModelUtils.createIsFreemiumUserStream(
		entitlementStatusStream )

	-- Should return true for created status
	local obs = rxTest:observe( isFreemiumUserStream )

	obs:expectData( true )

	entitlementStatusStream:onNext( 'trial' )
	obs:expectData( false )

	entitlementStatusStream:onNext( 'trial_expired' )
	obs:expectData( true )

	entitlementStatusStream:onNext( 'subscription' )
	obs:expectData( false )

	entitlementStatusStream:onNext( 'subscription_expired' )
	obs:expectData( true )

	entitlementStatusStream:onNext( 'subscription' )
	obs:expectData( false )

	entitlementStatusStream:onNext( nil )
	obs:expectData( true )

	entitlementStatusStream:dispose()
	obs:dispose()

end

--------------------------------------------------------------------------------

function LrmCatLibraryModelUtilsTest.rxTestCreateIsFreemiumSharingEnabledStream( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Create mock streams
	local isFreemiumUserStream = Rx.ReplaySubject( 1 )
	isFreemiumUserStream:onNext( true )

	local ozCatalogIdStream = Rx.ReplaySubject( 1 )
	ozCatalogIdStream:onNext( WFCatUtils.kGlobalDocumentId )

	local isFreemiumSharingEnabledStream = LrmCatLibraryModelUtils.createIsFreemiumSharingEnabledStream(
		isFreemiumUserStream, ozCatalogIdStream )

	local obs = rxTest:observe( isFreemiumSharingEnabledStream )

	obs:expectData( false )

	ozCatalogIdStream:onNext( KSIdGenerator.uuidInLowercaseHex() )
	obs:expectData( true )

	isFreemiumUserStream:onNext( false )
	obs:expectData( false )

	isFreemiumUserStream:dispose()
	obs:dispose()

end

--------------------------------------------------------------------------------

if WFPlatformInfo.isDesktop then
	return {}
else
	return WFRxTestCase.wrapSuite( 'LrmCatLibraryModelUtilsTest', LrmCatLibraryModelUtilsTest )
end
