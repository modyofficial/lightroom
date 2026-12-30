--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2014 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

	-- WF.oz_client.index_store
local WFRxIndexStoreSchema = require 'WFRxIndexStoreSchema'

--------------------------------------------------------------------------------

local tableDefinitions = {}
local indexDefinitions = {}

--------------------------------------------------------------------------------

tableDefinitions.name = {

	sql = [[CREATE TABLE name( name, url )]],

	relevantTypeSubtypeTuples = {
		{ '*', '*' }
	},
	
	map = function( docValue, emit )

		if docValue.type == 'lrm_test_doctype' then
			emit( docValue.name, docValue.url )
		end
					
	end,

}

indexDefinitions.name = [[CREATE INDEX name_name ON name( name )]]

--------------------------------------------------------------------------------

local indexStoreSchema = WFRxIndexStoreSchema()

for k, definition in pairs( tableDefinitions ) do
	indexStoreSchema:addTable( definition )
end

for k, definition in pairs( indexDefinitions ) do
	indexStoreSchema:addIndex( definition )
end

--============================================================================--

return {
	indexStoreSchema = indexStoreSchema,
}
