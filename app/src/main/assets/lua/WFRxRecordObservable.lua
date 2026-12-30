--[[----------------------------------------------------------------------------

WFRxRecordObservable.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

------------------------------------------------------------------------------]]

	-- WF.core.performance
local WFPerformanceReport = require 'WFPerformanceReport'


--------------------------------------------------------------------------------

return function( observable, key, optTable )
	
	local logs = optTable or {}
	logs[ 'isUnitTest' ] = true 
	return WFPerformanceReport.wrapObservable( key, observable, logs )

end
