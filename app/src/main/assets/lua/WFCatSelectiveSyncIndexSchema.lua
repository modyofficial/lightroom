--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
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

local KSTableUtils = require 'KSTableUtils'

local derefOpt = assert( KSTableUtils.derefOpt )

--------------------------------------------------------------------------------

local function space_relatives_table()

	return {

		sql = [[CREATE TABLE spaceRelatives(
				docType,
				spaceId )]],

		relevantTypeSubtypeTuples = {
			{ 'space', '*' },
			{ 'space_album', 'NULL' },
			{ 'spaceinvite', '*' },
			{ 'space_user', 'NULL' },
			{ 'comment', '*' },
			{ 'favorite', '*' },
		},
		
		hasOneRowPerDocument = true,

		map = function ( docValue, emit )

			local spaceId

			if docValue.type == 'space' then
				-- For space documents, use their own ID as the spaceId
				spaceId = docValue._id
			else
				-- For other space-related documents, use the standard space.id pattern
				-- This ensures we only get documents that are part of user-owned shared albums,
				-- not shared-with-you content which would have different patterns
				spaceId = derefOpt( docValue, "space", "id" )
			end

			if spaceId then

				emit( docValue.type, spaceId )

			end

		end,

	}

end

--------------------------------------------------------------------------------

local WFCatSelectiveSyncIndexSchema = {}

function WFCatSelectiveSyncIndexSchema.generateIndexSchema( indexStoreSchema )

	indexStoreSchema:addTable( space_relatives_table() )

	indexStoreSchema:addIndex [[CREATE INDEX spaceRelatives_spaceId ON spaceRelatives( spaceId )]]

end

--------------------------------------------------------------------------------

return WFCatSelectiveSyncIndexSchema
