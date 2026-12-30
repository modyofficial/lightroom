--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2020 Adobe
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

local LrmOzMaintenanceModelImp = {}

--==============================================================================

function LrmOzMaintenanceModelImp:getOzMaintenanceNotificationStream( _, optArgs )

	local result = self.catalog:getSyncClientStream()
			:flatMapLatest( function( syncClient )
				return syncClient and syncClient:getOzMaintenanceNotificationStream( optArgs )
					or Rx.Observable.empty()
			end )

	return {
		value = result
	}

end

--------------------------------------------------------------------------------

return LrmOzMaintenanceModelImp
