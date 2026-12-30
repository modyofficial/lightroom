--[[----------------------------------------------------------------------------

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

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'

	-- WF.oz_client.managed_catalog
local WFCatSearchV3FieldMapper = require 'WFCatSearchV3FieldMapper'

	-- WF.web
local WFHttpClientHeaderParser = require 'WFHttpClientHeaderParser'

--------------------------------------------------------------------------------

local WFArguments_check = assert( WFArguments.check )
local derefOpt = KSTableUtils.derefOpt

--------------------------------------------------------------------------------

local WFCatSearchV3AutoCompleteResponseParser = {}

--------------------------------------------------------------------------------

--[[!
	\brief Build a response object with given suggestions and metadata.
	
	\param suggestions (table) Suggestions grouped by facet key.
	\param count (number) Total count of suggestions.
	\param headers (table|nil) Response headers.
	\param url (string|nil) Request URL.
	\param responseTime (number|nil) Response time in milliseconds.
	\param errorMsg (string|nil) Error message if any.
	\param queryMetadata (table|nil) Query metadata from response.
	
	\return (table) Response object with suggestions and metadata.
--]]

local function buildResponse( suggestions, count, headers, url, responseTime, errorMsg, queryMetadata )

	local metadata = {
		requestId = headers and WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' ),
		url = url,
		count = count,
		responseTime = responseTime or 0,
		error = errorMsg
	}

	if queryMetadata then
		metadata.totalHits = queryMetadata.totalHits
		metadata.maxScore = queryMetadata.maxScore
	end

	return {
		suggestions = suggestions,
		metadata = metadata
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Parse USS v3 autocomplete response and extract suggestions.

	Converts Discovery Guidance autocomplete response format into WF
	internal format, extracting suggestions grouped by facet name for
	UI display.

	Wiki reference:
	https://wiki.corp.adobe.com/display/adobesearch/Discovery+Guidance+Lightroom+AC+API+Specs

	The v3 response contains queryResults[].items[] where each item is
	a completion with fields: text["i-default"], _score, id,
	suggestionType, entity, and optional metadata (facetName, facetValue,
	facetDisplayName, href).

	\param v3Response (table|nil) The complete v3 autocomplete response.
	\param headers (table|nil) HTTP response headers.
	\param url (string|nil) Request URL.
	\param responseTime (number|nil) Response time in milliseconds.

	\return (table) Response object with:
		- suggestions: Table of suggestions grouped by facet name
		- metadata: Request metadata (requestId, url, count, responseTime)
--]]

function WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, headers, url, responseTime )

	WFArguments_check( '?table', '?table', '?string', '?number' )

	local results = {}
	local totalCount = 0
	local errMsg = nil

	-- Check top-level status

	local topStatus = derefOpt( v3Response, 'status', 'httpCode' )

	if topStatus and topStatus ~= 200 then
		return buildResponse( results, totalCount, headers, url, responseTime,
			"Request failed with status " .. tostring( topStatus ) )
	end

	-- Get the first query result

	local queryResult = derefOpt( v3Response, 'queryResults', 1 )

	if not queryResult then
		return buildResponse( results, totalCount, headers, url, responseTime )
	end

	-- Check query-level status

	local queryStatus = derefOpt( queryResult, 'status', 'httpCode' )

	if queryStatus and queryStatus ~= 200 then
		return buildResponse( results, totalCount, headers, url, responseTime,
			"Query failed with status " .. tostring( queryStatus ) )
	end

	-- Extract items from query result.

	local items = queryResult.items or {}

	for _, item in ipairs( items ) do

		-- Display name comes from text["i-default"]

		local displayName = derefOpt( item, 'text', 'i-default' )

		-- Facet info comes from item.metadata

		local itemMetadata = item.metadata

		local facetName = derefOpt( itemMetadata, 'facetName' )
		local facetValue = derefOpt( itemMetadata, 'facetValue' )
		local facetDisplayName = derefOpt( itemMetadata, 'facetDisplayName' )
		local href = derefOpt( itemMetadata, 'href' )

		-- Items without any facet info go under "search".
		-- Reverse-map v3 field names to v2 for UI compatibility.

		local facetKey = facetName
			and WFCatSearchV3FieldMapper.reverseMapFieldName( facetName )
			or facetDisplayName or "search"

		-- Get or create the array for this facet key.

		local values = results[ facetKey ] or {}

		-- Determine the value field.
		-- Use facetValue from metadata if present, fall back to item.id,
		-- then displayName. Check for nil explicitly: a boolean facet's
		-- negative value is the literal false, and "false or item.id"
		-- would silently discard it.

		local value = facetValue

		if value == nil then
			value = item.id or displayName
		end

		-- Convert value to number if possible for consistency with v2.

		value = tonumber( value ) or value

		-- Build the suggestion object matching v2 format for compatibility.

		local suggestion = {
			display_name = displayName,
			score = item._score,
			value = value,
			href = href,
			facet_display_name = facetDisplayName,
		}

		values[ #values + 1 ] = suggestion
		results[ facetKey ] = values
		totalCount = totalCount + 1

	end

	return buildResponse( results, totalCount, headers, url, responseTime, errMsg, queryResult.metadata )

end

--------------------------------------------------------------------------------

return WFCatSearchV3AutoCompleteResponseParser
