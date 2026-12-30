--[[----------------------------------------------------------------------------

WFAgentMetadataCommandsTest.lua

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
local Rx = require 'Rx'

local WFAgentClient = require 'WFAgentClient'
local WFAgentMetadataCommands = require 'WFAgentMetadataCommands'

--------------------------------------------------------------------------------

local WFAgentMetadataCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentMetadataCommands.commands[ name ]
end

--------------------------------------------------------------------------------

local function clientWithCatalog()
	return WFAgentClient.create( function() return {} end )
end

--------------------------------------------------------------------------------

function WFAgentMetadataCommandsTest.rxTestNoCatalog( rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.setMetadata' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'no_catalog', result.error )

end

--------------------------------------------------------------------------------

function WFAgentMetadataCommandsTest.rxTestMissingAssetId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.setMetadata' ).handler(
		client, { formatterId = 'com.adobe.caption' } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentMetadataCommandsTest.rxTestMissingFormatterId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	for _, params in ipairs( {
		{ assetId = 1 },
		{ assetId = 1, formatterId = '' },
	} ) do
		local result = commandFor( 'sdk.setMetadata' ).handler(
			client, params )

		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'missing_formatter_id', result.error )
	end

end

--------------------------------------------------------------------------------

-- WF-2939: sdk.setMetadata writes an arbitrary user-supplied value into a synced
-- overlay. The handler strips control characters from the value (multi-line, so
-- tabs/newlines survive) before delegating to WFCatFormattedMetadata.setMetadata.

function WFAgentMetadataCommandsTest.rxTestSetMetadataSanitizesValue( rxTest )

	local client = clientWithCatalog()

	-- Stub WFCatFormattedMetadata so we can capture the value the handler passes
	-- through, then restore it after the test.
	local realFormattedMetadata = package.loaded[ 'WFCatFormattedMetadata' ]

	local capturedValue

	package.loaded[ 'WFCatFormattedMetadata' ] = {
		setMetadata = function( _, _, _, value )
			capturedValue = value
			return Rx.Observable.just( true )
		end,
	}

	rxTest:finally( function()
		package.loaded[ 'WFCatFormattedMetadata' ] = realFormattedMetadata
		client:close()
	end )

	local rawValue = "line1\1\r\nline2\ttab"
	local expectedValue = "line1\nline2\ttab"

	rxTest:waitFor( commandFor( 'sdk.setMetadata' ).handler( client, {
		assetId = 1,
		formatterId = 'com.adobe.caption',
		value = rawValue,
	} ) )

	rxTest:expectEqual( expectedValue, capturedValue )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentMetadataCommandsTest', WFAgentMetadataCommandsTest )
