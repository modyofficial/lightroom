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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog
local WFCatSearchV3AutoCompleteRequestBuilder = require 'WFCatSearchV3AutoCompleteRequestBuilder'

--------------------------------------------------------------------------------

--[[!
	USSv3 Autocomplete API Spec:
	https://wiki.corp.adobe.com/display/adobesearch/Discovery+Guidance+Lightroom+AC+API+Specs
--]]

local WFCatSearchV3AutoCompleteRequestBuilderTest = {}

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildBasicRequest( rxTest )

	local searchParams = {
		text = "flower",
		locale = "en_US",
		limit = 10
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	-- Verify top-level fields
	rxTest:expectEqual( "lightroom-completion-aggregator", request.experienceId, "Expected default experienceId" )
	rxTest:expectEqual( "flower", request.textQuery, "Expected textQuery to match" )
	rxTest:expectEqual( "en_US", request.locale, "Expected locale to match" )

	-- Verify queries array
	rxTest:expectTrue( request.queries ~= nil, "Expected queries array" )
	rxTest:expectEqual( 1, #request.queries, "Expected one query" )

	-- Verify top-level limit
	rxTest:expectEqual( 10, request.limit, "Expected top-level limit to match" )

	local query = request.queries[ 1 ]
	rxTest:expectEqual( "lightroom_autocomplete", query.id, "Expected standard query id" )
	rxTest:expectEqual( 0, query.start, "Expected start to be 0" )
	rxTest:expectEqual( 10, query.limit, "Expected query limit to be 10" )

	-- Verify scope
	rxTest:expectTrue( query.scope ~= nil, "Expected scope" )
	rxTest:expectTrue( query.scope.entities ~= nil, "Expected entities array" )
	rxTest:expectEqual( "DMeLrAsset", query.scope.entities[ 1 ], "Expected DMeLrAsset entity" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithAlbumIds( rxTest )

	local searchParams = {
		text = "sunset",
		locale = "en_US",
		limit = 5,
		album_ids = { "albumId1", "albumId2" }
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	local query = request.queries[ 1 ]
	rxTest:expectTrue( query.filters ~= nil, "Expected filters array" )
	rxTest:expectEqual( 1, #query.filters, "Expected one filter" )

	local filter = query.filters[ 1 ]
	rxTest:expectTrue( filter[ 'parent.id' ] ~= nil, "Expected parent.id filter" )
	rxTest:expectEqual( 2, #filter[ 'parent.id' ], "Expected two album ids" )
	rxTest:expectEqual( "albumId1", filter[ 'parent.id' ][ 1 ], "Expected first album id" )
	rxTest:expectEqual( "albumId2", filter[ 'parent.id' ][ 2 ], "Expected second album id" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithLocaleArray( rxTest )

	-- Test locale as array (some callers pass locale as array)
	local searchParams = {
		text = "beach",
		locale = { "fr_FR", "en_US" },
		limit = 10
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	-- Should use first locale from array
	rxTest:expectEqual( "fr_FR", request.locale, "Expected first locale from array" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithDefaultLocale( rxTest )

	-- Test without locale - should default to en_US
	local searchParams = {
		text = "mountain",
		limit = 10
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	rxTest:expectEqual( "en_US", request.locale, "Expected default locale en_US" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithDefaultLimit( rxTest )

	-- Test without limit - should default to 10
	local searchParams = {
		text = "sky"
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	rxTest:expectEqual( 10, request.limit, "Expected default top-level limit of 10" )

	local query = request.queries[ 1 ]
	rxTest:expectEqual( 10, query.limit, "Expected default query limit of 10" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithEmptyText( rxTest )

	local searchParams = {
		text = "",
		locale = "en_US",
		limit = 10
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	rxTest:expectEqual( "", request.textQuery, "Expected empty textQuery" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteRequestBuilderTest.rxTestBuildRequestWithContext( rxTest )

	local searchParams = {
		text = "tree",
		locale = "en_US",
		limit = 10,
		context = {
			previousQueries = { "forest", "nature" }
		}
	}

	local request = WFCatSearchV3AutoCompleteRequestBuilder.buildRequest( searchParams )

	rxTest:expectTrue( request.context ~= nil, "Expected context" )
	rxTest:expectTrue( request.context.previousQueries ~= nil, "Expected previousQueries in context" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchV3AutoCompleteRequestBuilderTest', WFCatSearchV3AutoCompleteRequestBuilderTest )
