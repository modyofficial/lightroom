--[[----------------------------------------------------------------------------

WFAgentCommands.lua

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

--[[ Command registry and dispatch for the agent SDK.

Domain modules export a commands table of { name -> { handler, doc } }.
This module aggregates them, dispatches by name, and bridges the registry
to a WFAgentServer instance.

Design rules for sdk.* commands:

  - Reads liberal, writes narrow. Don't take arbitrary subtype or
    payload; pin both. Templates: sdk.createAlbum, sdk.createStack,
    sdk.setRating.
  - Reuse WFCat* / WFCatUtils — handlers stay thin, helpers stay
    narrow.
  - IDs are string|number; thread maybeLocal* through WFCat* +
    WFCatIdUtils.
  - Return Oz transit shape. Single-doc reads run docValue through
    R.toOzShape; list reads lift each IndexStore row to the same
    { id, type, subtype, payload } envelope so DSL filters like
    .payload.name navigate natively. (R.toOzShape mirrors
    WFCatMetadataPusher.deltaForCreateDoc.)
  - Always envelope through WFAgentResponse (R.ok / R.fail /
    R.ensure / R.catchAsFail).

Capability gate:
    The agent server and its HTTP surface are gated by the
    `WFAgentServer.enabled` capability (WFCapabilities). The capability
    is OFF by default. It is turned on only in self-test / debug builds
    (e.g. MacSelfTestsAppDelegate.m). When off, bootstrap() returns nil
    and the HTTP server is never started.

Bootstrap:
    local handle = WFAgentCommands.bootstrap {
        catalog    = function() return currentCatalog end,
        syncStatus = function() return { isLoggedIn = ..., ... } end,
        force      = false,  -- optional; pass true to bypass the
                             -- capability flag (used by runtime
                             -- toggles in debug/developer builds).
    }
    -- handle is nil if the capability is off and force is not set,
    -- otherwise a WFAgentCommands instance that owns the server +
    -- client. Call handle:close() at teardown.

Session lifetime:
    Pairing: the server generates a random 6-digit pairing code at
    startup and writes it (plus the bound port) to
    <tempdir>/wf_agent_port.json. An agent process reads the file,
    calls PUT /sdk/pair with the code, and receives a session token.
    Token state lives in-memory in WFAgentHttpHandlers and is not
    persisted across process restarts.

    Per-request: command handlers return either a synchronous result
    table or an Rx Observable. Synchronous throws are caught by
    WFAgentHttpHandlers (returns 500 `command_error`). Observable
    errors are surfaced via the Observable's own `:catch` -- handlers
    that want to map errors to { success = false, error, detail }
    envelopes should catch inside the Rx chain. A handler's
    observable subscription is active only for the duration of the
    HTTP request; disconnecting the client does not cancel the
    in-flight catalog operation.

    Teardown: NmbUserModel:close() calls WFAgentCommands:close() which
    closes the client and server in order; in-flight requests receive
    whatever partial result Rx emits and no new requests are accepted.
]]

local WFLogger = require 'WFLogger'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFAgentCommands' )

--------------------------------------------------------------------------------

local WFAgentCommands = {}
WFAgentCommands.__index = WFAgentCommands

--------------------------------------------------------------------------------

function WFAgentCommands.create( agentClient )

	local self = setmetatable( {

		_client = agentClient,

		_commands = {},		-- name -> { handler, doc }

	}, WFAgentCommands )

	return self

end

--------------------------------------------------------------------------------
-- Builds the command registry (client + domain modules + built-ins) without
-- starting WFAgentServer. Always succeeds. Callers that want the HTTP agent
-- server use bootstrap() instead; callers bringing their own transport (e.g.
-- LightKit in Nimbus) use this and dispatch directly.

function WFAgentCommands.createRegistry( deps )

	local WFAgentClient = require 'WFAgentClient'

	local client = WFAgentClient.create( deps.catalog )

	local self = WFAgentCommands.create( client )
	self._ownedClient = client

	self:registerDomain( require 'WFAgentAlbumCommands' )
	self:registerDomain( require 'WFAgentAssetCommands' )
	self:registerDomain( require 'WFAgentStackCommands' )
	self:registerDomain( require 'WFAgentMetadataCommands' )
	self:registerDomain( require 'WFAgentCatalogCommands' )
	self:registerDomain( require 'WFAgentRenditionCommands' )
	self:registerDomain( require( 'WFAgentBuiltinCommands' ).create( {
		syncStatus = deps.syncStatus,
	} ) )

	return self
end

--------------------------------------------------------------------------------
-- Starts WFAgentServer (if capability enabled), builds the registry, and
-- bridges every command to the server. Returns nil if the capability is off.

function WFAgentCommands.bootstrap( deps )

	local WFAgentServer = require 'WFAgentServer'

	local server = deps.force
		and WFAgentServer.start()
		or WFAgentServer.startIfEnabled()

	if not server then
		return nil
	end

	local WFAgentHttpHandlers = require 'WFAgentHttpHandlers'
	WFAgentHttpHandlers.setCatalogAccessor( deps.catalog )

	local self = WFAgentCommands.createRegistry( deps )
	self._server = server
	self:bridgeToServer( server )

	return self
end

--------------------------------------------------------------------------------

function WFAgentCommands:close()

	if self._ownedClient then
		self._ownedClient:close()
		self._ownedClient = nil
	end

	if self._server then
		self._server:close()
		self._server = nil
	end

end

--------------------------------------------------------------------------------
-- Signals to WFCloseSupport.addCloseTarget that this instance can be
-- registered as a close target. Needed because our :close() method is
-- on the metatable (via __index), so supportsClose's rawget check
-- doesn't find it and falls through to :isClosable.

function WFAgentCommands.isClosable()
	return true
end

--------------------------------------------------------------------------------

function WFAgentCommands:registerDomain( domainModule )

	for name, entry in pairs( domainModule.commands ) do

		if self._commands[ name ] then
			logger:warnf( 'Overwriting existing command: %s', name )
		end

		self._commands[ name ] = entry

	end

end

--------------------------------------------------------------------------------

function WFAgentCommands:registerCommand( name, handler, doc )

	self._commands[ name ] = {
		handler = handler,
		doc = doc,
	}

end

--------------------------------------------------------------------------------

function WFAgentCommands:dispatch( commandName, params )

	local entry = self._commands[ commandName ]

	if not entry then
		return { success = false, error = 'unknown_command',
				 detail = string.format( 'No command registered with name: %s', commandName ) }
	end

	return entry.handler( self._client, params )

end

--------------------------------------------------------------------------------

function WFAgentCommands:bridgeToServer( agentServer )

	for name, entry in pairs( self._commands ) do

		local commandName = name
		local self_ = self

		agentServer:registerCommand( commandName, function( params )

			return self_:dispatch( commandName, params )

		end, entry.doc )

	end

end

--------------------------------------------------------------------------------

function WFAgentCommands:getDocumentation()

	local docs = {}

	for name, entry in pairs( self._commands ) do
		docs[ name ] = entry.doc
	end

	return docs

end

--------------------------------------------------------------------------------

function WFAgentCommands:commandNames()

	local names = {}

	for name in pairs( self._commands ) do
		names[ #names + 1 ] = name
	end

	table.sort( names )

	return names

end

--------------------------------------------------------------------------------

return WFAgentCommands
