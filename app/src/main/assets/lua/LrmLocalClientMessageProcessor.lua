--[[----------------------------------------------------------------------------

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

	-- WF.core.utils
local WFCloseSupport = require 'WFCloseSupport'

	-- WF.core.lua.threading
local WFRequestDispatcher = require 'WFRequestDispatcher'

	-- LRM.models
local LrmLocalClientImp = require 'LrmLocalClientImp'

--------------------------------------------------------------------------------

local LrmLocalClientMessageProcessor = {}

--------------------------------------------------------------------------------

local valueFnEnv = {} -- disallow all function calls

--------------------------------------------------------------------------------

local function parseOptions( optionsString )

	local valueFn = loadstring( 'return ' .. optionsString )
	assert( type( valueFn ) == 'function' )
	setfenv( valueFn, valueFnEnv ) -- disallow all function calls
	
	return valueFn()
	
end

--------------------------------------------------------------------------------

local function isMetamethod( methodName )
	
	return string.find( methodName, "^__")	

end

--------------------------------------------------------------------------------

function LrmLocalClientMessageProcessor.initMessageProcessor( optionsString )

	local options = parseOptions( optionsString )

	local localClientImp = LrmLocalClientImp( options )

	LrmLocalClientMessageProcessor.attachMessageHandlers( localClientImp )

end

--------------------------------------------------------------------------------

function LrmLocalClientMessageProcessor.attachMessageHandlers( localClientImp )

	-- Register for cleanup at thread termination
	WFCloseSupport.mustCloseAtThreadTermination( localClientImp )

	-- Dynamic method registration
	local methods = localClientImp.listMethods()

	for _, methodName in ipairs( methods ) do
		if not isMetamethod( methodName ) then
			WFRequestDispatcher.onMessageDo {
				message = methodName,
				target = localClientImp,
			}
		end
	end

	-- Enable diagnostic logging
	WFRequestDispatcher.enableDiagnosticLogForRequestStats()

end

--------------------------------------------------------------------------------

return LrmLocalClientMessageProcessor
