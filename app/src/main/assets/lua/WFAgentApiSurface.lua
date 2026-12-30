--[[----------------------------------------------------------------------------

WFAgentApiSurface.lua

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

--[[ Root API surface for the WF Agent server.

Returns a flat table of named functions that WFAgentSession dispatches to
by message name. Each entry carries a function and a description string
for remote documentation.
]]

--------------------------------------------------------------------------------

local WFAgentApiSurface = {}

--------------------------------------------------------------------------------

function WFAgentApiSurface.create()

	return {

		ping = {
			fn = function()
				return 'pong'
			end,
			description = 'Returns "pong". Used to verify the connection is alive.',
		},

		echo = {
			fn = function( value )
				return value
			end,
			description = 'Returns the given value unchanged.',
		},

		version = {
			fn = function()
				return require( 'WFPlatformInfo' ).getFrameworkVersion()
			end,
			description = 'Returns the WF version string.',
		},

		status = {
			fn = function()
				return {
					initialized = true,
				}
			end,
			description = 'Returns a table describing the current server status.',
		},

	}

end

--------------------------------------------------------------------------------

return WFAgentApiSurface
