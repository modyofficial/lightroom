--[[----------------------------------------------------------------------------

WFRxScheduler.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2018 Adobe Systems Incorporated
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

return require 'WFRxSchedulerImp'
	-- SPAM [jandrew 2018-08-10]: This level of indirection allows us to superclass
	-- this class in the LrCC Desktop UI process via AgWFCodeLoader, and avoid
	-- stack overflow issues.