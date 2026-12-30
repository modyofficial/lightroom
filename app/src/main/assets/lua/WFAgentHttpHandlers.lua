--[[----------------------------------------------------------------------------

WFAgentHttpHandlers.lua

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

--[[ HTTP route handlers for the WF Agent server.

Follows the WFRxHttpServerTestHandlers pattern: an array of
{pattern, methods, handler} tuples dispatched by WFRxHttpServerUtils.
]]

local Rx = require 'Rx'

local KSJsonDecoder = require 'KSJsonDecoder'
local KSJsonEncoder = require 'KSJsonEncoder'

local WFRxHttpServerUtils = require 'WFRxHttpServerUtils'

local WFCapabilities = require 'WFCapabilities'

local WFAgentSession = require 'WFAgentSession'
local WFAgentApiSurface = require 'WFAgentApiSurface'
local WFDslOzWFRuntime = require 'WFDslOzWFRuntime'

--------------------------------------------------------------------------------

-- Module-level session storage: sessionId -> { session, lastActivity }

local _sessions = {}

-- Registered app-level commands: name -> { handler, doc }

local _commands = {}

-- Pairing state

local _pairCode = nil			-- 6-digit pairing code
local _pairedTokens = {}		-- token -> true

-- LightKit catalog accessor: set by WFAgentCommands.bootstrap via
-- WFAgentHttpHandlers.setCatalogAccessor. Used by POST /execute.

local _catalogAccessor = nil

-- The scratch db for /execute + /db/bootstrap lives in WFDslOzWFRuntime, shared
-- with the WebSocket transport (NmbRootModel). Both go through
-- WFDslOzWFRuntime.lightKitExecute / .lightKitBootstrapDb so `db` state and
-- read-your-writes are identical regardless of transport.

local KSIdGenerator = require 'KSIdGenerator'

--------------------------------------------------------------------------------

local function jsonResponse( statusCode, body )
	return Rx.Observable.just {
		statusCode = statusCode,
		contentType = 'application/json',
		data = KSJsonEncoder.prettyPrint( body ),
	}
end

--------------------------------------------------------------------------------

local function getSession( sessionId )

	local entry = _sessions[ sessionId ]

	if not entry then
		return nil
	end

	entry.lastActivity = os.time()
	return entry.session
end

--------------------------------------------------------------------------------

local function parseJsonBody( info )

	if not info.postData or info.postData == '' then
		return nil
	end

	local ok, body = pcall( KSJsonDecoder.decodeWebSafeJson_stripNull, info.postData )

	if not ok then
		return nil
	end

	return body
end

--------------------------------------------------------------------------------

local handlers = {

	-- Health check (no session required)

	{ '^/sdk/health$', { 'GET' }, function( _, _ )

		return jsonResponse( 200, {
			status = 'ok',
			sessions = 0,
		} )

	end },

	-- Pairing endpoint: agent sends the pairing code,
	-- receives a session token.

	{ '^/sdk/pair$', { 'PUT' }, function( _, info )

		local body = parseJsonBody( info )

		if not body or not body.code then
			return jsonResponse( 400, {
				success = false,
				error = 'missing_code',
				detail = 'params.code is required '
					.. '(6-digit pairing code from '
					.. '/tmp/wf_agent_port.json)',
			} )
		end

		local code = tonumber( body.code )

		if not _pairCode or code ~= _pairCode then
			return jsonResponse( 403, {
				success = false,
				error = 'invalid_code',
				detail = 'Pairing code does not match.',
			} )
		end

		local token =
			KSIdGenerator.uuidInLowercaseHex()

		_pairedTokens[ token ] = true

		return jsonResponse( 200, {
			success = true,
			token = token,
		} )

	end },

	-- Command documentation (no token required for
	-- discovery -- agents need this before pairing)

	{ '^/sdk/commands$', { 'GET' }, function( _, _ )

		local commands = {}

		for name, entry in pairs( _commands ) do
			commands[ name ] = entry.doc or { description = '(no documentation)' }
		end

		return jsonResponse( 200, {
			commands = commands,
		} )

	end },

	-- Execute a registered app-level command.
	-- Requires a valid session token from /sdk/pair.

	{ '^/sdk/command$', { 'PUT' }, function( _, info )

		local body = parseJsonBody( info )

		if not body then
			return jsonResponse( 400, {
				error = 'invalid_json',
			} )
		end

		-- Validate session token.
		-- Accept in body.token or X-SDK-Token header.

		local token = body.token

		if not token and info.headers then
			token = info.headers[ 'X-SDK-Token' ]
				or info.headers[ 'x-sdk-token' ]
		end

		if _pairCode and not _pairedTokens[ token ] then
			return jsonResponse( 403, {
				success = false,
				error = 'not_paired',
				detail = 'A valid session token is '
					.. 'required. Call PUT /sdk/pair '
					.. 'with the pairing code first.',
			} )
		end

		local commandName = body.command

		if not commandName then
			return jsonResponse( 400, { error = 'missing_command' } )
		end

		local entry = _commands[ commandName ]

		if not entry then
			return jsonResponse( 404, {
				error = 'unknown_command',
				command = commandName,
				available = ( function()
					local names = {}
					for name in pairs( _commands ) do
						names[ #names + 1 ] = name
					end
					table.sort( names )
					return names
				end )(),
			} )
		end

		local ok, result = pcall( entry.handler, body.params or {} )

		if not ok then
			return jsonResponse( 500, {
				error = 'command_error',
				detail = tostring( result ),
			} )
		end

		-- Support commands that return an Observable (for async queries).
		-- :take( 1 ) pins the one-shot contract locally: the subscription
		-- disposes as soon as the command produces its response, so no
		-- chain stays hot past the HTTP write.
		if type( result ) == 'table' and result.subscribe then
			return result
				:take( 1 )
				:map( function( asyncResult )
					return {
						statusCode = 200,
						contentType = 'application/json',
						data = KSJsonEncoder.prettyPrint( asyncResult ),
					}
				end )
		end

		return jsonResponse( 200, result )

	end },

	-- Rendition file download (no session required)
	-- Serves the local proxy rendition JPEG for a given asset ID.

	{ '^/sdk/rendition/([%w]+)$', { 'GET' }, function( _, info )

		local assetId = info.matches[ 1 ]

		local entry = _commands[ 'sdk.assetRendition' ]

		if not entry then
			return jsonResponse( 503, {
				error = 'command_not_registered',
				detail = 'sdk.assetRendition is not yet available (catalog may not be ready).',
			} )
		end

		local ok, result = pcall( entry.handler, { assetId = assetId } )

		if not ok then
			return jsonResponse( 500, {
				error = 'command_error',
				detail = tostring( result ),
			} )
		end

		-- The handler returns an Observable for async index store queries.
		-- :take( 1 ) disposes the subscription after the single emission.
		if type( result ) == 'table' and result.subscribe then
			return result
				:take( 1 )
				:map( function( asyncResult )

					if not asyncResult.success then
						return {
							statusCode = 404,
							contentType = 'application/json',
							data = KSJsonEncoder.prettyPrint( asyncResult ),
						}
					end

					return {
						contentType = 'image/jpeg',
						filePath = asyncResult.filePath,
					}

				end )
		end

		if not result.success then
			return jsonResponse( 404, result )
		end

		return Rx.Observable.just {
			contentType = 'image/jpeg',
			filePath = result.filePath,
		}

	end },

	-- Create session

	{ '^/sdk/session$', { 'PUT' }, function( _, _ )

		local apiSurface = WFAgentApiSurface.create()
		local session = WFAgentSession.create( apiSurface )
		local sessionId = session:getSessionId()

		_sessions[ sessionId ] = {
			session = session,
			lastActivity = os.time(),
		}

		return jsonResponse( 200, {
			sessionId = sessionId,
		} )

	end },

	-- Session info / alive check

	{ '^/sdk/session/([%w%-]+)$', { 'GET' }, function( _, info )

		local sessionId = info.matches[ 1 ]
		local session = getSession( sessionId )

		if not session then
			return jsonResponse( 404, {
				error = 'session_not_found',
			} )
		end

		return jsonResponse( 200, {
			sessionId = sessionId,
		} )

	end },

	-- Destroy session

	{ '^/sdk/session/([%w%-]+)$', { 'DELETE' }, function( _, info )


		local sessionId = info.matches[ 1 ]
		local entry = _sessions[ sessionId ]

		if not entry then
			return jsonResponse( 404, {
				error = 'session_not_found',
			} )
		end

		entry.session:close()
		_sessions[ sessionId ] = nil

		return jsonResponse( 200, {
			closed = true,
		} )

	end },

	-- Execute command

	{ '^/sdk/execute$', { 'PUT' }, function( _, info )

		local body = parseJsonBody( info )

		if not body then
			return jsonResponse( 400, {
				error = 'invalid_json',
			} )
		end

		local sessionId = body.sessionId

		if not sessionId then
			return jsonResponse( 400, {
				error = 'missing_session_id',
			} )
		end

		local session = getSession( sessionId )

		if not session then
			return jsonResponse( 404, {
				error = 'session_not_found',
			} )
		end

		local result = session:handleRequest( body )
		return jsonResponse( 200, result )

	end },

	-- LightKit: pairing (POST /pair). Same logic as PUT /sdk/pair;
	-- LrVMNimbus sends POST so we register a separate route.

	{ '^/pair$', { 'POST' }, function( _, info )

		local body = parseJsonBody( info )

		if not body or not body.code then
			return jsonResponse( 400, {
				success = false,
				error   = 'missing_code',
				detail  = 'params.code is required (6-digit pairing code from lightkit_port)',
			} )
		end

		local code = tonumber( body.code )

		if not _pairCode or code ~= _pairCode then
			return jsonResponse( 403, {
				success = false,
				error   = 'invalid_code',
				detail  = 'Pairing code does not match.',
			} )
		end

		local token = KSIdGenerator.uuidInLowercaseHex()
		_pairedTokens[ token ] = true

		return jsonResponse( 200, {
			success = true,
			token   = token,
		} )

	end },

	-- LightKit: bootstrap a scratch db with a schema.
	-- Body is JSON: { tables: { tableName: { columns: {...}, primaryKey: "..." } },
	-- force: <bool, optional> }. Without force = true, a call after the scratch
	-- db has already been bootstrapped is a no-op (see
	-- WFDslOzWFRuntime.lightKitBootstrapDb) -- a harness that calls/polls this
	-- endpoint repeatedly no longer wipes the scratch db on every call.
	-- body.force is coerced with == true rather than passed through raw: JSON
	-- lets a client send any truthy-in-Lua value (0, "no", {}) for force, which
	-- would otherwise wipe the scratch db unintentionally.

	{ '^/db/bootstrap$', { 'POST' }, function( _, info )

		-- Gate behind a paired client, like /execute. This handler mutates
		-- shared scratch state and feeds identifiers into CREATE TABLE DDL, so
		-- it must not be reachable by an unpaired caller.
		local hasPairedClient = false
		for _ in pairs( _pairedTokens ) do
			hasPairedClient = true
			break
		end
		if not hasPairedClient then
			return jsonResponse( 401, {
				error  = 'unauthorized',
				detail = 'No paired client. POST /pair first.',
			} )
		end

		local body = parseJsonBody( info )

		if not body or not body.tables then
			return jsonResponse( 400, {
				error  = 'invalid_schema',
				detail = 'Body must be JSON with a "tables" object.',
			} )
		end

		local ok, result = pcall(
			WFDslOzWFRuntime.lightKitBootstrapDb, body, body.force == true )

		if not ok then
			return jsonResponse( 400, {
				error  = 'invalid_schema',
				detail = tostring( result ),
			} )
		end

		return jsonResponse( 200, result )

	end },

	-- LightKit: execute a raw DSLOzPath script. Bearer token required.
	-- Body is the plain-text script; result is the DSL return value as JSON.

	{ '^/execute$', { 'POST' }, function( _, info )

		if not WFCapabilities.getCapability( 'WFAgentServer.executeEnabled' ) then
			return jsonResponse( 403, {
				error  = 'not_enabled',
				detail = '/execute requires WFAgentServer.executeEnabled capability.',
			} )
		end

		-- The civetweb bridge does not expose request headers to Lua, so we
		-- cannot validate the Bearer token sent by LrVMNimbus. Instead, require
		-- that at least one pairing has been completed (i.e. _pairedTokens is
		-- non-empty). The server is loopback-only so this is acceptable for
		-- the spike.
		local hasPairedClient = false
		for _ in pairs( _pairedTokens ) do
			hasPairedClient = true
			break
		end

		if not hasPairedClient then
			return jsonResponse( 401, {
				error  = 'unauthorized',
				detail = 'No paired client. POST /pair first.',
			} )
		end

		local script = info.postData

		if not script or script == '' then
			return jsonResponse( 400, {
				error  = 'missing_script',
				detail = 'Request body must be the DSL script text.',
			} )
		end

		local catalog = _catalogAccessor and _catalogAccessor()

		if not catalog then
			return jsonResponse( 503, {
				error  = 'catalog_not_ready',
				detail = 'No catalog open. Is Lightroom signed in?',
			} )
		end

		-- The shared recipe (WFDslOzWFRuntime.lightKitExecute) emits the RAW DSL
		-- result value; this transport serializes it to the JSON string the node
		-- client parses (lightKitSerialize carries the empty-list / null fixup),
		-- then wraps it in an HTTP response.
		--
		-- pcall'd like the /db/bootstrap handler above and NmbRootModel's
		-- parseDSLScript submodel: lightKitExecute can fail with a synchronous
		-- throw (e.g. a scratch-db setup failure), not just an Observable
		-- onError, and WFRxHttpServerUtils.startRequest only wraps a raw Lua
		-- error in a bare Observable.throw( 500, err ) -- not the {statusCode,
		-- data} shape this transport needs to produce a JSON body.
		local ok, obs = pcall( WFDslOzWFRuntime.lightKitExecute, catalog, script )

		if not ok then
			return jsonResponse( 500, { error = tostring( obs ) } )
		end

		return obs
			:map( function( result )
				return {
					statusCode  = 200,
					contentType = 'application/json',
					data        = WFDslOzWFRuntime.lightKitSerialize( result ),
				}
			end )
			:catch( function( err )
				return Rx.Observable.just {
					statusCode  = 500,
					contentType = 'application/json',
					data        = KSJsonEncoder.prettyPrint( {
						error = tostring( err ),
					} ),
				}
			end )

	end },

	-- Document API

	{ '^/sdk/document$', { 'PUT' }, function( _, info )

		local body = parseJsonBody( info )

		if not body then
			return jsonResponse( 400, {
				error = 'invalid_json',
			} )
		end

		local sessionId = body.sessionId

		if not sessionId then
			return jsonResponse( 400, {
				error = 'missing_session_id',
			} )
		end

		local session = getSession( sessionId )

		if not session then
			return jsonResponse( 404, {
				error = 'session_not_found',
			} )
		end

		local request = {
			requestId = body.requestId,
			message = 'document',
			object = body.object,
			params = body.params,
		}

		local result = session:handleRequest( request )
		return jsonResponse( 200, result )

	end },
}

--------------------------------------------------------------------------------

local WFAgentHttpHandlers = {}

function WFAgentHttpHandlers.startRequest( uri, requestParams, ... )

	return {
		value = WFRxHttpServerUtils.startRequest( handlers, uri, requestParams, ... )
	}

end

function WFAgentHttpHandlers.registerCommand( name, handler, doc )
	_commands[ name ] = { handler = handler, doc = doc }
end

function WFAgentHttpHandlers.setPairCode( code )
	_pairCode = code
end

function WFAgentHttpHandlers.setCatalogAccessor( fn )
	_catalogAccessor = fn
end

--------------------------------------------------------------------------------
-- Test helpers

function WFAgentHttpHandlers._resetForTests()
	for _, entry in pairs( _sessions ) do
		entry.session:close()
	end
	_sessions = {}
	-- Reset pairing and scratch-db state too, so tests start isolated: the
	-- /db/bootstrap auth gate keys off any-paired-client, and a leaked scratch
	-- db would otherwise persist across tests.
	_pairedTokens = {}
	WFDslOzWFRuntime.lightKitResetScratchDb()
end

--------------------------------------------------------------------------------

return WFAgentHttpHandlers
