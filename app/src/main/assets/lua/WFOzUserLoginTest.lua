--[[----------------------------------------------------------------------------

WFOzUserLoginTest.lua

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

------------------------------------------------------------------------------]]

	-- Third-party
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.platform
local WFCapabilities = require 'WFCapabilities'

	-- WF.oz_client.account
local WFOzUserTestSession = require 'WFOzUserTestSession'

	-- WF.oz_client.managed_catalog
local WFCatUser = require 'WFCatUser'

	-- WF.oz_client.sync_engine.user
local WFOzUserLogin = require 'WFOzUserLogin'

	-- WF.web.json
local KSJsonDecoder = require 'KSJsonDecoder'


--============================================================================--

-- @mark WFOzUserLoginTest

local WFOzUserLoginTest = {}

local ozV2StageServerUrl = 'https://photos-stage.adobe.io'

--------------------------------------------------------------------------------

function WFOzUserLoginTest.rxTestLoginFromTokens_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	-- Acquire a test account.

	local userTestSession = WFOzUserTestSession( rxTest )

	local userEmail, userPassword, userAccountDetails

	rxTest:expectSingleValue(

		userTestSession:userInfo()
			:tap( function( email, password, otherData )

				userEmail = email
				userPassword = password
				userAccountDetails = otherData

				debug.print( "Using " .. email .. " account to run tests" )

			end ),

		':ignore:', ':ignore:', ':ignore:' )

	-- Convert that to tokens.

	local baseServerUrl, accessToken, refreshToken

	rxTest:expectSingleValue(

		WFOzUserLogin.tokensFromEmailAndPassword( ozV2StageServerUrl, 'v2', userEmail, userPassword )
			:tap( function( _baseServerUrl, _accessToken, _refreshToken )

				baseServerUrl = _baseServerUrl
				accessToken = _accessToken
				refreshToken = _refreshToken

			end ),

		':ignore:', ':ignore:', ':ignore:' )

	-- Now attempt to log in with those credentials.

	rxTest:expectSingleValue(

		WFOzUserLogin.loginFromTokens( ':memory:', baseServerUrl, accessToken, refreshToken )

			:map( function( wfCatUser, userInfo )

				if not WFCatUser:isClassOf( wfCatUser ) then
					error "first arg isn't a WFCatUser"
				end

				local userId = wfCatUser:userId()

				local userIdStatus = type( userId ) == 'string'
					and userId:match( '^[0-9a-f]+$' )
					and #userId == 32

				local infoPacketError = false

				if not infoPacketError and type( userInfo ) ~= 'table' then
					infoPacketError = "type = " .. type( userInfo )
				end

				if not infoPacketError and userInfo._id ~= userId then
					infoPacketError = "_id should be " .. userId
				end

				if not infoPacketError and userInfo.email ~= userEmail then
					infoPacketError = "email should be " .. userEmail
				end

				return userIdStatus, userId, infoPacketError, userInfo

			end ),

		true, ':ignore:', false, ':ignore:' )

end

--------------------------------------------------------------------------------

function WFOzUserLoginTest.rxTestLoginFromEmailAndPassword_testNightly( rxTest )

	rxTest:setTimeLimit( 240 )

	-- Acquire a test account.

	local userTestSession = WFOzUserTestSession( rxTest )

	local userEmail, userPassword, userAccountDetails

	rxTest:expectSingleValue(

		userTestSession:userInfo()
			:tap( function( email, password, otherData )

				userEmail = email
				userPassword = password
				userAccountDetails = otherData

				debug.print( "Using " .. email .. " account to run tests" )

			end ),

		':ignore:', ':ignore:', ':ignore:' )

	rxTest:expectSingleValue(

		WFOzUserLogin.loginFromEmailAndPassword( ':memory:', ozV2StageServerUrl,
												 userEmail, userPassword )

			:map( function( wfCatUser, userInfo )

				if not WFCatUser:isClassOf( wfCatUser ) then
					error "first arg isn't a WFCatUser"
				end

				local userId = wfCatUser:userId()

				local userIdStatus = type( userId ) == 'string'
					and userId:match( '^[0-9a-f]+$' )
					and #userId == 32

				local infoPacketError = false

				if not infoPacketError and type( userInfo ) ~= 'table' then
					infoPacketError = "type = " .. type( userInfo )
				end

				if not infoPacketError and userInfo._id ~= userId then
					infoPacketError = "_id should be " .. userId
				end

				if not infoPacketError and userInfo.email ~= userEmail then
					infoPacketError = "email should be " .. userEmail
				end

				return userIdStatus, userId, infoPacketError, userInfo

			end ),

			true, ':ignore:', false, ':ignore:' )

end

--------------------------------------------------------------------------------

-- Test error formatting for both Classic and non-Classic platforms.
-- Classic platform should return JSON formatted errors, non-Classic should return strings.
-- Note: Uses WFCapabilities.setCapability which modifies global state.
-- Marked as _testSerially to prevent race conditions when modifying global capabilities.

function WFOzUserLoginTest.rxTestErrorFormatting_testSerially( rxTest )

	local originalCapability = WFCapabilities.getCapability( 'WFPlatformInfo.isClassic' )

	rxTest:finally( function()
		-- Restore original platform setting
		WFCapabilities.setCapability( 'WFPlatformInfo.isClassic', originalCapability )
	end )

	-- Test 1: JSON error formatting for Classic platform with status code

	WFCapabilities.setCapability( 'WFPlatformInfo.isClassic', 'true' )

	local testCode = 'client_error'
	local testMessage = 'Test http status 401 error: Unauthorized'

	local expectedError = {
		code = testCode,
		description = testMessage,
		statusCode = 401
	}

	rxTest:expectSingleValue(

		WFOzUserLogin._TEST_throwErrorWithCode( testCode, nil, nil, testMessage )

			:catch( function( errorMessage )

				local errorInfo = KSJsonDecoder.decodeWebSafeJson_stripNull_ignoreEmpty( errorMessage, true )

				return Observable.just( errorInfo )

			end ),

		expectedError )

	-- Test 2: JSON error formatting for Classic platform without status code

	local testMessage2 = 'Test error: Invalid credentials provided'

	local expectedError2 = {
		code = testCode,
		description = testMessage2
	}

	rxTest:expectSingleValue(

		WFOzUserLogin._TEST_throwErrorWithCode( testCode, nil, nil, testMessage2 )

			:catch( function( errorMessage )

				local errorInfo = KSJsonDecoder.decodeWebSafeJson_stripNull_ignoreEmpty( errorMessage, true )

				-- Verify statusCode field is not present
				if errorInfo.statusCode ~= nil then
					error( "statusCode field should not be present when status code cannot be parsed" )
				end

				return Observable.just( errorInfo )

			end ),

		expectedError2 )

	-- Test 3: String error formatting for non-Classic platform

	WFCapabilities.setCapability( 'WFPlatformInfo.isClassic', nil )

	local expectedErrorMessage = testMessage

	rxTest:expectSingleValue(

		WFOzUserLogin._TEST_throwErrorWithCode( testCode, nil, nil, testMessage )

			:catch( function( errorMessage )

				-- For non-Classic, the error should be a plain string (not JSON)
				local ok, parsedJson = pcall( KSJsonDecoder.decodeWebSafeJson_stripNull_ignoreEmpty, errorMessage, true )

				local isJsonFormatted = ok and parsedJson.code and parsedJson.description

				if isJsonFormatted then
					error( "Error should NOT be JSON formatted for non-Classic platform" )
				end

				return Observable.just( errorMessage )

			end ),

		expectedErrorMessage )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFOzUserLoginTest', WFOzUserLoginTest )
