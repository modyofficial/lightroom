--[[----------------------------------------------------------------------------
WFCatSearchByLabelColor.lua
--------------------------------------------------------------------------------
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
----------------------------------------------------------------------------]]--

local KSTableUtils = require 'KSTableUtils'

--------------------------------------------------------------------------------

local derefOpt = KSTableUtils.derefOpt

local isValidSearchableAssetDocument = assert( require 'WFCatIndexUtils'.isValidSearchableAssetDocument )

--==============================================================================

local WFCatSearchByLabelColor = {}

--[[
	Index definitions for finding assets by label color. The SQLite index only;
--]]

--------------------------------------------------------------------------------

function WFCatSearchByLabelColor.generateIndexSchema( indexStoreSchema )

	indexStoreSchema:addTable {

		sql = [[CREATE TABLE labelColors( labelColor TEXT, isCatalogDocument )]],

		useLocalId = true,
		
		hasOneRowPerDocument = true,
		
		relevantTypeSubtypeTuples = {
			{ 'asset', 'image' },
			{ 'asset', 'video' }
		},
		
		map = function( docValue, emit )

			local isSearchable, searchableDoc = isValidSearchableAssetDocument( docValue )

			if not isSearchable or not searchableDoc then

				return

			end
			
			local isCatalogDocument = derefOpt( searchableDoc, "_spaceId" ) and 0 or 1
			
			local labelColor = derefOpt( searchableDoc, 'xmp', 'photoshop', 'LabelColor' )
			
			emit( labelColor or "no_label_color", isCatalogDocument )
			
		end,

	}

	indexStoreSchema:addIndex
		[[CREATE INDEX labelColors_labelColor ON labelColors( labelColor COLLATE i18n_collate, docId )]]
	indexStoreSchema:addIndex 
		[[CREATE INDEX labelColors_isCatalogDocument ON labelColors( isCatalogDocument )]]
	
end

--------------------------------------------------------------------------------

function WFCatSearchByLabelColor.addSearchToSearchSchema( searchSchema )

	searchSchema:addSearchableData {
		term = 'labelColors',
		dataType = 'labelColorsTerm',
		query_params = { 'labelColor' },
		sql = [[SELECT docId FROM labelColors WHERE labelColor = ? ORDER BY docId]],
	}

end

--------------------------------------------------------------------------------

function WFCatSearchByLabelColor.collectLabelColorDetailsOfRequiredAssets( wfCatalog, assetLocalIds )
	
	return wfCatalog:indexStore():query {
		sql = [[SELECT DISTINCT labelColor
						FROM labelColors
						INNER JOIN CARRAY( ?, ?, 'int32' ) AS assetLocalIds ON assetLocalIds.value == labelColors.docId
						ORDER BY labelColor COLLATE i18n_collate ASC]],
		calm = 5,
		assetLocalIds,
		#assetLocalIds,
	}
	
end

--------------------------------------------------------------------------------

function WFCatSearchByLabelColor.collectLabelColorDetailsOfAllAssets( wfCatalog )
	
	return wfCatalog:indexStore():query {
		sql = [[SELECT DISTINCT labelColor
						FROM labelColors
						WHERE isCatalogDocument = 1
						ORDER BY labelColor COLLATE i18n_collate ASC]],
		calm = 5,
	}
	
end

--==============================================================================

return WFCatSearchByLabelColor
