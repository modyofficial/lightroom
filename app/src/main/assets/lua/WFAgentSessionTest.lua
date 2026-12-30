--[[----------------------------------------------------------------------------

WFAgentSessionTest.lua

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

local WFAgentSession = require 'WFAgentSession'
local WFAgentApiSurface = require 'WFAgentApiSurface'

--------------------------------------------------------------------------------

local WFAgentSessionTest = {}

--------------------------------------------------------------------------------

local function createSession()

	local apiSurface = WFAgentApiSurface.create()
	return WFAgentSession.create( apiSurface )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestSessionCreation( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local sessionId = session:getSessionId()
	rxTest:expectTrue( type( sessionId ) == 'string' )
	rxTest:expectTrue( #sessionId > 0 )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestPing( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 1,
		message = 'ping',
	} )

	rxTest:expectEqual( 1, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectEqual( 'pong', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestEcho( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 2,
		message = 'echo',
		params = { 'hello world' },
	} )

	rxTest:expectEqual( 2, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectEqual( 'hello world', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestVersion( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 3,
		message = 'version',
	} )

	rxTest:expectEqual( 3, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectTrue( type( result.response[ 1 ] ) == 'string' )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestStatus( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 4,
		message = 'status',
	} )

	rxTest:expectEqual( 4, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectEqual( true, result.response[ 1 ].initialized )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestMissingRequestId( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		message = 'ping',
	} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_request_id', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestMissingMessage( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 5,
	} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_message', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestInvalidFunction( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 6,
		message = 'nonExistentFunction',
	} )

	rxTest:expectEqual( 6, result.requestId )
	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'invalid_request', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestDocumentNamespace( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 8,
		message = 'document',
	} )

	rxTest:expectEqual( 8, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectTrue( type( result.response[ 1 ] ) == 'string' )

	-- The documentation should mention 'ping'

	local doc = result.response[ 1 ]
	rxTest:expectTrue( string.find( doc, 'ping' ) ~= nil )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestDocumentFunction( rxTest )

	local session = createSession()

	rxTest:finally( function()
		session:close()
	end )

	local result = session:handleRequest( {
		requestId = 9,
		message = 'document',
		params = { 'ping' },
	} )

	rxTest:expectEqual( 9, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectTrue( type( result.response[ 1 ] ) == 'string' )

end

--------------------------------------------------------------------------------

function WFAgentSessionTest.rxTestCloseSession( rxTest )

	local session = createSession()

	session:close()

	local result = session:handleRequest( {
		requestId = 10,
		message = 'ping',
	} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'session_closed', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFAgentSessionTest', WFAgentSessionTest )
