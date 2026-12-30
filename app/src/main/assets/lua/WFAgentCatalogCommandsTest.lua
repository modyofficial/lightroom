--[[----------------------------------------------------------------------------

WFAgentCatalogCommandsTest.lua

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
local WFAgentCatalogCommands = require 'WFAgentCatalogCommands'

--------------------------------------------------------------------------------

local WFAgentCatalogCommandsTest = {}

--------------------------------------------------------------------------------

local function commandFor( name )
	return WFAgentCatalogCommands.commands[ name ]
end

--------------------------------------------------------------------------------
-- Client with a non-nil catalog stand-in so we exercise past the
-- ensureCatalog() gate. sdk.columns rejects by allowlist before
-- touching the client for query, so a minimal stub suffices.

local function clientWithCatalog( catalogStub )
	return WFAgentClient.create( function()
		return catalogStub or {}
	end )
end

--------------------------------------------------------------------------------
-- Exercises the no_catalog early return on every command that reaches
-- client:ensureCatalog().

function WFAgentCatalogCommandsTest.rxTestNoCatalogErrorsAcrossCommands(
		rxTest )

	local client = WFAgentClient.create( function() return nil end )

	rxTest:finally( function()
		client:close()
	end )

	for _, name in ipairs( {
		'sdk.catalogInfo',
		'sdk.schema',
		'sdk.columns',
		'sdk.query',
	} ) do
		local entry = commandFor( name )
		rxTest:expectTrue( entry ~= nil )

		local result = entry.handler( client, {} )
		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'no_catalog', result.error )
	end

end

--------------------------------------------------------------------------------

function WFAgentCatalogCommandsTest.rxTestColumnsMissingTable( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.columns' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_table', result.error )

end

--------------------------------------------------------------------------------
-- Allowlist defense: any table name not in kTableDescriptions is
-- rejected before we format PRAGMA table_info. Covers classic
-- injection payloads and also plain typos.

function WFAgentCatalogCommandsTest.rxTestColumnsRejectsInjection(
		rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	for _, payload in ipairs( {
		"assets; DROP TABLE albums",
		"assets) ; SELECT 1 ; --",
		"sqlite_master",
		"albums' OR '1'='1",
		"../etc/passwd",
		"; DELETE FROM assets",
		"nonexistent_table_name_12345",
	} ) do

		local result = commandFor( 'sdk.columns' ).handler(
			client, { table = payload } )

		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'unknown_table', result.error )

	end

end

--------------------------------------------------------------------------------

function WFAgentCatalogCommandsTest.rxTestQueryMissingSql( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.query' ).handler( client, {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'missing_sql', result.error )

end

--------------------------------------------------------------------------------

function WFAgentCatalogCommandsTest.rxTestQueryRejectsNonSelect( rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	for _, sql in ipairs( {
		"DELETE FROM assets",
		"UPDATE albums SET name = 'x'",
		"INSERT INTO assets VALUES (1)",
		"DROP TABLE albums",
		"PRAGMA table_info(assets)",
	} ) do

		local result = commandFor( 'sdk.query' ).handler(
			client, { sql = sql } )

		rxTest:expectFalse( result.success )
		rxTest:expectEqual( 'read_only', result.error )

	end

end

--------------------------------------------------------------------------------

function WFAgentCatalogCommandsTest.rxTestQueryRejectsMultipleStatements(
		rxTest )

	local client = clientWithCatalog()

	rxTest:finally( function()
		client:close()
	end )

	local result = commandFor( 'sdk.query' ).handler(
		client, { sql = 'SELECT 1; DROP TABLE albums' } )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'multiple_statements', result.error )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentCatalogCommandsTest', WFAgentCatalogCommandsTest )
