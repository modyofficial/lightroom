--[[----------------------------------------------------------------------------

WFAgentBuiltinCommands.lua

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

--[[ Cross-cutting SDK commands that don't belong to a single domain.

Currently just sdk.syncStatus, which reads sync-state BehaviorSubjects
owned by the user model. Bootstrap passes in a snapshot callback so this
module stays decoupled from NmbUserModel.
]]

--------------------------------------------------------------------------------

local WFAgentBuiltinCommands = {}

--------------------------------------------------------------------------------
-- deps = {
--   syncStatus = function() -> table of sync flags
-- }

function WFAgentBuiltinCommands.create( deps )

	deps = deps or {}

	local commands = {}

	if deps.syncStatus then

		commands[ 'sdk.syncStatus' ] = {

			handler = function()
				local snapshot = deps.syncStatus()
				snapshot.success = true
				return snapshot
			end,

			doc = {
				description = 'Returns a point-in-time snapshot of all sync-related status streams.',
				params = {},
				example = {
					request = { command = 'sdk.syncStatus' },
					response = {
						success = true,
						syncStatus = 'synced',
						isLoggedIn = true,
						isOnline = true,
						syncPaused = false,
						isInitialSync = false,
						syncPending = false,
						uploadingMetadata = false,
						downloadingMetadata = false,
						uploadingBinaries = false,
						downloadingBinaries = false,
					},
				},
			},
		}

	end

	return { commands = commands }

end

--------------------------------------------------------------------------------

return WFAgentBuiltinCommands
