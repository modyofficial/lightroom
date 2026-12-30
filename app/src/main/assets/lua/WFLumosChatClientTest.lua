--[[----------------------------------------------------------------------------

WFLumosChatClientTest.lua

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

----------------------------------------------------------------------------]]--

local WFRxTestCase = require 'WFRxTestCase'
local WFLumosChatClient = require 'WFLumosChatClient'
local WFLumosProtocol = require 'WFLumosProtocol'
local WFLumosUtils = require 'WFLumosUtils'

local C = WFLumosProtocol.ChunkType
local WFLumosChatClientTest = {}

-- A scripted transport: `scripts` is a list (one per turn) of { lines=..., status= }.
-- Returns the transport fn plus a `sent` log of { url, headers, body }.
local function scriptedTransport( scripts )
	local turn = 0
	local sent = {}
	local function transport( url, body, headers, onChunk, onComplete )
		turn = turn + 1
		sent[ #sent + 1 ] = { url = url, body = body, headers = headers }
		local script = scripts[ turn ] or { lines = {}, status = 200 }
		for _, line in ipairs( script.lines ) do
			onChunk( line )
		end
		onComplete( script.status or 200, script.err )
	end
	return transport, sent
end

local function collect( observable )
	local chunks, errored, completed = {}, nil, false
	observable:subscribe(
		function( c ) chunks[ #chunks + 1 ] = c end,
		function( e ) errored = e end,
		function() completed = true end )
	return chunks, errored, completed
end

local function jsonLine( tbl )
	local KSJsonEncoder = require 'KSJsonEncoder'
	return KSJsonEncoder.prettyPrint( tbl, { empty_table_as_array = true } )
end

local function newClient( transport, overrides )
	local opts = {
		transport      = transport,
		tokenProvider  = function() return 'TOKEN', nil end,
		dslExecutor    = function( _, onSuccess ) onSuccess( { ok = true } ) end,
		env            = WFLumosUtils.Env.PROD,
		apiKeyProvider = function() return 'APIKEY' end,
		agentName      = 'captioner',
		owner          = 'owner1',
		uuidGen        = function() return 'UUID' end,
	}
	for k, v in pairs( overrides or {} ) do opts[ k ] = v end
	return WFLumosChatClient.new( opts )
end

function WFLumosChatClientTest.rxTestHappyPathSingleTurn()
	local transport, sent = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_thought_message', agentId = 'captioner',
			content = { text = 'hm' } } ),
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'final' } } ),
	} } } )
	local client = newClient( transport )
	local chunks, err, completed = collect( client:sendPrompt( 'hi' ) )
	assert( err == nil and completed == true )
	assert( chunks[ 1 ].type == C.THOUGHT and chunks[ 1 ].text == 'hm' )
	assert( chunks[ 2 ].type == C.RESULT and chunks[ 2 ].text == 'final' )
	assert( sent[ 1 ].url:find( 'session_id=UUID', 1, true ) )
	assert( sent[ 1 ].url:find( 'turn_id=UUID', 1, true ) )
	assert( sent[ 1 ].url:find( 'format=jsonl', 1, true ) )
	assert( sent[ 1 ].url:find( 'owner=owner1', 1, true ) )
	assert( sent[ 1 ].url:find( '/skilled/captioner', 1, true ) )
end

function WFLumosChatClientTest.rxTestToolCallLoop()
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'albums' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local executed = {}
	local client = newClient( transport, {
		dslExecutor = function( script, onSuccess )
			executed[ #executed + 1 ] = script
			onSuccess( { rows = 1 } )
		end,
	} )
	local chunks, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( executed[ 1 ] == 'albums', 'dslExecutor called with script' )
	assert( #sent == 2, 'a continuation turn was POSTed' )
	assert( sent[ 2 ].body:find( 'toolcall_result', 1, true ) )
	assert( sent[ 2 ].body:find( 'approve', 1, true ) )
	assert( chunks[ #chunks ].type == C.RESULT )
end

function WFLumosChatClientTest.rxTestToolCallTableResultSentAsStructured()
	-- A DSL result that decodes to a table must be sent as a 'structured' item
	-- with no 'name' field -- the old wire shape (name = 'structured_result')
	-- is gone.
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'albums' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local client = newClient( transport, {
		dslExecutor = function( _, onSuccess ) onSuccess( { rows = 1 } ) end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( sent[ 2 ].body:find( 'structured', 1, true ),
		'table result sent as structured' )
	assert( not sent[ 2 ].body:find( 'structured_result', 1, true )
			and not sent[ 2 ].body:find( 'text_result', 1, true ),
		'legacy name field must be gone' )
end

function WFLumosChatClientTest.rxTestToolCallScalarResultSentAsText()
	-- A DSL result that decodes to a scalar (not a table) must be sent as a
	-- 'text' item -- the server rejects a scalar in a 'structured' item.
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'albums | single | .name' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local client = newClient( transport, {
		dslExecutor = function( _, onSuccess ) onSuccess( 'MyAlbum' ) end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( sent[ 2 ].body:find( 'MyAlbum', 1, true ), 'scalar value present' )
	assert( not sent[ 2 ].body:find( 'structured', 1, true ),
		'scalar result must not be sent as structured' )
end

function WFLumosChatClientTest.rxTestToolCallNilResultSentAsEmptyText()
	-- A nil DSL result (a valid, documented result per the module header) must
	-- be sent as an empty text item, not the literal string "nil" that
	-- tostring(nil) would otherwise produce.
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'albums | where false' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local client = newClient( transport, {
		dslExecutor = function( _, onSuccess ) onSuccess( nil ) end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( not sent[ 2 ].body:find( 'nil', 1, true ),
		'a nil result must not be sent as the literal text "nil"' )
end

function WFLumosChatClientTest.rxTestToolReject()
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'write x' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'ok' } } ) } },
	} )
	local client = newClient( transport, {
		dslExecutor = function( _, _, onError )
			onError( 'script failed' )
		end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( sent[ 2 ].body:find( 'reject', 1, true ) )
	assert( sent[ 2 ].body:find( 'script failed', 1, true ) )
end

function WFLumosChatClientTest.rxTestAllResultChunksEmitted()
	-- Any RESULT chunk ends the turn; all RESULT chunks emitted in the same
	-- turn are still forwarded to the consumer before completion.
	local transport = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_result_message', agentId = 'helper',
			content = { text = 'sub' } } ),
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'main' } } ),
	} } } )
	local chunks, _, completed = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( completed == true )
	assert( #chunks == 2, 'both result chunks must be emitted' )
	assert( chunks[ 1 ].text == 'sub' )
	assert( chunks[ 2 ].text == 'main' )
end

function WFLumosChatClientTest.rxTestCancelTurnStopReasonEndsTurnWithoutContinuation()
	-- A cancel_turn stopReason ends the turn immediately: no continuation turn
	-- is POSTed even though a client tool call was also emitted in the same
	-- turn. The terminal message carries no text, but toChunk still surfaces
	-- it (since it carries a stopReason), so the consumer sees the cancel_turn
	-- RESULT chunk rather than just having the turn silently end.
	local transport, sent = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_client_tool_call_request', agentId = 'captioner',
			content = { request = {
				id = 'c1', action = { dsl_script = 'albums' } } } } ),
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			stopReason = 'cancel_turn', content = { text = '' } } ),
	} } } )
	local executed = {}
	local client = newClient( transport, {
		dslExecutor = function( script, onSuccess )
			executed[ #executed + 1 ] = script
			onSuccess( { rows = 1 } )
		end,
	} )
	local chunks, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil, 'cancel_turn must not error the observable' )
	assert( completed == true, 'cancel_turn must complete the observable' )
	assert( #executed == 0, 'a pending tool call must not run once cancelled' )
	assert( #sent == 1, 'no continuation turn is POSTed after cancel_turn' )
	assert( #chunks == 2, 'the client tool call and the cancel_turn result chunk are both emitted' )
	assert( chunks[ 1 ].type == C.CLIENT_TOOL_CALL )
	assert( chunks[ 2 ].type == C.RESULT and chunks[ 2 ].stopReason == 'cancel_turn',
		'the empty-text cancel_turn result still surfaces with its stopReason' )
end

function WFLumosChatClientTest.rxTestServerErrorErrorsObservable()
	local transport = scriptedTransport( { { lines = {
		jsonLine( { type = 'error_message', agentId = 'captioner',
			content = { error_type = 'Boom', error_message = 'bad' } } ),
	} } } )
	local chunks, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( chunks[ 1 ].type == C.ERROR )
	assert( err ~= nil, 'observable errors after error chunk' )
end

function WFLumosChatClientTest.rxTestUnknownTypeErrors()
	local transport = scriptedTransport( { { lines = {
		jsonLine( { type = 'totally_unknown', agentId = 'a', content = {} } ),
	} } } )
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( err ~= nil, 'strict validation errors the turn' )
end

function WFLumosChatClientTest.rxTestLifebeatWithTextEmitted()
	local transport = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_lifebeat_message', agentId = 'captioner',
			content = { text = 'ping' } } ),
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ),
	} } } )
	local chunks = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( #chunks == 2, 'lifebeat with text and result both emitted' )
	assert( chunks[ 1 ].type == C.LIFEBEAT and chunks[ 1 ].text == 'ping' )
	assert( chunks[ 2 ].type == C.RESULT and chunks[ 2 ].text == 'done' )
end

function WFLumosChatClientTest.rxTestMalformedJsonDropped()
	-- A brace-balanced fragment that fails JSON decoding is logged + dropped,
	-- not errored. This turn has only that line and no result, so the stream
	-- simply completes with no chunks and no error.
	local logged
	local transport = scriptedTransport( { { lines = { '{this is not json}' } } } )
	local chunks, err, completed = collect( newClient( transport, {
		logger = function( level, message )
			logged = { level = level, message = message }
		end,
	} ):sendPrompt( 'x' ) )
	assert( err == nil, 'malformed line must not error the observable' )
	assert( completed == true, 'stream completes' )
	assert( #chunks == 0, 'malformed line produced no chunk' )
	assert( logged and logged.level == 'warn', 'malformed line is logged' )
end

function WFLumosChatClientTest.rxTestSplitLineBuffering()
	local full = jsonLine( { type = 'ai_result_message', agentId = 'captioner',
		content = { text = 'whole' } } )
	local mid = math.floor( #full / 2 )
	local transport = scriptedTransport( {
		{ lines = { full:sub( 1, mid ), full:sub( mid + 1 ) } } } )
	local chunks = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( #chunks == 1 and chunks[ 1 ].text == 'whole' )
end

function WFLumosChatClientTest.rxTestTurnCapErrors()
	-- transport that always asks for another client tool call, never a result
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = { url, body, headers }
		onChunk( jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c', action = { dsl_script = 'loop' } } } } ) )
		onComplete( 200, nil )
	end
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( err ~= nil and tostring( err ):find( 'exceeded', 1, true ),
		'turn cap must error the observable' )
end

function WFLumosChatClientTest.rxTestTransportFailureErrors()
	local transport = scriptedTransport( { { lines = {}, status = 500 } } )
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( err ~= nil, 'http 500 errors the observable' )
end

function WFLumosChatClientTest.rxTestResponseHeadErrorFailsEarly()
	-- A 4xx delivered through onResponse fails the turn before the body is
	-- processed: any later chunk is dropped and onComplete becomes a no-op, so
	-- the observable errors exactly once and never completes.
	local function transport( url, body, headers, onChunk, onComplete, onResponse )
		local _ = { url, body, headers }
		onResponse( 403 )
		onChunk( jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'late' } } ) )
		onComplete( 403, nil )
	end
	local chunks, err, completed = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( err ~= nil and tostring( err ):find( '403', 1, true ),
		'response head 4xx errors the observable' )
	assert( #chunks == 0, 'no body chunk emitted after early failure' )
	assert( completed == false, 'errored turn does not also complete' )
end

function WFLumosChatClientTest.rxTestHttpErrorBodySurfacedInMessage()
	-- On a 4xx, the response body (delivered via onChunk after onResponse) is
	-- captured as the error detail rather than parsed as NDJSON, and surfaced
	-- in the final error message.
	local function transport( url, body, headers, onChunk, onComplete, onResponse )
		local _ = { url, body, headers }
		onResponse( 400 )
		onChunk( '{"error":' )
		onChunk( '"invalid request: missing field foo"}' )
		onComplete( 400, nil )
	end
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( err ~= nil, 'must error' )
	local message = tostring( err )
	assert( message:find( 'HTTP 400', 1, true ), 'status present' )
	assert( message:find( 'missing field foo', 1, true ),
		'server error body detail present in the surfaced error' )
end

function WFLumosChatClientTest.rxTestHttpErrorBodyTruncatedAt256()
	local longBody = string.rep( 'x', 300 )
	local function transport( url, body, headers, onChunk, onComplete, onResponse )
		local _ = { url, body, headers }
		onResponse( 500 )
		onChunk( longBody )
		onComplete( 500, nil )
	end
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	local message = tostring( err )
	assert( message:find( string.rep( 'x', 256 ) .. '...', 1, true ),
		'body longer than 256 chars is truncated with an ellipsis' )
	assert( not message:find( string.rep( 'x', 257 ), 1, true ),
		'truncated body must not include the 257th character' )
end

function WFLumosChatClientTest.rxTestHttpErrorEmptyBodyFallsBackToPlainStatus()
	local function transport( url, body, headers, onChunk, onComplete, onResponse )
		local _ = { url, body, headers, onChunk }
		onResponse( 503 )
		onComplete( 503, nil )
	end
	local _, err = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( tostring( err ) == 'HTTP 503',
		'empty error body falls back to a plain HTTP status message' )
end

function WFLumosChatClientTest.rxTestNoTokenNoTransport()
	local called = false
	local client = newClient(
		function() called = true end,
		{ tokenProvider = function() return nil, 'no token' end } )
	local _, err = collect( client:sendPrompt( 'x' ) )
	assert( err ~= nil and called == false, 'no token -> error, no transport' )
end

function WFLumosChatClientTest.rxTestResetSessionNewId()
	local ids = { 's1', 's2' }
	local i = 0
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'a' } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'b' } } ) } },
	} )
	local client = newClient( transport,
		{ uuidGen = function() i = i + 1; return ids[ i ] or ('id' .. i) end } )
	collect( client:sendPrompt( 'one' ) )
	client:resetSession()
	collect( client:sendPrompt( 'two' ) )
	local s1 = sent[ 1 ].url:match( 'session_id=([^&]+)' )
	local s2 = sent[ 2 ].url:match( 'session_id=([^&]+)' )
	assert( s1 and s2 and s1 ~= s2, 'resetSession yields a new session_id' )
end

function WFLumosChatClientTest.rxTestConcurrentToolCallsFanIn()
	-- A single turn produces two client tool-calls; both must execute and both
	-- results must appear in the continuation turn body.
	local transport, sent = scriptedTransport( {
		{ lines = {
			jsonLine( { type = 'ai_client_tool_call_request', agentId = 'captioner',
				content = { request = {
					id = 'c1', action = { dsl_script = 'albums' } } } } ),
			jsonLine( { type = 'ai_client_tool_call_request', agentId = 'captioner',
				content = { request = {
					id = 'c2', action = { dsl_script = 'people' } } } } ),
		} },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local executed = {}
	local client = newClient( transport, {
		dslExecutor = function( script, onSuccess )
			executed[ #executed + 1 ] = script
			onSuccess( { rows = 1 } )
		end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( #executed == 2, 'both tool calls executed' )
	assert( #sent == 2, 'one continuation turn for both results' )
	-- Both call ids must be present in the continuation body.
	assert( sent[ 2 ].body:find( 'c1', 1, true ), 'c1 result present' )
	assert( sent[ 2 ].body:find( 'c2', 1, true ), 'c2 result present' )
end

function WFLumosChatClientTest.rxTestToolCallSyncThrowRejects()
	-- An executor that throws synchronously is routed into the reject path.
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'boom' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local client = newClient( transport, {
		dslExecutor = function() error( 'kaboom' ) end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( sent[ 2 ].body:find( 'reject', 1, true ), 'sync throw -> reject' )
end

function WFLumosChatClientTest.rxTestDisposeMidStream()
	-- Disposing during the stream stops further chunk processing and the
	-- observable neither completes nor errors after dispose.
	local client
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = { url, body, headers }
		-- Terminate the first line with a newline so it is processed (emitted)
		-- immediately rather than held back as an incomplete remainder.
		onChunk( jsonLine( { type = 'ai_thought_message', agentId = 'captioner',
			content = { text = 'first' } } ) .. '\n' )
		client:dispose()
		onChunk( jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'late' } } ) .. '\n' )
		onComplete( 200, nil )
	end
	client = newClient( transport )
	local chunks, err, completed = collect( client:sendPrompt( 'x' ) )
	assert( #chunks == 1 and chunks[ 1 ].text == 'first',
		'no chunks emitted after dispose' )
	assert( err == nil, 'dispose does not error the observable' )
	assert( completed == false, 'dispose does not complete the observable' )
end

function WFLumosChatClientTest.rxTestCustomDomainInUrl()
	local transport, sent = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ),
	} } } )
	local client = newClient( transport, { domain = 'myDomain' } )
	collect( client:sendPrompt( 'x' ) )
	assert( sent[ 1 ].url:find( '/agents/myDomain/skilled/', 1, true ),
		'custom domain appears in url' )
end

function WFLumosChatClientTest.rxTestStageEnvInUrl()
	local transport, sent = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ),
	} } } )
	local client = newClient( transport, { env = WFLumosUtils.Env.STAGE } )
	collect( client:sendPrompt( 'x' ) )
	assert( sent[ 1 ].url:find( 'https://photos-stage.adobe.io/', 1, true ),
		'stage env appears in url' )
end

function WFLumosChatClientTest.rxTestSetAgentNameResetsSession()
	local i = 0
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'a', content = { text = 'a' } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'b', content = { text = 'b' } } ) } },
	} )
	local client = newClient( transport,
		{ uuidGen = function() i = i + 1; return 's' .. i end } )
	collect( client:sendPrompt( 'one' ) )
	client:setAgentName( 'newAgent' )
	collect( client:sendPrompt( 'two' ) )
	local s1 = sent[ 1 ].url:match( 'session_id=([^&]+)' )
	local s2 = sent[ 2 ].url:match( 'session_id=([^&]+)' )
	assert( s1 and s2 and s1 ~= s2, 'setAgentName yields a new session_id' )
	assert( sent[ 2 ].url:find( '/skilled/newAgent', 1, true ),
		'setAgentName updates the agent in the url' )
end

function WFLumosChatClientTest.rxTestSplitBufferConcatenatedObjects()
	-- Two JSON objects concatenated with no newline in a single chunk must both
	-- be parsed via the '}{' fallback.
	local first = jsonLine( { type = 'ai_thought_message', agentId = 'captioner',
		content = { text = 'one' } } )
	local second = jsonLine( { type = 'ai_result_message', agentId = 'captioner',
		content = { text = 'two' } } )
	local transport = scriptedTransport( {
		{ lines = { first .. second } } } )
	local chunks = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( #chunks == 2, 'both concatenated objects parsed' )
	assert( chunks[ 1 ].type == C.THOUGHT and chunks[ 1 ].text == 'one' )
	assert( chunks[ 2 ].type == C.RESULT and chunks[ 2 ].text == 'two' )
end

function WFLumosChatClientTest.rxTestBraceInsideStringNotSplit()
	-- A '}{' (and a '}' and newline) inside a JSON string value must not split the
	-- message: the whole object is delivered as a single chunk with its text
	-- intact. Two such objects are concatenated to also exercise object splitting
	-- happening only at real object boundaries.
	local first = jsonLine( { type = 'ai_thought_message', agentId = 'captioner',
		content = { text = 'use }{ and } here' } } )
	local second = jsonLine( { type = 'ai_result_message', agentId = 'captioner',
		content = { text = 'done' } } )
	local transport = scriptedTransport( { { lines = { first .. second } } } )
	local chunks = collect( newClient( transport ):sendPrompt( 'x' ) )
	assert( #chunks == 2, 'brace inside string did not split the object' )
	assert( chunks[ 1 ].type == C.THOUGHT
		and chunks[ 1 ].text == 'use }{ and } here', 'text preserved verbatim' )
	assert( chunks[ 2 ].type == C.RESULT and chunks[ 2 ].text == 'done' )
end

function WFLumosChatClientTest.rxTestCancelSendsCancelRequest()
	-- While a turn is in flight, cancel() must POST to the cancel_turn endpoint
	-- (note: not under /skilled/) carrying the turn's session_id + turn_id and
	-- an Authorization header.
	local client
	local cancelSent
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = body
		if url:find( '/cancel_turn', 1, true ) then
			cancelSent = { url = url, headers = headers }
			onComplete( 202, nil )
			return
		end
		client:cancel()
		onChunk( jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ) )
		onComplete( 200, nil )
	end
	client = newClient( transport )
	collect( client:sendPrompt( 'x' ) )
	assert( cancelSent ~= nil, 'cancel() must invoke the transport' )
	assert( cancelSent.url:find( '/agents/organize/captioner/cancel_turn', 1, true ),
		'cancel url is not under /skilled/' )
	assert( cancelSent.url:find( 'session_id=UUID', 1, true ) )
	assert( cancelSent.url:find( 'turn_id=UUID', 1, true ) )
	local hasAuth = false
	for _, h in ipairs( cancelSent.headers ) do
		if h.field == 'Authorization' and h.value == 'Bearer TOKEN' then
			hasAuth = true
		end
	end
	assert( hasAuth, 'cancel request carries the bearer token' )
end

function WFLumosChatClientTest.rxTestCancelLogsWarningOnFailure()
	-- cancel() is fire-and-forget from the caller's perspective (no
	-- onError/onCompleted observes it), so a failure of the cancel_turn
	-- request itself must at least be logged rather than silently dropped.
	local client
	local logged
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = { body, headers, onChunk }
		if url:find( '/cancel_turn', 1, true ) then
			onComplete( 500, nil )
			return
		end
		client:cancel()
		onComplete( 200, nil )
	end
	client = newClient( transport, {
		logger = function( level, message )
			logged = { level = level, message = message }
		end,
	} )
	collect( client:sendPrompt( 'x' ) )
	assert( logged ~= nil, 'cancel() failure must be logged' )
	assert( logged.level == 'warn', 'logged at warn level' )
	assert( logged.message:find( '500', 1, true ),
		'logged message includes the failure status' )
end

function WFLumosChatClientTest.rxTestCancelNoOpWithoutActiveTurn()
	-- Before any turn starts, and again after a turn completes without a
	-- continuation (which clears _currentTurnId), cancel() must not touch the
	-- transport.
	local transport, sent = scriptedTransport( { { lines = {
		jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ),
	} } } )
	local client = newClient( transport )
	client:cancel()
	assert( #sent == 0, 'cancel() before any turn must not call transport' )
	collect( client:sendPrompt( 'x' ) )
	local sentAfterTurn = #sent
	client:cancel()
	assert( #sent == sentAfterTurn,
		'cancel() after turn completion must not call transport again' )
end

function WFLumosChatClientTest.rxTestCancelNoOpWhenDisposed()
	-- Even with a turn genuinely in flight (_currentTurnId set), a disposed
	-- client's cancel() must still no-op.
	local client
	local cancelCalled = false
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = { body, headers, onChunk }
		if url:find( '/cancel_turn', 1, true ) then
			cancelCalled = true
			onComplete( 202, nil )
			return
		end
		client:dispose()
		client:cancel()
		onComplete( 200, nil )
	end
	client = newClient( transport )
	collect( client:sendPrompt( 'x' ) )
	assert( cancelCalled == false, 'cancel() after dispose must not call transport' )
end

function WFLumosChatClientTest.rxTestCancelNoOpWithoutToken()
	-- cancel() must not call transport if tokenProvider yields no token at the
	-- moment cancel() runs, even with a turn in flight (tokenProvider is called
	-- again per cancel(), independently of the turn's own token check).
	local client
	local cancelCalled = false
	local tokenAvailable = true
	local function transport( url, body, headers, onChunk, onComplete )
		local _ = { body, headers }
		if url:find( '/cancel_turn', 1, true ) then
			cancelCalled = true
			onComplete( 202, nil )
			return
		end
		tokenAvailable = false
		client:cancel()
		onChunk( jsonLine( { type = 'ai_result_message', agentId = 'captioner',
			content = { text = 'done' } } ) )
		onComplete( 200, nil )
	end
	client = newClient( transport, {
		tokenProvider = function()
			if tokenAvailable then return 'TOKEN', nil end
			return nil, 'no token'
		end,
	} )
	collect( client:sendPrompt( 'x' ) )
	assert( cancelCalled == false,
		'cancel() must not call transport when tokenProvider yields no token' )
end

function WFLumosChatClientTest.rxTestTurnIdReusedAcrossResume()
	-- One turn id must span the whole exchange: the prompt POST and the
	-- tool-result resume POST share it (so the server buckets the turn's tokens
	-- under a single turn_id). A counting uuidGen makes reuse observable.
	local i = 0
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_client_tool_call_request',
			agentId = 'captioner', content = { request = {
				id = 'c1', action = { dsl_script = 'albums' } } } } ) } },
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'done' } } ) } },
	} )
	local client = newClient( transport, {
		uuidGen = function() i = i + 1; return 'id' .. i end,
		dslExecutor = function( _, onSuccess ) onSuccess( { rows = 1 } ) end,
	} )
	local _, err, completed = collect( client:sendPrompt( 'go' ) )
	assert( err == nil and completed == true )
	assert( #sent == 2, 'a resume POST was sent' )
	local turn1 = sent[ 1 ].url:match( 'turn_id=([^&]+)' )
	local turn2 = sent[ 2 ].url:match( 'turn_id=([^&]+)' )
	assert( turn1 and turn2 and turn1 == turn2,
		'the resume POST reuses the prompt turn_id' )
	assert( sent[ 2 ].body:find( 'toolcall_result', 1, true ) ~= nil,
		'the resume POST body carries the tool-call result payload' )
	local session1 = sent[ 1 ].url:match( 'session_id=([^&]+)' )
	assert( session1 and session1 ~= turn1, 'session and turn ids are distinct' )
end

function WFLumosChatClientTest.rxTestSessionAndTurnIdAccessors()
	local transport, sent = scriptedTransport( {
		{ lines = { jsonLine( { type = 'ai_result_message',
			agentId = 'captioner', content = { text = 'a' } } ) } },
	} )
	local client = newClient( transport,
		{ uuidGen = function() return 'FIXED' end } )
	-- Session id is available up front; no turn is in flight yet.
	assert( client:getSessionId() == 'FIXED', 'getSessionId returns the session id' )
	assert( client:getCurrentTurnId() == nil, 'no turn in flight yet' )
	collect( client:sendPrompt( 'go' ) )
	-- The accessor matches the session id used on the wire, and the turn id is
	-- cleared once the turn completes.
	assert( sent[ 1 ].url:match( 'session_id=([^&]+)' ) == client:getSessionId(),
		'accessor matches wire session id' )
	assert( client:getCurrentTurnId() == nil, 'turn id cleared after completion' )
end

return WFRxTestCase.wrapSuite( 'WFLumosChatClientTest', WFLumosChatClientTest )
