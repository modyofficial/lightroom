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

local WFArguments = require 'WFArguments'
local KSTableUtils = require 'KSTableUtils'
local WFCatSearchV3FieldMapper = require 'WFCatSearchV3FieldMapper'

--------------------------------------------------------------------------------

local WFArguments_check = assert( WFArguments.check )
local derefOpt = KSTableUtils.derefOpt

--------------------------------------------------------------------------------

local WFCatSearchV3ResponseParser = {}

--------------------------------------------------------------------------------

--[[!
	\brief Parse USS v3 search results and extract Lightroom asset data.
	
	Converts USS v3 response format into WF internal format, extracting
	asset items, counts, and total hits. Handles v3-specific field names
	and structures.
	
	\param v3Response (table|nil) The complete USS v3 response object from the server.
	
	\return (table|nil, number, number) Returns three values:
		- Array of asset items in WF format (or nil on error)
		- Count of items in current page
		- Total number of matching items
--]]

function WFCatSearchV3ResponseParser.parseSearchResults( v3Response )
	
	WFArguments_check( '?table' )
	
	-- Get the first query result (we only send one query per request)
	-- v3 uses queryResults instead of result_sets
	local queryResult = derefOpt( v3Response, 'queryResults', 1 )
	
	-- Return nil if there's no valid query result
	if not queryResult then
		return nil, 0, 0
	end
	
	-- Check query-level status
	if queryResult.status and queryResult.status.httpCode ~= 200 then
		-- Query failed
		return nil, 0, 0
	end
	
	-- Extract items array
	local items = queryResult.items or {}
	
	-- Extract total hits from metadata
	-- v3: metadata.totalHits (instead of v2: metrics.total_hits)
	local totalHits = derefOpt( queryResult, 'metadata', 'totalHits' ) or 0
	
	-- Convert v3 items to internal format expected by WF code
	-- v3 uses "id" instead of "asset_id" and "_score" instead of "score"
	local convertedItems = {}
	for _, item in ipairs( items ) do
		table.insert( convertedItems, {
			asset_id = item.id,  -- v3 uses "id" field
			score = item._score or 100,  -- v3 uses "_score" field
			sort = item.sort,  -- v3 includes sort values for searchAfter pagination
			-- Preserve other fields that might be present
			orientation = item.orientation,
			rating = item.rating,
			-- Add any other fields that the WF code might need
		})
	end
	
	return convertedItems, #convertedItems, totalHits
	
end

--------------------------------------------------------------------------------

--[[!
	\brief Get pagination information from USS v3 response.
	
	Extracts pagination metadata including start offset, page limit, and
	total number of matching results.
	
	\param v3Response (table|nil) The complete USS v3 response object from the server.
	
	\return (number, number, number) Returns three values:
		- start: Starting offset for this page of results
		- limit: Maximum number of results in this page
		- totalHits: Total number of matching results across all pages
--]]

function WFCatSearchV3ResponseParser.getPaginationInfo( v3Response )
	
	WFArguments_check( '?table' )
	
	local metadata = derefOpt( v3Response, 'queryResults', 1, 'metadata' ) or {}
	return metadata.start or 0, metadata.limit or 0, metadata.totalHits or 0
	
end

--------------------------------------------------------------------------------

--[[!
	\brief Parse USS v3 facet values from search response.
	
	Extracts facet values from a v3 response and converts them to the internal
	format expected by WF code. Maps v3 field names back to v2 field names
	so the rest of the system can work with familiar keys.
	
	V3 response format:
	  queryResults[1].facets[] = { facet = "cameraAgg:raw", buckets = [...], displayName = "Camera" }
	  buckets[] = { canonicalName = "Canon EOS R8", count = 5, displayName = "Canon EOS R8" }
	
	Returned format (matching v2 internal format):
	  facetsMap[v2FieldName] = { { value = x, count = n, display_name = x }, ... }
	
	\param v3Response (table|nil) The complete USS v3 response object.
	
	\return (table) A map of v2 field names to arrays of facet value entries,
		each with value, count, and display_name fields.
--]]

function WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	WFArguments_check( '?table' )

	local facetsMap = {}

	local queryResult = derefOpt( v3Response, 'queryResults', 1 )

	if not queryResult then
		return facetsMap
	end

	local facetsArray = queryResult.facets or {}

	for _, facetData in ipairs( facetsArray ) do

		-- The "facet" field contains the v3 field name (e.g., "cameraAgg:raw")
		local v3FacetField = facetData.facet

		if v3FacetField then

			-- Map v3 field name back to v2 for consumer compatibility
			local v2FacetField = WFCatSearchV3FieldMapper.reverseMapFieldName( v3FacetField )

			local facetValues = {}
			local buckets = facetData.buckets or {}

			for _, bucket in ipairs( buckets ) do

				-- V3 buckets use canonicalName for the value and may include
				-- a per-bucket displayName (used for localized values like
				-- orientation "Paysage" for "horizontal")

				-- canonicalName is always a string in the JSON response, but
				-- numeric fields (ISO, focal length, f-stop, shutter speed)
				-- need number values for correct downstream filtering.
				local facetValue = tonumber( bucket.canonicalName )
					or bucket.canonicalName

				table.insert( facetValues, {
					value = facetValue,
					count = bucket.count or 0,
					display_name = bucket.displayName or bucket.canonicalName
				} )

			end

			facetsMap[ v2FacetField ] = facetValues

		end

	end

	return facetsMap

end

--------------------------------------------------------------------------------

--[[!
	\brief Extract USS v3 tracking metadata from search response.

	Returns the tracking table from queryResults[1].metadata.tracking,
	which contains integer flags used for analytics (ner, embeddings,
	offensive).

	\param v3Response (table|nil) The complete USS v3 response object.

	\return (table|nil) The tracking table, or nil if not present.
--]]

function WFCatSearchV3ResponseParser.parseTrackingInfo( v3Response )

	WFArguments_check( '?table' )

	return derefOpt( v3Response, 'queryResults', 1, 'metadata', 'tracking' )

end

--------------------------------------------------------------------------------

--[[!
	\brief Parse USS v3 metadata (category keys) from response.

	Extracts field metadata from a v3 metadata-only response and converts
	it to the internal format expected by WF code. Maps v3 canonical names
	back to v2 field names for consumer compatibility.

	V3 response format:
	  queryResults[1].metadata.data.fieldInfo[] = {
	    canonicalName = "cameraAgg:raw",
	    displayName = "Camera"
	  }

	Returned format (matching v2 internal format):
	  metadataMap[v2FieldName] = { locale = displayName }

	\param v3Response (table|nil) The complete USS v3 response object.
	\param locale (string|nil) The locale used in the request. Defaults to "en_US".

	\return (table) A map of v2 field names to localized display name tables.
--]]

function WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response, locale )

	WFArguments_check( '?table', '?string' )

	locale = locale or 'en_US'

	local metadataMap = {}

	local fieldInfo = derefOpt( v3Response, 'queryResults', 1, 'metadata', 'data', 'fieldInfo' )

	if not fieldInfo then
		return metadataMap
	end

	for _, fieldEntry in ipairs( fieldInfo ) do

		local canonicalName = fieldEntry.canonicalName

		if canonicalName then

			-- Map v3 field name back to v2
			local v2FieldName = WFCatSearchV3FieldMapper.reverseMapFieldName( canonicalName )

			-- V3 returns displayName as a flat string; downstream consumers
			-- expect a locale-keyed table like v2's display_names.
			local displayName = fieldEntry.displayName
			if type( displayName ) == 'string' then
				displayName = { [ locale ] = displayName }
			elseif type( displayName ) ~= 'table' then
				displayName = {}
			end

			metadataMap[ v2FieldName ] = displayName

		end

	end

	return metadataMap

end

--------------------------------------------------------------------------------

return WFCatSearchV3ResponseParser
