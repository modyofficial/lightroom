--[[----------------------------------------------------------------------------

WFCatSearchAndSortConstants.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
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

local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'
local WFCapabilities = require 'WFCapabilities'
local WFConfiguration = require 'WFConfiguration'
local WFURI = require 'WFURI'
local KSPrefs = require 'KSPrefs'

--------------------------------------------------------------------------------

local WFArguments_check = assert( WFArguments.check )

--------------------------------------------------------------------------------

local WFCatSearchAndSortConstants = {}

--------------------------------------------------------------------------------

local PAGE_SIZE = 200

WFCatSearchAndSortConstants.General = {}
WFCatSearchAndSortConstants.General.kNoCameraInfo = "NoCamera"
WFCatSearchAndSortConstants.kOnlineSearchTempTableName = "Temp_Online_Search"

 WFCatSearchAndSortConstants.OnlineSearchStatus =
	{
		NoOnlineRequest = "NoOnlineRequest",
		InProgress = "InProgress",
		Completed = "Completed",
		CompletedUnexpectedly = "CompletedUnexpectedly"
	}

--------------------------------------------------------------------------------
--@mark Endpoints
--------------------------------------------------------------------------------

local SEARCH_GATEWAY_HOST = "adobesearch.adobe.io"
local SEARCH_GATEWAY_HOST_STG = "adobesearch-fac-stage.adobe.io"

-- USS v2 endpoints

local ONLINE_SEARCH_URL_V2 = "https://adobesearch.adobe.io/universal-search-lr/v2/search"
local ONLINE_SEARCH_URL_V2_STG = "https://adobesearch-stage.adobe.io/universal-search-lr/v2/search"

local ONLINE_SEARCH_GATEWAY_URL_V2 = "https://api-gateway-ue1.adobe.io/universal-search-lr/v2/search"
local ONLINE_SEARCH_GATEWAY_URL_V2_STG = "https://api-gateway-stage-ue1.adobe.io/universal-search-lr/v2/search"

-- USS v3 endpoints
-- https://wiki.corp.adobe.com/display/adobesearch/USS+V3.1+API+Spec

local ONLINE_SEARCH_URL_V3 = "https://lightroom-asset-ussv3.adobe.io/uss/v3/query"
local ONLINE_SEARCH_URL_V3_STG = "https://lightroom-asset-ussv3-stage.adobe.io/uss/v3/query"

local ONLINE_SEARCH_GATEWAY_URL_V3 = "https://lightroom-asset-ussv3.adobe.io/uss/v3/query"
local ONLINE_SEARCH_GATEWAY_URL_V3_STG = "https://lightroom-asset-ussv3-stage.adobe.io/uss/v3/query"

-- Autocomplete v2

local AUTOCOMPLETE_GLOBAL_URL_V2 = "https://adobesearch.adobe.io/autocomplete/authcompletions"
local AUTOCOMPLETE_GLOBAL_URL_V2_STG = "https://adobesearch-stage.adobe.io/autocomplete/authcompletions"

local AUTOCOMPLETE_SINGLE_REGION_URL_V2 = "https://adobesearch-ac.adobe.io/autocomplete/authcompletions"
local AUTOCOMPLETE_SINGLE_REGION_URL_V2_STG = "https://adobesearch-ac-stage.adobe.io/autocomplete/authcompletions"

-- Autocomplete v3 (Discovery Guidance)
-- https://wiki.corp.adobe.com/display/adobesearch/Discovery+Guidance+Lightroom+AC+API+Specs

local AUTOCOMPLETE_SINGLE_REGION_URL_V3 = "https://lightroom-guidance.adobe.io/uss/v3/query"
local AUTOCOMPLETE_SINGLE_REGION_URL_V3_STG = "https://lightroom-guidance-stage.adobe.io/uss/v3/query"

--------------------------------------------------------------------------------
--@mark Configuration
--------------------------------------------------------------------------------

-- By default use the single-region URL. Allow config option to change to global URL.

local _useGlobalURL = false

if WFConfiguration.searchConfiguration.useGlobalURL ~= nil then
	_useGlobalURL = WFConfiguration.searchConfiguration.useGlobalURL
end

--------------------------------------------------------------------------------

-- set to true if we need to use UE gateway only

local _useGateway = false 

if WFConfiguration.searchConfiguration.useGateway ~= nil then
	_useGateway = WFConfiguration.searchConfiguration.useGateway
end

--------------------------------------------------------------------------------

WFCatSearchAndSortConstants.PAGE_SIZE = ( WFConfiguration.searchConfiguration.pageSize
		and tonumber( WFConfiguration.searchConfiguration.pageSize ) ) or PAGE_SIZE

--------------------------------------------------------------------------------

-- USS v3 enabled state (persisted in preferences)

local kCanUseUSSV3PrefKey = 'WFCatSearchAndSortConstants.canUseUSSV3'
local canUseUSSV3 = KSPrefs[ kCanUseUSSV3PrefKey ] or false

--------------------------------------------------------------------------------

local function shouldUseUSSV3()

	-- Require capability to be explicitly enabled

	if WFCapabilities.getCapability( "useUSSV3" ) ~= "true" then
		return false
	end

	return canUseUSSV3

end

--------------------------------------------------------------------------------

local _urlTable = {
	v2 = {
		stage = {
			gateway = ONLINE_SEARCH_GATEWAY_URL_V2_STG,
			direct = ONLINE_SEARCH_URL_V2_STG
		},
		production = {
			gateway = ONLINE_SEARCH_GATEWAY_URL_V2,
			direct = ONLINE_SEARCH_URL_V2
		}
	},
	v3 = {
		stage = {
			gateway = ONLINE_SEARCH_GATEWAY_URL_V3_STG,
			direct = ONLINE_SEARCH_URL_V3_STG
		},
		production = {
			gateway = ONLINE_SEARCH_GATEWAY_URL_V3,
			direct = ONLINE_SEARCH_URL_V3
		}
	}
}

--------------------------------------------------------------------------------

local function _getUrlForVersion( version, isStage )

	WFArguments_check( 'string', 'boolean' )

	if WFConfiguration.searchConfiguration.searchURL then
		return WFConfiguration.searchConfiguration.searchURL
	end

	local env = isStage and 'stage' or 'production'
	local endpoint = _useGateway and 'gateway' or 'direct'

	return KSTableUtils.derefOpt( _urlTable, version, env, endpoint )

end

--------------------------------------------------------------------------------

--[[!
	\brief Get search URL using capability-based version selection.

	Uses the `useUSSV3` capability to determine whether to use V2 or V3 endpoints.

	\param isStage (boolean) true if stage environment should be used

	\return (string, boolean) The appropriate search URL and whether it's V3.
--]]

function WFCatSearchAndSortConstants.getSearchUrl( isStage )

	WFArguments_check( 'boolean' )

	local isV3 = shouldUseUSSV3()
	local version = isV3 and 'v3' or 'v2'
	return _getUrlForVersion( version, isStage ), isV3

end

--------------------------------------------------------------------------------

--[[!
	\brief Get V2 search URL explicitly.

	Use this for features not yet supported in V3 (e.g., facet queries).

	\param isStage (boolean) true if stage environment should be used

	\return (string) The V2 search URL.
--]]

function WFCatSearchAndSortConstants.getSearchUrlV2( isStage )

	WFArguments_check( 'boolean' )

	return _getUrlForVersion( 'v2', isStage )

end

--------------------------------------------------------------------------------
--[[!
	\brief Set whether USS v3 should be used based on migration status

	Call this when the semantic search migration status changes to update
	the cached value used by shouldUseUSSV3(). The value is persisted to
	preferences so it survives app restarts.

	Note: USS v3 will only be used if BOTH conditions are met:
	  1. This migration status flag is set to true
	  2. The "useUSSV3" capability is explicitly set to "true"

	\param canUseV3 (boolean) true if migration is complete and v3 can be used
]]--

function WFCatSearchAndSortConstants.setCanUseUSSV3( canUseV3 )

	WFArguments_check( 'boolean' )

	canUseUSSV3 = canUseV3

	-- Persist to preferences so it survives app restart

	KSPrefs[ kCanUseUSSV3PrefKey ] = canUseUSSV3

end

--------------------------------------------------------------------------------

--[[!
	\brief Get search request arguments including headers.

	\param isStage (boolean) true if stage environment should be used
	\param isUrlV3 (boolean) true if using USS v3 endpoint

	\return (table) Request arguments for search API calls.
--]]

function WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 )

	WFArguments_check( 'boolean', 'boolean' )

	-- TODO: If mobile uses this code path, x-product-location should vary by platform (e.g. LrMobile)
	local xProduct = isUrlV3 and 'Lightroom' or 'Nimbus/1.0'
	local xProductLocation = isUrlV3 and 'LrDesktop' or 'Asset-search'

	local requestHeaders = {
		{ header = 'Content-Type', value = 'application/vnd.adobe.search-request+json' },
		{ header = 'X-Product', value = xProduct },
		{ header = 'X-Product-Location', value = xProductLocation },
		{ header = 'Accept', value = 'application/json' },
	}

	if _useGateway then
		local host = ( isStage and SEARCH_GATEWAY_HOST_STG ) or SEARCH_GATEWAY_HOST
		local gatewayHost = { header = 'Host', value = host }
		table.insert( requestHeaders, gatewayHost )
	end

	-- as per communication from USS team, stage requests should have this additional
	-- header parameter when using /universal-search-lr endpoint

	if isStage then
		local ussServerHeader = { header = 'x-uss-server', value = 'uss1' }
		table.insert( requestHeaders, ussServerHeader )
	end

	-- 'Authorization' and 'X-Api-Key' are taken care by WFCatuser

	local postArgs = {
		requestHeaders = requestHeaders,
		requestMethod = 'POST',
		bypassRateLimiter = true
	}

	return postArgs

end

--------------------------------------------------------------------------------
--@mark Autocomplete
--------------------------------------------------------------------------------

--[[!
	\brief Get autocomplete endpoint URL.

	\param isStage (boolean) true if stage environment should be used

	\return (string) The autocomplete endpoint URL.
--]]

function WFCatSearchAndSortConstants.getAutoCompleteEndpoint( isStage )

	WFArguments_check( 'boolean' )

	if WFConfiguration.searchConfiguration.autoCompleteEndpoint then
		return WFConfiguration.searchConfiguration.autoCompleteEndpoint
	end

	if isStage then
		return ( _useGlobalURL and AUTOCOMPLETE_GLOBAL_URL_V2_STG ) or AUTOCOMPLETE_SINGLE_REGION_URL_V2_STG
	else
		return ( _useGlobalURL and AUTOCOMPLETE_GLOBAL_URL_V2 ) or AUTOCOMPLETE_SINGLE_REGION_URL_V2
	end

end

--------------------------------------------------------------------------------

function WFCatSearchAndSortConstants.getAutoCompleteRequestArgs()

	local requestHeaders = {
		{ header = 'cache-control', value = 'no-cache' },
	}

	-- 'Authorization' is taken care by WFCatuser

	local postArgs = {
		requestHeaders = requestHeaders,
		requestMethod = 'GET',
	}

	return postArgs

end

--------------------------------------------------------------------------------

--[[!
	\brief Create the auto-complete GET request URL.

	Based on the wiki:
	https://wiki.corp.adobe.com/display/adobesearch/Autocomplete+for+Lightroom+RESTful+Web+Service+API+v1.0

	\param searchParams (table) Search parameters including locale, text, limit, etc.
	\param isStage (boolean) true if stage environment should be used

	\return (string) The complete autocomplete URL with query parameters.
--]]

function WFCatSearchAndSortConstants.getAutoCompleteURL( searchParams, isStage )

	WFArguments_check( 'table', 'boolean' )

	local localeCode = 'en_US'

	if searchParams[ 'locale' ] then

		if type( searchParams[ 'locale' ] ) == 'string' then
			localeCode = searchParams[ 'locale' ]
		elseif type( searchParams[ 'locale' ] ) and #searchParams[ 'locale' ] > 0 then
			localeCode = searchParams[ 'locale' ][ 1 ]
		end

	end

	local albumIds

	if searchParams[ 'album_ids' ] and #searchParams[ 'album_ids' ] > 0 then

		for _, albumId in ipairs( searchParams[ 'album_ids' ] ) do

			if not albumIds then
				albumIds = tostring( albumId )
			else
				albumIds = albumIds .. ',' .. tostring( albumId )
			end

		end

	end

	local queryParams = {}
	queryParams[ 'q[text]' ] = searchParams[ 'text' ]
	queryParams[ 'q[locale]' ] = localeCode
	queryParams[ 'limit' ] = tostring( searchParams[ 'limit' ] )
	queryParams[ 'scope' ] = "lightroom"
	queryParams[ 'album_ids' ] = albumIds

	if isStage then

		local additionalParams = WFConfiguration.searchConfiguration.optionalParams or {}
		for key, value in pairs( additionalParams ) do
			queryParams[ key ] = tostring( value )
		end

	end

	local url = WFCatSearchAndSortConstants.getAutoCompleteEndpoint( isStage )
	local queryParamString = WFURI.buildQueryString( queryParams )
	return url .. "?" .. queryParamString

end

--------------------------------------------------------------------------------
--@mark Autocomplete v3
--------------------------------------------------------------------------------

--[[!
	\brief Get autocomplete v3 endpoint URL (Discovery Guidance).

	Uses regional POST endpoints only. Global and CDN (sdc-edge) endpoints
	are not supported: CDN endpoints only accept GET requests (intended
	for browser-based clients requiring CORS support), and the global
	endpoint is not used to keep latency predictable.

	\param isStage (boolean) true if stage environment should be used

	\return (string, boolean) The autocomplete v3 endpoint URL and whether v3 is being used.
--]]

function WFCatSearchAndSortConstants.getAutoCompleteEndpointV3( isStage )

	WFArguments_check( '?boolean' )

	if WFConfiguration.searchConfiguration.autoCompleteEndpointV3 then
		return WFConfiguration.searchConfiguration.autoCompleteEndpointV3, true
	end

	if isStage then
		return AUTOCOMPLETE_SINGLE_REGION_URL_V3_STG, true
	else
		return AUTOCOMPLETE_SINGLE_REGION_URL_V3, true
	end

end

--------------------------------------------------------------------------------

--[[!
	\brief Get autocomplete URL and version based on capability.

	Uses the `useUSSV3` capability to determine whether to use V2 or V3 endpoints.

	\param searchParams (table) Search parameters including locale, text, limit, etc.
	\param isStage (boolean) true if stage environment should be used

	\return (string, boolean) The autocomplete URL and whether it's V3.
--]]

function WFCatSearchAndSortConstants.getAutoCompleteUrlWithVersion( searchParams, isStage )

	WFArguments_check( 'table', '?boolean' )

	local isV3 = shouldUseUSSV3()

	if isV3 then
		local url = WFCatSearchAndSortConstants.getAutoCompleteEndpointV3( isStage )
		return url, true
	else
		local url = WFCatSearchAndSortConstants.getAutoCompleteURL( searchParams, isStage )
		return url, false
	end

end

--------------------------------------------------------------------------------

--[[!
	\brief Get autocomplete v3 request arguments including headers.

	\param isStage (boolean) true if stage environment should be used

	\return (table) Request arguments for autocomplete v3 API calls.
--]]

function WFCatSearchAndSortConstants.getAutoCompleteRequestArgsV3( isStage )

	WFArguments_check( 'boolean' )

	-- isStage reserved for future use (e.g., stage-specific headers)
	local _ = isStage

	local requestHeaders = {
		{ header = 'Content-Type', value = 'application/vnd.adobe.search-request+json' },
		{ header = 'Accept', value = 'application/json' },
		{ header = 'cache-control', value = 'no-cache' },
		-- TODO: If mobile uses this code path, x-product-location should vary by platform (e.g. LrMobile)
		{ header = 'X-Product', value = 'Lightroom' },
		{ header = 'X-Product-Location', value = 'LrDesktop' },
	}

	-- 'Authorization' and 'X-Api-Key' are taken care by WFCatUser

	local postArgs = {
		requestHeaders = requestHeaders,
		requestMethod = 'POST',
		bypassRateLimiter = true
	}

	return postArgs

end

--------------------------------------------------------------------------------

return WFCatSearchAndSortConstants
