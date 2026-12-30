--[[----------------------------------------------------------------------------

WFLumosRestClientTest.lua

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
local WFLumosRestClient = require 'WFLumosRestClient'
local WFLumosUtils = require 'WFLumosUtils'

local WFLumosRestClientTest = {}

local function makeClient( responder )
	local calls = {}
	local client = WFLumosRestClient.new( {
		transport = function( method, url, headers, body )
			calls[ #calls + 1 ] =
				{ method = method, url = url, headers = headers, body = body }
			return responder( method, url )
		end,
		fileTransport = function( method, url, headers, filePath )
			calls[ #calls + 1 ] = { method = method, url = url,
				headers = headers, filePath = filePath, isFile = true }
			return responder( method, url )
		end,
		tokenProvider   = function() return 'TOKEN', nil end,
		env             = WFLumosUtils.Env.PROD,
		apiKeyProvider  = function() return 'APIKEY' end,
		domain          = 'organize',
	} )
	return client, calls
end

local function header( headers, field )
	for _, h in ipairs( headers ) do
		if h.field == field then return h.value end
	end
end

-- Build a response headers table shaped like the one AgHttpClient returns: an
-- array of { field, value } entries plus a 'status' hash key.
local function responseHeaders( status, contentType )
	local headers = { status = status }
	if contentType then
		headers[ #headers + 1 ] =
			{ field = 'Content-Type', value = contentType }
	end
	return headers
end

function WFLumosRestClientTest.rxTestListPromptsUrlAndHeaders()
	local client, calls = makeClient( function() return '[]', { status = 200 } end )
	client.listPrompts()
	assert( calls[ 1 ].method == 'GET' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/prompts', calls[ 1 ].url )
	assert( header( calls[ 1 ].headers, 'Authorization' ) == 'Bearer TOKEN' )
	assert( header( calls[ 1 ].headers, 'X-Api-Key' ) == 'APIKEY' )
end

function WFLumosRestClientTest.rxTestGetPromptPath()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.getPrompt( 'sys', 'v1' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/prompts/sys/v1', calls[ 1 ].url )
end

function WFLumosRestClientTest.rxTestCreateAgentPutBody()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.createAgent( 'id7', { name = 'A7' } )
	assert( calls[ 1 ].method == 'PUT' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/cards/id7' )
	assert( type( calls[ 1 ].body ) == 'string' and #calls[ 1 ].body > 0 )
end

function WFLumosRestClientTest.rxTestCreateSkillUsesFileTransport()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.createSkill( 'sk1', '/tmp/sk1.zip' )
	assert( calls[ 1 ].isFile == true, 'skill upload must use fileTransport' )
	assert( header( calls[ 1 ].headers, 'Content-Type' ) ==
		'application/octet-stream' )
	assert( calls[ 1 ].filePath == '/tmp/sk1.zip' )
end

function WFLumosRestClientTest.rxTestParseResponseJsonObject()
	local data = WFLumosRestClient.parseResponse( 'GET', '/x', '{"a":1}',
		responseHeaders( 200, 'application/json' ) )
	assert( type( data ) == 'table' and data.a == 1 )
end

-- A charset (or any other) parameter on the Content-Type must not defeat the
-- application/json match; getBaseContentType strips it before comparison.
function WFLumosRestClientTest.rxTestParseResponseJsonWithCharset()
	local data = WFLumosRestClient.parseResponse( 'GET', '/x', '{"a":1}',
		responseHeaders( 200, 'application/json; charset=utf-8' ) )
	assert( type( data ) == 'table' and data.a == 1 )
end

-- Without an application/json Content-Type the body is returned verbatim, even
-- when it happens to be decodable JSON.
function WFLumosRestClientTest.rxTestParseResponseJsonNoContentType()
	local data = WFLumosRestClient.parseResponse( 'GET', '/x', '{"a":1}',
		responseHeaders( 200 ) )
	assert( data == '{"a":1}' )
end

function WFLumosRestClientTest.rxTestParseResponseNon2xx()
	local data, err = WFLumosRestClient.parseResponse(
		'GET', '/x', 'nope', responseHeaders( 500 ) )
	assert( data == nil and type( err ) == 'string' )
end

function WFLumosRestClientTest.rxTestParseResponsePlainString()
	local data = WFLumosRestClient.parseResponse( 'GET', '/x', 'hello',
		responseHeaders( 200, 'text/plain' ) )
	assert( data == 'hello' )
end

function WFLumosRestClientTest.rxTestParseAgentListCardsWrapper()
	local items, lookup = WFLumosRestClient.parseAgentList(
		{ cards = { { id = 'a', name = 'Alpha' }, { id = 'b', name = 'Beta' } } } )
	assert( #items == 2 and items[ 1 ].value == 'a' and items[ 1 ].title == 'Alpha' )
	assert( lookup.a.name == 'Alpha' )
end

function WFLumosRestClientTest.rxTestParseAgentListBareList()
	local items = WFLumosRestClient.parseAgentList(
		{ { id = 'x', name = 'X' } } )
	assert( #items == 1 and items[ 1 ].value == 'x' )
end

function WFLumosRestClientTest.rxTestParseAgentListInvalid()
	local items, lookup = WFLumosRestClient.parseAgentList( 'garbage' )
	assert( items == nil and lookup == nil )
end

function WFLumosRestClientTest.rxTestTokenFailureShortCircuits()
	local called = false
	local client = WFLumosRestClient.new( {
		transport = function() called = true end,
		fileTransport = function() called = true end,
		tokenProvider = function() return nil, 'no token' end,
		env = WFLumosUtils.Env.PROD,
		apiKeyProvider = function() return 'APIKEY' end,
		domain = 'organize',
	} )
	local data, err = client.listPrompts()
	assert( data == nil and type( err ) == 'string', 'token failure -> error' )
	assert( called == false, 'no transport call when token missing' )
end

function WFLumosRestClientTest.rxTestUpdateAgentUsesPost()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.updateAgent( 'id7', { name = 'A7' } )
	assert( calls[ 1 ].method == 'POST', calls[ 1 ].method )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/cards/id7' )
end

function WFLumosRestClientTest.rxTestListFactoryAgentsQueryParam()
	local client, calls = makeClient( function() return '[]', { status = 200 } end )
	client.listFactoryAgents()
	assert( calls[ 1 ].method == 'GET' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/cards?type=factory',
		calls[ 1 ].url )
end

function WFLumosRestClientTest.rxTestGetAgentPath()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.getAgent( 'id7' )
	assert( calls[ 1 ].method == 'GET' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/cards/id7', calls[ 1 ].url )
end

function WFLumosRestClientTest.rxTestDeleteAgentUsesDelete()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.deleteAgent( 'id7' )
	assert( calls[ 1 ].method == 'DELETE', calls[ 1 ].method )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/cards/id7' )
end

function WFLumosRestClientTest.rxTestDeleteSkillPath()
	local client, calls = makeClient( function() return '{}', { status = 200 } end )
	client.deleteSkill( 'sk1' )
	assert( calls[ 1 ].method == 'DELETE' )
	assert( calls[ 1 ].url ==
		'https://photos.adobe.io/v2/agents/organize/skills/sk1', calls[ 1 ].url )
end

function WFLumosRestClientTest.rxTestStageEnvUrl()
	local calls = {}
	local client = WFLumosRestClient.new( {
		transport = function( _, url )
			calls[ #calls + 1 ] = { url = url }
			return '[]', { status = 200 }
		end,
		fileTransport = function() return '{}', { status = 200 } end,
		tokenProvider = function() return 'TOKEN', nil end,
		env = WFLumosUtils.Env.STAGE,
		apiKeyProvider = function() return 'APIKEY' end,
		domain = 'organize',
	} )
	client.listPrompts()
	assert( calls[ 1 ].url ==
		'https://photos-stage.adobe.io/v2/agents/organize/prompts', calls[ 1 ].url )
end

return WFRxTestCase.wrapSuite( 'WFLumosRestClientTest', WFLumosRestClientTest )
