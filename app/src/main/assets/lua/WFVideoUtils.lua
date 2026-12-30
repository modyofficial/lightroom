--[[----------------------------------------------------------------------------

WFVideoUtils.lua

--------------------------------------------------------------------------------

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

	-- WF.oz_client.catalog
local WFOzContentTypes = require 'WFOzContentTypes'

--==============================================================================

local WFVideoUtils = {}

--------------------------------------------------------------------------------
--[[!
	\brief Container for all video related utility functions,
	so that these doesn't have to be duplicated everywhere.

]]--
function WFVideoUtils.isVideoFile( filePath )
	local extension = filePath:match( "%.([^%.]+)$" ):lower()
	local contentType = WFOzContentTypes.contentTypeForExtention( extension )
	
	return WFOzContentTypes.isVideo( contentType )
end

--==============================================================================

return WFVideoUtils
