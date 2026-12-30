--[[----------------------------------------------------------------------------

WFAgentClient.lua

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

--[[ Agent peer client for WF.

Provides the agent's identity and catalog access for domain command
handlers. Each handler receives a WFAgentClient instance and calls
client:ensureCatalog() for uniform catalog availability checks.
]]

--------------------------------------------------------------------------------

local WFAgentClient = {}
WFAgentClient.__index = WFAgentClient

--------------------------------------------------------------------------------

function WFAgentClient.create( catalogGetter )

	local self = setmetatable( {

		_catalogGetter = catalogGetter,

	}, WFAgentClient )

	return self

end

--------------------------------------------------------------------------------

function WFAgentClient:catalog()

	if self._catalogGetter then
		return self._catalogGetter()
	end

	return nil

end

--------------------------------------------------------------------------------

function WFAgentClient:indexStore()

	local catalog = self:catalog()

	if catalog then
		return catalog:indexStore()
	end

	return nil

end

--------------------------------------------------------------------------------

-- Execute a raw read-only SQL query against the IndexStore
-- database, bypassing the table-name validator. This allows
-- queries against sqlite_master and PRAGMA which the normal
-- queryOnce path rejects.
--
-- FIXME: This accesses _mapServer (a private field on
-- the IndexStore). Acceptable for the experimental SDK but
-- should be replaced with a public API if productionized.

function WFAgentClient:rawQuery( sql )

	local catalog = self:catalog()

	if not catalog then
		return nil, 'no_catalog'
	end

	-- Derive the wfindex database path from the
	-- docStore path. The IndexStore db is the
	-- docStore path with .mcat replaced by .wfindex.

	local docStore = catalog:docStore()

	if not docStore then
		return nil, 'no_docstore'
	end

	local docStorePath = docStore:path()

	if not docStorePath then
		return nil, 'no_db_path'
	end

	local dbPath = docStorePath
		:gsub( '%.[^./\\]*$', '' ) .. '.wfindex'

	-- Open a separate read-only connection, query,
	-- and close. This bypasses the IndexStore
	-- table-name validator entirely.

	local ok, result = pcall( function()

		local WFSQLiteDatabaseImp =
			require 'WFSQLiteDatabaseImp'

		local roDb = WFSQLiteDatabaseImp
			.makeReadOnlyDatabase( dbPath )

		local stmt = roDb:prepare( sql )
		local rows = stmt:gatherArrayOfArray()

		stmt:finalize()
		roDb:close()

		return rows

	end )

	if not ok then
		return nil, tostring( result )
	end

	return result

end

--------------------------------------------------------------------------------

function WFAgentClient:ensureCatalog()

	if not self:catalog() then
		return { success = false, error = 'no_catalog',
				 detail = 'Catalog is not available (not logged in or sync not started)' }
	end

	return nil

end

--------------------------------------------------------------------------------

function WFAgentClient:close()

	self._catalogGetter = nil

end

--------------------------------------------------------------------------------

return WFAgentClient
