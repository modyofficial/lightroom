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
local WFArguments = require 'WFArguments'

--------------------------------------------------------------------------------

local WFArguments_check = assert( WFArguments.check )

--------------------------------------------------------------------------------

local WFCatSearchV3AutoCompleteRequestBuilder = {}

--------------------------------------------------------------------------------

-- Default entity type for Lightroom autocomplete
local kDefaultEntity = "DMeLrAsset"

-- Default experience ID for Discovery Guidance autocomplete
local kDefaultExperienceId = "lightroom-completion-aggregator"

--------------------------------------------------------------------------------

--[[!
	\brief Build a complete USS v3 autocomplete request from search parameters.
	
	Converts WF internal autocomplete parameters into the USS v3 API format
	as specified in the Discovery Guidance Lightroom AC API Specs.
	
	Wiki reference:
	https://wiki.corp.adobe.com/display/adobesearch/Discovery+Guidance+Lightroom+AC+API+Specs
	
	\param searchParams (table) Table of autocomplete search parameters including:
		- text: The autocomplete prefix text (required)
		- locale: Locale code (e.g., "en_US")
		- limit: Number of results to return
		- album_ids: Optional array of album IDs to filter by

	\return (table) Complete v3 request body ready for JSON encoding.
--]]

function WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	WFArguments_check( 'table' )

	-- Extract locale

	local localeCode = 'en_US'

	if searchParams.locale then

		if type( searchParams.locale ) == 'string' then
			localeCode = searchParams.locale
		elseif type( searchParams.locale ) == 'table' and #searchParams.locale > 0 then
			localeCode = searchParams.locale[ 1 ]
		end

	end

	-- Build the query object

	local limit = searchParams.limit or 10

	local query = {
		id = 'lightroom_autocomplete',
		start = 0,
		limit = limit,
		scope = {
			entities = { kDefaultEntity }
		}
	}

	-- Add album filter using parent.id per Discovery Guidance spec.

	if searchParams.album_ids and #searchParams.album_ids > 0 then

		query.filters = {
			{
				[ 'parent.id' ] = searchParams.album_ids
			}
		}

	end

	-- Build the complete v3 autocomplete request.
	-- Top-level limit controls the total number of results.

	local v3Request = {
		experienceId = kDefaultExperienceId,
		textQuery = searchParams.text or "",
		locale = localeCode,
		limit = limit,
		queries = { query }
	}

	-- Add context if provided (for historical queries)

	if searchParams.context then
		v3Request.context = searchParams.context
	end

	return v3Request

end

--------------------------------------------------------------------------------

return WFCatSearchV3AutoCompleteRequestBuilder
