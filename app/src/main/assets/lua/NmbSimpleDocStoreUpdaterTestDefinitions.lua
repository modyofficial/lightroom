--[[----------------------------------------------------------------------------

NmbSimpleDocStoreUpdaterTestDefinitions.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2016 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and are protected by all applicable
intellectual property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

	-- WF.sqlite.index_store
local WFRxIndexStoreSchema = require 'WFRxIndexStoreSchema'

--============================================================================--

local NmbSimpleDocStoreUpdaterTestDefinitions = {}

--============================================================================--

local indexStoreSchema = WFRxIndexStoreSchema( )

--------------------------------------------------------------------------------

local function getIndexSchemaGenerators(  )
	return {
		'NmbSimpleDocStoreUpdater',
		'WFCatConflictResolver'
		}
end


--------------------------------------------------------------------------------
local function generateIndexSchema( indexStoreSchema )

	local indexSchemaGenerators = getIndexSchemaGenerators()
	
	for k, generator in pairs( indexSchemaGenerators ) do
		require ( generator ).generateIndexSchema( indexStoreSchema )
	end
	
end

generateIndexSchema ( indexStoreSchema )

--------------------------------------------------------------------------------

NmbSimpleDocStoreUpdaterTestDefinitions.indexStoreSchema = indexStoreSchema

--------------------------------------------------------------------------------

return NmbSimpleDocStoreUpdaterTestDefinitions
