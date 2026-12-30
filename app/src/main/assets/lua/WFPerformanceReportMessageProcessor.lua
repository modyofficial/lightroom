--[[----------------------------------------------------------------------------

WFPerformanceReportMessageProcessor.lua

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

	-- WF.core.lua.threading
local WFRequestDispatcher = require 'WFRequestDispatcher'

	-- WF.core.utils
local WFCapabilities = require 'WFCapabilities'

--============================================================================--

-- @mark WFPerformanceReportMessageProcessor namespace

local WFPerformanceReportMessageProcessor = {}

--------------------------------------------------------------------------------

function WFPerformanceReportMessageProcessor.initMessageProcessor()

	local performanceReportImp = WFCapabilities.getCapability( 'WFPerformanceReportImpModule' ) or
									'WFPerformanceReportImp'
									
	local perfReportImp = require( performanceReportImp )()

	WFPerformanceReportMessageProcessor.attachMessageHandlers( perfReportImp )

end

--------------------------------------------------------------------------------

function WFPerformanceReportMessageProcessor.attachMessageHandlers( perfReportImp )

	WFRequestDispatcher.onMessageDo {
		message = 'recordSingleValue',
		target = perfReportImp,
	}

	WFRequestDispatcher.onMessageDo {
		message = 'retrieve',
		target = perfReportImp,
	}
	
	WFRequestDispatcher.onMessageDo {
		message = 'sendPerfData',
		target = perfReportImp,
	}
	
	WFRequestDispatcher.onMessageDo {
		message = 'clearPerfReport',
		target = perfReportImp,
	}
	
	WFRequestDispatcher.onMessageDo {
		message = 'newPerformanceReport',
		target = perfReportImp,
	}


end

--------------------------------------------------------------------------------

return WFPerformanceReportMessageProcessor
