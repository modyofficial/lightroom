--[[----------------------------------------------------------------------------

WFCatSearchOnlineRequest.lua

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

------------------------------------------------------------------------------]]

	-- Rx
local Rx = require "Rx"
local Disposable = Rx.Disposable
local Subject = Rx.Subject
local ReplaySubject = Rx.ReplaySubject

	-- WF.core
local KSDate = require 'KSDate'
local KSJsonDecoder = require "KSJsonDecoder"
local KSJsonEncoder = require "KSJsonEncoder"
local KSTableUtils = require "KSTableUtils"
local WFConfiguration = require "WFConfiguration"
local WFTableArchiving = require 'WFTableArchiving'
local WFRxHttpClient = require 'WFRxHttpClient'
local WFRxRunUntilDone = require 'WFRxRunUntilDone'
local WFHttpClientHeaderParser = require 'WFHttpClientHeaderParser'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.core.logging
local WFLogger = require 'WFLogger'
local WFSearchDebugLogging = require 'WFSearchDebugLogging'

	-- WF.core.analytics
local WFAnalytics = require 'WFAnalytics'

	-- WF.oz_client.managed_catalog
local WFCatSearchAndSortConstants = require "WFCatSearchAndSortConstants"
local WFCatSearchV3RequestBuilder = require 'WFCatSearchV3RequestBuilder'
local WFCatSearchV3ResponseParser = require 'WFCatSearchV3ResponseParser'
local WFCatSearchV3AutoCompleteRequestBuilder = require 'WFCatSearchV3AutoCompleteRequestBuilder'
local WFCatSearchV3AutoCompleteResponseParser = require 'WFCatSearchV3AutoCompleteResponseParser'

--------------------------------------------------------------------------------

local CURRENT_ONLINE_ASSET_SOURCE = "lightroom"
local PAGE_SIZE = WFCatSearchAndSortConstants.PAGE_SIZE

local OnlineSearchStatus = WFCatSearchAndSortConstants.OnlineSearchStatus
local KSDate_timeNowForAnimation = KSDate.timeNowForAnimation

--------------------------------------------------------------------------------
--@mark Logging
--------------------------------------------------------------------------------

local searchLogger = WFLogger( 'WFCatSearchOnlineRequest' )
local autoCompleteLogger = WFLogger( 'WFCatSearchOnlineAutoComplete' )
local facetsLogger = WFLogger( 'WFCatSearchOnlineFacets' )

local _latestRequestCounter = 0

-- not sure of checking a logger active status, hence to prevent the unwanted
-- logging process, this flag is used

local onlineRequestLoggingNeeded =  WFConfiguration.searchConfiguration.onlineRequestLoggingNeeded

--------------------------------------------------------------------------------

local function search_debugPrint( logger, messageType, logMessage, ... )

	if messageType == "e" or onlineRequestLoggingNeeded then
		WFSearchDebugLogging.search_debugPrint( "WFCatSearchOnlineRequest", logger, messageType, logMessage, ... )
	end

	if messageType == "e" then
		WFAnalytics.trackEvent {
			[ 'event.type' ] = 'error',
			[ 'event.appWorkflow' ] = 'SEARCH',
			[ 'event.subcategory' ] = 'USS_request_error',
			[ 'event.value' ] = logMessage,
		}
	end

end

--------------------------------------------------------------------------------

local function search_debug_getCurrentTime()
	return KSDate_timeNowForAnimation()
end

--------------------------------------------------------------------------------

local function search_debugPrintTimeConsumed( logger, operationIdentifier, sessionIdentifier, 
												expectedMaxTime, startTime, endTime, 
												additionalData )

	WFSearchDebugLogging.search_debugPrintTimeConsumed(
			"WFCatSearchOnlineRequest", logger,
			operationIdentifier, sessionIdentifier,expectedMaxTime,
			startTime, endTime, additionalData )

end

--------------------------------------------------------------------------------

local function getFormattedTimeForSearchDebug()

	if onlineRequestLoggingNeeded then
		return WFSearchDebugLogging.getFormattedTimeForSearchDebug( "WFCatSearchAndSort" )
	else
		return ""
	end

end

--------------------------------------------------------------------------------

local WFCatSearchOnlineRequest = {

	_catUser = false,

	_url = false,
	_isUrlV3 = false,
	_searchOptions = false,
	_onlineSearchTerms = false,
	_isValidQuery = false,

	_isSearchActive = false,
	_currentStart = false,
	_limit = false,

	_totalAvailable = false,
	_totalReceived = false,
	_receivedAssetsMap = false,
	_currentReceivedCount = false,
	_nextResultOrder = false,

	_searchResultSubject = false,
	_executionStatus = false,
	_errorCode = false,
	_errorDescription = false,
	_searchResponseRequestId = false,
	_searchStartTime = false,
	_searchResponseTime = false,
	_tracking = false,

	Disposable,

}

--------------------------------------------------------------------------------
--@mark Local Methods
--------------------------------------------------------------------------------

local function getLightroomDataFromSearchResult_v2( searchResult, headers, requestTimeCounter )

	local resultSets = searchResult and searchResult.result_sets

	if resultSets then
		for _,resultSet in pairs( resultSets ) do
			local name = resultSet.name
			if name == CURRENT_ONLINE_ASSET_SOURCE then
			
				local curentItemsCount = ( resultSet.items and #resultSet.items ) or 0
				local totalCount = resultSet.total_items
					
				if onlineRequestLoggingNeeded then	

					local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )

					local message = string.format( 
						"Search: request-id: %s, current page count: %s, total items: %s", 
							xRequestIdHeader, curentItemsCount, totalCount )
					search_debugPrint( searchLogger, "d", message, 
									requestTimeCounter, getFormattedTimeForSearchDebug(), "\n") 
				end
			
				return resultSet.items,  curentItemsCount, totalCount
			end
		end
	else
		if onlineRequestLoggingNeeded then	
			search_debugPrint( searchLogger, "d", "Search : WFCatSearchOnlineRequest: no result set V2" , 
							requestTimeCounter, getFormattedTimeForSearchDebug(), "\n" ) 
		end
	end
	
end

--------------------------------------------------------------------------------

local function getLightroomDataFromSearchResult_v3( searchResult, headers, requestTimeCounter )

	-- USS v3: Parse using response parser

	local items, currentItemsCount, totalHits = WFCatSearchV3ResponseParser.parseSearchResults( searchResult )

	if onlineRequestLoggingNeeded then
		if items then
			local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )
			local message = string.format( 
				"Search: request-id: %s, current page count: %s, total items: %s", 
				xRequestIdHeader, currentItemsCount, totalHits )
			search_debugPrint( searchLogger, "d", message, 
							requestTimeCounter, getFormattedTimeForSearchDebug(), "\n")
		else
			search_debugPrint( searchLogger, "d", "Search : WFCatSearchOnlineRequest: no query results in v3 response" , 
							requestTimeCounter, getFormattedTimeForSearchDebug(), "\n" )
		end
	end
	
	return items, currentItemsCount, totalHits
	
end

--------------------------------------------------------------------------------

local function getLightroomDataFromSearchResult( self, searchResult, headers, requestTimeCounter )

	if self._isUrlV3 then
		return getLightroomDataFromSearchResult_v3( searchResult, headers, requestTimeCounter )
	else
		return getLightroomDataFromSearchResult_v2( searchResult, headers, requestTimeCounter )
	end

end

--------------------------------------------------------------------------------

local function addNextDataRangeTerms( self )

	self._onlineSearchTerms[ "start_index" ] = self._currentStart
	self._onlineSearchTerms[ "limit" ] = self._limit

end

--------------------------------------------------------------------------------

local function getSortOrderType( onlineQuery )

	-- Use `relevancy` if there is a text search, otherwise default to `capture_date`
	-- v2 uses capture_date, v3 uses digitizedDate (but we keep v2 naming in internal format)
	local sortType = "capture_date"

	if onlineQuery[ "q" ] then
		sortType = "relevancy"
	end

	return sortType

end

--------------------------------------------------------------------------------

local function initializeCommonTerms( self )

	self._onlineSearchTerms[ "scope" ] 				= 	{ CURRENT_ONLINE_ASSET_SOURCE  }

	if WFPlatformInfo.isAndroid then
		-- Android: honour the caller-supplied sort so USS v3 sorts server-side (restores the
		-- legacy CloudSearchManager model where the client's chosen sort was sent to USS).
		-- Only fall back to the implicit defaults when the caller did not specify a sort.
		self._onlineSearchTerms[ "sort_order" ] 	=  	self._onlineSearchTerms[ "sort_order" ] or "desc"
		self._onlineSearchTerms[ "sort_orderby" ] 	=  	self._onlineSearchTerms[ "sort_orderby" ] or getSortOrderType( self._onlineSearchTerms )
	else
		self._onlineSearchTerms[ "sort_order" ] 	=  	"desc"
		self._onlineSearchTerms[ "sort_orderby" ] 	=  	getSortOrderType( self._onlineSearchTerms )
	end

	self._onlineSearchTerms[ "fields_excluded" ] 	= 	{ "links", "tags" }
	
end

--------------------------------------------------------------------------------

local function analyseSearchResultData( self, searchResult, headers, requestTimeCounter )

	local newResults = {}
	local dataReceived = false
	
	self._searchResponseRequestId = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )
	-- Version-specific: Extract total hits differently for v2 vs v3

	if self._isUrlV3 then

		local start, limit, totalHits = WFCatSearchV3ResponseParser.getPaginationInfo( searchResult )
		totalHits = totalHits or 0

		if totalHits > 0 then
			if onlineRequestLoggingNeeded then
				local message = string.format( "Search: request-id: %s | totalHits: %d, start: %d, limit: %d",
					self._searchResponseRequestId, totalHits, start or 0, limit or 0 )
				search_debugPrint( searchLogger, "d", message,
								requestTimeCounter, getFormattedTimeForSearchDebug() ,"\n")
			end

			if self._totalAvailable == false then
				self._totalAvailable = totalHits
			end
		elseif self._totalAvailable == false then
			self._totalAvailable = 0
		end

		if self._tracking == false then
			-- Capture-once: query-level tracking info comes from the first page
			-- only. The initial sentinel is false (set in reset/init), so after
			-- the first assignment self._tracking is either a table or nil --
			-- both compare unequal to false, so subsequent paginated responses
			-- skip this branch and we don't overwrite the first page's value.
			self._tracking = WFCatSearchV3ResponseParser.parseTrackingInfo( searchResult )
		end

	else

		-- V2: Extract from metrics
		local metrics = searchResult.metrics

		if metrics then
			if onlineRequestLoggingNeeded then
				local searchResultMetricsData = WFTableArchiving.tableToString( metrics )
				search_debugPrint( searchLogger, "d", "Search: request-id: " .. self._searchResponseRequestId .. " | result metrics " .. searchResultMetricsData, 
								requestTimeCounter, getFormattedTimeForSearchDebug() ,"\n") 
			end
			
			if self._totalAvailable == false then
				self._totalAvailable = metrics.total_hits
			end
		end

	end
	
	-- Common logic: Process results if we have any available
	if self._totalAvailable and self._totalAvailable > 0 then
		local lightroomResults, currentCount = getLightroomDataFromSearchResult( self, searchResult, headers, requestTimeCounter )
		currentCount = currentCount or 0
		self._currentReceivedCount = currentCount
		
		if currentCount > 0 then
			dataReceived = true
			self._totalReceived = self._totalReceived + currentCount
			
			if not self._receivedAssetsMap then
				-- currently there are some issues with Federer results
				-- in the successive page requests, we get the repeated data
				-- this results in empty grid.
				-- we are preventing the same here, by checking against present
				-- itemsMap
				self._receivedAssetsMap = {}
			end
			
			for _, assetDetails in ipairs( lightroomResults ) do
			
				local assetId = assetDetails[ "asset_id" ]
				
				if not self._receivedAssetsMap[ assetId ]  then
					
					local relevancyScore = 100
					if type( assetDetails[ "score" ] ) == "number" then
						relevancyScore = assetDetails[ "score" ]
					end
					
					self._receivedAssetsMap[ assetId ] = true

					if WFPlatformInfo.isAndroid then
						-- Android restores the legacy USS-driven sort: USS sorts server-side (see
						-- initializeCommonTerms), and we store the returned rank (ascending, across all
						-- pages) in the relevancyScore slot so the grid's existing
						-- `ORDER BY relevancyScore ASC` reproduces the server order for any sort field.
						-- The raw score is unused on Android (nothing reads it; the grid only orders by
						-- this column), so no table/query change is needed.
						self._nextResultOrder = ( self._nextResultOrder or 0 ) + 1
						table.insert( newResults, { assetId, self._nextResultOrder } )
					else
						table.insert( newResults, { assetId, relevancyScore } )
					end
					
				else
					search_debugPrint( searchLogger, "d", "Search: received duplicate asset ".. assetId, 
							requestTimeCounter, getFormattedTimeForSearchDebug() ,"\n")
				end
				
			end
			
		end
		
	end
	-- if current count is 0, we report nil and handle this as completedUnexpectedly case 
	-- if total received is not same as total available
	return dataReceived, newResults
end

--------------------------------------------------------------------------------

local function isFurtherRequestPossible( self )
	
	local totalReceived = self._totalReceived
	if ( self._currentReceivedCount % PAGE_SIZE ~= 0 ) then
		-- we have an issue of one item missing
		-- so temp fixing
		totalReceived = totalReceived + 1
	end
	
	return totalReceived < self._totalAvailable and self._searchResultSubject ~= false
	
end

--------------------------------------------------------------------------------

local function setNewSearchDataRange( self )
	if self._totalAvailable  == false then
		-- we have not recieved the total count
		-- so let us initialize the detais
		self._currentStart = 0
		self._limit = PAGE_SIZE
		self._totalReceived = 0
	else
		if isFurtherRequestPossible( self ) then
			-- we have more elements to obtain
			self._currentStart = self._totalReceived  
			local endLimit = PAGE_SIZE -- math.min( self._totalReceived+PAGE_SIZE, self._totalAvailable )
			self._limit = endLimit
		end
	end
	self._currentReceivedCount  = 0
	addNextDataRangeTerms( self ) 
end

--------------------------------------------------------------------------------

local function sendSearchStatus( self, status, maybeNewResults, errorCode, errorDescription )
	
	if not self._searchResultSubject then
		-- The request is cancelled. No need send the status
		return
	end
	
	self._executionStatus = status
	self._errorCode = errorCode or false
	self._errorDescription = errorDescription or false

	if status ~= OnlineSearchStatus.InProgress and self._searchStartTime then
		self._searchResponseTime = search_debug_getCurrentTime() - self._searchStartTime
	end

	local statusData = self:getCurrentStatus()
	
	statusData.newResults = maybeNewResults
	
	self._searchResultSubject:onNext( statusData )
	
	if status ~= OnlineSearchStatus.InProgress then
		self._isSearchActive = false
		self._searchResultSubject:onCompleted()
	end
end

--------------------------------------------------------------------------------
-- [NMB-28267] Client needs to send the `sort` data from previous response in the next request
-- in order to get more than 10k results when not sorted by `relevancy`
-- Ref: https://wiki.corp.adobe.com/x/ksrRw
--------------------------------------------------------------------------------

local function updateSortValue_v2( self, searchResult )
	
	local resultSets = searchResult and searchResult.result_sets
	
	for _, resultSet in pairs( resultSets or {} ) do
		
		if resultSet.name == CURRENT_ONLINE_ASSET_SOURCE then
			
			self._onlineSearchTerms.sort = resultSet.sort
			break
			
		end
	end
	
end

--------------------------------------------------------------------------------

local function updateSortValue_v3( self, searchResult )
	
	-- USS v3: Check if query result has sort/searchAfter values
	local queryResults = searchResult and searchResult.queryResults
	
	for _, queryResult in pairs( queryResults or {} ) do
		
		if queryResult.id == "default-query" then
			
			-- v3 might use searchAfter for deep pagination
			if queryResult.searchAfter then
				self._onlineSearchTerms.searchAfter = queryResult.searchAfter
			end
			
			-- v3 still might have sort values
			if queryResult.sort then
				self._onlineSearchTerms.sort = queryResult.sort
			end
			
			break
			
		end
	end
	
end

--------------------------------------------------------------------------------

local function updateSortValue( self, searchResult )
	
	if self._isUrlV3 then
		return updateSortValue_v3( self, searchResult )
	else
		return updateSortValue_v2( self, searchResult )
	end
	
end

--------------------------------------------------------------------------------

local function logSearchRequest( version, requestData, maybeRequestId, currentCounter, url )
	
	if not onlineRequestLoggingNeeded then
		return
	end
	
	local startString = "\n----------------------------------\n"
	
	if currentCounter == 1 then
		search_debugPrint( searchLogger, "d", "Search: url " .. url, 
					currentCounter, getFormattedTimeForSearchDebug(), "\n" ) 
	end
	
	local searchInputData = WFTableArchiving.tableToString( requestData )
	if maybeRequestId then
		searchInputData = string.format( "requestId: %s \n", maybeRequestId ) .. searchInputData
	end
	
	search_debugPrint( searchLogger, "d", startString .. string.format( "Search: %s requestData \n", version ) .. searchInputData .. "\n", 
				currentCounter, getFormattedTimeForSearchDebug(), "\n" ) 
	
end

--------------------------------------------------------------------------------

local function buildRequestJson_v2( searchTerms, maybeRequestId, currentCounter, url )
	
	logSearchRequest( "v2", searchTerms, maybeRequestId, currentCounter, url )
	return KSJsonEncoder.prettyPrint( searchTerms )
	
end

--------------------------------------------------------------------------------

local function buildRequestJson_v3( searchTerms, maybeRequestId, currentCounter, url )

	local v3Request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	logSearchRequest( "v3", v3Request, maybeRequestId, currentCounter, url )
	return KSJsonEncoder.prettyPrint( v3Request )
	
end

---------------------------------------------------------------------------------

local function buildRequestJson( self, searchTerms, maybeRequestId, currentCounter, url )

	if self._isUrlV3 then
		return buildRequestJson_v3( searchTerms, maybeRequestId, currentCounter, url )
	else
		return buildRequestJson_v2( searchTerms, maybeRequestId, currentCounter, url )
	end

end

--------------------------------------------------------------------------------

local function startNextSetSearch( self, currentCounter )
	
	if not self._searchResultSubject then
		-- The request is cancelled. No need to make further requests
		return
	end
	
	if self._catUser then
		setNewSearchDataRange( self )
		
		local searchOptions = KSTableUtils.deepCopy( self._searchOptions )
		searchOptions.requestPriority = WFRxHttpClient.requestPriorityHighest
		searchOptions.requestCost = WFRxHttpClient.requestCostMaximizeBandwidth
			-- Prioritize this HTTP request.
		
		-- update the request headers to use the user-provided request-id
		local maybeRequestId = self._onlineSearchTerms.requestId
		if maybeRequestId then
		
			self._onlineSearchTerms.requestId = nil -- reset the requestId so it isn't used for subsequent calls.
			local requestHeaders = searchOptions.requestHeaders or {}
			table.insert( requestHeaders, { header = 'X-Request-Id', value = maybeRequestId } )
			searchOptions.requestHeaders = requestHeaders
			
		end
		
		local searchTerms = KSTableUtils.deepCopy( self._onlineSearchTerms )
		local jsonData = buildRequestJson( self, searchTerms, maybeRequestId, currentCounter, self._url )
		
		self._catUser:put( self._url, jsonData, searchOptions )
		
			:map( function( searchResult, headers )

				local didResultAnalysisSucceed, message = pcall( function ()
					if  self._isSearchActive then
						local success, searchResultTable = pcall( KSJsonDecoder.decodeWebSafeJson, searchResult )
						if success then
							local dataReceived, newResults = analyseSearchResultData( self, searchResultTable, headers, currentCounter ) 
							if dataReceived then
								
								-- we received the data, so sending progress
								sendSearchStatus( self, OnlineSearchStatus.InProgress, newResults )
								
								if isFurtherRequestPossible( self ) then
									updateSortValue( self, searchResultTable )
									-- we have more data, so place the next page request
									startNextSetSearch( self, currentCounter )
								else
									-- all data receieved completely
									sendSearchStatus( self, OnlineSearchStatus.Completed )
								end
							else
								
								-- no data received
								-- if available vs received if there is an issue, let us send CompletedUnexpectedly
								if self._totalAvailable ~= self._totalReceived then
									local mismatchMessage = string.format(
										"Data mismatch: totalAvailable (%s) does not match totalReceived (%s)",
										tostring( self._totalAvailable ),
										tostring( self._totalReceived ) )
									search_debugPrint( searchLogger, "d", mismatchMessage,
										currentCounter, getFormattedTimeForSearchDebug(), "\n" )
									sendSearchStatus( self, OnlineSearchStatus.CompletedUnexpectedly,
										nil, nil,
										"Data mismatch: totalAvailable does not match totalReceived" )
								else
									sendSearchStatus( self, OnlineSearchStatus.Completed )
								end
								
							end
							
						else
							sendSearchStatus( self, OnlineSearchStatus.CompletedUnexpectedly,
								nil, nil, "Failed to decode search response as JSON" )
						end
					end
				end )

				if not didResultAnalysisSucceed then
					search_debugPrint( searchLogger, "d","\n********** IMP ERROR IN PROCESSING ***************\n Search: processing result error \n" .. message .. "\n", 
								currentCounter, getFormattedTimeForSearchDebug(), "\n" ) 
				end
				
			end )

			:tapOnError( function( response, headers )
			
			local statusCode, errorDescription = nil, "Error occurred while processing the search request"	-- default error description
			if headers then
				local decoded, responseTable = pcall( KSJsonDecoder.decodeWebSafeJson, response )
			
				if decoded and type( responseTable ) == 'table' then
					
					local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )
					local searchResponseData = WFTableArchiving.tableToString( responseTable )
					local startString = "\n----------------------------------\n"
					search_debugPrint( searchLogger, "e", startString .. "Search: responseError \n" .. searchResponseData .. "\n", 
								xRequestIdHeader, getFormattedTimeForSearchDebug(), "\n" ) 

					statusCode = KSTableUtils.derefOpt( responseTable, 'status', 'httpCode' )
					errorDescription = KSTableUtils.derefOpt( responseTable, 'status', 'message' ) or errorDescription

				end
				
			end
			
			sendSearchStatus( self, OnlineSearchStatus.CompletedUnexpectedly,
				nil, statusCode, errorDescription )

		end )

		:call( WFRxRunUntilDone )

	end

	return self._searchResultSubject

end

--------------------------------------------------------------------------------

local function invalidQueryResult( self )
	
	self._totalAvailable = 0
	self._totalReceived = 0
	self._searchResultSubject = ReplaySubject( 1 )
	
	-- directly send completed, with 0 results
	sendSearchStatus( self, OnlineSearchStatus.Completed )
	
	return self._searchResultSubject
	
end

--------------------------------------------------------------------------------

local function parseFacetValuesResponse_v2( searchResultTable, headers, startTime )

	local facetsMap = {}

	local resultSets = searchResultTable.result_sets
	if resultSets then
		for _, resultSet in ipairs( resultSets ) do
			local name = resultSet.name
			if name == CURRENT_ONLINE_ASSET_SOURCE then

				local facetsArray = resultSet.facets or {}
				for _, facetData in ipairs( facetsArray ) do
					facetsMap[ facetData.facet_field ] = facetData.facet_values
				end

				if onlineRequestLoggingNeeded then
					local totalTime = search_debug_getCurrentTime() - startTime
					local startString = "\n----------------------------------\n"
					local firstLine = string.format( "FacetedSearch: response { req id: %s } %s sec\n", WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' ), totalTime )
					local facetsData = WFTableArchiving.tableToString( facetsMap )

					search_debugPrint( facetsLogger, "d", startString .. firstLine .. facetsData .. "\n",
							getFormattedTimeForSearchDebug(), "\n" )

				end
			end
		end
	end

	return facetsMap

end

--------------------------------------------------------------------------------

local function parseFacetValuesResponse_v3( searchResultTable, headers, startTime )

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( searchResultTable )

	if onlineRequestLoggingNeeded then
		local totalTime = search_debug_getCurrentTime() - startTime
		local startString = "\n----------------------------------\n"
		local firstLine = string.format( "FacetedSearch v3: response { req id: %s } %s sec\n", WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' ), totalTime )
		local facetsData = WFTableArchiving.tableToString( facetsMap )

		search_debugPrint( facetsLogger, "d", startString .. firstLine .. facetsData .. "\n",
				getFormattedTimeForSearchDebug(), "\n" )
	end

	return facetsMap

end

--------------------------------------------------------------------------------

local function startFacetValuesSearch( self )
	
	self._searchResultSubject = ReplaySubject( 1 )
	
	if not self._catUser or not self._isValidQuery then
		
		-- send empty facets list for the requested facets fields
		local facetsMap = {}
		
		for _, key in ipairs( self._onlineSearchTerms.facets_fields or {} ) do
			facetsMap[ key ] = { }
		end
		
		self._searchResultSubject:onNext( facetsMap )
		self._searchResultSubject:onCompleted()
		
	else
		
		-- Set limit to 0 to ignore items in the response
		self._limit = 0	
		self._currentStart = 0
		addNextDataRangeTerms( self )
		
		local searchOptions = KSTableUtils.deepCopy( self._searchOptions )
		local searchTerms = KSTableUtils.deepCopy( self._onlineSearchTerms )

		local jsonData

		if self._isUrlV3 then

			-- Build v3 facet request using the request builder
			local v3Request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
			logSearchRequest( "v3", v3Request, nil, _latestRequestCounter, self._url )
			jsonData = KSJsonEncoder.prettyPrint( v3Request )

		else

			if onlineRequestLoggingNeeded then
				local startString = "\n----------------------------------\n"
				
				search_debugPrint( facetsLogger, "d", "FacetedSearch: url " .. self._url, 
								_latestRequestCounter, getFormattedTimeForSearchDebug(), "\n" ) 
				
				local searchInputData = WFTableArchiving.tableToString( searchTerms )
				
				search_debugPrint( facetsLogger, "d", startString .. "FacetedSearch: requestData \n" .. searchInputData .. "\n", 
								_latestRequestCounter, getFormattedTimeForSearchDebug(), "\n" ) 
			
			end

			jsonData = KSJsonEncoder.prettyPrint( searchTerms )

		end

		local startTime = search_debug_getCurrentTime()
		
		searchOptions.requestPriority = WFRxHttpClient.requestPriorityHighest
		searchOptions.requestCost = WFRxHttpClient.requestCostMaximizeBandwidth
			-- Prioritize this HTTP request.
		
		local dataObservable = self._catUser:put( self._url, jsonData, searchOptions )
		
		dataObservable : map( function( searchResult, headers )
			local success, searchResultTable = pcall( KSJsonDecoder.decodeWebSafeJson, searchResult )
			local facetsMap = {}
			
			if success then

				if self._isUrlV3 then
					facetsMap = parseFacetValuesResponse_v3( searchResultTable, headers, startTime )
				else
					facetsMap = parseFacetValuesResponse_v2( searchResultTable, headers, startTime )

				end

			end
			
			self._searchResultSubject:onNext( facetsMap )
			self._searchResultSubject:onCompleted()
			
		end )
		
		:tapOnError( function( response, headers )
			
			if headers then
				local decoded, responseTable = pcall( KSJsonDecoder.decodeWebSafeJson, response )
			
				if decoded then
					local startString = "\n----------------------------------\n"
					local searchResponseData = WFTableArchiving.tableToString( responseTable )

					local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )

					search_debugPrint( facetsLogger, "e", startString .. "FacetedSearch: error \n" .. searchResponseData .. "\n", 
							xRequestIdHeader, getFormattedTimeForSearchDebug(), "\n" )
					
				end
			end
			
			self._searchResultSubject:onNext( {} )
			self._searchResultSubject:onCompleted()
			
		end)
		:call( WFRxRunUntilDone ) 
	end

	return self._searchResultSubject

end


--------------------------------------------------------------------------------

local function parseMetadataResponse_v2( searchResultTable )

	local metadataMap = {}

	local resultSets = searchResultTable.result_sets
	if resultSets then
		for _, resultSet in ipairs( resultSets ) do
			local name = resultSet.name
			if name == CURRENT_ONLINE_ASSET_SOURCE then

				local metadataArray = resultSet.meta and resultSet.meta.field_info or {}

				for _, metadata in ipairs( metadataArray ) do
					metadataMap[ metadata.canonical_name ] = metadata.display_names
				end

			end
		end
	end

	return metadataMap

end

--------------------------------------------------------------------------------

local function parseMetadataResponse_v3( searchResultTable, locale )

	return WFCatSearchV3ResponseParser.parseCategoryKeysResults( searchResultTable, locale )

end

--------------------------------------------------------------------------------

local function getMetadataSearch( self )
	
	self._searchResultSubject = Subject()
	
	if self._catUser then

		local searchOptions = KSTableUtils.deepCopy( self._searchOptions )
		local searchTerms = KSTableUtils.deepCopy( self._onlineSearchTerms )
		local jsonData
		local requestLocale

		if self._isUrlV3 then

			-- Build v3 metadata request with context.metadataOnly
			local v3Request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )
			logSearchRequest( "v3", v3Request, nil, _latestRequestCounter, self._url )
			jsonData = KSJsonEncoder.prettyPrint( v3Request )
			-- Capture the locale sent in the request for response parsing
			requestLocale = KSTableUtils.derefOpt( v3Request, 'queries', 1, 'locale' )

		else

			-- V2: set METADATA_ONLY flag to restrict the response
			local resultType = { }
			resultType[ "core_resultType" ] = "METADATA_ONLY"
			searchTerms[ "hints" ] = searchTerms[ "hints" ] or { }
			table.insert( searchTerms[ "hints" ], resultType )

			if onlineRequestLoggingNeeded then
				local startString = "\n----------------------------------\n"
				local searchInputData = WFTableArchiving.tableToString( searchTerms )
				search_debugPrint( facetsLogger, "d", startString .. "Search: metadata request\n" .. searchInputData .. "\n", 
								_latestRequestCounter, getFormattedTimeForSearchDebug(), "\n" ) 
			end

			jsonData = KSJsonEncoder.prettyPrint( searchTerms )

		end
		
		searchOptions.requestPriority = WFRxHttpClient.requestPriorityHighest
		searchOptions.requestCost = WFRxHttpClient.requestCostMaximizeBandwidth
			-- Prioritize this HTTP request.
		
		local dataObservable = self._catUser:put( self._url, jsonData, searchOptions )
		
		dataObservable : map( function( searchResult )
			local success, searchResultTable = pcall( KSJsonDecoder.decodeWebSafeJson, searchResult )
			local metadataMap = {}

			if success then

				if self._isUrlV3 then
					metadataMap = parseMetadataResponse_v3( searchResultTable, requestLocale )
				else
					metadataMap = parseMetadataResponse_v2( searchResultTable )
				end

				if onlineRequestLoggingNeeded then
					local startString = "\n----------------------------------\n"
					local metadataStr = WFTableArchiving.tableToString( metadataMap )
					local version = self._isUrlV3 and "v3" or "v2"
					search_debugPrint( facetsLogger, "d", startString .. "Search: metadata " .. version .. " response \n" .. metadataStr .. "\n", 
							getFormattedTimeForSearchDebug(), "\n" )
				end

			end
			
			self._searchResultSubject:onNext( metadataMap )
			self._searchResultSubject:onCompleted()
			
		end )
		:tapOnError( function( response, headers )
			
			if headers then
				local decoded, responseTable = pcall( KSJsonDecoder.decodeWebSafeJson, response )
			
				if decoded then
					
					local startString = "\n----------------------------------\n"
					local searchResponseData = WFTableArchiving.tableToString( responseTable )

					local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )

					search_debugPrint( facetsLogger, "e", startString .. "Search: metadata error \n" .. searchResponseData .. "\n", 
							xRequestIdHeader, getFormattedTimeForSearchDebug(), "\n" )
				end
			end
			
			self._searchResultSubject:onNext( {} )
			self._searchResultSubject:onCompleted()
			
		end)
		:call( WFRxRunUntilDone ) 
	end

	return self._searchResultSubject

end

--------------------------------------------------------------------------------

local function startAutoComplete( self )

	self._searchResultSubject = Subject()

	if self._catUser then

		local startTime = search_debug_getCurrentTime()

		local searchOptions = KSTableUtils.deepCopy( self._searchOptions )

		searchOptions.requestPriority = WFRxHttpClient.requestPriorityHighest
		searchOptions.requestCost = WFRxHttpClient.requestCostMaximizeBandwidth
			-- Prioritize this HTTP request.

		local dataObservable = self._catUser:put( self._url, "", searchOptions )

		dataObservable

			:map( function( searchResult, headers )
				local _, searchResultTable = pcall( KSJsonDecoder.decodeWebSafeJson, searchResult )

				if onlineRequestLoggingNeeded then
					local startString = "\n----------------------------------\n"
					local autoCompleteStr = WFTableArchiving.tableToString( searchResultTable )
					search_debugPrint( autoCompleteLogger, "d", startString .. "Autocomplete: response \n" .. autoCompleteStr .. "\n", 
							getFormattedTimeForSearchDebug(), "\n" )
				end
				
				local suggestions = searchResultTable.suggested_completions or {}
				
				local endTime = search_debug_getCurrentTime()
				local expectedTime
				local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )
				local suggestionCount = string.format( "%s suggestions | requestId: %s\n", #suggestions, xRequestIdHeader )
				search_debugPrintTimeConsumed( autoCompleteLogger, "Autocomplete: URL: ", self._url, expectedTime, startTime, endTime, suggestionCount )
				
				local results = {}
				for _, autoCompleteValue in ipairs( suggestions ) do
					
					local facet_key = autoCompleteValue.facet_key or "search"
					local values = results[ facet_key ] or {}
					
					local facetValue = {}
					facetValue[ 'href' ] = autoCompleteValue.href
					facetValue[ 'score' ] = autoCompleteValue.score
					facetValue[ 'display_name' ] = autoCompleteValue.name
					facetValue[ 'value' ] = autoCompleteValue.value
					
					-- if "value" field was empty, try "id" field ( applicable for people facet )
					if facetValue[ 'value' ] == nil then
						facetValue[ 'value' ] = autoCompleteValue.id
					end
					
					-- if "id" field was empty, use "name" field
					if facetValue[ 'value' ] == nil then
						facetValue[ 'value' ] = autoCompleteValue.name
					end
					
					-- [anmurark]: the value could be number or string depending on the facet type
					-- if it can be represented as number, change it to number because it will be
					-- 1. consistent with the facet values API response from USS
					-- 2. easy to sort based on number if required.
					facetValue[ 'value' ] = tonumber( facetValue[ 'value' ] ) or facetValue[ 'value' ]
					
					values[ #values + 1 ] = facetValue
					
					results[ facet_key ] = values
					
				end
				
				local metadata = {}
				metadata[ 'requestId' ] = xRequestIdHeader
				metadata[ 'url' ] = self._url
				metadata[ 'count' ] = #suggestions
				metadata[ 'responseTime' ] = endTime - startTime
				
				local response = {}
				
				response[ 'suggestions' ] = results
				response[ 'metadata' ] = metadata
				
				self._searchResultSubject:onNext( response )
				self._searchResultSubject:onCompleted()
				
			end )

			:tapOnError( function( response, headers )
				
				-- ignore response if there is a newer request
				if response == "canceledByNewRequest" then
					return
				end
				
				local decoded, responseTable = pcall( KSJsonDecoder.decodeWebSafeJson, response )
				
				local startString = "\n----------------------------------\n"
				local xRequestIdHeader = WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' )
				local requestId = xRequestIdHeader or '<no request id>'
				local searchResponseData = decoded and WFTableArchiving.tableToString( responseTable ) or tostring( response )
				local logInfo = string.format( "%s Autocomplete: error \n URL: %s \n Response: %s \n", startString, self._url, searchResponseData )
				search_debugPrint( autoCompleteLogger, "e", logInfo, requestId, getFormattedTimeForSearchDebug(), "\n" )
				
				self._searchResultSubject:onNext( {} )
				self._searchResultSubject:onCompleted()
			end)

			:call( WFRxRunUntilDone ) 
	end

	return self._searchResultSubject

end

--------------------------------------------------------------------------------

local function startAutoCompleteV3( self, searchParams )

	self._searchResultSubject = Subject()

	if self._catUser then

		local startTime = search_debug_getCurrentTime()

		local searchOptions = KSTableUtils.deepCopy( self._searchOptions )

		searchOptions.requestPriority = WFRxHttpClient.requestPriorityHighest
		searchOptions.requestCost = WFRxHttpClient.requestCostMaximizeBandwidth
			-- Prioritize this HTTP request.

		-- Build v3 autocomplete request body
		local v3Request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )
		local jsonData = KSJsonEncoder.prettyPrint( v3Request )

		if onlineRequestLoggingNeeded then
			local startString = "\n----------------------------------\n"
			search_debugPrint( autoCompleteLogger, "d", "AutocompleteV3: url " .. self._url, 
						_latestRequestCounter, getFormattedTimeForSearchDebug(), "\n" )
			search_debugPrint( autoCompleteLogger, "d", startString .. "AutocompleteV3: requestData \n" .. jsonData .. "\n", 
						_latestRequestCounter, getFormattedTimeForSearchDebug(), "\n" )
		end

		local dataObservable = self._catUser:put( self._url, jsonData, searchOptions )

		dataObservable

			:map( function( searchResult, headers )

				local endTime = search_debug_getCurrentTime()
				local responseTime = endTime - startTime

				local _, searchResultTable = pcall( KSJsonDecoder.decodeWebSafeJson, searchResult )

				if onlineRequestLoggingNeeded then
					local startString = "\n----------------------------------\n"
					local autoCompleteStr = WFTableArchiving.tableToString( searchResultTable )
					search_debugPrint( autoCompleteLogger, "d", startString .. "AutocompleteV3: response \n" .. autoCompleteStr .. "\n", 
							getFormattedTimeForSearchDebug(), "\n" )
				end

				-- Parse v3 response using the dedicated parser
				local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse(
					searchResultTable,
					headers,
					self._url,
					responseTime
				)

				local suggestionCount = string.format( "%s suggestions | requestId: %s\n", 
					response.metadata.count, 
					WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' ) )
				search_debugPrintTimeConsumed( autoCompleteLogger, "AutocompleteV3: URL: ", self._url, nil, startTime, endTime, suggestionCount )

				self._searchResultSubject:onNext( response )
				self._searchResultSubject:onCompleted()

			end )

			:tapOnError( function( response, headers )

				-- ignore response if there is a newer request
				if response == "canceledByNewRequest" then
					return
				end

				local decoded, responseTable = pcall( KSJsonDecoder.decodeWebSafeJson, response )

				local startString = "\n----------------------------------\n"
				local requestId = headers and WFHttpClientHeaderParser.getHeader( headers, 'x-request-id' ) or '<no request id>'
				local searchResponseData = decoded and WFTableArchiving.tableToString( responseTable ) or tostring( response )
				local logInfo = string.format( "%s AutocompleteV3: error \n URL: %s \n Response: %s \n", startString, self._url, searchResponseData )
				search_debugPrint( autoCompleteLogger, "e", logInfo, requestId, getFormattedTimeForSearchDebug(), "\n" )

				self._searchResultSubject:onNext( {} )
				self._searchResultSubject:onCompleted()
				
			end)

			:call( WFRxRunUntilDone )

	end

	return self._searchResultSubject

end

--------------------------------------------------------------------------------

local function findIntersection( array1, array2 )

	local intersectionArray = {}

	local set2 = KSTableUtils.mapArrayToSet( array2 )

	for _, value in ipairs( array1 ) do

		if set2[ value ] then
			table.insert( intersectionArray, value )
		end

	end

	return intersectionArray

end

--------------------------------------------------------------------------------

local function _validator( filterValues )

	local isValidTerm = true
	local combinedValues = filterValues

	-- if it's an array of arrays

	if type( filterValues ) == "table"
			and #filterValues >= 1
			and type( filterValues[ 1 ] ) == "table" then

		for i, values in ipairs( filterValues ) do

			if i == 1 then

				combinedValues = table.shallowcopy( values )

			else

				local intersectionList = findIntersection( combinedValues, values )

				-- if the intersection is empty, then consider it as invalid term

				if #combinedValues > 0
						and #values > 0
						and #intersectionList == 0 then

					combinedValues = intersectionList
					isValidTerm = false
					break

				end

				combinedValues = intersectionList

			end

		end

	end

	return isValidTerm, combinedValues

end

--------------------------------------------------------------------------------

-- Following fields do not support AND based querying.
-- Ref: https://wiki.corp.adobe.com/x/7Acevg

local _requiresValidation = {
	rating = true,
	lightroom_commented_on = true,
	lightroom_favorited = true,
	lightroom_depthmap = true,
	lightroom_flash = true,
	lightroom_edited = true
}

--------------------------------------------------------------------------------

-- Some fields (listed in _requiresValidation) do not support AND-based filtering.
-- For such fields, we need to merge the query into a single 1-d array.
-- If the query can't be merged, we set `_isValidQuery` as false
-- and directly return 0 results to the client without going to USS.
-- Example 1: rating = { { 3, 4, 5 }, { 4 } } 
--				-> isValid = true, rating = { 4 }
-- Example 2: rating = { { 4, 5 }, { 3 } } 
--				-> isValid = false, rating = <doesn't matter>

local function validateUserGivenSearchTerm( userGivenSearchTerms )

	local isValidTerm = true
	local validatedSearchTerm = {}

	for key, filterValues in pairs( userGivenSearchTerms ) do

		if _requiresValidation[ key ] then

			local isCurrentTermValid, newValue = _validator( filterValues )

			isValidTerm = isValidTerm and isCurrentTermValid

			validatedSearchTerm[ key ] = newValue

			if not isValidTerm then

				local message = string.format( "Search: Invalid search request: %s", WFTableArchiving.tableToString( userGivenSearchTerms ) )
				search_debugPrint( searchLogger, "d", message, "\n" )
				break

			end

		else

			validatedSearchTerm[ key ] = filterValues

		end

	end

	return isValidTerm, validatedSearchTerm

end

--------------------------------------------------------------------------------
--@mark APIs
--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:__init( userGivenSearchTerms )

	self._isValidQuery, self._onlineSearchTerms = validateUserGivenSearchTerm( userGivenSearchTerms or {} )
	initializeCommonTerms( self )
	self._totalReceived = 0

end

--------------------------------------------------------------------------------

--[[ wiki links : 
	V2: https://wiki.corp.adobe.com/display/adobesearch/Lightroom+Search+V2+Request+and+Response

	V3: https://wiki.corp.adobe.com/display/adobesearch/Lightroom+Facets+Design
		https://wiki.corp.adobe.com/display/adobesearch/Facet+Field+Info+Design
]]--

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:executeOnlineSearch( catUser, url, isUrlV3, searchOptions )

	self._catUser = catUser
	self._url = url
	self._isUrlV3 = isUrlV3
	self._searchOptions = KSTableUtils.deepCopy( searchOptions )
	self._isSearchActive = true
	self._searchStartTime = search_debug_getCurrentTime()

	_latestRequestCounter = _latestRequestCounter + 1

	if self._isValidQuery then

		self._searchResultSubject = Subject()
		return startNextSetSearch( self, _latestRequestCounter )

	else

		return invalidQueryResult( self )

	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:executeFacetValuesSearch( catUser, url, isUrlV3, searchOptions )

	self._catUser = catUser
	self._url = url
	self._isUrlV3 = isUrlV3
	self._searchOptions = KSTableUtils.deepCopy( searchOptions )

	return startFacetValuesSearch( self )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:executeCategoryKeysSearch( catUser, url, isUrlV3, searchOptions )

	self._catUser = catUser
	self._url = url
	self._isUrlV3 = isUrlV3
	self._searchOptions = KSTableUtils.deepCopy( searchOptions )

	return getMetadataSearch( self )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:executeAutoComplete( catUser, url, searchOptions )

	self._catUser = catUser
	self._url = url
	self._searchOptions = KSTableUtils.deepCopy( searchOptions )

	return startAutoComplete( self )

end

--------------------------------------------------------------------------------

--[[!
	\brief Execute USS v3 autocomplete request using Discovery Guidance API.
	
	\param catUser (WFCatUser) The catalog user for authentication.
	\param url (string) The v3 autocomplete endpoint URL.
	\param searchOptions (table) Request options including headers.
	\param searchParams (table) Search parameters including text, locale, limit, album_ids.
	
	\return (Observable) Observable that emits autocomplete response.
--]]

function WFCatSearchOnlineRequest:executeAutoCompleteV3( catUser, url, searchOptions, searchParams )

	self._catUser = catUser
	self._url = url
	self._searchOptions = KSTableUtils.deepCopy( searchOptions )

	return startAutoCompleteV3( self, searchParams )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:closeRequest()

	self._onlineSearchTerms = false
	self._currentStart = false
	self._limit = false
	self._totalAvailable = false
	self._totalReceived = 0
	self._tracking = false
	self._url = false
	self._searchOptions = false
	self._searchResultSubject:dispose()
	self._searchResultSubject = false

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineRequest:getCurrentStatus()

	local status = {}
	status.totalAvailable 		=  self._totalAvailable
	status.executionStatus		=  self._executionStatus
	status.errorCode			=  self._errorCode
	status.errorDescription		=  self._errorDescription
	status.requestId			=  self._searchResponseRequestId
	status.responseTime			=  self._searchResponseTime
	status.tracking				=  self._tracking or nil

	return status

end

--------------------------------------------------------------------------------

return Rx.Class 'WFCatSearchOnlineRequest'( WFCatSearchOnlineRequest )
