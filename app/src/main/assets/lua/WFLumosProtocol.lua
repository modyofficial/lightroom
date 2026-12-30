--[[----------------------------------------------------------------------------

WFLumosProtocol.lua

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
Wire protocol for the Lightroom cloud Skilled-Agents streaming endpoint.

The chat endpoint streams newline-delimited JSON (NDJSON): one JSON object
per logical message. This module is pure and owns the following concerns:

  * ChunkType - the normalized set of message kinds that consumers see,
    decoupled from the server's raw 'type' strings.
  * LUMOS_TYPE_MAP - maps each raw server 'type' to a ChunkType.
  * validate / toChunk - the parse pipeline: validate a decoded JSON object
    for structure, then convert it into a normalized Chunk.

=== Chunk shape ===

toChunk returns a plain Lua table (or nil to drop). Common fields:

    {
        type    = <ChunkType>,   -- normalized kind
        raw     = <message>,     -- the original validated wire message
        agentId = <string|nil>,  -- emitting agent (from wire field agent_id)
        -- type-specific fields below:
        text         = <string>, -- THOUGHT, RESULT, LIFEBEAT (when non-empty)
        name         = <string>, -- TOOL_CALL (tool name)
        args         = <any>,    -- TOOL_CALL (tool arguments)
        toolCallId   = <string>, -- TOOL_CALL, CLIENT_TOOL_CALL
        dslScript    = <string>, -- CLIENT_TOOL_CALL (DSL to execute locally)
        errorType    = <string>, -- ERROR
        errorMessage = <string>, -- ERROR
        stopReason   = <string>, -- terminal reason if any (e.g. 'cancel_turn')
        tokenUsage   = <table>,  -- cumulative token/cost report (see below)
    }

LIFEBEAT chunks are only emitted when the server provides non-empty text;
keep-alives with no content return nil. THOUGHT/RESULT messages with empty
text drop the same way, UNLESS the message also carries a stopReason or
tokenUsage (e.g. an empty-text cancel_turn result) -- those chunks still
surface, with no 'text', so stopReason/tokenUsage still reach the consumer.
The raw ai_token_usage message is always dropped (it carries per-call token
counts with no cost); the cumulative cost report rides on the result envelope
instead.

=== tokenUsage ===

The server attaches tokenUsage at the top level of the wire message (a sibling
of 'content'), and only on the root agent's terminal message: the end_turn
ai_result_message, and the cancel_turn result. It is therefore surfaced on the
RESULT chunk (nil on every other chunk). Shape:

    {
        turn    = { sum = { total_tokens, total_tokens_cost, ... }, items = {...} },
        session = { sum = { total_tokens, total_tokens_cost, ... }, items = {...} },
    }

Each 'sum' aggregates across models; 'items' breaks it down per model id. The
*_cost fields are absent when no rate card matched, so treat them as optional.
]]


local KSTableUtils = require 'KSTableUtils'

local derefOpt = KSTableUtils.derefOpt

local WFLumosProtocol = {}

-- Normalized message kinds emitted to consumers, independent of the raw
-- server 'type' strings (see LUMOS_TYPE_MAP for the mapping).
WFLumosProtocol.ChunkType = {
	LIFEBEAT         = 'lifebeat',
	THOUGHT          = 'thought',
	REASONING        = 'reasoning',
	TOOL_CALL        = 'tool_call',
	CLIENT_TOOL_CALL = 'client_tool_call',
	RESULT           = 'result',
	TOKEN_USAGE      = 'token_usage',
	ERROR            = 'error',
}

local LUMOS_TYPE_MAP = {
	ai_lifebeat_message         = WFLumosProtocol.ChunkType.LIFEBEAT,
	ai_thought_message          = WFLumosProtocol.ChunkType.THOUGHT,
	ai_tool_call_request        = WFLumosProtocol.ChunkType.TOOL_CALL,
	ai_client_tool_call_request = WFLumosProtocol.ChunkType.CLIENT_TOOL_CALL,
	ai_result_message           = WFLumosProtocol.ChunkType.RESULT,
	ai_token_usage              = WFLumosProtocol.ChunkType.TOKEN_USAGE,
	error_message               = WFLumosProtocol.ChunkType.ERROR,
}
WFLumosProtocol.LUMOS_TYPE_MAP = LUMOS_TYPE_MAP

local function assertField( tbl, key, ctx )
	assert( type( tbl ) == 'table' and type( tbl[ key ] ) == 'string',
		string.format( "%s: expected string '%s'", ctx, key ) )
end

-- Strict structural validation of a single decoded NDJSON object.
function WFLumosProtocol.validate( raw )
	assert( type( raw ) == 'table', 'NDJSON message is not a JSON object' )
	local messageType = raw.type
	assert( type( messageType ) == 'string', "NDJSON message has no 'type' field" )
	local mapped = LUMOS_TYPE_MAP[ messageType ]
	if mapped == nil then
		error( 'Unknown NDJSON message type: ' .. messageType )
	end

	if messageType == 'ai_thought_message'
			or messageType == 'ai_result_message' then
		-- Thought/result content is either text or reasoning content from
		-- reasoning-capable models (e.g. Sonnet 5), which carries
		-- type = 'reasoning' with an opaque signature and no 'text'.
		assert( type( raw.content ) == 'table', messageType .. ': content not a table' )
		if raw.content.type ~= 'reasoning' then
			assertField( raw.content, 'text', messageType )
		end
	elseif messageType == 'ai_tool_call_request' then
		assert( type( raw.content ) == 'table', messageType .. ': content not a table' )
		assertField( raw.content, 'name', messageType )
		assertField( raw.content, 'id', messageType )
	elseif messageType == 'ai_client_tool_call_request' then
		assert( type( raw.content ) == 'table', messageType .. ': content not a table' )
		local request = raw.content.request
		assert( type( request ) == 'table', messageType .. ': request not a table' )
		assertField( request, 'id', messageType )
		assert( type( request.action ) == 'table', messageType .. ': action not a table' )
		assertField( request.action, 'dsl_script', messageType )
	elseif messageType == 'error_message' then
		assert( type( raw.content ) == 'table', messageType .. ': content not a table' )
		assertField( raw.content, 'error_type', messageType )
		assertField( raw.content, 'error_message', messageType )
	end

	return raw
end

-- Convert a validated wire message into a normalized Chunk.
--
-- 'message' must already have passed validate(). Returns a Chunk table (see
-- the Chunk shape at the top of this file), or nil to drop the message.
-- LIFEBEAT is dropped when content carries no text (keep-alive ping).
-- THOUGHT/RESULT with empty text drop the same way, unless a stopReason or
-- tokenUsage is present to carry.
-- TOKEN_USAGE is always dropped (cost data rides on the result envelope).
function WFLumosProtocol.toChunk( message )
	local messageType = message.type
	local mapped = LUMOS_TYPE_MAP[ messageType ]

	local chunk = { type = mapped, raw = message,
		agentId = message.agent_id or message.agentId,
		-- A terminated turn carries a stopReason (e.g. 'cancel_turn' after the
		-- client hit the cancel_turn endpoint). Surface it so consumers can react
		-- regardless of the chunk type.
		stopReason = message.stopReason or message.stop_reason,
		-- Cumulative token/cost report; present only on the terminal RESULT
		-- (end_turn / cancel_turn), nil otherwise. See the tokenUsage section
		-- of the file header for the shape.
		tokenUsage = message.tokenUsage or message.token_usage }

	if messageType == 'ai_lifebeat_message' then
		local text = derefOpt( message, 'content', 'text' )
		if not text or text == '' then return nil end
		chunk.text = text
	elseif messageType == 'ai_thought_message'
			or messageType == 'ai_result_message' then
		if derefOpt( message, 'content', 'type' ) == 'reasoning' then
			-- Reasoning content carries no user-facing text (only an opaque
			-- signature). Surface it as a REASONING chunk rather than dropping
			-- it, so a consumer can show that the model was thinking; consumers
			-- that don't care simply ignore the REASONING type.
			chunk.type = WFLumosProtocol.ChunkType.REASONING
			return chunk
		end
		local text = derefOpt( message, 'content', 'text' )
		if text and text ~= '' then
			chunk.text = text
		elseif not chunk.stopReason and not chunk.tokenUsage then
			-- A genuinely empty terminal message with nothing else to carry
			-- (no stopReason, no tokenUsage) is a no-op; drop it. But an
			-- empty-text cancel_turn result (or one carrying the final
			-- tokenUsage report) must still reach the consumer -- that is the
			-- only chunk those fields ever ride on.
			return nil
		end
	elseif messageType == 'ai_tool_call_request' then
		chunk.name = derefOpt( message, 'content', 'name' )
		chunk.args = derefOpt( message, 'content', 'args' )
		chunk.toolCallId = derefOpt( message, 'content', 'id' )
	elseif messageType == 'ai_client_tool_call_request' then
		chunk.toolCallId = derefOpt( message, 'content', 'request', 'id' )
		chunk.dslScript =
			derefOpt( message, 'content', 'request', 'action', 'dsl_script' )
	elseif messageType == 'error_message' then
		chunk.errorType = derefOpt( message, 'content', 'error_type' )
		chunk.errorMessage = derefOpt( message, 'content', 'error_message' )
	elseif messageType == 'ai_token_usage' then
		return nil
	end

	return chunk
end

return WFLumosProtocol
