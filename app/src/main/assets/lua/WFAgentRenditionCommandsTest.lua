--[[----------------------------------------------------------------------------

WFAgentRenditionCommandsTest.lua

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

local WFRxTestCase = require 'WFRxTestCase'

local WFAgentClient = require 'WFAgentClient'
local WFAgentRenditionCommands = require 'WFAgentRenditionCommands'

--------------------------------------------------------------------------------

local WFAgentRenditionCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentRenditionCommands.commands[ name ]
end

--------------------------------------------------------------------------------

local function clientWithCatalog()
	return WFAgentClient.create( function() return {} end )
end

--------------------------------------------------------------------------------

function WFAgentRenditionCommandsTest.rxTestNoCatalog( rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	local result =
		commandFor( 'sdk.assetRendition' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'no_catalog', result.error )

end

--------------------------------------------------------------------------------

function WFAgentRenditionCommandsTest.rxTestMissingAssetId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result =
		commandFor( 'sdk.assetRendition' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_id', result.error )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentRenditionCommandsTest', WFAgentRenditionCommandsTest )
