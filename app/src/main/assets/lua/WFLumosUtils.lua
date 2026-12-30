--[[----------------------------------------------------------------------------

WFLumosUtils.lua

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

----------------------------------------------------------------------------]]--

--[[
	Shared constants and helpers for the Lightroom cloud Skilled-Agents
	(Lumos) service. Lumos is hosted on the same photos Oz endpoints as
	catalog sync; platform code maps its own environment detection to one
	of the Env values below and resolves URLs through these helpers.
]]

local WFLumosUtils = {}

WFLumosUtils.Env = {
	PROD  = 'prod',
	STAGE = 'stage',
}

WFLumosUtils.PROD_HOST  = 'https://photos.adobe.io'
WFLumosUtils.STAGE_HOST = 'https://photos-stage.adobe.io'
WFLumosUtils.API_VERSION = 'v2'

--- Returns the photos host for a Lumos environment (no API version suffix).
function WFLumosUtils.hostForEnv( env )
	if env == WFLumosUtils.Env.STAGE then
		return WFLumosUtils.STAGE_HOST
	end
	return WFLumosUtils.PROD_HOST
end

--- Returns the REST base URL ({host}/v2) for a Lumos environment.
function WFLumosUtils.restBaseUrlForEnv( env )
	return string.format( '%s/%s', WFLumosUtils.hostForEnv( env ), WFLumosUtils.API_VERSION )
end

return WFLumosUtils
