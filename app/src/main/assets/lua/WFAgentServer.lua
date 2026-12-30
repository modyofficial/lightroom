--[[----------------------------------------------------------------------------

WFAgentServer.lua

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

--[[ Server lifecycle for the WF Agent server.

Manages starting and stopping the HTTP-based Agent server.
Uses WFRxHttpServer (civetweb) for the transport layer.
Writes the discovered port and pairing code to a temp file
for client autodiscovery.
]]

local KSPathUtils = require 'KSPathUtils'

local WFRxHttpServer = require 'WFRxHttpServer'
local WFCapabilities = require 'WFCapabilities'

local WFLogger = require 'WFLogger'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFAgentServer' )

--------------------------------------------------------------------------------

local WFAgentServer = {}

local kDefaultPort = 47682

local kPortFileName = 'wf_agent_port.json'

--------------------------------------------------------------------------------

local function generatePairCode()

	-- 6-digit numeric code for Bluetooth-style pairing.
	return math.random( 100000, 999999 )

end

--------------------------------------------------------------------------------

local function writePortFile( port, pairCode )

	local tempDir = KSPathUtils.getStandardFilePath( 'temp' )
	local portFilePath = KSPathUtils.child(
		tempDir, kPortFileName )

	local file = io.open( portFilePath, 'w' )

	if file then
		file:write( string.format(
			'{"port":%d,"pairCode":%d}',
			port, pairCode ) )
		file:close()
		logger:infof( 'Wrote port file: %s', portFilePath )
	else
		logger:warnf(
			'Failed to write port file: %s', portFilePath )
	end

	return portFilePath

end

--------------------------------------------------------------------------------

local function removePortFile()

	local tempDir = KSPathUtils.getStandardFilePath( 'temp' )
	local portFilePath = KSPathUtils.child(
		tempDir, kPortFileName )

	os.remove( portFilePath )

end

--------------------------------------------------------------------------------
-- LightKit port file: ~/Library/Application Support/Adobe/Lightroom CC/lightkit_port
-- Read by LrVMNimbus (lr-playground) for autodiscovery.

local kLightKitPortFileName = 'lightkit_port'

local function writeLightKitPortFile( port, pairCode )

	local appDataDir = KSPathUtils.getStandardFilePath( 'adobeAppData' )
	if not appDataDir then return end

	local filePath = KSPathUtils.child( appDataDir, kLightKitPortFileName )

	local file = io.open( filePath, 'w' )
	if file then
		file:write( string.format(
			'{"port":%d,"pairCode":%d}',
			port, pairCode ) )
		file:close()
		logger:infof( 'Wrote LightKit port file: %s', filePath )
	else
		logger:warnf(
			'Failed to write LightKit port file: %s', filePath )
	end

end

local function removeLightKitPortFile()

	local appDataDir = KSPathUtils.getStandardFilePath( 'adobeAppData' )
	if not appDataDir then return end

	os.remove( KSPathUtils.child( appDataDir, kLightKitPortFileName ) )

end

--------------------------------------------------------------------------------

function WFAgentServer.start( optPort )

	local port = optPort or kDefaultPort
	local pairCode = generatePairCode()

	local serverOptions = {
		listening_ports = tostring( port ),
	}

	logger:infof(
		'Starting Agent server on port %s', tostring( port ) )

	local httpServer = WFRxHttpServer.start(
		'WFAgentHttpHandlers.startRequest',
		serverOptions
	)

	local ports = httpServer:getPorts()
	local actualPort = ports[ 1 ]

	logger:infof(
		'Agent server listening on port %d', actualPort )
	logger:infof(
		'SDK pairing code: %d', pairCode )

	-- Register the pairing code with the HTTP handlers.
	local WFAgentHttpHandlers = require 'WFAgentHttpHandlers'
	WFAgentHttpHandlers.setPairCode( pairCode )

	local portFilePath = writePortFile( actualPort, pairCode )
	writeLightKitPortFile( actualPort, pairCode )

	-- Wrap the server to clean up on close.

	local wrappedServer = {
		_httpServer = httpServer,
		_portFilePath = portFilePath,
	}

	function wrappedServer:close()
		removePortFile()
		removeLightKitPortFile()
		self._httpServer:close()
		logger:info( 'Agent server stopped' )
	end

	function wrappedServer:getPorts()
		return self._httpServer:getPorts()
	end

	wrappedServer.registerCommand =
		function( _, name, handler, doc )
			WFAgentHttpHandlers.registerCommand(
				name, handler, doc )
		end

	return wrappedServer

end

--------------------------------------------------------------------------------

function WFAgentServer.startIfEnabled()

	local enabled = WFCapabilities.getCapability(
		'WFAgentServer.enabled' )

	if not enabled then
		logger:debug(
			'Agent server not enabled '
			.. '(WFAgentServer.enabled capability '
			.. 'is not set)' )
		return nil
	end

	return WFAgentServer.start()

end

--------------------------------------------------------------------------------

return WFAgentServer
