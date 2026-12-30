--[[----------------------------------------------------------------------------

NmbClearCacheUtils.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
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

local Rx = require 'Rx'
local Observable = Rx.Observable

--------------------------------------------------------------------------------

local NmbClearCacheUtils = {}

--------------------------------------------------------------------------------

--[[!
	\brief Clear cache on all volume agents (main volume and any custom
		originals/proxies locations).

	This ensures that when users have custom storage locations for originals
	or proxies, the Clear Cache operation will purge files from those locations
	as well as the main volume (NMB-22934).

	\param wfCatalog (WFCatalog) The catalog containing volume agents.

	\return Observable<true> Fires with true upon completion.
--]]

function NmbClearCacheUtils.clearCacheOnAllVolumes( wfCatalog )

	local allVolumeAgents = wfCatalog:getAllVolumeAgents()

	local clearCacheObservables = {}

	for _, volumeAgent in pairs( allVolumeAgents ) do
		table.insert( clearCacheObservables, volumeAgent:clearCache() )
	end

	-- If there are no volume agents, return true

	if #clearCacheObservables == 0 then
		return Observable.just( true )
	end

	-- Wait for all volume agents to complete their clear cache operations

	return Observable.combineLatest( unpack( clearCacheObservables ) )
		:map( function( ... )
			return true
		end )

end

--------------------------------------------------------------------------------

return NmbClearCacheUtils

