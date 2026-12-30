--[[----------------------------------------------------------------------------

WFAgentSession.lua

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

--[[ Session for the WF Agent server.

Each session holds a reference to an API surface (a table of named
functions) and dispatches incoming requests by message name.
]]

local KSIdGenerator = require 'KSIdGenerator'

--------------------------------------------------------------------------------

local WFAgentSession = {}
WFAgentSession.__index = WFAgentSession

--------------------------------------------------------------------------------

local function buildResult( requestId, success, ... )

	return {
		requestId = requestId,
		success = success,
		response = { ... },
	}

end

--------------------------------------------------------------------------------

function WFAgentSession.create( apiSurface )

	local self = setmetatable( {

		_sessionId = KSIdGenerator.uuidInLowercaseHexWithHyphens(),

		_functions = apiSurface,

		_isClosed = false,

	}, WFAgentSession )

	return self

end

--------------------------------------------------------------------------------

function WFAgentSession:getSessionId()

	return self._sessionId

end

--------------------------------------------------------------------------------

function WFAgentSession:handleRequest( request )

	if self._isClosed then
		return buildResult( request.requestId, false,
			'session_closed' )
	end

	local requestId = request.requestId

	if not requestId then
		return buildResult( nil, false, 'missing_request_id' )
	end

	if not request.message then
		return buildResult( requestId, false, 'missing_message' )
	end

	if request.message == 'document' then
		return self:_document( request )
	end

	local entry = self._functions[ request.message ]

	if not entry then
		return buildResult( requestId, false, 'invalid_request' )
	end

	local args = request.params or {}
	local ok, value = pcall( entry.fn, unpack( args ) )

	if ok then
		return buildResult( requestId, true, value )
	end

	return buildResult( requestId, false, tostring( value ) )

end

--------------------------------------------------------------------------------

function WFAgentSession:close()

	self._isClosed = true

end

--------------------------------------------------------------------------------

function WFAgentSession:_document( request )

	local requestId = request.requestId
	local params = request.params or {}
	local fnName = params[ 1 ]

	if fnName then

		local entry = self._functions[ fnName ]

		if entry then
			return buildResult( requestId, true,
				entry.description )
		end

		return buildResult( requestId, false,
			'documentation_error' )

	end

	-- List all available functions

	local lines = {}

	for name, entry in pairs( self._functions ) do
		lines[ #lines + 1 ] = name .. ' -- ' .. entry.description
	end

	table.sort( lines )

	return buildResult( requestId, true,
		table.concat( lines, '\n' ) )

end

--------------------------------------------------------------------------------

return WFAgentSession
