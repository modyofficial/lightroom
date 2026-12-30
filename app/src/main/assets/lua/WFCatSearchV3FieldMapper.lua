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
local WFArguments = require 'WFArguments'

--------------------------------------------------------------------------------

local KSTableUtils_invert = assert( KSTableUtils.invert )
local WFArguments_check = assert( WFArguments.check )

--------------------------------------------------------------------------------

local WFCatSearchV3FieldMapper = {}

--------------------------------------------------------------------------------
-- Field name mappings from USS v2 to USS v3
-- v2 fields used underscores and lightroom_ prefixes
-- v3 uses camelCase and removes lightroom_ prefix
--
-- https://git.corp.adobe.com/adobesearch/discovery-entities/tree/main/lightroom-asset/src/main/resources/DMeLrAsset/entity-schema
--
-- Per DMeLrAsset/entity-schema/schema_config_mapping.json,
-- many fields require :raw or :lowercase suffix for filtering because
-- the base field is analyzed for search but not marked as filterable.
-- The :raw suffix indicates the keyword-analyzed variant suitable for filtering.
--------------------------------------------------------------------------------

local kFieldMapping = {

	-- Album and hierarchy
	lightroom_album_id = "parent.id",
	
	-- Camera and equipment
	lightroom_camera = "cameraAgg:raw",
	lightroom_lens = "lensAgg:raw",
	lightroom_flength = "focalLength",
	lightroom_fstop = "fNumber",
	lightroom_iso = "isoSpeed",
	lightroom_ss = "exposureTime",
	
	-- Metadata and attributes
	lightroom_keyword_lc = "keywords:lowercase",  -- Use lowercase for _lc field
	lightroom_location = "locationAgg:raw",
	lightroom_orientation = "orientation:raw",
	lightroom_person = "people.personId",
	file_name_extension = "assetNameExtension",
	
	-- Status fields
	lightroom_commented_on = "comments.deleted",
	lightroom_favorited = "favorites.deleted",
	lightroom_depthmap = "hasEmbeddedDepthMap",
	lightroom_flash = "flash",
	lightroom_edited = "userUpdatedAgg",
	lightroom_flag = "reviews.flag",
	lightroom_imported = "importedByAccountGuid",
	
	-- Enhanced filter
	lightroom_enhanced = "isEnhanced",
	
	-- Type fields
	type = "uberMimeType:raw",
	asset_type = "subtype",

	-- Color label (filter context only; not facetable/metadata in v3)
	lightroom_color_label = "labelColor:raw",

	-- Rating (metadata/facets context; filter context uses kFunctionFilters)
	rating = "ratings.rating",

}

--------------------------------------------------------------------------------
-- Facet field mappings: v2 field names that require a different v3 field name
-- when used in facet requests. Falls back to kFieldMapping for unmapped fields.
-- Per USS v3 spec, some numeric fields have string variants for faceting.
--------------------------------------------------------------------------------

local kFacetFieldMapping = {
	lightroom_fstop = "fNumberStr",
	lightroom_flength = "focalLengthStr",
	lightroom_ss = "exposureTimeStr",
	lightroom_person = "peopleString",
}

--------------------------------------------------------------------------------
-- Metadata field mappings: v2 field names that require a different v3 field name
-- when used in metadata (category keys) requests. Falls back to kFieldMapping.
-- Per USS v3 spec metadataFields sample request.
--------------------------------------------------------------------------------

local kMetadataFieldMapping = {
	lightroom_fstop = "fNumberStr",
	lightroom_flength = "focalLengthStr",
	lightroom_ss = "exposureTimeStr",
	lightroom_imported = "contributors",
	lightroom_person = "people",
}

--------------------------------------------------------------------------------
-- Sort field mappings from USS v2 to USS v3
--------------------------------------------------------------------------------

local kSortFieldMapping = {
	capture_date = "digitizedDate",
	import_date = "createdDate",
	user_updated_date = "userUpdatedDate",
	relevancy = "relevancy",  -- Will be converted to function format
}

--------------------------------------------------------------------------------
-- Per-field facet limits from the USS v3 spec.
-- Fields not listed here use the default limit.
-- Boolean and small-cardinality fields have lower limits.
--------------------------------------------------------------------------------

local DEFAULT_FACET_LIMIT = 1024  -- USS v3 max: "facet limits should be between 1 to 1024"

local kFacetLimits = {
	lightroom_edited = 2,
	lightroom_flash = 2,
	lightroom_flag = 10,
	rating = 10,
	asset_type = 10,
}

--------------------------------------------------------------------------------
-- Fields that require function-based faceting in USS v3.
-- These fields use a function wrapper instead of a simple { facet = "name" }.
-- Per the USS v3 spec "Facet Items Only" sample requests.
--------------------------------------------------------------------------------

local kFunctionFacets = {
	lightroom_orientation = {
		[ "function:lrFacet" ] = {
			funcParams = {
				field = "orientation:raw",
				limit = 5,
				excludes = { "panoramic" }
			}
		}
	},
	lightroom_depthmap = {
		[ "function:lrFacet" ] = {
			funcParams = {
				field = "hasEmbeddedDepthMap",
				limit = 3,
				excludes = { false }
			}
		}
	},
	lightroom_imported = {
		[ "function:lrContributors" ] = {
			funcParams = {}
		}
	},
}

--------------------------------------------------------------------------------
-- Fields that require function-based filtering in USS v3
-- Format: { v2FieldName = "functionName" }
--------------------------------------------------------------------------------

local kFunctionFilters = {
	rating = "ratingFilter",
	lightroom_capture_date_range = "digitizedDateRangeFilter",
	lightroom_iso = "lrCameraSettingsFilter",
	lightroom_ss = "lrCameraSettingsFilter",
	lightroom_fstop = "lrCameraSettingsFilter",
	lightroom_flength = "lrCameraSettingsFilter",
	lightroom_commented_on = "commentFilter",
	lightroom_favorited = "favoriteFilter",
}

--------------------------------------------------------------------------------
-- Import date fields use a range filter on source.importTimestamp in v3.
-- These are NOT function filters — they produce a simple field filter with
-- a "range" sub-object: { "source.importTimestamp": { range: { min, max } } }
-- The min/max arrive as separate search terms and are merged in buildFilters.
--------------------------------------------------------------------------------

local kImportDateFields = {
	lightroom_import_date_min = true,
	lightroom_import_date_max = true,
}

local IMPORT_DATE_V3_FIELD = "source.importTimestamp"

--------------------------------------------------------------------------------

-- Reverse mapping from USS v3 field names back to v2 field names.
-- Includes inverted facet/metadata mappings so response parsing can map
-- context-specific v3 names (e.g., "fNumberStr", "contributors") back to v2 keys.

local kReverseFieldMapping = KSTableUtils_invert( kFieldMapping )

for v3Name, v2Name in pairs( KSTableUtils_invert( kFacetFieldMapping ) ) do
	kReverseFieldMapping[ v3Name ] = v2Name
end

for v3Name, v2Name in pairs( KSTableUtils_invert( kMetadataFieldMapping ) ) do
	kReverseFieldMapping[ v3Name ] = v2Name
end

--------------------------------------------------------------------------------

--[[!
	\brief Map a v2 field name to its v3 equivalent.
	
	\param v2FieldName (string) The v2 field name (e.g., "lightroom_camera").
	
	\return (string) The v3 field name (e.g., "cameraAgg:raw"), or the original
		field name if no mapping exists.
--]]

function WFCatSearchV3FieldMapper.mapFieldName( v2FieldName )

	WFArguments_check( 'string' )

	return kFieldMapping[ v2FieldName ] or v2FieldName

end

--------------------------------------------------------------------------------

--[[!
	\brief Map a v2 field name to its v3 equivalent for facet requests.

	Some fields require different v3 names when used in facets vs filters.
	For example, fNumber (filter) vs fNumberStr (facet).
	Falls back to the standard kFieldMapping if no facet-specific mapping exists.

	\param v2FieldName (string) The v2 field name.

	\return (string) The v3 facet field name.
--]]

function WFCatSearchV3FieldMapper.mapFacetFieldName( v2FieldName )

	WFArguments_check( 'string' )

	return kFacetFieldMapping[ v2FieldName ]
		or kFieldMapping[ v2FieldName ]
		or v2FieldName

end

--------------------------------------------------------------------------------

--[[!
	\brief Map a v2 field name to its v3 equivalent for metadata requests.

	Some fields require different v3 names when used in metadata (category keys)
	requests. For example, importedByAccountGuid (filter) vs contributors (metadata).
	Falls back to the standard kFieldMapping if no metadata-specific mapping exists.

	\param v2FieldName (string) The v2 field name.

	\return (string) The v3 metadata field name.
--]]

function WFCatSearchV3FieldMapper.mapMetadataFieldName( v2FieldName )

	WFArguments_check( 'string' )

	return kMetadataFieldMapping[ v2FieldName ]
		or kFieldMapping[ v2FieldName ]
		or v2FieldName

end

--------------------------------------------------------------------------------
--[[!
	\brief Map a v2 sort field name to its v3 equivalent.
	
	\param v2SortField (string) The v2 sort field (e.g., "capture_date").
	
	\return (string) The v3 sort field (e.g., "digitizedDate"), or the original 
		field name if no mapping exists.
--]]

function WFCatSearchV3FieldMapper.mapSortField( v2SortField )
	
	WFArguments_check( 'string' )
	
	return kSortFieldMapping[ v2SortField ] or v2SortField
	
end

--------------------------------------------------------------------------------

--[[!
	\brief Check if a field requires function-based filtering in USS v3.
	
	\param fieldName (string) The field name to check (v2 or v3 format).
	
	\return (string|nil) The function name if the field requires function-based 
		filtering, or nil otherwise.
--]]

function WFCatSearchV3FieldMapper.requiresFunction( fieldName )

	WFArguments_check( 'string' )

	return kFunctionFilters[ fieldName ]

end

--------------------------------------------------------------------------------

--[[!
	\brief Check if a field is an import date field (min or max).

	Import date fields use a range filter on source.importTimestamp in v3,
	not a function filter. The min/max arrive as separate search terms and
	must be merged into a single filter in the request builder.

	\param fieldName (string) The field name to check (v2 format).

	\return (boolean) True if this is an import date field.
--]]

function WFCatSearchV3FieldMapper.isImportDateField( fieldName )

	WFArguments_check( 'string' )

	return kImportDateFields[ fieldName ] ~= nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the v3 field name for import date range filters.

	\return (string) The v3 field name ("source.importTimestamp").
--]]

function WFCatSearchV3FieldMapper.getImportDateV3Field()

	return IMPORT_DATE_V3_FIELD

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the function-based facet entry for a field, if it requires one.

	Some fields require function-based facets in USS v3 instead of simple
	{ facet = "fieldName" } entries. For example, orientation uses
	function:lrFacet with excludes to filter out "panoramic".

	\param v2FieldName (string) The v2 field name.

	\return (table|nil) The function facet table if the field requires one,
		or nil for simple facets.
--]]

function WFCatSearchV3FieldMapper.getFunctionFacet( v2FieldName )

	WFArguments_check( 'string' )

	return kFunctionFacets[ v2FieldName ]

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the facet limit for a v2 field name.

	Returns a field-specific limit if the spec defines one, otherwise
	returns the default facet limit (1024).

	\param v2FieldName (string) The v2 field name.

	\return (number) The facet limit for this field.
--]]

function WFCatSearchV3FieldMapper.getFacetLimit( v2FieldName )

	WFArguments_check( 'string' )

	return kFacetLimits[ v2FieldName ] or DEFAULT_FACET_LIMIT

end

--------------------------------------------------------------------------------

--[[!
	\brief Check if a field name is a known filter field.
	
	Returns true if the field is either a mapped field name or a function filter.
	This is the source of truth for determining what constitutes a filter field
	vs a control/configuration field in search terms.
	
	\param fieldName (string) The field name to check (v2 format).
	
	\return (boolean) True if the field is a known filter field.
--]]

function WFCatSearchV3FieldMapper.isFilterField( fieldName )

	WFArguments_check( 'string' )

	return kFieldMapping[ fieldName ] ~= nil
		or kFunctionFilters[ fieldName ] ~= nil
		or kImportDateFields[ fieldName ] ~= nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Map a v3 field name back to its v2 equivalent.

	\param v3FieldName (string) The v3 field name (e.g., "cameraAgg:raw").

	\return (string) The v2 field name (e.g., "lightroom_camera"), or the
		original field name if no mapping exists.
--]]

function WFCatSearchV3FieldMapper.reverseMapFieldName( v3FieldName )

	WFArguments_check( 'string' )

	return kReverseFieldMapping[ v3FieldName ] or v3FieldName

end

--------------------------------------------------------------------------------

return WFCatSearchV3FieldMapper
