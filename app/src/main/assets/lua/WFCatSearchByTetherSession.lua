--[[----------------------------------------------------------------------------

WFCatSearchByTetherSession.lua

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

----------------------------------------------------------------------------]]--

local KSTableUtils = require 'KSTableUtils'

--------------------------------------------------------------------------------

local derefOpt = KSTableUtils.derefOpt

local isValidSearchableAssetDocument = assert( require 'WFCatIndexUtils'.isValidSearchableAssetDocument )

--==============================================================================

local WFCatSearchByTetherSession = {}

--[[
	Index definitions for finding assets captured in the current tether session.
	A row exists only while the asset is tagged with a sessionId; the row is
	removed (hasOneRowPerDocument + no emit) when the tag is cleared.
	Filtering by sessionId lets multiple historical sessions coexist in the
	DocStore while only the current session's photos appear in the grid.
--]]

--------------------------------------------------------------------------------

function WFCatSearchByTetherSession.generateIndexSchema( indexStoreSchema )

	indexStoreSchema:addTable {

		sql = [[CREATE TABLE tetherSession( sessionId INTEGER )]],

		relevantTypeSubtypeTuples = {
			{ 'asset', 'image' },
			{ 'asset', 'video' },
		},

		map = function( docValue, emit )

			local isSearchable, searchableDoc = isValidSearchableAssetDocument( docValue )

			if isSearchable and searchableDoc then

				local sessionId = derefOpt( docValue, '_localOnly', 'tether', 'sessionId' )

				if sessionId then
					emit( sessionId )
				end

			end

		end,

		useLocalId = true,
		hasOneRowPerDocument = true,

	}

end

--------------------------------------------------------------------------------

function WFCatSearchByTetherSession.addSearchToSearchSchema( searchSchema )

	searchSchema:addSearchableData {
		dataType     = 'tetherSessionTerm',
		query_params = { 'sessionId' },
		sql          = [[SELECT docId FROM tetherSession WHERE sessionId = ? ORDER BY docId]],
		term         = 'tether_session',
	}

end

--==============================================================================

return WFCatSearchByTetherSession
