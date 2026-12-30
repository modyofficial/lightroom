--[[----------------------------------------------------------------------------

WFLumosRestClient.lua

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
	Non-streaming REST client for the Lightroom cloud Skilled-Agents service.

	Provides request/response shaping for the agent management surface: CRUD
	over prompts, agents (cards), and skills, all scoped to a specific domain.
	The module is platform-agnostic: HTTP, IMS token, environment, and API key are all
	injected through new(opts).
]]

--------------------------------------------------------------------------------

local KSJsonDecoder = require 'KSJsonDecoder'
local KSJsonEncoder = require 'KSJsonEncoder'
local KSStringUtils = require 'KSStringUtils'
local WFLumosUtils = require 'WFLumosUtils'

--------------------------------------------------------------------------------

local WFLumosRestClient = {}

--------------------------------------------------------------------------------

local function getResponseHeader( responseHeaders, name )
	if not responseHeaders or type( responseHeaders ) ~= 'table' then
		return nil
	end
	local lowerName = string.lower( name )
	for _, header in ipairs( responseHeaders ) do
		if type( header ) == 'table'
			and type( header.field ) == 'string'
			and string.lower( header.field ) == lowerName
		then
			return header.value
		end
	end
	return nil
end

-- Pure response parser.
-- Lumos REST responses are either application/json (decode to a table) or
-- text/plain (return the body string as-is).
function WFLumosRestClient.parseResponse( method, path, data, responseHeaders )
	if not data then
		local err = responseHeaders and responseHeaders.error
		local errorCode = ( err and err.errorCode ) or 'unknown'
		local status = responseHeaders and responseHeaders.status
		if status then
			return nil, string.format( 'HTTP %d: %s', status, errorCode )
		end
		return nil, errorCode
	end

	local status = responseHeaders and responseHeaders.status
	if status and ( status < 200 or status >= 300 ) then
		return nil, string.format( '%s %s HTTP %d: %s',
			method, path, status, tostring( data ) )
	end

	local contentType = getResponseHeader(
		responseHeaders, 'Content-Type' )
	if contentType then
		contentType = string.lower(
			KSStringUtils.getBaseContentType( contentType ) )
	end
	if contentType == 'application/json' then
		local ok, decoded =
			pcall( KSJsonDecoder.decodeWebSafeJson_stripNull, data )
		if ok and type( decoded ) == 'table' then
			return decoded, nil
		end
	end
	return data, nil
end

--[[ 
	Pure agent-list parser.
	Accepts either a raw agent array or a wrapper table with a 'cards' field,
	and returns two tables: 'items' (an ordered list of { title, value } pairs
	suitable for a picker, keyed by agent id falling back to name) and 'lookup'
	(id/name -> full agent record).
]]
function WFLumosRestClient.parseAgentList( result )
	local agents = result
	if type( result ) == 'table' and result.cards then
		agents = result.cards
	end
	if not agents or type( agents ) ~= 'table' then
		return nil, nil
	end
	local items, lookup = {}, {}
	for _, agent in ipairs( agents ) do
		local key = agent.id or agent.name
		if key then
			items[ #items + 1 ] = { title = agent.name or agent.id or '', value = key }
			lookup[ key ] = agent
		end
	end
	return items, lookup
end

--[[ 
	Construct a client. 'opts' must supply the following injected functions:

		transport( method, url, headers, bodyStr ) -> data, respHeaders
			Performs a JSON request.
		fileTransport( method, url, headers, filePath ) -> data, respHeaders
			Uploads a file body (octet-stream); used for skill zip uploads.
		tokenProvider() -> token, err
			Supplies the IMS bearer token.
		env -> string
			Lumos deployment environment (WFLumosUtils.Env prod or stage).
		apiKeyProvider() -> string
			Returns the X-Api-Key value.
		domain -> string
			The agent domain segment used in all URL paths (e.g. 'organize').
]]
function WFLumosRestClient.new( opts )
	assert( type( opts.transport ) == 'function', 'transport is required' )
	assert( type( opts.fileTransport ) == 'function', 'fileTransport is required' )
	assert( type( opts.tokenProvider ) == 'function', 'tokenProvider is required' )
	assert( type( opts.apiKeyProvider ) == 'function', 'apiKeyProvider is required' )
	assert( type( opts.domain ) == 'string', 'domain is required' )

	local self = {
		_transport     = opts.transport,
		_fileTransport = opts.fileTransport,
		_tokenProvider = opts.tokenProvider,
		_env           = opts.env or WFLumosUtils.Env.PROD,
		_apiKeyProvider  = opts.apiKeyProvider,
		_domain        = opts.domain,
	}

	local function url( path )
		return WFLumosUtils.restBaseUrlForEnv( self._env ) .. path
	end

	local function headers( token, contentType )
		return {
			{ field = 'Authorization', value = 'Bearer ' .. token },
			{ field = 'X-Api-Key', value = self._apiKeyProvider() },
			{ field = 'Content-Type', value = contentType or 'application/json' },
		}
	end

	local function request( method, path, body )
		local token, tokErr = self._tokenProvider()
		if not token then
			return nil, tokErr or 'no token'
		end
		local bodyStr
		if type( body ) == 'string' then
			bodyStr = body
		elseif body then
			bodyStr = KSJsonEncoder.prettyPrint( body,
				{ empty_table_as_array = true } )
		end
		local data, respHeaders =
			self._transport( method, url( path ), headers( token ), bodyStr )
		return WFLumosRestClient.parseResponse( method, path, data, respHeaders )
	end

	local function requestFile( method, path, filePath )
		local token, tokErr = self._tokenProvider()
		if not token then
			return nil, tokErr or 'no token'
		end
		local data, respHeaders = self._fileTransport(
			method, url( path ),
			headers( token, 'application/octet-stream' ), filePath )
		return WFLumosRestClient.parseResponse( method, path, data, respHeaders )
	end

	--====================================================================--
	-- CRUD methods
	--====================================================================--
	
	-- Prompts
	function self.listPrompts()
		return request( 'GET', string.format( '/agents/%s/prompts', self._domain ) )
	end
	function self.getPrompt( name, version )
		return request( 'GET',
			string.format( '/agents/%s/prompts/%s/%s', self._domain, name, version ) )
	end
	function self.createPrompt( name, version, body )
		return request( 'PUT',
			string.format( '/agents/%s/prompts/%s/%s', self._domain, name, version ), body )
	end
	function self.updatePrompt( name, version, body )
		return request( 'POST',
			string.format( '/agents/%s/prompts/%s/%s', self._domain, name, version ), body )
	end
	function self.deletePrompt( name, version )
		return request( 'DELETE',
			string.format( '/agents/%s/prompts/%s/%s', self._domain, name, version ) )
	end

	--------------------------------------------------------------------------------

	-- Agents (cards)
	function self.listAgents()
		return request( 'GET', string.format( '/agents/%s/cards', self._domain ) )
	end
	function self.listFactoryAgents()
		return request( 'GET',
			string.format( '/agents/%s/cards?type=factory', self._domain ) )
	end
	function self.getAgent( agentId )
		return request( 'GET',
			string.format( '/agents/%s/cards/%s', self._domain, agentId ) )
	end
	function self.createAgent( agentId, card )
		return request( 'PUT',
			string.format( '/agents/%s/cards/%s', self._domain, agentId ), card )
	end
	function self.updateAgent( agentId, card )
		return request( 'POST',
			string.format( '/agents/%s/cards/%s', self._domain, agentId ), card )
	end
	function self.deleteAgent( agentId )
		return request( 'DELETE',
			string.format( '/agents/%s/cards/%s', self._domain, agentId ) )
	end

	--------------------------------------------------------------------------------

	-- Skills
	function self.listSkills()
		return request( 'GET', string.format( '/agents/%s/skills', self._domain ) )
	end
	function self.getSkill( skillId )
		return request( 'GET',
			string.format( '/agents/%s/skills/%s', self._domain, skillId ) )
	end
	function self.createSkill( skillId, zipPath )
		return requestFile( 'PUT',
			string.format( '/agents/%s/skills/%s', self._domain, skillId ), zipPath )
	end
	function self.updateSkill( skillId, zipPath )
		return requestFile( 'POST',
			string.format( '/agents/%s/skills/%s', self._domain, skillId ), zipPath )
	end
	function self.deleteSkill( skillId )
		return request( 'DELETE',
			string.format( '/agents/%s/skills/%s', self._domain, skillId ) )
	end

	return self
end

return WFLumosRestClient
