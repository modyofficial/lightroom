--[[----------------------------------------------------------------------------

WFLumosChatClient.lua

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

--[[
	Streaming chat runtime for the Lightroom cloud Skilled-Agents service.
	
	Drives a single conversation: it POSTs a prompt, parses the NDJSON response
	stream (via WFLumosProtocol) into an Observable of Chunks, and runs the
	multi-turn client tool-call loop. When the agent asks the client to run a
	DSL script (a CLIENT_TOOL_CALL), the client executes it locally via the
	injected dslExecutor and POSTs the results back as the next turn, repeating
	until a RESULT is received (or MAX_TURNS is hit).
	
	This module is platform-agnostic: it has no HTTP, IMS, or DSL dependency
	of its own. All host concerns are injected through new(opts):
		transport( url, bodyStr, headers, onChunk, onComplete, onResponse )
			Performs the streaming POST. Calls onResponse( httpStatus, headers )
			once with the response head as soon as it arrives, before the first
			onChunk; this client uses it to fail the turn early on a 4xx/5xx
			rather than buffering and parsing the error body as NDJSON. Then
			calls onChunk( data ) zero or more times with response-body
			fragments (need not be line-aligned; splitBuffer reassembles objects
			by brace depth), and finally calls onComplete( httpStatus,
			errorMessage ) exactly once. onResponse is optional from the
			transport's side; a transport that omits it still works.
		tokenProvider() -> token, err
			Supplies the IMS bearer token.
		apiKeyProvider() -> apiKey
			Returns the X-Api-Key value. Called per turn so a rotated key is
			picked up without recreating the client.
		dslExecutor( script, onSuccess, onError )
			Runs a client tool-call DSL script. Calls onSuccess( result ) or
			onError( err ) when execution finishes (may be async).
			'result' becomes the content of the tool-call result POSTed back to
			the server, so it must be a value that KSJsonEncoder can encode
			(table, string, number, boolean, or nil). A table result is sent as a
			'structured' item; a scalar result (string/number/boolean) is sent
			as a 'text' item, because the server rejects a scalar (notably a
			string) in a 'structured' item; nil is sent as an empty 'text' item.
			When wrapping WFDslOzRuntime:execute(),
			collect all emitted rows into a table and pass that table:
			    runtime:execute( script ):subscribe(
			        function( v ) rows[ #rows + 1 ] = v end,
			        function( e ) onError( e ) end,
			        function() onSuccess( rows ) end )
			Security: the script string arrives from the server over TLS and is
			passed verbatim to this callback. The host is responsible for
			sandboxing execution; this module applies no further validation.
		clientContextProvider() -> context   (optional)
			Resolves the selection/client context. May yield; it is therefore
			called eagerly in sendPrompt, never inside the Rx subscribe path.

	Other opts: env (WFLumosUtils.Env prod/stage), agentName, owner,
	uuidGen, logger.

	A session id is generated per client and rotated by resetSession() / setAgentName();
	a fresh turn id is generated per sendPrompt exchange and reused across all of
	its round-trips (the prompt POST and every tool-result resume POST).
]]

local Rx = require 'Rx'
local KSJsonDecoder = require 'KSJsonDecoder'
local KSJsonEncoder = require 'KSJsonEncoder'
local KSIdGenerator = require 'KSIdGenerator'
local WFLumosProtocol = require 'WFLumosProtocol'
local WFLumosUtils = require 'WFLumosUtils'

--------------------------------------------------------------------------------

local Observable = Rx.Observable
local ChunkType = WFLumosProtocol.ChunkType

--------------------------------------------------------------------------------

local WFLumosChatClient = {}
WFLumosChatClient.__index = WFLumosChatClient

--------------------------------------------------------------------------------

local MAX_TURNS = 100

--[[
	Split a buffered chunk of the NDJSON stream into complete top-level JSON
	objects. Transport delivers jsonl but objects may also arrive concatenated
	without a separating newline, so we track brace depth (ignoring braces
	inside strings/escapes) rather than splitting on line boundaries. Returns
	the list of complete object strings plus any trailing partial object as a
	remainder, which the caller prepends to the next chunk.
]]

local function splitBuffer( buffer )
	local lines = {}
	local depth = 0
	local inString = false
	local escaped = false
	local objStart = nil
	for i = 1, #buffer do
		local ch = buffer:byte( i )
		if inString then
			if escaped then
				escaped = false
			elseif ch == 92 then       -- backslash: next char is escaped
				escaped = true
			elseif ch == 34 then       -- closing double quote
				inString = false
			end
		elseif ch == 34 then           -- opening double quote
			inString = true
		elseif ch == 123 then          -- '{'
			if depth == 0 then objStart = i end
			depth = depth + 1
		elseif ch == 125 then          -- '}'
			if depth > 0 then
				depth = depth - 1
				if depth == 0 and objStart then
					lines[ #lines + 1 ] = buffer:sub( objStart, i )
					objStart = nil
				end
			end
		end
	end
	local remainder = ''
	if objStart then
		remainder = buffer:sub( objStart )
	end
	return lines, remainder
end

local function userBody( prompt )
	return { messages = { { role = 'user',
		content = { { type = 'text', text = prompt } } } } }
end

local function toolResultBody( results )
	return { messages = { { role = 'client',
		content = { { type = 'toolcall_result', results = results } } } } }
end

--------------------------------------------------------------------------------

-- Construct a client. 'opts' supplies the injected host dependencies and
-- configuration described in the module header. transport, tokenProvider,
-- and dslExecutor are required; the rest are optional and have defaults
function WFLumosChatClient.new( opts )
	assert( type( opts.transport ) == 'function', 'transport is required' )
	assert( type( opts.tokenProvider ) == 'function', 'tokenProvider is required' )
	assert( type( opts.dslExecutor ) == 'function', 'dslExecutor is required' )
	assert( type( opts.apiKeyProvider ) == 'function', 'apiKeyProvider is required' )

	local self = setmetatable( {}, WFLumosChatClient )
	self._transport = opts.transport
	self._tokenProvider = opts.tokenProvider
	self._dslExecutor = opts.dslExecutor
	self._env = opts.env or WFLumosUtils.Env.PROD
	self._domain = opts.domain or 'organize'
	self._apiKeyProvider = opts.apiKeyProvider
	self._agentName = opts.agentName
	self._owner = opts.owner
	self._clientContextProvider = opts.clientContextProvider
	self._uuidGen = opts.uuidGen
		or KSIdGenerator.uuidInLowercaseHexWithHyphens
	self._logger = opts.logger or function() end
	self._disposed = false
	self._sessionId = self._uuidGen()
	return self
end

function WFLumosChatClient:setAgentName( name )
	self._agentName = name
	self:resetSession()
end

function WFLumosChatClient:resetSession()
	self._sessionId = self._uuidGen()
end

-- Accessors for the current session and turn ids, useful for correlating a turn
-- with server logs (the x-session-id / x-turn-id response headers). The turn id
-- is only non-nil while a turn is in flight.
function WFLumosChatClient:getSessionId()
	return self._sessionId
end

function WFLumosChatClient:getCurrentTurnId()
	return self._currentTurnId
end

-- Mark the client disposed. In-flight transport callbacks become no-ops, so
-- no further chunks/errors are delivered after disposal.
function WFLumosChatClient:dispose()
	self._disposed = true
end

function WFLumosChatClient:_buildUrl( turnId )
	local baseUrl = WFLumosUtils.restBaseUrlForEnv( self._env )
	local url = string.format(
		'%s/agents/%s/skilled/%s?progress=true&session_id=%s&turn_id=%s&format=jsonl',
		baseUrl, self._domain, self._agentName, self._sessionId, turnId )
	if self._owner then
		url = string.format( '%s&owner=%s', url, self._owner )
	end
	return url
end

-- URL for the cancel_turn endpoint. Note the path shape: it is NOT under
-- /skilled/ -- it is /agents/{domain}/{agent}/cancel_turn -- and it takes the
-- same session_id + turn_id as the in-flight streaming turn.
function WFLumosChatClient:_buildCancelUrl( turnId )
	local baseUrl = WFLumosUtils.restBaseUrlForEnv( self._env )
	return string.format(
		'%s/agents/%s/%s/cancel_turn?session_id=%s&turn_id=%s',
		baseUrl, self._domain, self._agentName, self._sessionId, turnId )
end

-- Request cancellation of the in-flight turn. Fire-and-forget: POSTs to the
-- cancel_turn endpoint (async, returns 202) using the current turn's id. The
-- running turn picks up the flag server-side and ends its stream with a
-- stopReason='cancel_turn' message, which _runTurn treats as end-of-turn.
-- Nothing observes the turn as a result of this call (no onError/onCompleted);
-- a failure of the cancel_turn request itself is only logged, not surfaced.
function WFLumosChatClient:cancel()
	local turnId = self._currentTurnId
	if not turnId or self._disposed then return end
	local token = self._tokenProvider()
	if not token then return end
	local headers = {
		{ field = 'Authorization', value = 'Bearer ' .. token },
		{ field = 'X-Api-Key', value = self._apiKeyProvider() },
		{ field = 'Content-Type', value = 'application/json' },
	}
	local noop = function() end
	local logger = self._logger
	local function onComplete( httpStatus, errorMessage )
		if errorMessage or ( type( httpStatus ) == 'number' and httpStatus >= 400 ) then
			logger( 'warn', string.format(
				'WFLumosChatClient: cancel_turn request failed: %s',
				errorMessage or string.format( 'HTTP %s', tostring( httpStatus ) ) ) )
		end
	end
	self._transport(
		self:_buildCancelUrl( turnId ), '', headers, noop, onComplete, noop )
end

-- Run one conversation turn: POST body with context, emit streamed chunks
-- to observer, and invoke done when the turn finishes.
function WFLumosChatClient:_runTurn( observer, body, context, pendingToolCalls, done, turnId )
	local token, tokErr = self._tokenProvider()
	if not token then
		observer:onError( tokErr or 'no token' )
		return
	end

	self._currentTurnId = turnId
	body.context = context or {}

	local headers = {
		{ field = 'Authorization', value = 'Bearer ' .. token },
		{ field = 'X-Api-Key', value = self._apiKeyProvider() },
		{ field = 'Content-Type', value = 'application/json' },
		{ field = 'Accept', value = 'application/x-ndjson' },
	}
	local bodyStr = KSJsonEncoder.prettyPrint( body,
		{ empty_table_as_array = true } )

	local buffer = ''
	local hasResult = false
	local failed = false
	local cancelled = false
	-- On a 4xx/5xx the response body is an error payload, not NDJSON. Capture
	-- it into errorBuffer (rather than feeding it to the NDJSON parser) so the
	-- surfaced error carries the server's explanation, not just a status code.
	local errorStatus = nil
	local errorBuffer = ''

	local function handleLine( line )
		if failed or self._disposed then return end
		local trimmed = line:match( '^%s*(.-)%s*$' )
		if trimmed == '' then return end
		local ok, decoded =
			pcall( KSJsonDecoder.decodeWebSafeJson_stripNull, trimmed )
		if not ok or type( decoded ) ~= 'table' then
			self._logger( 'warn', 'WFLumosChatClient: bad JSON line dropped' )
			return
		end
		local okValidate, message = pcall( WFLumosProtocol.validate, decoded )
		if not okValidate then
			failed = true
			observer:onError( message )
			return
		end
		-- A cancelled turn is signalled by stopReason on the message. Mark it so
		-- the turn ends and the loop does not start a continuation; still emit
		-- the chunk below so any accompanying text is shown.
		if ( message.stopReason or message.stop_reason ) == 'cancel_turn' then
			cancelled = true
		end
		local chunk = WFLumosProtocol.toChunk( message )
		if not chunk then return end

		observer:onNext( chunk )

		if chunk.type == ChunkType.CLIENT_TOOL_CALL then
			pendingToolCalls[ chunk.toolCallId ] =
				{ script = chunk.dslScript, pending = true }
		elseif chunk.type == ChunkType.RESULT then
			hasResult = true
		elseif chunk.type == ChunkType.ERROR then
			failed = true
			observer:onError( string.format( '%s: %s',
				chunk.errorType or 'Error',
				chunk.errorMessage or 'Unknown error' ) )
		end
	end

	local function onChunk( data )
		if failed or self._disposed then return end
		if errorStatus then
			errorBuffer = errorBuffer .. data
			return
		end
		buffer = buffer .. data
		local lines, remainder = splitBuffer( buffer )
		buffer = remainder
		for _, line in ipairs( lines ) do
			handleLine( line )
			if failed then return end
		end
	end

	local function onComplete( httpStatus, errorMessage )
		if failed or self._disposed then return end
		if errorStatus then
			failed = true
			local detail = errorBuffer:match( '^%s*(.-)%s*$' )
			if detail and #detail > 256 then
				detail = detail:sub( 1, 256 ) .. '...'
			end
			if detail and #detail > 0 then
				observer:onError( string.format(
					'HTTP %d: %s', errorStatus, detail ) )
			else
				observer:onError( string.format( 'HTTP %d', errorStatus ) )
			end
			return
		end
		if errorMessage or
				( type( httpStatus ) == 'number' and httpStatus >= 400 ) then
			observer:onError( errorMessage or
				string.format( 'HTTP %d', httpStatus ) )
			return
		end
		if #buffer > 0 then
			local finalLines, _ = splitBuffer( buffer )
			for _, line in ipairs( finalLines ) do
				handleLine( line )
				if failed then return end
			end
		end
		done( hasResult or cancelled )
	end

	-- Inspect the response head as soon as it arrives. On a 4xx/5xx, mark
	-- errorStatus so body fragments are captured as an error payload (not parsed
	-- as NDJSON) and defer surfacing the error to onComplete, once the body --
	-- the server's explanation -- has been collected.
	local function onResponse( httpStatus )
		if failed or errorStatus or self._disposed then return end
		if type( httpStatus ) == 'number' and httpStatus >= 400 then
			errorStatus = httpStatus
		end
	end

	self._transport( self:_buildUrl( turnId ), bodyStr, headers,
		onChunk, onComplete, onResponse )
end

-- Run pending tool calls through dslExecutor and fan in async completions.
-- Calls onDone( results ) when every call has settled, or immediately if none.
function WFLumosChatClient:_executeToolCalls( pendingToolCalls, onDone )
	local results = {}
	local pending, completed = 0, 0
	local notAnError = false
	local isAnError = true

	for _, toolCall in pairs( pendingToolCalls ) do
		if toolCall.pending and toolCall.script then pending = pending + 1 end
	end
	
	if pending == 0 then
		onDone( results )
		return
	end
	
	local function onToolDone( callId, value, isError )
		if results[ callId ] then return end
		if isError then
			results[ callId ] = { action = 'reject', content = {
				{ type = 'text',
					content = string.format( 'Error executing script: %s',
						tostring( value ) ) } } }
		else
			-- Per the server contract a result item is either 'structured'
			-- (content is a native JSON container -- object or array of rows --
			-- and the item carries NO name) or 'text' (content is a string). A
			-- DSL result that decodes to a table is sent as 'structured'; any
			-- scalar -- e.g. `... | single | .name` yielding a plain string --
			-- goes as 'text', because the server rejects a scalar in a
			-- structured item. A nil result (a valid, documented DSL result)
			-- is sent as an empty text item -- NOT tostring(nil), which would
			-- send the literal string "nil" and misrepresent an empty result
			-- as meaningful text.
			local item
			if type( value ) == 'table' then
				item = { type = 'structured', content = value }
			elseif value == nil then
				item = { type = 'text', content = '' }
			else
				item = { type = 'text', content = tostring( value ) }
			end
			results[ callId ] = { action = 'approve', content = { item } }
		end
		completed = completed + 1
		if completed >= pending then onDone( results ) end
	end
	
	for callId, toolCall in pairs( pendingToolCalls ) do
		if toolCall.pending and toolCall.script then
			local ok, err = pcall( self._dslExecutor, toolCall.script,
				function( result )
					onToolDone( callId, result, notAnError )
				end,
				function( err )
					onToolDone( callId, err, isAnError )
				end )
			if not ok then
				onToolDone( callId, err, isAnError )
			end
		end
	end
end

--[[ Sends a user prompt and returns an Observable<Chunk> for the full
	conversation. 
	
	Subscribing drives the multi-turn loop: each turn streams chunks,
	and if the agent requests client tool calls the client executes
	them and feeds the results into the next turn, continuing until the main
	agent emits a RESULT (onCompleted), an error occurs (onError), or MAX_TURNS
	is exceeded. 
	
	'context' may be passed in already-resolved; otherwise it is
	resolved via clientContextProvider and reused for
	every turn in this conversation.
]]
function WFLumosChatClient:sendPrompt( promptText, context )
	local resolvedContext = context
		or ( self._clientContextProvider and self._clientContextProvider() )
		or {}
	
	return Observable.create( function( observer )
		-- One turn id for the whole exchange: the initial prompt and every
		-- tool-result resume POST reuse it, so the server buckets all of this
		-- turn's model calls (its tokenUsage.turn) under a single id and cancel
		-- targets the whole turn rather than just the last round-trip.
		local turnId = self._uuidGen()
		local turnCount = 0
		local function runTurn( body )
			turnCount = turnCount + 1
			if turnCount > MAX_TURNS then
				observer:onError( string.format(
					'WFLumosChatClient: exceeded %d turns', MAX_TURNS ) )
				return
			end
			local pendingToolCalls = {}
			self:_runTurn( observer, body, resolvedContext, pendingToolCalls,
				function( hasResult )
					-- A RESULT (from any agent) ends the turn even if tool
					-- calls were also emitted.
					if not hasResult and next( pendingToolCalls ) then
						self:_executeToolCalls( pendingToolCalls,
							function( results )
								runTurn( toolResultBody( results ) )
							end )
					else
						-- Clear only if THIS turn's id is still current: an
						-- overlapping sendPrompt (prompt B) may have overwritten
						-- _currentTurnId with its own turnId, and A's completion
						-- must not null B's id out from under a pending cancel()
						-- (PR #6261 review).
						if self._currentTurnId == turnId then
							self._currentTurnId = nil
						end
						observer:onCompleted()
					end
				end, turnId )
		end
		runTurn( userBody( promptText ) )
	end )
end

return WFLumosChatClient
