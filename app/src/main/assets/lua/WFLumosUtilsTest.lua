--[[----------------------------------------------------------------------------

WFLumosUtilsTest.lua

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

local WFRxTestCase = require 'WFRxTestCase'
local WFLumosUtils = require 'WFLumosUtils'

local WFLumosUtilsTest = {}

function WFLumosUtilsTest.rxTestHostForEnv()
	assert( WFLumosUtils.hostForEnv( WFLumosUtils.Env.PROD )
		== WFLumosUtils.PROD_HOST )
	assert( WFLumosUtils.hostForEnv( WFLumosUtils.Env.STAGE )
		== WFLumosUtils.STAGE_HOST )
	assert( WFLumosUtils.hostForEnv( 'unknown' ) == WFLumosUtils.PROD_HOST )
end

function WFLumosUtilsTest.rxTestRestBaseUrlForEnv()
	assert( WFLumosUtils.restBaseUrlForEnv( WFLumosUtils.Env.PROD )
		== 'https://photos.adobe.io/v2' )
	assert( WFLumosUtils.restBaseUrlForEnv( WFLumosUtils.Env.STAGE )
		== 'https://photos-stage.adobe.io/v2' )
end

return WFRxTestCase.wrapSuite( 'WFLumosUtilsTest', WFLumosUtilsTest )
