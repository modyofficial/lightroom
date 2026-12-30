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

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local WFArguments = require 'WFArguments'

	-- WF.oz_client.managed_catalog
local WFCatSearchV3FieldMapper = require 'WFCatSearchV3FieldMapper'

--------------------------------------------------------------------------------

local WFArguments_check = assert( WFArguments.check )

--------------------------------------------------------------------------------

local WFCatSearchV3RequestBuilder = {}

--------------------------------------------------------------------------------
-- Boolean fields in v3 that require scalar values (not arrays)
-- These fields are boolean type in the v3 schema and need value normalization
--------------------------------------------------------------------------------

local booleanFields = {
	userUpdatedAgg = true,         -- from lightroom_edited
	hasEmbeddedDepthMap = true,    -- from lightroom_depthmap
	flash = true,                  -- from lightroom_flash
	isEnhanced = true,             -- from isEnhanced/lightroom_enhanced
}

--------------------------------------------------------------------------------
-- Normalize filter values for v3 API
-- Boolean fields in v3 require scalar values (true/false), not arrays
-- v2 format may pass { true } or { { true } } which need to be unwrapped
--------------------------------------------------------------------------------

local function normalizeFilterValue( fieldValue, v3FieldName )

	-- Only normalize boolean fields
	if not booleanFields[ v3FieldName ] then
		return fieldValue
	end

	-- Unwrap arrays to get scalar value for boolean fields
	-- Handle both { true } and { { true } } formats
	local value = fieldValue

	while type( value ) == "table" and #value == 1 do
		value = value[ 1 ]
	end

	-- If we still have a table with multiple values, return first value
	-- (boolean fields shouldn't have multiple values)
	if type( value ) == "table" and #value > 0 then
		value = value[ 1 ]
	end

	return value

end

--------------------------------------------------------------------------------

-- Experience IDs for different query types
local SEARCH_EXPERIENCE_ID = "default-lightroom-search-experience"
local BROWSE_EXPERIENCE_ID = "default-lightroom-browse-experience"

-- Default entity type for Lightroom
local DEFAULT_ENTITY = "DMeLrAsset"

--------------------------------------------------------------------------------
-- Fields that require dedicated function filters in USS v3.
-- These v2 fields may contain special values (e.g., "not_in_any_album", "owner")
-- that v3 handles via function filters with OR semantics server-side.
-- Per USS v3 spec: https://wiki.corp.adobe.com/spaces/adobesearch/pages/3493799081
--------------------------------------------------------------------------------

local kSpecialFieldFilters = {
	lightroom_album_id = { functionName = "lrAlbumFilter", paramName = "albumId" },
	lightroom_imported = { functionName = "lrContributorsFilter", paramName = "importedBy" },
}

--------------------------------------------------------------------------------

-- Build a v3 filter array from v2-style search terms

local function buildFilters( searchTerms )

	local filters = {}

	-- Import date min/max arrive as separate search terms but must be merged
	-- into a single "source.importTimestamp" range filter.
	local importDateRange = {}

	-- Iterate through all search terms and convert to filters

	for fieldName, fieldValue in pairs( searchTerms ) do

		-- Only process known filter fields (defined in WFCatSearchV3FieldMapper)

		if WFCatSearchV3FieldMapper.isFilterField( fieldName ) then

			if WFCatSearchV3FieldMapper.isImportDateField( fieldName ) then

				-- Collect import date min/max; merged into one filter below
				if fieldName == "lightroom_import_date_min" then
					importDateRange.min = fieldValue
				elseif fieldName == "lightroom_import_date_max" then
					importDateRange.max = fieldValue
				end

			-- Check if this field requires function-based filtering
			elseif WFCatSearchV3FieldMapper.requiresFunction( fieldName ) then

				local functionName = WFCatSearchV3FieldMapper.requiresFunction( fieldName )

				-- Build function-based filter
				local funcParams = {}

				if functionName == "ratingFilter" then
					-- Rating filter expects listValue parameter
					funcParams.listValue = fieldValue

				elseif functionName == "digitizedDateRangeFilter" then
					-- Capture date range filter input formats:
					--   Single rule:  { "min", "max" }
					--   Multi-rule:   { { "0", "0" }, { "min", "max" } }
					-- Each { min, max } pair is either a real date range or
					-- { "0", "0" } meaning "no date" (-> includeNulls = true).

					if type( fieldValue ) == "table" then

						-- Normalize: if first element is a string, it's a single
						-- { min, max } pair; wrap it so we can iterate uniformly
						local ranges = fieldValue
						if type( ranges[ 1 ] ) == "string" then
							ranges = { ranges }
						end

						local includeNulls = false
						local rangeList = {}

						for _, range in ipairs( ranges ) do
							local minVal = range[ 1 ]
							local maxVal = range[ 2 ]

							if minVal == "0" and maxVal == "0" then
								includeNulls = true
							else
								table.insert( rangeList, {
									min = minVal, max = maxVal
								})
							end
						end

						if includeNulls then
							funcParams.includeNulls = true
						end

						if #rangeList > 0 then
							funcParams.rangeList = rangeList
						end

					end

				elseif functionName == "lrCameraSettingsFilter" then
					-- Camera settings filter expects field + values (array) parameters
					-- Handles both range presets (-1/-2/-3) and normal numeric values
					local v3FieldName =
						WFCatSearchV3FieldMapper.mapFieldName( fieldName )
					funcParams.field = v3FieldName
					funcParams.values = type( fieldValue ) == "table"
						and fieldValue or { fieldValue }
				elseif functionName == "commentFilter" then
					funcParams.commentedOn = type( fieldValue ) == "table"
						and fieldValue[ 1 ] or fieldValue

				elseif functionName == "favoriteFilter" then
					funcParams.favorited = type( fieldValue ) == "table"
						and fieldValue[ 1 ] or fieldValue
				end

				table.insert( filters, {
					[ "function:" .. functionName ] = {
						funcParams = funcParams
					}
				})

			elseif kSpecialFieldFilters[ fieldName ] then

				-- Field requires a dedicated v3 function filter that handles both
				-- special values (e.g., "not_in_any_album", "owner") and normal values
				-- in a single array with OR semantics server-side.
				local spec = kSpecialFieldFilters[ fieldName ]
				local values = type( fieldValue ) == "table" and fieldValue or { fieldValue }

				table.insert( filters, {
					[ "function:" .. spec.functionName ] = {
						funcParams = {
							[ spec.paramName ] = values
						}
					}
				})

			else

				-- Map field name to v3 format
				local v3FieldName = WFCatSearchV3FieldMapper.mapFieldName( fieldName )

				-- Normalize filter value (handles boolean fields that need scalar values)
				local normalizedValue = normalizeFilterValue( fieldValue, v3FieldName )

				-- Build simple field filter
				table.insert( filters, {
					[ v3FieldName ] = normalizedValue
				})

			end

		end

	end

	-- Emit merged import date range filter if min or max was provided
	-- Per v3 spec: { "source.importTimestamp": { range: { min, max } } }
	if importDateRange.min or importDateRange.max then
		local v3Field = WFCatSearchV3FieldMapper.getImportDateV3Field()
		table.insert( filters, {
			[ v3Field ] = {
				range = importDateRange
			}
		})
	end

	return filters

end

--------------------------------------------------------------------------------

-- Build a v3 sort array from v2-style search terms

local function buildSorts( searchTerms )

	local sorts = {}

	-- Get sort field (v2 uses sort_orderby, v3 transition might use sortOrderBy)
	local sortField = searchTerms.sortOrderBy or searchTerms.sort_orderby or "digitizedDate"
	local sortOrder = searchTerms.sortOrderDirection or searchTerms.sort_order or "desc"

	-- Map v2 field name to v3
	sortField = WFCatSearchV3FieldMapper.mapSortField( sortField )

	-- Handle relevancy - in v3 search experience, relevancy is automatic
	-- Don't add explicit sort for relevancy (it's the default for textQuery)
	if sortField == "relevancy" then

		-- Return empty sorts - relevancy is implicit with textQuery
		return sorts

	else

		-- Standard field-based sort
		table.insert( sorts, {
			sortOrderBy = sortField,
			sortOrder = string.upper( sortOrder )  -- v3 uses uppercase (DESC/ASC)
		})

	end

	return sorts

end

--------------------------------------------------------------------------------

-- Determine which experience ID to use based on query parameters

local function determineExperienceId( searchTerms )

	-- If there's a text query, use search experience
	-- Otherwise, use browse experience
	local hasTextQuery = searchTerms.q and #searchTerms.q > 0

	if hasTextQuery then
		return SEARCH_EXPERIENCE_ID
	else
		return BROWSE_EXPERIENCE_ID
	end

end

--------------------------------------------------------------------------------

local function getLocale( searchTerms )

	if type( searchTerms.locale ) == 'table' then
		return searchTerms.locale[ 1 ] or "en_US"
	end

	return searchTerms.locale or "en_US"

end

--------------------------------------------------------------------------------

--[[!
	\brief Build a complete USS v3 request from v2-style search terms.
	
	Converts WF internal v2-style search parameters into the USS v3 API format,
	including filters, sorts, pagination, facets, and experience selection.
	
	\param searchTerms (table) Table of v2-style search terms including:
		- q: Text query string
		- limit/rows: Number of results to return
		- start_index/start: Starting offset
		- sort_orderby/sortOrderBy: Field to sort by
		- sort_order/sortOrderDirection: Sort direction (asc/desc)
		- catalogId/catalog_id: Catalog identifier
		- facets_fields: Array of facet field names
		- Plus any filter fields
	
	\return (table) Complete v3 request body ready for JSON encoding.
--]]

function WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	WFArguments_check( 'table' )

	-- Determine which experience to use
	local experienceId = determineExperienceId( searchTerms )

	-- Build the query object
	local query = {
		id = KSIdGenerator.uuidInLowercaseHex(),
		scope = {
			entities = { DEFAULT_ENTITY }
		},
		start = searchTerms.start or searchTerms.start_index or 0,
		limit = searchTerms.rows or searchTerms.limit or 50,
		locale = getLocale( searchTerms )
	}

	-- Add catalog to scope if provided (optional in v3)
	if searchTerms.catalogId or searchTerms.catalog_id then
		query.scope.catalog = searchTerms.catalogId or searchTerms.catalog_id
	end

	-- Build filters array
	local filters = buildFilters( searchTerms )
	if #filters > 0 then
		query.filters = filters
	end

	-- Build sorts array
	-- Only add sorts if not empty (relevancy returns empty array)

	local sorts = buildSorts( searchTerms )
	if #sorts > 0 then
		query.sorts = sorts
	end

	-- Add searchAfter for pagination (browse experience only)
	-- Wiki spec: searchAfter is an array of sort values from previous response

	if searchTerms.searchAfter then
		query.searchAfter = searchTerms.searchAfter
	end

	-- Add fetch fields if specified
	-- v2 format: { includes = { "lightroom_album_id" } }
	-- v3 format: [ "album.id" ]

	if searchTerms.fetch_fields then

		local fetchFields = {}
		
		-- Handle v2 format with "includes" wrapper
		local fieldsArray = searchTerms.fetch_fields.includes or searchTerms.fetch_fields

		-- Convert field names from v2 to v3
		for _, fieldName in ipairs( fieldsArray ) do
			local v3FieldName = WFCatSearchV3FieldMapper.mapFieldName( fieldName )
			table.insert( fetchFields, v3FieldName )
		end

		if #fetchFields > 0 then
			query.fetchFields = fetchFields
		end

	end

	-- Build facets array if specified (v2 uses facets_fields)
	if searchTerms.facets_fields and #searchTerms.facets_fields > 0 then
		local facets = {}
		for _, facetField in ipairs( searchTerms.facets_fields ) do

			-- Check if this field requires a function-based facet
			local functionFacet =
				WFCatSearchV3FieldMapper.getFunctionFacet( facetField )

			if functionFacet then
				-- Wrap in { facet = ... } per v3 spec
				table.insert( facets, { facet = functionFacet } )
			else
				-- Simple field-based facet (use facet-specific mapping)
				local v3FieldName =
					WFCatSearchV3FieldMapper.mapFacetFieldName( facetField )
				local v3FacetLimit = WFCatSearchV3FieldMapper.getFacetLimit( facetField )
				table.insert( facets, {
					facet = v3FieldName,
					limit = v3FacetLimit
				} )
			end

		end
		query.facets = facets
	end

	-- Add text query inside the query object for search experience
	if searchTerms.q and #searchTerms.q > 0 and experienceId == SEARCH_EXPERIENCE_ID then
		query.textQuery = searchTerms.q
	end

	-- Build the complete v3 request
	local v3Request = {
		experienceId = experienceId,
		queries = { query }
	}

	return v3Request

end

--------------------------------------------------------------------------------

--[[!
	\brief Build a USS v3 metadata-only request for fetching facet category keys.
	
	Generates a v3 request with the context.application.context.metadataOnly flag
	and a metadataFields array. The caller provides facets_fields with v2 field
	names (just like v2 does), and we map each to its v3 equivalent. This mirrors
	the v2 approach where the infrastructure just passes through whatever fields
	the caller requests.
	
	\param searchTerms (table) Table of search terms including:
		- facets_fields (table): Array of v2 field names to get metadata for
		- locale: Locale string or array (default "en_US")
	
	\return (table) Complete v3 metadata request body ready for JSON encoding.
--]]

function WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	WFArguments_check( 'table' )

	-- Map caller-provided v2 facets_fields to v3 field names.
	-- This parallels how v2 just passes through the caller's fields.

	-- Only include metadataFields when the caller requests a specific subset.
	-- Omitting it tells USS to return metadata for all fields.

	local v3MetadataFields
	local facetsFields = searchTerms.facets_fields

	if facetsFields and #facetsFields > 0 then
		v3MetadataFields = {}
		for _, v2FieldName in ipairs( facetsFields ) do
			local v3FieldName = WFCatSearchV3FieldMapper.mapMetadataFieldName( v2FieldName )
			table.insert( v3MetadataFields, v3FieldName )
		end
	end

	local v3Request = {
		experienceId = BROWSE_EXPERIENCE_ID,
		context = {
			application = {
				metadataOnly = true,
				metadataFields = v3MetadataFields
			}
		},
		queries = {
			{
				scope = {
					entities = { DEFAULT_ENTITY }
				},
				locale = getLocale( searchTerms ),
				start = 0,
				limit = 0
			}
		}
	}

	return v3Request

end

--------------------------------------------------------------------------------

return WFCatSearchV3RequestBuilder
