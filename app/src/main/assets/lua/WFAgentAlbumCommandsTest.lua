--[[----------------------------------------------------------------------------

WFAgentAlbumCommandsTest.lua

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
local WFAgentAlbumCommands = require 'WFAgentAlbumCommands'

--------------------------------------------------------------------------------

local WFAgentAlbumCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentAlbumCommands.commands[ name ]
end

--------------------------------------------------------------------------------

local function clientWithCatalog()
	return WFAgentClient.create( function() return {} end )
end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestNoCatalogErrors( rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	for _, name in ipairs( {
		'sdk.albumList',
		'sdk.createAlbum',
		'sdk.createFolder',
		'sdk.renameAlbum',
		'sdk.moveAlbum',
		'sdk.deleteAlbum',
	} ) do
		local entry = commandFor( name )
		rxTest:expectTrue( entry ~= nil )

		local result = entry.handler( client, {} )
		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'no_catalog', result.error )
	end

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestCreateAlbumMissingName( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.createAlbum' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_name', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestCreateAlbumEmptyName( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.createAlbum' ).handler(
		client, { name = '' } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_name', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestCreateFolderMissingName( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.createFolder' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_name', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestRenameAlbumMissingAlbumId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.renameAlbum' ).handler(
		client, { name = 'new' } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestRenameAlbumMissingName( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.renameAlbum' ).handler(
		client, { albumId = 42 } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_name', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestMoveAlbumMissingAlbumId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.moveAlbum' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

function WFAgentAlbumCommandsTest.rxTestDeleteAlbumMissingAlbumId( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.deleteAlbum' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_album_id', result.error )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentAlbumCommandsTest', WFAgentAlbumCommandsTest )
