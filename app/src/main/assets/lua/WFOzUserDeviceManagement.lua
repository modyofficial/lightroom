--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2016 Adobe Systems Incorporated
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

local Rx = require 'Rx'

--============================================================================--

--[[
This namespace contains functions to manage the management of iOS push service device tokens
]]--

-- @mark WFOzUserDeviceManagement namespace

local WFOzUserDeviceManagement = {}

--------------------------------------------------------------------------------

function WFOzUserDeviceManagement.deleteDeviceToken( wfUser, compareTokenUrl )

	-- Oz retires their current device token APIs in favor of functionality ANS
	-- offers.
	-- We make our current APIs a no-op, but leave them
	-- in place for a future integration with ANS
	return Rx.Observable.just( wfUser )
	
end

--------------------------------------------------------------------------------

WFOzUserDeviceManagement.registerDeviceToken = function( wfUser, token )

	-- Oz retires their current device token APIs in favor of functionality ANS
	-- offers.
	-- We make our current APIs a no-op, but leave them
	-- in place for a future integration with ANS
	return Rx.Observable.just( wfUser )
	
end

--------------------------------------------------------------------------------

return WFOzUserDeviceManagement
