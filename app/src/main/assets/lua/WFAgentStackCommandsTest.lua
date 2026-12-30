--[[----------------------------------------------------------------------------

WFAgentStackCommandsTest.lua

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
local WFAgentStackCommands = require 'WFAgentStackCommands'

--------------------------------------------------------------------------------

local WFAgentStackCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentStackCommands.commands[ name ]
end

--------------------------------------------------------------------------------

local function clientWithCatalog()
	return WFAgentClient.create( function() return {} end )
end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestNoCatalogErrors( rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	for _, name in ipairs( {
		'sdk.stackList',
		'sdk.createStack',
		'sdk.deleteStack',
		'sdk.addAssetsToStack',
		'sdk.removeAssetsFromStack',
		'sdk.setStackCover',
	} ) do
		local entry = commandFor( name )
		rxTest:expectTrue( entry ~= nil )

		local result = entry.handler( client, {} )
		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'no_catalog', result.error )
	end

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestCreateStackMissingAssetIds( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.createStack' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_ids', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestCreateStackTooFewAssets( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.createStack' ).handler(
		client, { assetIds = { 'aabb1122aabb1122aabb1122aabb1122' } } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'too_few_assets', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestDeleteStackMissingStackId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.deleteStack' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_stack_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestAddAssetsToStackMissingStackId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.addAssetsToStack' ).handler(
		client, { assetIds = { 'aa' } } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_stack_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestAddAssetsToStackMissingAssetIds( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.addAssetsToStack' ).handler(
		client, { stackId = 1 } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_ids', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestRemoveAssetsFromStackMissingStackId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.removeAssetsFromStack' ).handler(
		client, { assetIds = { 'aa' } } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_stack_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestSetStackCoverMissingStackId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.setStackCover' ).handler(
		client, { assetId = 'aa' } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_stack_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestSetStackCoverMissingAssetId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.setStackCover' ).handler(
		client, { stackId = 1 } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestAddAssetsToStackStringIdPassesThrough(
	rxTest )

	local Rx = require 'Rx'

	local function catalogWithNoStacks()
		return {
			indexStore = function()
				return {
					queryOnce = function()
						return Rx.Observable.throw(
							'should not query for string IDs' )
					end,
				}
			end,
		}
	end

	local client = WFAgentClient.create( catalogWithNoStacks )

	rxTest:finally( function()
		client:close()
	end )

	-- A string stackId passes through resolveStackDocId without querying.
	-- It still fails at WFCatStacks.addAssetsToStack (our mock has no
	-- real stacks implementation), but the error comes from WFCatStacks,
	-- not from the indexStore query.

	local result = rxTest:getFirstValue(
		commandFor( 'sdk.addAssetsToStack' ).handler(
			client,
			{
				stackId  = 'aabb1122aabb1122aabb1122aabb1122',
				assetIds = { 'ccdd5566ccdd5566ccdd5566ccdd5566' },
			}
		)
	)

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'add_to_stack_failed', result.error )

end

--------------------------------------------------------------------------------

function WFAgentStackCommandsTest.rxTestAddAssetsToStackNumericIdNotFound(
	rxTest )

	local Rx = require 'Rx'

	local function catalogWithEmptyIndex()
		return {
			indexStore = function()
				return {
					queryOnce = function()
						return Rx.Observable.just( nil )
					end,
				}
			end,
		}
	end

	local client = WFAgentClient.create( catalogWithEmptyIndex )

	rxTest:finally( function()
		client:close()
	end )

	-- A numeric stackId triggers resolveStackDocId's indexStore query.
	-- When the query returns nil (no match), the handler should surface
	-- an add_to_stack_failed error via catchAsFail.

	local result = rxTest:getFirstValue(
		commandFor( 'sdk.addAssetsToStack' ).handler(
			client,
			{
				stackId  = 42,
				assetIds = { 'aabb1122aabb1122aabb1122aabb1122' },
			}
		)
	)

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'add_to_stack_failed', result.error )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentStackCommandsTest', WFAgentStackCommandsTest )
