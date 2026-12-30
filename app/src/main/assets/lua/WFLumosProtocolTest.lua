--[[----------------------------------------------------------------------------

WFLumosProtocolTest.lua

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
local WFLumosProtocol = require 'WFLumosProtocol'

local C = WFLumosProtocol.ChunkType

local WFLumosProtocolTest = {}

function WFLumosProtocolTest.rxTestThoughtToChunk()
	local msg = WFLumosProtocol.validate( {
		type = 'ai_thought_message',
		agentId = 'captioner',
		content = { text = 'thinking...' },
	} )
	local chunk = WFLumosProtocol.toChunk( msg )
	assert( chunk.type == C.THOUGHT, 'type' )
	assert( chunk.text == 'thinking...', 'text' )
	assert( chunk.agentId == 'captioner', 'agentId' )
end

function WFLumosProtocolTest.rxTestReasoningThoughtToChunk()
	-- Reasoning content (type='reasoning', no text) from a reasoning-capable
	-- model must surface as a REASONING chunk, not drop to nil.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_thought_message', agentId = 'captioner',
		content = { type = 'reasoning', extras = { signature = 'opaque' } },
	} ) )
	assert( chunk ~= nil, 'reasoning must not drop' )
	assert( chunk.type == C.REASONING, 'type must be REASONING' )
	assert( chunk.agentId == 'captioner', 'agentId' )
end

function WFLumosProtocolTest.rxTestResultToChunk()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		content = { text = 'done' },
	} ) )
	assert( chunk.type == C.RESULT and chunk.text == 'done' )
	assert( chunk.agentId == 'captioner', 'agentId' )
end

function WFLumosProtocolTest.rxTestReasoningResultToChunk()
	-- Reasoning content is not limited to ai_thought_message -- the terminal
	-- ai_result_message can also carry it -- and must surface as REASONING there
	-- too rather than falling through to the text branch.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		content = { type = 'reasoning', extras = { signature = 'opaque' } },
	} ) )
	assert( chunk ~= nil, 'reasoning must not drop' )
	assert( chunk.type == C.REASONING, 'type must be REASONING' )
end

function WFLumosProtocolTest.rxTestThoughtWithEmptyTextDrops()
	-- An empty (but present) text string must drop, the same as a lifebeat
	-- with no text -- not surface as a chunk with text = ''.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_thought_message', agentId = 'captioner',
		content = { text = '' },
	} ) )
	assert( chunk == nil, 'empty-text thought must drop' )
end

function WFLumosProtocolTest.rxTestResultWithEmptyTextDrops()
	-- A terminal message with empty text and nothing else to carry (no
	-- stopReason, no tokenUsage) is a pure no-op and must drop to nil, same as
	-- an empty-text thought.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		content = { text = '' },
	} ) )
	assert( chunk == nil, 'empty-text result must drop' )
end

function WFLumosProtocolTest.rxTestEmptyTextResultWithStopReasonStillSurfaces()
	-- An empty-text cancel_turn result must still surface as a RESULT chunk
	-- (with no 'text') so the consumer sees the stopReason -- dropping it
	-- entirely would silently lose that signal.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		stopReason = 'cancel_turn', content = { text = '' },
	} ) )
	assert( chunk ~= nil, 'empty-text result with a stopReason must not drop' )
	assert( chunk.type == C.RESULT, 'type' )
	assert( chunk.stopReason == 'cancel_turn', 'stopReason' )
	assert( chunk.text == nil, 'no text field is set' )
end

function WFLumosProtocolTest.rxTestEmptyTextResultWithTokenUsageStillSurfaces()
	-- Same as above for tokenUsage: an empty-text result carrying the final
	-- cost report must still surface, since the RESULT chunk is the only place
	-- tokenUsage ever rides.
	local usage = { turn = { sum = { total_tokens = 10 } } }
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		content = { text = '' }, tokenUsage = usage,
	} ) )
	assert( chunk ~= nil, 'empty-text result with tokenUsage must not drop' )
	assert( chunk.tokenUsage == usage, 'tokenUsage' )
end

function WFLumosProtocolTest.rxTestResultCarriesTokenUsage()
	-- The terminal end_turn result carries a top-level tokenUsage envelope
	-- (a sibling of content). toChunk must surface it on the RESULT chunk so
	-- the dev UI can report token/cost totals.
	local usage = {
		turn = { sum = { total_tokens = 52465, total_tokens_cost = 0.135 } },
		session = { sum = { total_tokens = 128900, total_tokens_cost = 0.42 } },
	}
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		stopReason = 'end_turn', content = { text = 'done' },
		tokenUsage = usage,
	} ) )
	assert( chunk.type == C.RESULT, 'type' )
	assert( chunk.tokenUsage == usage, 'tokenUsage must ride on the RESULT chunk' )
end

function WFLumosProtocolTest.rxTestNonResultHasNoTokenUsage()
	-- Non-terminal chunks never carry a tokenUsage envelope.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_thought_message', agentId = 'captioner',
		content = { text = 'thinking...' },
	} ) )
	assert( chunk.tokenUsage == nil, 'thought chunk must not carry tokenUsage' )
end

function WFLumosProtocolTest.rxTestSnakeCaseTokenUsagePreserved()
	-- The real wire format may send token_usage (snake_case); both casings must
	-- populate chunk.tokenUsage.
	local usage = { turn = { sum = { total_tokens = 100 } } }
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		content = { text = 'done' }, token_usage = usage,
	} ) )
	assert( chunk.tokenUsage == usage,
		'snake_case token_usage must populate chunk.tokenUsage' )
end

function WFLumosProtocolTest.rxTestStopReasonPreserved()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		stopReason = 'cancel_turn', content = { text = 'done' },
	} ) )
	assert( chunk.stopReason == 'cancel_turn', 'stopReason must ride on the chunk' )
end

function WFLumosProtocolTest.rxTestSnakeCaseStopReasonPreserved()
	-- The real wire format may send stop_reason (snake_case); both casings must
	-- populate chunk.stopReason.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agentId = 'captioner',
		stop_reason = 'cancel_turn', content = { text = 'done' },
	} ) )
	assert( chunk.stopReason == 'cancel_turn',
		'snake_case stop_reason must populate chunk.stopReason' )
end

function WFLumosProtocolTest.rxTestToolCallToChunk()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_tool_call_request', agentId = 'a',
		content = { name = 'search', id = 't1', args = { q = 'x' } },
	} ) )
	assert( chunk.type == C.TOOL_CALL )
	assert( chunk.name == 'search' and chunk.toolCallId == 't1' )
	assert( chunk.args.q == 'x' )
end

function WFLumosProtocolTest.rxTestClientToolCallToChunk()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_client_tool_call_request', agentId = 'a',
		content = { request = {
			id = 'c1', action = { dsl_script = 'albums | single' } } },
	} ) )
	assert( chunk.type == C.CLIENT_TOOL_CALL )
	assert( chunk.toolCallId == 'c1' )
	assert( chunk.dslScript == 'albums | single' )
end

function WFLumosProtocolTest.rxTestErrorToChunk()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'error_message', agentId = 'a',
		content = { error_type = 'Boom', error_message = 'bad' },
	} ) )
	assert( chunk.type == C.ERROR )
	assert( chunk.errorType == 'Boom' and chunk.errorMessage == 'bad' )
end

function WFLumosProtocolTest.rxTestLifebeatWithTextToChunk()
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_lifebeat_message', agentId = 'a',
		content = { text = 'ping' },
	} ) )
	assert( chunk ~= nil, 'lifebeat with text must not drop' )
	assert( chunk.type == C.LIFEBEAT, 'type must be LIFEBEAT' )
	assert( chunk.text == 'ping', 'text must be preserved' )
end

function WFLumosProtocolTest.rxTestLifebeatWithoutContentValidatesAndDrops()
	-- A keep-alive with no content (or no text) must not throw in validate: the
	-- server may send it with no content, and toChunk drops it when text is absent.
	local msg = WFLumosProtocol.validate( { type = 'ai_lifebeat_message' } )
	assert( WFLumosProtocol.toChunk( msg ) == nil, 'empty lifebeat must drop' )
end

function WFLumosProtocolTest.rxTestTokenUsageDropped()
	-- ai_token_usage is recognized (must not throw) but always dropped by toChunk.
	local msg = WFLumosProtocol.validate( {
		type = 'ai_token_usage', agentId = 'a',
		content = { input_tokens = 10, output_tokens = 5 },
	} )
	assert( WFLumosProtocol.toChunk( msg ) == nil, 'token_usage must drop' )
end

function WFLumosProtocolTest.rxTestUnknownTypeThrows()
	local ok = pcall( WFLumosProtocol.validate, { type = 'nope', content = {} } )
	assert( not ok, 'unknown type must throw' )
end

function WFLumosProtocolTest.rxTestMissingFieldThrows()
	local ok = pcall( WFLumosProtocol.validate,
		{ type = 'ai_thought_message', content = {} } )  -- no content.text
	assert( not ok, 'missing required field must throw' )
end

function WFLumosProtocolTest.rxTestClientToolCallMissingActionThrows()
	-- content.request present but no action.dsl_script
	local ok = pcall( WFLumosProtocol.validate, {
		type = 'ai_client_tool_call_request', agentId = 'a',
		content = { request = { id = 'c1' } },  -- no action
	} )
	assert( not ok, 'missing request.action must throw' )
end

function WFLumosProtocolTest.rxTestClientToolCallMissingRequestThrows()
	local ok = pcall( WFLumosProtocol.validate, {
		type = 'ai_client_tool_call_request', agentId = 'a',
		content = {},  -- no request
	} )
	assert( not ok, 'missing content.request must throw' )
end

function WFLumosProtocolTest.rxTestNonTableThrows()
	assert( not pcall( WFLumosProtocol.validate, 'not a table' ) )
end

function WFLumosProtocolTest.rxTestSnakeCaseAgentIdPreserved()
	-- The real wire format sends agent_id (snake_case). Both casings must
	-- produce a populated agentId on the chunk.
	local chunk = WFLumosProtocol.toChunk( WFLumosProtocol.validate( {
		type = 'ai_result_message', agent_id = 'captioner',
		content = { text = 'done' },
	} ) )
	assert( chunk.agentId == 'captioner', 'snake_case agent_id must populate chunk.agentId' )
end

return WFRxTestCase.wrapSuite( 'WFLumosProtocolTest', WFLumosProtocolTest )
