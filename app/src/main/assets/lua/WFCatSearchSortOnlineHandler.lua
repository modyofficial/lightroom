--[[----------------------------------------------------------------------------

WFCatSearchSortOnlineHandler.lua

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

	-- RxLua
local Rx = require 'Rx'

	-- WF.core
local KSTableUtils = require "KSTableUtils"
local WFArguments = require 'WFArguments'
local WFRxRunUntilDone = require 'WFRxRunUntilDone'

	-- WF.oz_client.managed_catalog
local WFCatSearchOnlineRequest = require "WFCatSearchOnlineRequest"
local WFCatSearchAndSortConstants = require "WFCatSearchAndSortConstants"
local WFCatOnlineSearchResultTableHandler = require 'WFCatOnlineSearchResultTableHandler'

--------------------------------------------------------------------------------

local OnlineSearchStatus = WFCatSearchAndSortConstants.OnlineSearchStatus

local WFArguments_check = assert( WFArguments.check )

--------------------------------------------------------------------------------

local function pack( ... )

	return { n = select( '#', ... ), ... }

end

--------------------------------------------------------------------------------

local WFCatSearchSortOnlineHandler = {}

--------------------------------------------------------------------------------

local function getCatalogInfoDataObservable( wfCatalogModel )

	return wfCatalogModel

		:take( 1 )

		:map( function( wfCatalog )

			local wfCatUser

			-- may be test catalog ?
			if wfCatalog.ozUser then
				wfCatUser = wfCatalog:ozUser()
			end

			return wfCatalog, wfCatUser

		end )

end

--------------------------------------------------------------------------------

local function placeSearchRequest( wfCatalog, wfCatUser, queryId, searchTerms )

	local catSpec = wfCatalog:ozCatalogSpec()
	local isStage = catSpec and catSpec:isStageEnv() or false
	local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )
	local currentOnlineSearchRequest = WFCatSearchOnlineRequest( searchTerms )

	return currentOnlineSearchRequest:executeOnlineSearch(
			wfCatUser, url, isUrlV3, WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 ) )

		:map( function( status, ... )

			WFCatOnlineSearchResultTableHandler.updateSearchTable( wfCatalog, queryId, status.newResults )

			return status, ...

		end )

		:finally( function()

			currentOnlineSearchRequest:closeRequest()
			currentOnlineSearchRequest:dispose()

		end )

end

--------------------------------------------------------------------------------

local function mapFacetValuesMapToList( facetsValuesMap )

	local facetsList = {}

	for facetValue, facetInfo in pairs( facetsValuesMap ) do

		table.insert( facetsList, {
			value = facetValue,
			count = facetInfo.count,
			display_name = facetInfo.display_name
		} )

	end

	return facetsList

end

--------------------------------------------------------------------------------

function WFCatSearchSortOnlineHandler.initializeSearchDetails( catalogModel, userProvidedTerms )

	WFArguments_check( '_', 'table' )

	return getCatalogInfoDataObservable( catalogModel )

		:flatMap( function( wfCatalog, wfCatUser )

			WFCatOnlineSearchResultTableHandler.clearSearchTable( wfCatalog )

			local requestObservables = {}

			for queryId, userTerms in pairs( userProvidedTerms ) do

				local requestObs = placeSearchRequest( wfCatalog, wfCatUser, queryId, userTerms )
				table.insert( requestObservables, requestObs )

			end

			return Rx.Observable.combineLatest( unpack( requestObservables ) )

				:map( function( ... )

					local combinedStatus = {}

					local totalAvailable = 0
					local executionStatus = OnlineSearchStatus.InProgress

					local statuses = pack( ... )

					local requestsCount = #statuses
					local completedCount = 0

					for _, status in ipairs( statuses ) do

						if status.totalAvailable then
							totalAvailable = totalAvailable + status.totalAvailable
						end

						if status.executionStatus == OnlineSearchStatus.Completed 
								or status.executionStatus == OnlineSearchStatus.CompletedUnexpectedly then
							completedCount = completedCount + 1
							
						end

						if status.requestId and not combinedStatus.requestId then
							-- Store the requestId of the latest search request sent to USS. Used for feedback.
							combinedStatus.requestId = status.requestId
						end

						if status.responseTime
								and ( not combinedStatus.responseTime
									or status.responseTime > combinedStatus.responseTime ) then
							-- Storing the max response time across requests for analytics.
							combinedStatus.responseTime = status.responseTime
						end

						if status.executionStatus == OnlineSearchStatus.CompletedUnexpectedly then
							-- Store the error code and description for analytics.
							combinedStatus.errorCode = status.errorCode
							combinedStatus.errorDescription = status.errorDescription
						end

						if status.tracking then
							if not combinedStatus.tracking then
								combinedStatus.tracking = {}
							end
							local combined = combinedStatus.tracking
							-- The documented USS tracking payload is integer flags (ner,
							-- embeddings, offensive). Guard with a numeric type check so
							-- that any future non-numeric field added by USS does not
							-- crash math.max in the analytics aggregation path.
							for key, value in pairs( status.tracking ) do
								if type( value ) == 'number' then
									combined[ key ] = math.max( combined[ key ] or 0, value )
								end
							end
						end

					end

					if completedCount == requestsCount then
						executionStatus = OnlineSearchStatus.Completed
					end

					combinedStatus.totalAvailable = totalAvailable
					combinedStatus.executionStatus = executionStatus

					return combinedStatus

				end )			

		end )

end

--------------------------------------------------------------------------------

function WFCatSearchSortOnlineHandler.searchFacetValues( catalogModel, userProvidedTerms )

	WFArguments_check( '_', 'table' )

	local searchRequestObservable = getCatalogInfoDataObservable( catalogModel )

		:flatMap( function ( wfCatalog, wfCatUser )

			local catSpec = wfCatalog:ozCatalogSpec()
			local isStage = catSpec and catSpec:isStageEnv() or false
			local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )
			local requestObservables = {}

			for _, userTerms in pairs( userProvidedTerms ) do

				local searchOnlineRequest = WFCatSearchOnlineRequest( userTerms )

				local requestObs = searchOnlineRequest:executeFacetValuesSearch(
						wfCatUser, url, isUrlV3, WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 ) )

				table.insert( requestObservables, requestObs )

			end

			return Rx.Observable.combineLatest( unpack( requestObservables ) )

				:map( function( ... )

					local combinedResults = {}

					local allResults = pack( ... )

					for _, facetsMap in ipairs( allResults ) do

						-- Ex: facetField = "keywords" (USS v3 field name)
						-- Ex: facetValues = [ { value = k1, count = 10, display_name = k1 } ]

						for facetField, facetValues in pairs( facetsMap ) do

							-- Ex: combinedResults = { keywords = { k1 = { count = 5, display_name = "k1" } }}
							-- Ex: currentFacets = { k1 = { count = 5, display_name = "k1" } }

							local currentFacets = combinedResults[ facetField ] or {}

							for _, facetValue in ipairs( facetValues ) do

								local currentCount = KSTableUtils.derefOpt( currentFacets, facetValue.value, "count" ) or 0
								local newCount = facetValue.count or 0
								local updatedCount = currentCount + newCount

								currentFacets[ facetValue.value ] = {
									count = updatedCount,
									display_name = facetValue.display_name
								}

							end

							combinedResults[ facetField ] = currentFacets

						end

					end

					local retVal = {}

					for facetField, facetValuesMap in pairs( combinedResults ) do

						retVal[ facetField ] = mapFacetValuesMapToList( facetValuesMap )

					end

					return retVal

				end )

		end )

		:call( WFRxRunUntilDone ) 

	return searchRequestObservable

end

--------------------------------------------------------------------------------

function WFCatSearchSortOnlineHandler.categoryKeys( catalogModel, userProvidedTerms )

	WFArguments_check( '_', '?table' )

	local searchRequestObservable = getCatalogInfoDataObservable( catalogModel )

		:flatMap( function ( wfCatalog, wfCatUser )

			local catSpec = wfCatalog:ozCatalogSpec()
			local isStage = catSpec and catSpec:isStageEnv() or false
			local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )

			local searchOnlineRequest = WFCatSearchOnlineRequest( userProvidedTerms )

			return searchOnlineRequest:executeCategoryKeysSearch(
					wfCatUser, url, isUrlV3, WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 ) )

		end )

		:call( WFRxRunUntilDone )

	return { value = searchRequestObservable }

end

--------------------------------------------------------------------------------

function WFCatSearchSortOnlineHandler.getAutoCompleteValues( catalogModel, searchParams )

	WFArguments_check( '_', 'table' )

	local searchRequestObservable = getCatalogInfoDataObservable( catalogModel )

		:flatMap( function( wfCatalog, wfCatUser )

			local catSpec = wfCatalog:ozCatalogSpec()
			local isStage = catSpec and catSpec:isStageEnv() or false

			local url, isV3 = WFCatSearchAndSortConstants.getAutoCompleteUrlWithVersion( searchParams, isStage )

			local searchOnlineRequest = WFCatSearchOnlineRequest( {} )

			if isV3 then

				return searchOnlineRequest:executeAutoCompleteV3(
						wfCatUser,
						url,
						WFCatSearchAndSortConstants.getAutoCompleteRequestArgsV3( isStage ),
						searchParams )

			else

				return searchOnlineRequest:executeAutoComplete(
						wfCatUser, url, WFCatSearchAndSortConstants.getAutoCompleteRequestArgs() )

			end

		end )

		:call( WFRxRunUntilDone )

	return { value = searchRequestObservable }

end

--==============================================================================

return WFCatSearchSortOnlineHandler
