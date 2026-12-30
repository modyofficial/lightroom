--[[----------------------------------------------------------------------------

WFSessionIdTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

------------------------------------------------------------------------------]]

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

local WFSessionId = require 'WFSessionId'

local WFSessionIdTest = {}

--------------------------------------------------------------------------------

function WFSessionIdTest.rxTestSetAndGetSessionId_testSerially( rxTest )

	local sessionId = WFSessionId.setSessionId()

	rxTest:expectTrue( not not WFSessionId.getSessionId(), "Should have session ID after setting" )
	rxTest:expectNotEqual( sessionId, nil, "setSessionId should return a UUID" )
	rxTest:expectEqual( type( sessionId ), "string", "Session ID should be a string" )
	rxTest:expectEqual( #sessionId, 32, "Session ID should be 32 characters (hex UUID)" )

	-- Get should return the same session ID
	local retrievedId = WFSessionId.getSessionId()
	rxTest:expectEqual( retrievedId, sessionId, "Retrieved ID should match set ID" )

end

--------------------------------------------------------------------------------

function WFSessionIdTest.rxTestGetShortSessionId_testSerially( rxTest )

	-- Set a session ID
	local sessionId = WFSessionId.setSessionId()

	-- Get short version
	local shortId = WFSessionId.getShortSessionId()
	rxTest:expectNotEqual( shortId, nil, "Should return short ID when set" )
	rxTest:expectEqual( type( shortId ), "string", "Short ID should be a string" )
	rxTest:expectEqual( #shortId, 8, "Short ID should be 8 characters" )

	-- Short ID should match first 8 chars of full ID
	local expectedShort = string.sub( sessionId, 1, 8 )
	rxTest:expectEqual( shortId, expectedShort, "Short ID should match first 8 chars of full ID" )

end

--------------------------------------------------------------------------------

function WFSessionIdTest.rxTestSessionIdPersistsAcrossRequires_testSerially( rxTest )

	-- Set a session ID
	local sessionId1 = WFSessionId.setSessionId()

	-- Require the module again (should get the same instance due to Lua's require cache)
	local WFSessionId2 = require 'WFSessionId'
	local sessionId2 = WFSessionId2.getSessionId()

	-- Should get the same session ID
	rxTest:expectEqual( sessionId1, sessionId2, "Session ID should persist across requires" )

end

--------------------------------------------------------------------------------

function WFSessionIdTest.rxTestMultipleSetCallsGenerateNewIds_testSerially( rxTest )

	local sessionId1 = WFSessionId.setSessionId()

	local sessionId2 = WFSessionId.setSessionId()

	rxTest:expectNotEqual( sessionId1, sessionId2, "Multiple setSessionId calls should generate different IDs" )

	-- Current ID should be the second one
	rxTest:expectEqual( WFSessionId.getSessionId(), sessionId2, "Current ID should be the most recent" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFSessionIdTest', WFSessionIdTest )
