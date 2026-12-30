--[[----------------------------------------------------------------------------

WFAgentAssetCommandsTest.lua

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
local WFAgentAssetCommands = require 'WFAgentAssetCommands'

--------------------------------------------------------------------------------

local WFAgentAssetCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentAssetCommands.commands[ name ]
end

--------------------------------------------------------------------------------

local function clientWithCatalog()
	return WFAgentClient.create( function() return {} end )
end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestNoCatalogErrors( rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	for _, name in ipairs( {
		'sdk.albumAssets',
		'sdk.addAssetsToAlbum',
		'sdk.removeAssetsFromAlbum',
	} ) do
		local entry = commandFor( name )
		rxTest:expectTrue( entry ~= nil )

		local result = entry.handler( client, {} )
		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'no_catalog', result.error )
	end

end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestAlbumAssetsMissingAlbumId(
		rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.albumAssets' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestAddAssetsMissingAlbumId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.addAssetsToAlbum' ).handler(
		client, { assetIds = { 'a' } } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestAddAssetsMissingAssetIds( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	for _, params in ipairs( {
		{ albumId = 42 },
		{ albumId = 42, assetIds = {} },
	} ) do
		local result = commandFor( 'sdk.addAssetsToAlbum' ).handler(
			client, params )

		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'missing_asset_ids', result.error )
	end

end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestRemoveAssetsMissingAlbumId(
		rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.removeAssetsFromAlbum' ).handler(
		client, { assetIds = { 'a' } } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAssetCommandsTest.rxTestRemoveAssetsMissingAssetIds(
		rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.removeAssetsFromAlbum' ).handler(
		client, { albumId = 42 } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_asset_ids', result.error )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentAssetCommandsTest', WFAgentAssetCommandsTest )
