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

local WFRxTestCase = require 'WFRxTestCase'
local WFCatSearchV3RequestBuilder = require 'WFCatSearchV3RequestBuilder'
local derefOpt = require( 'KSTableUtils' ).derefOpt

--------------------------------------------------------------------------------

local WFCatSearchV3RequestBuilderTest = {}

--------------------------------------------------------------------------------
-- Test Basic Request Structure
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BasicStructure( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		rows = 50,
		start = 0
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	rxTest:expectNotEqual( nil, request )
	rxTest:expectNotEqual( nil, request.experienceId )
	rxTest:expectNotEqual( nil, request.queries )
	rxTest:expectTrue( type( request.queries ) == 'table' )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_SearchExperience( rxTest )

	-- Text query should trigger "search" experience

	local searchTerms = {
		catalogId = "test-catalog-id",
		q = "sunset beach"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	rxTest:expectEqual( 'default-lightroom-search-experience', request.experienceId )
	rxTest:expectEqual( 'sunset beach', request.queries[1].textQuery )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BrowseExperience( rxTest )

	-- No text query should trigger "browse" experience

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_camera = "Canon"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	rxTest:expectEqual( 'default-lightroom-browse-experience', request.experienceId )
	rxTest:expectEqual( nil, request.textQuery )

end

--------------------------------------------------------------------------------
-- Test Filters
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_SimpleFilter( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_camera = "Canon EOS 5D"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	rxTest:expectEqual( 1, #request.queries )
	local query = request.queries[1]
	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )
	-- Updated: Filters use :raw suffix for filterable variant
	rxTest:expectNotEqual( nil, query.filters[1]["cameraAgg:raw"] )
	rxTest:expectEqual( 'Canon EOS 5D', query.filters[1]["cameraAgg:raw"] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_MultipleFilters( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_camera = "Canon",
		lightroom_lens = "24-70mm"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 2, #query.filters )

	-- Check both filters are present (order may vary)

	local hasCamera = false
	local hasLens = false
	for _, filter in ipairs( query.filters ) do
		if filter["cameraAgg:raw"] then
			hasCamera = true
		elseif filter["lensAgg:raw"] then
			hasLens = true
		end
	end

	rxTest:expectTrue( hasCamera )
	rxTest:expectTrue( hasLens )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ArrayFilter( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_keyword_lc = { "vacation", "beach", "summer" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1]["keywords:lowercase"] )
	rxTest:expectEqual( 3, #query.filters[1]["keywords:lowercase"] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_RatingFunctionFilter( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		rating = "4"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter["function:ratingFilter"] )
	rxTest:expectNotEqual( nil, filter["function:ratingFilter"].funcParams )
	rxTest:expectEqual( '4', filter["function:ratingFilter"].funcParams.listValue )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ImportDateRangeFilter( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_import_date_min = "2024-01-01T00:00:00Z",
		lightroom_import_date_max = "2024-12-31T23:59:59Z"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]

	-- Min and max are merged into a single source.importTimestamp range filter

	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	local importTimestamp = filter["source.importTimestamp"]
	rxTest:expectNotEqual( nil, importTimestamp )
	rxTest:expectNotEqual( nil, importTimestamp.range )
	rxTest:expectEqual( "2024-01-01T00:00:00Z", importTimestamp.range.min )
	rxTest:expectEqual( "2024-12-31T23:59:59Z", importTimestamp.range.max )

end

--------------------------------------------------------------------------------
-- Test Sorts
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ImportDateMinOnly( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_import_date_min = "2024-06-01T00:00:00Z",
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]

	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	local importTimestamp = filter["source.importTimestamp"]
	rxTest:expectNotEqual( nil, importTimestamp )
	rxTest:expectNotEqual( nil, importTimestamp.range )
	rxTest:expectEqual( "2024-06-01T00:00:00Z", importTimestamp.range.min )
	rxTest:expectEqual( nil, importTimestamp.range.max )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_DefaultSort( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectNotEqual( nil, query.sorts )
	rxTest:expectEqual( 1, #query.sorts )
	rxTest:expectEqual( 'digitizedDate', query.sorts[1].sortOrderBy )
	rxTest:expectEqual( 'DESC', query.sorts[1].sortOrder )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CustomSort( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		sortOrderBy = "user_updated_date",
		sortOrderDirection = "asc"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.sorts )
	rxTest:expectEqual( 'userUpdatedDate', query.sorts[1].sortOrderBy )
	rxTest:expectEqual( 'ASC', query.sorts[1].sortOrder )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_RelevancySort( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		q = "sunset",
		sortOrderBy = "relevancy"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	
	-- When using relevancy sort (text search), no explicit sorts should be added
	-- Relevancy is implicit with textQuery in the search experience
	rxTest:expectEqual( nil, query.sorts, "Relevancy sort should not add explicit sorts field" )
	
	-- Verify textQuery is present
	rxTest:expectEqual( "sunset", query.textQuery )
	
	-- Verify using search experience
	rxTest:expectEqual( "default-lightroom-search-experience", request.experienceId )

end

--------------------------------------------------------------------------------
-- Test Pagination
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CustomPageSize( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		rows = 100
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 100, query.limit )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_DefaultPageSize( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 50, query.limit )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_WithOffset( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		start = 50
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	-- Wiki spec uses "start" not "offset"
	rxTest:expectEqual( 50, query.start )

end

--------------------------------------------------------------------------------
-- Test Facets
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_SingleFacet( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		facets_fields = { "lightroom_camera" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectNotEqual( nil, query.facets )
	rxTest:expectEqual( 1, #query.facets )
	rxTest:expectEqual( 'cameraAgg:raw', query.facets[1].facet )
	rxTest:expectEqual( 1024, query.facets[1].limit )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_MultipleFacets( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		facets_fields = { "lightroom_camera", "lightroom_lens", "lightroom_keyword_lc" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 3, #query.facets )

	-- Verify all facets are present (order may vary)

	local facetFields = {}

	for _, facet in ipairs( query.facets ) do
		table.insert( facetFields, facet.facet )
	end

	local hasCamera = false
	local hasLens = false
	local hasKeywords = false

	for _, field in ipairs( facetFields ) do
		if field == 'cameraAgg:raw' then hasCamera = true end
		if field == 'lensAgg:raw' then hasLens = true end
		if field == 'keywords:lowercase' then hasKeywords = true end
	end

	rxTest:expectTrue( hasCamera )
	rxTest:expectTrue( hasLens )
	rxTest:expectTrue( hasKeywords )

end

--------------------------------------------------------------------------------
-- Test Scope
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CatalogScope( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-123"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectNotEqual( nil, query.scope )
	rxTest:expectEqual( 'DMeLrAsset', query.scope.entities[1] )
	rxTest:expectEqual( 'test-catalog-123', query.scope.catalog )

end

--------------------------------------------------------------------------------
-- Test Complex Scenarios
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CompleteSearch( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		q = "mountain landscape",
		lightroom_camera = "Canon",
		rating = "4",
		sortOrderBy = "capture_date",
		sortOrderDirection = "desc",
		rows = 75,
		start = 25,
		facets_fields = { "lightroom_lens", "lightroom_keyword_lc" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	-- Verify experience

	rxTest:expectEqual( 'default-lightroom-search-experience', request.experienceId )
	rxTest:expectEqual( 'mountain landscape', request.queries[1].textQuery )

	-- Verify query structure

	local query = request.queries[1]
	rxTest:expectNotEqual( nil, query )

	-- Verify filters (camera + rating function)

	rxTest:expectEqual( 2, #query.filters )

	-- Verify sort

	rxTest:expectEqual( 1, #query.sorts )
	rxTest:expectEqual( 'digitizedDate', query.sorts[1].sortOrderBy )
	rxTest:expectEqual( 'DESC', query.sorts[1].sortOrder )

	-- Verify pagination

	rxTest:expectEqual( 75, query.limit )
	-- Wiki spec uses "start" not "offset"
	rxTest:expectEqual( 25, query.start )

	-- Verify facets

	rxTest:expectEqual( 2, #query.facets )

	-- Verify scope

	rxTest:expectEqual( 'test-catalog-id', query.scope.catalog )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BrowseWithFiltersAndFacets( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_camera = "Sony",
		lightroom_keyword_lc = { "travel", "nature" },
		lightroom_import_date_min = "2024-01-01T00:00:00Z",
		facets_fields = { "lightroom_location", "lightroom_person" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	-- Verify browse experience (no text query)

	rxTest:expectEqual( 'default-lightroom-browse-experience', request.experienceId )
	rxTest:expectEqual( nil, request.textQuery )

	local query = request.queries[1]

	-- Verify filters (camera + keywords + import date function)

	rxTest:expectEqual( 3, #query.filters )

	-- Verify facets

	rxTest:expectEqual( 2, #query.facets )

end

--------------------------------------------------------------------------------
-- Test Function-Based Facets
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_FunctionFacets( rxTest )

	-- Fields requiring function-based facets should emit function objects
	local searchTerms = {
		catalogId = "test-catalog-id",
		facets_fields = {
			"lightroom_orientation",
			"lightroom_depthmap",
			"lightroom_imported",
			"lightroom_camera"  -- simple facet for comparison
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 4, #query.facets )

	-- Check orientation uses function:lrFacet wrapped in { facet = ... }
	local orientationFacet = query.facets[1]
	rxTest:expectNotEqual( nil, orientationFacet.facet )
	rxTest:expectNotEqual( nil, orientationFacet.facet[ "function:lrFacet" ] )
	rxTest:expectEqual( "orientation:raw",
		orientationFacet.facet[ "function:lrFacet" ].funcParams.field )

	-- Check depthmap uses function:lrFacet wrapped in { facet = ... }
	local depthmapFacet = query.facets[2]
	rxTest:expectNotEqual( nil, depthmapFacet.facet )
	rxTest:expectNotEqual( nil, depthmapFacet.facet[ "function:lrFacet" ] )
	rxTest:expectEqual( "hasEmbeddedDepthMap",
		depthmapFacet.facet[ "function:lrFacet" ].funcParams.field )

	-- Check imported uses function:lrContributors wrapped in { facet = ... }
	local importedFacet = query.facets[3]
	rxTest:expectNotEqual( nil, importedFacet.facet )
	rxTest:expectNotEqual( nil, importedFacet.facet[ "function:lrContributors" ] )

	-- Check camera is a simple facet (includes limit for max facet values)
	local cameraFacet = query.facets[4]
	rxTest:expectEqual( "cameraAgg:raw", cameraFacet.facet )
	rxTest:expectEqual( 1024, cameraFacet.limit )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_PerFieldFacetLimits( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		facets_fields = {
			"lightroom_edited",
			"lightroom_flash",
			"lightroom_flag",
			"rating",
			"asset_type",
			"lightroom_camera"
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 6, #query.facets )

	-- Collect facets by field name for order-independent assertions

	local facetsByField = {}

	for _, facet in ipairs( query.facets ) do
		if type( facet.facet ) == 'string' then
			facetsByField[ facet.facet ] = facet
		end
	end

	-- Boolean fields get limit 2
	rxTest:expectEqual( 2, facetsByField[ "userUpdatedAgg" ].limit )
	rxTest:expectEqual( 2, facetsByField[ "flash" ].limit )

	-- Small-cardinality fields get limit 10
	rxTest:expectEqual( 10, facetsByField[ "reviews.flag" ].limit )
	rxTest:expectEqual( 10, facetsByField[ "ratings.rating" ].limit )
	rxTest:expectEqual( 10, facetsByField[ "subtype" ].limit )

	-- High-cardinality fields get default limit 1024
	rxTest:expectEqual( 1024, facetsByField[ "cameraAgg:raw" ].limit )

end

--------------------------------------------------------------------------------
-- Test Boolean Filter Normalization
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BooleanFilterScalar( rxTest )

	-- Boolean values passed as scalars should work correctly

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_edited = true
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].userUpdatedAgg )
	rxTest:expectEqual( true, query.filters[1].userUpdatedAgg )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BooleanFilterArraySingleValue( rxTest )

	-- Boolean values passed as single-element arrays should be normalized

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_edited = { true }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].userUpdatedAgg )
	-- Should be normalized from { true } to true
	rxTest:expectEqual( true, query.filters[1].userUpdatedAgg )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BooleanFilterNestedArray( rxTest )

	-- Deeply nested arrays like { { true } } should be normalized

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_edited = { { true } }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].userUpdatedAgg )
	-- Should be normalized from { { true } } to true
	rxTest:expectEqual( true, query.filters[1].userUpdatedAgg )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_BooleanFilterFalse( rxTest )

	-- Boolean false values should also be normalized correctly

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_edited = { false }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].userUpdatedAgg )
	-- Should be normalized from { false } to false
	rxTest:expectEqual( false, query.filters[1].userUpdatedAgg )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_NonBooleanArrayNotNormalized( rxTest )

	-- Non-boolean array fields should NOT be normalized

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_keyword_lc = { "beach", "sunset" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1]["keywords:lowercase"] )
	-- Should remain as an array
	rxTest:expectEqual( 'table', type( query.filters[1]["keywords:lowercase"] ) )
	rxTest:expectEqual( 2, #query.filters[1]["keywords:lowercase"] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_EditedWithTextQuery( rxTest )

	-- Test edited filter combined with text query (the bug scenario)

	local searchTerms = {
		catalogId = "test-catalog-id",
		q = "mountain",
		lightroom_edited = { true }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	-- Verify experience is search (text query present)
	rxTest:expectEqual( 'default-lightroom-search-experience', request.experienceId )

	local query = request.queries[1]

	-- Verify text query is present
	rxTest:expectEqual( "mountain", query.textQuery )

	-- Verify filter is normalized
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].userUpdatedAgg )
	rxTest:expectEqual( true, query.filters[1].userUpdatedAgg )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_LightroomEnhancedFilter( rxTest )

	-- Test the lightroom_enhanced filter mapping

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_enhanced = true
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1].isEnhanced )
	rxTest:expectEqual( true, query.filters[1].isEnhanced )

end

--------------------------------------------------------------------------------
-- Test Locale Handling (String vs Array)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_LocaleAsString( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		locale = "en_US"  -- String locale
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 'string', type( query.locale ) )
	rxTest:expectEqual( 'en_US', query.locale )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_LocaleAsArray( rxTest )

	-- Some client code may pass locale as an array - should handle gracefully
	local searchTerms = {
		catalogId = "test-catalog-id",
		locale = { "en_US" }  -- Array locale (defensive fix)
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	-- Should extract first element from array and convert to string
	rxTest:expectEqual( 'string', type( query.locale ) )
	rxTest:expectEqual( 'en_US', query.locale )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_LocaleDefaultValue( rxTest )

	-- No locale specified - should use default
	local searchTerms = {
		catalogId = "test-catalog-id"
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 'string', type( query.locale ) )
	rxTest:expectEqual( 'en_US', query.locale )

end

--------------------------------------------------------------------------------
-- Test Control Field Handling (should NOT become filters)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ControlFieldsNotFiltered( rxTest )

	-- Control/configuration fields should NOT become filters
	-- This tests the allowlist approach where only known filter fields are processed
	local searchTerms = {
		catalogId = "test-catalog-id",
		scope = { "lightroom" },
		q = "test query",
		limit = 100,
		start_index = 50,
		sort_order = "asc",
		sort_orderby = "capture_date",
		locale = "en_US",
		facets_fields = { "camera" },
		fields_excluded = { "links" },
		fetch_fields = { includes = { "album.id" } },
		rows = 200,
		start = 25,
		-- Also add an actual filter to verify it still works
		lightroom_camera = { "Canon" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]

	-- Should have exactly 1 filter (lightroom_camera)
	-- All control fields should have been skipped
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1]["cameraAgg:raw"] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_UnknownFieldsSkipped( rxTest )

	-- Unknown fields should be skipped (not passed as filters)
	-- This is safer than trying to pass everything through
	local searchTerms = {
		catalogId = "test-catalog-id",
		some_random_field = "value",
		another_unknown = { 1, 2, 3 },
		-- Add an actual filter to verify it still works
		lightroom_flag = { 1 }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]

	-- Should have exactly 1 filter (lightroom_flag)
	-- Unknown fields should have been skipped
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1][ "reviews.flag" ] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ColorLabelFilter( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_color_label = { "red", "blue" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1]["labelColor:raw"] )
	rxTest:expectEqual( 'table', type( query.filters[1]["labelColor:raw"] ) )
	rxTest:expectEqual( 2, #query.filters[1]["labelColor:raw"] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ColorLabelSingleValue( rxTest )

	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_color_label = { "green" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = request.queries[1]
	rxTest:expectEqual( 1, #query.filters )
	rxTest:expectNotEqual( nil, query.filters[1]["labelColor:raw"] )

end

--------------------------------------------------------------------------------

-- Test Metadata Request (Category Keys)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_BasicStructure( rxTest )

	local searchTerms = {
		locale = "en_US",
		facets_fields = {
			"lightroom_camera",
			"lightroom_lens",
			"rating"
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	-- Should use browse experience
	rxTest:expectEqual( 'default-lightroom-browse-experience', request.experienceId )

	-- Should have context with metadataOnly flag
	rxTest:expectNotEqual( nil, request.context )
	rxTest:expectNotEqual( nil, request.context.application )
	rxTest:expectEqual( true, request.context.application.metadataOnly )

	-- Should have metadataFields array matching the caller's facets_fields count
	rxTest:expectNotEqual( nil, request.context.application.metadataFields )
	rxTest:expectEqual( 3, #request.context.application.metadataFields )

	-- Should have queries with limit 0 and start 0
	rxTest:expectEqual( 1, #request.queries )
	rxTest:expectEqual( 0, request.queries[1].limit )
	rxTest:expectEqual( 0, request.queries[1].start )
	rxTest:expectEqual( "en_US", request.queries[1].locale )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_LocaleArray( rxTest )

	-- Locale passed as array (some callers do this)
	local searchTerms = {
		locale = { "fr_FR" },
		facets_fields = { "lightroom_camera" }
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	rxTest:expectEqual( "fr_FR", request.queries[1].locale )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_DefaultLocale( rxTest )

	-- No locale specified, but facets_fields provided
	local searchTerms = {
		facets_fields = { "lightroom_camera" }
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	rxTest:expectEqual( "en_US", request.queries[1].locale )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_MapsV2FieldsToV3( rxTest )

	-- Caller provides v2 field names, just like the v2 code path
	local searchTerms = {
		facets_fields = {
			"lightroom_camera",
			"lightroom_lens",
			"lightroom_location",
			"lightroom_keyword_lc",
			"lightroom_orientation",
			"rating"
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	local metadataFields = request.context.application.metadataFields

	-- Should have mapped all v2 fields to v3 equivalents
	rxTest:expectEqual( 6, #metadataFields )

	local fieldSet = {}
	for _, field in ipairs( metadataFields ) do
		fieldSet[ field ] = true
	end

	rxTest:expectTrue( fieldSet[ "cameraAgg:raw" ] == true )
	rxTest:expectTrue( fieldSet[ "lensAgg:raw" ] == true )
	rxTest:expectTrue( fieldSet[ "locationAgg:raw" ] == true )
	rxTest:expectTrue( fieldSet[ "keywords:lowercase" ] == true )
	rxTest:expectTrue( fieldSet[ "orientation:raw" ] == true )

	-- "rating" maps to "ratings.rating" in v3
	rxTest:expectTrue( fieldSet[ "ratings.rating" ] == true )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_EntityScope( rxTest )

	local searchTerms = {
		facets_fields = { "lightroom_camera" }
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	-- Should have DMeLrAsset entity scope
	rxTest:expectNotEqual( nil, request.queries[1].scope )
	rxTest:expectEqual( 'DMeLrAsset', request.queries[1].scope.entities[1] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildMetadataRequest_EmptyFacetsFields( rxTest )

	-- No facets_fields provided - metadataFields should be omitted (nil)
	-- so USS returns metadata for all fields
	local searchTerms = {
		locale = "en_US"
	}

	local request = WFCatSearchV3RequestBuilder.buildMetadataRequest( searchTerms )

	rxTest:expectEqual( nil, request.context.application.metadataFields )
	rxTest:expectEqual( true, request.context.application.metadataOnly )

end

--------------------------------------------------------------------------------
-- Test Camera Settings Function Filters (lrCameraSettingsFilter)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_IsoRangePresetFilter( rxTest )

	-- Range preset value (-1) for ISO should use lrCameraSettingsFilter
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_iso = -1
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "isoSpeed",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { -1 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_IsoNormalValueFilter( rxTest )

	-- Normal numeric value for ISO should also use lrCameraSettingsFilter
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_iso = 10000
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "isoSpeed",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { 10000 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ApertureRangePresetFilter( rxTest )

	-- Range preset for aperture (fstop)
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_fstop = -2
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "fNumber",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { -2 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ApertureNormalValueFilter( rxTest )

	-- Normal numeric value for aperture
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_fstop = 1.5
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "fNumber",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { 1.5 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ShutterSpeedRangePresetFilter( rxTest )

	-- Range preset for shutter speed
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_ss = -3
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "exposureTime",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { -3 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_FocalLengthRangePresetFilter( rxTest )

	-- Range preset for focal length
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_flength = -1
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "focalLength",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { -1 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_FocalLengthNormalValueFilter( rxTest )

	-- Normal numeric value for focal length
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_flength = 18
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "focalLength",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { 18 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_IsoMultiValueFilter( rxTest )

	-- Multiple values for ISO should be passed through as an array
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_iso = { 100, 200, 400 }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:lrCameraSettingsFilter"] )
	rxTest:expectEqual( "isoSpeed",
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'field' ) )
	rxTest:expectEqual( { 100, 200, 400 },
		derefOpt( filter, "function:lrCameraSettingsFilter", 'funcParams', 'values' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CommentFilterTableValue( rxTest )

	-- Table value { true } should be unwrapped to scalar true
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_commented_on = { true }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:commentFilter"] )
	rxTest:expectEqual( true,
		derefOpt( filter, "function:commentFilter", 'funcParams', 'commentedOn' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CommentFilterScalarValue( rxTest )

	-- Scalar true should be passed through directly
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_commented_on = true
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:commentFilter"] )
	rxTest:expectEqual( true,
		derefOpt( filter, "function:commentFilter", 'funcParams', 'commentedOn' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_FavoriteFilterTableValue( rxTest )

	-- Table value { true } should be unwrapped to scalar true
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_favorited = { true }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:favoriteFilter"] )
	rxTest:expectEqual( true,
		derefOpt( filter, "function:favoriteFilter", 'funcParams', 'favorited' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_FavoriteFilterScalarValue( rxTest )

	-- Scalar true should be passed through directly
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_favorited = true
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:favoriteFilter"] )
	rxTest:expectEqual( true,
		derefOpt( filter, "function:favoriteFilter", 'funcParams', 'favorited' ) )

end

--------------------------------------------------------------------------------
-- Test Album Function Filter (function:lrAlbumFilter)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_NotInAnyAlbum( rxTest )

	-- "not_in_any_album" should produce function:lrAlbumFilter
	local searchTerms = {
		lightroom_album_id = { "not_in_any_album" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrAlbumFilter" ] )

	local albumIds = derefOpt( filter, "function:lrAlbumFilter", "funcParams", "albumId" )
	rxTest:expectNotEqual( nil, albumIds )
	rxTest:expectEqual( 1, #albumIds )
	rxTest:expectEqual( "not_in_any_album", albumIds[1] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_AlbumNormalValue( rxTest )

	-- Normal album ID should also produce function:lrAlbumFilter
	local searchTerms = {
		lightroom_album_id = { "abc123" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrAlbumFilter" ] )

	local albumIds = derefOpt( filter, "function:lrAlbumFilter", "funcParams", "albumId" )
	rxTest:expectNotEqual( nil, albumIds )
	rxTest:expectEqual( 1, #albumIds )
	rxTest:expectEqual( "abc123", albumIds[1] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_NotInAnyAlbumCombined( rxTest )

	-- Combined values should produce a single function:lrAlbumFilter with both values
	local searchTerms = {
		lightroom_album_id = { "not_in_any_album", "abc123" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrAlbumFilter" ] )

	local albumIds = derefOpt( filter, "function:lrAlbumFilter", "funcParams", "albumId" )
	rxTest:expectNotEqual( nil, albumIds )
	rxTest:expectEqual( 2, #albumIds )

	-- Values should be passed through as-is
	local foundNotInAny = false
	local foundAlbumId = false
	for _, v in ipairs( albumIds ) do
		if v == "not_in_any_album" then foundNotInAny = true end
		if v == "abc123" then foundAlbumId = true end
	end
	rxTest:expectTrue( foundNotInAny, "Expected not_in_any_album in albumId array" )
	rxTest:expectTrue( foundAlbumId, "Expected abc123 in albumId array" )

end

--------------------------------------------------------------------------------
-- Test Contributor Function Filter (function:lrContributorsFilter)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_OwnerContributor( rxTest )

	-- "owner" should produce function:lrContributorsFilter
	local searchTerms = {
		lightroom_imported = { "owner" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrContributorsFilter" ] )

	local importedBy = derefOpt( filter, "function:lrContributorsFilter", "funcParams", "importedBy" )
	rxTest:expectNotEqual( nil, importedBy )
	rxTest:expectEqual( 1, #importedBy )
	rxTest:expectEqual( "owner", importedBy[1] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_ContributorNormalValue( rxTest )

	-- Normal contributor ID should also produce function:lrContributorsFilter
	local searchTerms = {
		lightroom_imported = { "user-guid-123" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrContributorsFilter" ] )

	local importedBy = derefOpt( filter, "function:lrContributorsFilter", "funcParams", "importedBy" )
	rxTest:expectNotEqual( nil, importedBy )
	rxTest:expectEqual( 1, #importedBy )
	rxTest:expectEqual( "user-guid-123", importedBy[1] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_OwnerCombinedWithContributor( rxTest )

	-- Combined values should produce a single function:lrContributorsFilter with both values
	local searchTerms = {
		lightroom_imported = { "owner", "user-guid-123" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )
	local query = request.queries[1]

	rxTest:expectNotEqual( nil, query.filters )
	rxTest:expectEqual( 1, #query.filters )

	local filter = query.filters[1]
	rxTest:expectNotEqual( nil, filter[ "function:lrContributorsFilter" ] )

	local importedBy = derefOpt( filter, "function:lrContributorsFilter", "funcParams", "importedBy" )
	rxTest:expectNotEqual( nil, importedBy )
	rxTest:expectEqual( 2, #importedBy )

	-- Values should be passed through as-is
	local foundOwner = false
	local foundGuid = false
	for _, v in ipairs( importedBy ) do
		if v == "owner" then foundOwner = true end
		if v == "user-guid-123" then foundGuid = true end
	end
	rxTest:expectTrue( foundOwner, "Expected owner in importedBy array" )
	rxTest:expectTrue( foundGuid, "Expected user-guid-123 in importedBy array" )

end

--------------------------------------------------------------------------------
-- Test Capture Date Range Filter (digitizedDateRangeFilter)
--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CaptureDateRangeFilter( rxTest )

	-- Capture date range should use digitizedDateRangeFilter function
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_capture_date_range = {
			"2024-01-01T00:00:00.000Z",
			"2024-12-31T23:59:59.999Z"
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:digitizedDateRangeFilter"] )
	local funcParams = derefOpt( filter, "function:digitizedDateRangeFilter", 'funcParams' )
	rxTest:expectNotEqual( nil, funcParams.rangeList )
	rxTest:expectEqual( 1, #funcParams.rangeList )
	rxTest:expectEqual( "2024-01-01T00:00:00.000Z", funcParams.rangeList[1].min )
	rxTest:expectEqual( "2024-12-31T23:59:59.999Z", funcParams.rangeList[1].max )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CaptureDateNoDateFilter( rxTest )

	-- "No Date" special case: both min and max are "0"
	-- USS v3 uses digitizedDateRangeFilter with includeNulls = true
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_capture_date_range = { "0", "0" }
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:digitizedDateRangeFilter"] )
	local funcParams = derefOpt( filter, "function:digitizedDateRangeFilter", 'funcParams' )
	rxTest:expectEqual( true, funcParams.includeNulls )
	rxTest:expectEqual( nil, funcParams.rangeList )

end

--------------------------------------------------------------------------------

function WFCatSearchV3RequestBuilderTest.rxTestBuildRequest_CaptureDateNoDateWithRange( rxTest )

	-- Combo case: "No Date" + a real date range (e.g., smart album with
	-- "No Date" OR "is in range Mar 2011 - Mar 2012"). The client sends
	-- an array of { min, max } pairs: { { "0", "0" }, { realMin, realMax } }
	local searchTerms = {
		catalogId = "test-catalog-id",
		lightroom_capture_date_range = {
			{ "0", "0" },
			{ "2011-03-29T00:00:00.000Z", "2012-03-31T23:59:59.999Z" }
		}
	}

	local request = WFCatSearchV3RequestBuilder.buildRequest( searchTerms )

	local query = derefOpt( request, 'queries', 1 )
	local filters = derefOpt( query, 'filters' )
	rxTest:expectEqual( 1, #filters )
	local filter = filters[1]
	rxTest:expectNotEqual( nil, filter["function:digitizedDateRangeFilter"] )
	local funcParams = derefOpt( filter, "function:digitizedDateRangeFilter", 'funcParams' )
	rxTest:expectEqual( true, funcParams.includeNulls )
	rxTest:expectNotEqual( nil, funcParams.rangeList )
	rxTest:expectEqual( 1, #funcParams.rangeList )
	rxTest:expectEqual( "2011-03-29T00:00:00.000Z", funcParams.rangeList[1].min )
	rxTest:expectEqual( "2012-03-31T23:59:59.999Z", funcParams.rangeList[1].max )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchV3RequestBuilderTest', WFCatSearchV3RequestBuilderTest )
