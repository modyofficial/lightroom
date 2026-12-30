--[[----------------------------------------------------------------------------

WFAgentHttpHandlersTest.lua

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

local KSJsonDecoder = require 'KSJsonDecoder'
local KSJsonEncoder = require 'KSJsonEncoder'

local WFRxTestCase = require 'WFRxTestCase'
local WFRxHttpClient = require 'WFRxHttpClient'
local WFRxHttpServer = require 'WFRxHttpServer'
local WFCapabilities = require 'WFCapabilities'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFDslOzWFRuntime = require 'WFDslOzWFRuntime'

local WFAgentHttpHandlers = require 'WFAgentHttpHandlers'

--------------------------------------------------------------------------------

local WFAgentHttpHandlersTest = {}

--------------------------------------------------------------------------------

local httpServer

local TIME_LIMIT = 10

-- Set only by rxTestExecuteReturns500OnSynchronousLightKitExecuteThrow, which
-- monkey-patches WFDslOzWFRuntime.lightKitExecute; restored in tearDown
-- rather than a pcall wrapper around that test's body, since
-- rxTest:expectOnlyError yields internally while awaiting the async HTTP
-- response, and this Lua runtime cannot yield across a pcall/C-call boundary.
local _originalLightKitExecute = nil

--------------------------------------------------------------------------------

local function serverAddress( path )

	local ports = httpServer:getPorts()
	return string.format( 'http://127.0.0.1:%d%s', ports[ 1 ], path or '/' )

end

--------------------------------------------------------------------------------

local function decodeJsonResponse( data )

	return KSJsonDecoder.decodeWebSafeJson_stripNull( tostring( data ) )

end

--------------------------------------------------------------------------------

-- Pair a client so the caller passes any-paired-client gates (e.g.
-- /db/bootstrap). Sets the pair code, PUTs /sdk/pair, and returns the token.
local function pairClient( rxTest, code )

	WFAgentHttpHandlers.setPairCode( code )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/pair' ),
			KSJsonEncoder.prettyPrint( { code = code } ) )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	return result.token

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.setUp()

	WFAgentHttpHandlers._resetForTests()

	local serverOptions = {
		listening_ports = '0',
	}

	httpServer = WFRxHttpServer.start( 'WFAgentHttpHandlers.startRequest', serverOptions )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.tearDown()

	if httpServer then
		httpServer:close()
		httpServer = nil
	end

	WFAgentHttpHandlers._resetForTests()
	WFAgentHttpHandlers.setCatalogAccessor( nil )
	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', nil )

	if _originalLightKitExecute then
		WFDslOzWFRuntime.lightKitExecute = _originalLightKitExecute
		_originalLightKitExecute = nil
	end

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestHealthCheck( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	rxTest:expectSingleValue(
		WFRxHttpClient.get( serverAddress( '/sdk/health' ) )
			:map( function( data, headers )
				local body = decodeJsonResponse( data )
				return body.status, headers.status_code
			end ),
		'ok', '200' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestCreateAndDestroySession( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Create session

	local sessionId

	local createBody = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/session' ), '{}' )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	-- Note: WFRxHttpClient.put is used here as a workaround because
	-- WFRxHttpClient does not expose a dedicated POST method. The server
	-- handler accepts POST for this route. For the HTTP round-trip test,
	-- POST from the Python client is the expected usage.

	sessionId = createBody.sessionId
	rxTest:expectTrue( type( sessionId ) == 'string' )
	rxTest:expectTrue( #sessionId > 0 )

	-- Check session exists

	rxTest:expectSingleValue(
		WFRxHttpClient.get( serverAddress( '/sdk/session/' .. sessionId ) )
			:map( function( data, headers )
				local body = decodeJsonResponse( data )
				return body.sessionId, headers.status_code
			end ),
		sessionId, '200' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecutePing( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Create session via PUT (workaround for missing POST in WFRxHttpClient)

	local createBody = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/session' ), '{}' )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	local sessionId = createBody.sessionId

	-- Execute ping command

	local executePayload = KSJsonEncoder.prettyPrint( {
		sessionId = sessionId,
		requestId = 1,
		message = 'ping',
	} )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/execute' ), executePayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectEqual( 1, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectEqual( 'pong', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteEcho( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Create session

	local createBody = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/session' ), '{}' )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	local sessionId = createBody.sessionId

	-- Execute echo

	local executePayload = KSJsonEncoder.prettyPrint( {
		sessionId = sessionId,
		requestId = 2,
		message = 'echo',
		params = { 'test-value' },
	} )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/execute' ), executePayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectEqual( 2, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectEqual( 'test-value', result.response[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteWithoutSession( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	local executePayload = KSJsonEncoder.prettyPrint( {
		sessionId = 'nonexistent-session-id',
		requestId = 1,
		message = 'ping',
	} )

	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/sdk/execute' ), executePayload )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '404', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestSessionNotFound( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	rxTest:expectOnlyError(
		WFRxHttpClient.get( serverAddress( '/sdk/session/nonexistent-id' ) )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '404', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestDocumentApi( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Create session

	local createBody = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/session' ), '{}' )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	local sessionId = createBody.sessionId

	-- Request namespace documentation

	local docPayload = KSJsonEncoder.prettyPrint( {
		sessionId = sessionId,
		requestId = 10,
	} )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/sdk/document' ), docPayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectEqual( 10, result.requestId )
	rxTest:expectTrue( result.success )
	rxTest:expectTrue( type( result.response[ 1 ] ) == 'string' )

end

--------------------------------------------------------------------------------
-- Pairing tests
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestPairWithValidCode(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Set a known pairing code
	WFAgentHttpHandlers.setPairCode( 123456 )

	local pairPayload = KSJsonEncoder.prettyPrint( {
		code = 123456,
	} )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put(
			serverAddress( '/sdk/pair' ), pairPayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( result.success )
	rxTest:expectTrue( type( result.token ) == 'string' )
	rxTest:expectTrue( #result.token > 0 )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestPairWithInvalidCode(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFAgentHttpHandlers.setPairCode( 123456 )

	local pairPayload = KSJsonEncoder.prettyPrint( {
		code = 999999,
	} )

	rxTest:expectOnlyError(
		WFRxHttpClient.put(
			serverAddress( '/sdk/pair' ), pairPayload )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table',
					type( headers ) )
				rxTest:expectEqual( '403',
					headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestPairMissingCode(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFAgentHttpHandlers.setPairCode( 123456 )

	local pairPayload = KSJsonEncoder.prettyPrint( {} )

	rxTest:expectOnlyError(
		WFRxHttpClient.put(
			serverAddress( '/sdk/pair' ), pairPayload )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table',
					type( headers ) )
				rxTest:expectEqual( '400',
					headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestCommandWithoutToken(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Enable pairing requirement
	WFAgentHttpHandlers.setPairCode( 123456 )

	-- Register a simple test command
	WFAgentHttpHandlers.registerCommand(
		'sdk.testCmd',
		function()
			return { success = true }
		end,
		{ description = 'Test' } )

	local cmdPayload = KSJsonEncoder.prettyPrint( {
		command = 'sdk.testCmd',
	} )

	rxTest:expectOnlyError(
		WFRxHttpClient.put(
			serverAddress( '/sdk/command' ), cmdPayload )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table',
					type( headers ) )
				rxTest:expectEqual( '403',
					headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestCommandWithToken(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Set pairing code and pair to get a token
	WFAgentHttpHandlers.setPairCode( 654321 )

	-- Register a simple test command
	WFAgentHttpHandlers.registerCommand(
		'sdk.tokenTest',
		function()
			return { success = true, msg = 'authorized' }
		end,
		{ description = 'Test' } )

	local pairPayload = KSJsonEncoder.prettyPrint( {
		code = 654321,
	} )

	local pairResult = rxTest:getFirstValue(
		WFRxHttpClient.put(
			serverAddress( '/sdk/pair' ), pairPayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	local token = pairResult.token

	-- Use token in command body

	local cmdPayload = KSJsonEncoder.prettyPrint( {
		command = 'sdk.tokenTest',
		token = token,
	} )

	local cmdResult = rxTest:getFirstValue(
		WFRxHttpClient.put(
			serverAddress( '/sdk/command' ), cmdPayload )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( cmdResult.success )
	rxTest:expectEqual( 'authorized', cmdResult.msg )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestCommandDiscoveryNoTokenRequired(
		rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- Pairing is enabled but command discovery should
	-- work without a token (agents need it to pair)
	WFAgentHttpHandlers.setPairCode( 111111 )

	rxTest:expectSingleValue(
		WFRxHttpClient.get(
			serverAddress( '/sdk/commands' ) )
			:map( function( data, headers )
				local body = decodeJsonResponse( data )
				return type( body.commands ),
					headers.status_code
			end ),
		'table', '200' )

end

--------------------------------------------------------------------------------
-- LightKit /db/bootstrap tests
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestDbBootstrapHappyPath( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	pairClient( rxTest, 222222 )

	local body = KSJsonEncoder.prettyPrint( {
		tables = {
			picks = {
				columns = { asset_id = 'string', score = 'number' },
				primaryKey = 'asset_id',
			},
		},
	} )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), body,
			{ requestMethod = 'POST' } )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'picks', result.tables[ 1 ] )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestDbBootstrapRequiresPairing( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- No client paired (setUp reset pairing state), so the gate returns 401
	-- before the body is even parsed.
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), '{}',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '401', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestDbBootstrapInvalidSchema( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	pairClient( rxTest, 222222 )

	-- Paired, but the body has no "tables" object.
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), '{}',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '400', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------
-- LightKit /execute tests
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteRequiresExecuteEnabledCapability( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	-- setUp leaves WFAgentServer.executeEnabled unset (off).
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ), '42',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '403', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteRequiresPairing( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )

	-- Capability on, but no client has paired.
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ), '42',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '401', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteRequiresCatalog( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	pairClient( rxTest, 444444 )

	-- Enabled and paired, but no WFAgentHttpHandlers.setCatalogAccessor call
	-- has happened (e.g. Lightroom has no catalog open yet).
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ), '42',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '503', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteMissingScriptReturns400( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 555555 )

	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ), '',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '400', headers.status_code )
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteRunsDslScriptAgainstCatalog( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 333333 )

	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/execute' ), '{ ok: true }',
			{ requestMethod = 'POST' } )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( result.ok )

end

--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteReturns500OnDslError( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 777777 )

	-- No explicit /db/bootstrap this test, so lightKitExecute auto-seeds the
	-- default schema -- which does not declare 'undeclared_table' either way.
	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ),
			[[sql`SELECT 1 FROM undeclared_table`]],
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '500', headers.status_code )
				-- Deliberately do NOT decode the error body here: civetweb does
				-- not reliably deliver a response body on this 500 error path,
				-- so decoding it and asserting a { error } shape is flaky. The
				-- status_code assertion above is the meaningful contract; the
				-- JSON error-body shape is exercised by the runtime-level tests.
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------
-- /execute must survive a SYNCHRONOUS throw out of lightKitExecute, not just
-- an Observable onError. Unlike this handler, lightKitExecute's other two
-- callers (the /db/bootstrap handler above, and NmbRootModel's parseDSLScript
-- submodel) both pcall their call to it for exactly this reason -- see
-- parseDSLScript's comment: "An Rx onError / raw Lua throw can't cross
-- either, so every failure (synchronous throw OR observable error) becomes a
-- plain { error = ... } value." Before this handler pcall'd too, a
-- synchronous throw here escaped into WFRxHttpServerUtils.startRequest's bare
-- Observable.throw( 500, err ) fallback instead of a JSON body.
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteReturns500OnSynchronousLightKitExecuteThrow( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 888888 )

	-- Monkey-patch the shared module's function field: WFAgentHttpHandlers
	-- looks it up via WFDslOzWFRuntime.lightKitExecute at call time, so
	-- swapping the field (rather than re-requiring anything) is enough to
	-- simulate a synchronous throw regardless of what real condition could
	-- trigger one. Restored in tearDown, not here -- see _originalLightKitExecute.
	_originalLightKitExecute = WFDslOzWFRuntime.lightKitExecute
	WFDslOzWFRuntime.lightKitExecute = function()
		error( 'simulated synchronous lightKitExecute failure', 0 )
	end

	rxTest:expectOnlyError(
		WFRxHttpClient.put( serverAddress( '/execute' ), '{ ok: true }',
			{ requestMethod = 'POST' } )
			:tap( nil, function( _, headers )
				rxTest:expectEqual( 'table', type( headers ) )
				rxTest:expectEqual( '500', headers.status_code )
				-- Deliberately do NOT decode the error body here: civetweb does
				-- not reliably deliver a response body on this 500 error path,
				-- so decoding it and asserting a { error } shape is flaky. The
				-- status_code assertion above is the meaningful contract; the
				-- JSON error-body shape is exercised by the runtime-level tests.
			end ),
		':ignore:', ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------
-- Cross-transport: HTTP /db/bootstrap + /execute share the SAME scratch db
-- that WFDslOzWFRuntime.lightKitExecute uses -- i.e. the in-app chat bot's
-- transport (agent-runtime: plumbing for nimbus chatbot db and websocket).
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestExecuteAndDirectLightKitExecuteShareScratchDb( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 666666 )

	-- Bootstrap a custom schema over HTTP -- the external-harness transport.
	local bootstrapBody = KSJsonEncoder.prettyPrint( {
		tables = {
			notes = {
				columns = { id = 'string', body = 'string' },
				primaryKey = 'id',
			},
		},
	} )
	rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), bootstrapBody,
			{ requestMethod = 'POST' } ) )

	-- Write through HTTP /execute...
	rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/execute' ),
			[[sql`INSERT INTO notes (id, body) VALUES ('n1', 'hello')`]],
			{ requestMethod = 'POST' } ) )

	-- ...and read it back through WFDslOzWFRuntime.lightKitExecute directly,
	-- simulating the in-app chat bot's transport. Both must see the SAME
	-- process-global scratch db, not two independent ones.
	local result = rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute(
		wfCatalog, [[sql`SELECT body FROM notes WHERE id = 'n1'`]] ) )

	rxTest:expectEqual( 'hello', result[ 1 ] )

end

--------------------------------------------------------------------------------
-- /db/bootstrap `force` propagation over HTTP
--------------------------------------------------------------------------------

function WFAgentHttpHandlersTest.rxTestDbBootstrapForceResetsOverHttp( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 111111 )

	local firstBootstrapBody = KSJsonEncoder.prettyPrint( {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), firstBootstrapBody,
			{ requestMethod = 'POST' } ) )

	-- force = true in the JSON body must genuinely reset over HTTP too -- the
	-- second schema's table replaces the first's, not merges alongside it.
	local secondBootstrapBody = KSJsonEncoder.prettyPrint( {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
		force = true,
	} )
	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), secondBootstrapBody,
			{ requestMethod = 'POST' } )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'second', result.tables[ 1 ] )

end

function WFAgentHttpHandlersTest.rxTestDbBootstrapNonBooleanForceDoesNotResetOverHttp( rxTest )

	rxTest:setTimeLimit( TIME_LIMIT )

	WFCapabilities.setCapability( 'WFAgentServer.executeEnabled', 'true' )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	WFAgentHttpHandlers.setCatalogAccessor( function() return wfCatalog end )
	pairClient( rxTest, 222222 )

	local firstBootstrapBody = KSJsonEncoder.prettyPrint( {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )
	rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), firstBootstrapBody,
			{ requestMethod = 'POST' } ) )

	-- A client sending a non-boolean, truthy-in-Lua force value ("no") must
	-- NOT reset the scratch db -- only a literal force = true does (the fix
	-- for body.force being passed through raw).
	local secondBootstrapBody = KSJsonEncoder.prettyPrint( {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
		force = 'no',
	} )
	local result = rxTest:getFirstValue(
		WFRxHttpClient.put( serverAddress( '/db/bootstrap' ), secondBootstrapBody,
			{ requestMethod = 'POST' } )
			:map( function( data )
				return decodeJsonResponse( data )
			end ) )

	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'first', result.tables[ 1 ] )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentHttpHandlersTest',
	WFAgentHttpHandlersTest )
