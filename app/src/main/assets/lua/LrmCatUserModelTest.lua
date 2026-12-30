--[[----------------------------------------------------------------------------

LrmCatUserModelTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

local WFRxTestCase = require 'WFRxTestCase'
local WFPlatformInfo = require 'WFPlatformInfo'

if WFPlatformInfo.isDesktop then
	return {}
end

local Rx = require 'Rx'
local LrmCatUserModel = require 'LrmCatUserModel'

--------------------------------------------------------------------------------

local LrmCatUserModelTest = {}

--------------------------------------------------------------------------------

-- WF-2939: share_author_default is a user-supplied single-line field, so
-- control characters must be stripped from the shared author default name
-- before it is pushed into the account-doc settings payload by
-- UpdateSharedAuthorPreference.

-- The submodel method only reads self._currentUser, so we can drive it with a
-- fake catUser that captures the account-doc settings payload, without standing
-- up the full makeModel() machinery (which has platform-specific side effects).

local function runUpdateSharedAuthorPreference( rxTest, rawName )

	local submodel = LrmCatUserModel._submodelForTesting

	local capturedPayload

	local fakeWfCatUser = {
		updateAccountDocSettings = function( _, payload )
			capturedPayload = payload
			return Rx.Observable.just( true )
		end,
	}

	local fakeSelf = {
		_currentUser = Rx.Observable.just( fakeWfCatUser ),
	}

	rxTest:waitFor( submodel.UpdateSharedAuthorPreference( fakeSelf, rawName ).value )

	rxTest:expectTrue( capturedPayload ~= nil, "expected account-doc settings payload to be captured" )

	local derefOpt = require( 'KSTableUtils' ).derefOpt
	return derefOpt( capturedPayload, 'universal', 'share_author_default' )

end

--------------------------------------------------------------------------------

function LrmCatUserModelTest.rxTestUpdateSharedAuthorPreferenceSanitizesName( rxTest )

	rxTest:setTimeLimit( 10 )

	local rawName = "Ja\1ne\tDoe"
	local expectedName = "JaneDoe"

	local actualName = runUpdateSharedAuthorPreference( rxTest, rawName )

	rxTest:expectEqual( expectedName, actualName )

end

--------------------------------------------------------------------------------

-- A nil name must pass through as nil (field omitted), so "clear the default"
-- is not silently turned into an empty-string write by the sanitizer.

function LrmCatUserModelTest.rxTestUpdateSharedAuthorPreferenceNilPassesThrough( rxTest )

	rxTest:setTimeLimit( 10 )

	local nilName = nil

	local actualName = runUpdateSharedAuthorPreference( rxTest, nilName )

	rxTest:expectEqual( nil, actualName )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmCatUserModelTest', LrmCatUserModelTest )
