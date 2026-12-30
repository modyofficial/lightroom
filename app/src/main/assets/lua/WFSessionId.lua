--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

--[[
	\brief Session UUID management for WF.

	Provides a globally accessible session UUID that changes on login state
	transitions. The UUID is stored in WFCapabilities, making it accessible
	from all message processors.

	The session UUID is intended to be included in worker thread names for
	debugging and diagnostics purposes. Each call to setSessionId() generates
	a new UUID, allowing differentiation between sessions.
]]

local WFCapabilities = require 'WFCapabilities'
local KSIdGenerator = require 'KSIdGenerator'

local kSessionUuidKey = 'WF.sessionUuid'

local WFSessionId = {}

--[[
	\brief Set a new session UUID.

	Generates a new UUID and stores it in WFCapabilities. This should be called
	on login state changes to differentiate sessions.

	\return The generated session UUID string
]]
function WFSessionId.setSessionId()
	local sessionUuid = KSIdGenerator.uuidInLowercaseHex()
	WFCapabilities.setCapability( kSessionUuidKey, sessionUuid )
	return sessionUuid
end

--[[
	\brief Get the current session UUID.

	\return The session UUID string, or nil if not set
]]
function WFSessionId.getSessionId()
	return WFCapabilities.getCapability( kSessionUuidKey )
end

--[[
	\brief Get a shortened version of the session UUID suitable for thread names.

	Returns the first 8 characters of the session UUID, or nil if not set.

	\return The shortened session UUID string, or nil if not set
]]
function WFSessionId.getShortSessionId()
	local sessionUuid = WFSessionId.getSessionId()
	if sessionUuid then
		return string.sub( sessionUuid, 1, 8 )
	end
	return nil
end

return WFSessionId
