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

	-- Rx
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core
local KSJsonDecoder = require 'KSJsonDecoder'
local WFCapabilities = require 'WFCapabilities'
local WFImsAppIdentity = require 'WFImsAppIdentity'
local WFLogger = require 'WFLogger'
local WFOzUserLogin = require 'WFOzUserLogin'
local WFRxHttpClient = require 'WFRxHttpClient'
local WFRxTestCase = require 'WFRxTestCase'
local WFURI = require 'WFURI'

	-- WF.oz_client.managed_catalog
local WFCatSearchAndSortConstants = require 'WFCatSearchAndSortConstants'
local WFCatSearchOnlineRequest = require 'WFCatSearchOnlineRequest'
local WFCatUser = require 'WFCatUser'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFCatSearchOnlineIntegrationTest' )

local WFCatSearchOnlineIntegrationTest = {}

--------------------------------------------------------------------------------
-- Test Credentials (Stage Account)
--------------------------------------------------------------------------------

-- The following test uses a static account for testing, which is prepopulated
-- with photos, allowing for testing of the search functionality.

local TEST_EMAIL = "ylo+stage001@adobetest.com"
local TEST_PASSWORD = "Stage+001"
local OZ_STAGE_URL = "https://photos-stage.adobe.io"
local API_VERSION = 'v2'

--------------------------------------------------------------------------------
-- Helper: Get Oz Account Info from Token
--------------------------------------------------------------------------------

local function getOzAccountInfoFromToken( baseServerUrl, accessToken )

	local imsClientId = WFImsAppIdentity.getClientId()

	local url = WFURI.resolve( baseServerUrl,
							   string.format( '/%s/accounts/00000000000000000000000000000000',
											  API_VERSION ) )

	local options = {
		requestHeaders = {
			{ header = "If-Modified-Since", value = "Sat, 01 Jan 2000 00:00:01 GMT" },
			{ header = 'Authorization', value = 'Bearer ' .. accessToken },
			{ header = 'X-Api-Key', value = imsClientId },
		},
		timeout = 10,
	}

	return WFRxHttpClient.get( url, options )
		:map( KSJsonDecoder.decodeWebSafeJson_stripNull )

end

--------------------------------------------------------------------------------
-- Helper: Login and Get User with First Catalog
--------------------------------------------------------------------------------

local function loginAndGetUserWithCatalog( rxTest )

	-- Get tokens from email/password

	return WFOzUserLogin.tokensFromEmailAndPassword( OZ_STAGE_URL, API_VERSION, TEST_EMAIL, TEST_PASSWORD )

		:flatMap( function( _, accessToken, refreshToken )
			
			-- Get Oz account info to extract user ID

			return getOzAccountInfoFromToken( OZ_STAGE_URL, accessToken )

				:map( function( ozAccountInfo )
					local ozUserId = ozAccountInfo.id and ozAccountInfo.id:sub( -32 )
					if not ozUserId then
						error( "Failed to get Oz user ID from account info" )
					end
					return ozUserId, accessToken, refreshToken
				end )
			
		end )

		:flatMap( function( ozUserId, accessToken, refreshToken )
			
			-- Create WFCatUser manually

			local wfCatUser = WFCatUser( OZ_STAGE_URL, ozUserId, ':memory:' )
			
			rxTest:addCloseTarget( wfCatUser )

			return wfCatUser:storeTokens( accessToken, refreshToken )
				:concat( Observable.just( wfCatUser ) )
			
		end )

		:flatMap( function( wfCatUser )
			
			-- Get first catalog for this user

			return wfCatUser:findFirstCatalogWithSubtype( 'lightroom' )

				:map( function( catalogSpec )
					
					if not catalogSpec then
						error( "No catalog found for user" )
					end
					
					return wfCatUser, catalogSpec
					
				end )
				
		end )

		:take( 1 )

end

--------------------------------------------------------------------------------
-- Helper: Execute Search Request
--------------------------------------------------------------------------------

local function executeSearch( catUser, searchTerms, rxTest, shouldUseV3Url )

	-- USS v2 requires "scope": ["lightroom"] field
	-- Catalog filtering is done automatically based on user's auth token

	searchTerms.scope = searchTerms.scope or { "lightroom" }

	local request = WFCatSearchOnlineRequest( searchTerms )

	-- All integration tests use stage environment (test credentials connect to stage)

	local isStage = true
	local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )
	local searchOptions = WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 )

	rxTest:expectEqual( shouldUseV3Url, isUrlV3 )

	return request:executeOnlineSearch( catUser, url, isUrlV3, searchOptions )

end

--------------------------------------------------------------------------------
-- Helper: Get total count for a search (shortcut for filter validation)
--------------------------------------------------------------------------------

local function getTotalForSearch( catUser, searchTerms, rxTest, shouldUseV3Url )

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, shouldUseV3Url ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Search should complete successfully" )

	return status.totalAvailable or 0

end

--------------------------------------------------------------------------------
-- Helper: Validate a filter actually constrains results
--
-- Runs an unfiltered baseline query and a filtered query, then asserts:
--   1. Filtered count > 0 (the filter matched something)
--   2. Filtered count < baseline (the filter actually constrained results)
--
-- This catches the "silently ignored filter" bug where USS returns all results.
--------------------------------------------------------------------------------

local function validateFilterConstrainsResults( catUser, filterTerms, filterDescription, rxTest )

	-- Baseline: unfiltered query to get total catalog count
	local baselineTotal = getTotalForSearch( catUser, { limit = 1 }, rxTest, true )

	rxTest:expectTrue( baselineTotal > 0,
		"Baseline catalog should have assets for comparison" )

	-- Filtered query
	filterTerms.limit = 1
	local filteredTotal = getTotalForSearch( catUser, filterTerms, rxTest, true )

	-- The filter must match at least one asset
	rxTest:expectTrue( filteredTotal > 0,
		string.format( "%s: expected > 0 results, got %d", filterDescription, filteredTotal ) )

	-- The filter must constrain results (fewer than baseline)
	rxTest:expectTrue( filteredTotal < baselineTotal,
		string.format( "%s: expected fewer than baseline (%d), got %d -- filter may be ignored",
			filterDescription, baselineTotal, filteredTotal ) )

end

--------------------------------------------------------------------------------
-- USS v2 Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestBasicSearch_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Perform a basic search (no query, just get some results)

	local searchTerms = {
		limit = 10,
		sort_orderby = "capture_date",
		sort_order = "desc"
	}

	-- Execute search and wait for completion
	-- Search emits multiple values: InProgress, InProgress, ..., Completed
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, false ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )
	rxTest:expectTrue( status.executionStatus ~= nil, "Expected executionStatus to be set" )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus, 
		"Expected search to complete with 'Completed' status" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectTrue( totalAvailable > 0, "Expected totalAvailable > 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestTextSearch_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Text search for common term

	local searchTerms = {
		q = "flower",
		limit = 10
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, false ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	rxTest:expectTrue( totalAvailable > 0, "Expected totalAvailable > 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSorting_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

		-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Search with explicit sort

	local searchTerms = {
		limit = 10,
		sort_orderby = "capture_date",
		sort_order = "desc"
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, false ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	rxTest:expectTrue( totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestPagination_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 90 )

	local startTime = os.time()
	local function logStep( label )
		logger:debugf( "[rxTestPagination_v2] t=+%ds %s", os.time() - startTime, label )
	end

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	logStep( "login: start" )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	logStep( "login: done" )

	local searchTerms = { limit = 5, start_index = 0 }

	local collected = {}
	local inProgressCount = 0

	logStep( "search: start" )

	local status = rxTest:getLastValue(
		executeSearch( catUser, searchTerms, rxTest, false )
			:map( function( s )
				if s.executionStatus == WFCatSearchAndSortConstants.OnlineSearchStatus.InProgress then
					inProgressCount = inProgressCount + 1
				end
				if s.newResults then
					for _, r in ipairs( s.newResults ) do
						table.insert( collected, r )
					end
				end
				return s
			end ) )

	local totalAvailable = status.totalAvailable or 0

	logStep( string.format( "search: done (collected=%d, total=%d, inProgress=%d)",
		#collected, totalAvailable, inProgressCount ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	rxTest:expectTrue( totalAvailable > 0,
		"Expected test account to have assets (totalAvailable > 0)" )

	rxTest:expectTrue( inProgressCount >= 1,
		string.format( "Expected at least one InProgress emission, got %d", inProgressCount ) )

	rxTest:expectEqual( totalAvailable, #collected,
		"Expected accumulated results to match totalAvailable" )

	-- No duplicate assetIds across paginated chunks
	local seen = {}
	local duplicateCount = 0
	for _, r in ipairs( collected ) do
		local assetId = r[1]
		if seen[assetId] then
			duplicateCount = duplicateCount + 1
		end
		seen[assetId] = true
	end
	rxTest:expectEqual( 0, duplicateCount,
		string.format( "Expected no duplicate assetIds in paginated results, got %d duplicates", duplicateCount ) )

end

--------------------------------------------------------------------------------
-- USS v3 Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestBasicSearch_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Perform a basic search (no query, just get some results)

	local searchTerms = {
		limit = 10,
		sort_orderby = "capture_date",
		sort_order = "desc"
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )
	rxTest:expectTrue( status.executionStatus ~= nil, "Expected executionStatus to be set" )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectTrue( totalAvailable > 0, "Expected totalAvailable > 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestTextSearch_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Text search for common term (should use search experience)

	local searchTerms = {
		q = "flower",
		limit = 10
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	rxTest:expectTrue( totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSemanticSearch_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Semantic search (natural language query - v3 specific feature)

	local searchTerms = {
		q = "sunset beach vacation",
		limit = 10
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectTrue( totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSorting_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Search with explicit sort (uses browse experience)

	local searchTerms = {
		limit = 10,
		sort_orderby = "capture_date",
		sort_order = "desc"
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	local totalAvailable = status.totalAvailable or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	rxTest:expectTrue( totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestPagination_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- First page

	local searchTerms = {
		limit = 5,
		start_index = 0
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status1 = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectTrue( status1 ~= nil, "Expected search status for page 1, got nil" )

	local page1Count = status1.newResults and #status1.newResults or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status1.executionStatus,
		"Expected page 1 search to complete with 'Completed' status" )

	-- Second page

	searchTerms.start_index = 5

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status2 = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectTrue( status2 ~= nil, "Expected search status for page 2, got nil" )

	local page2Count = status2.newResults and #status2.newResults or 0

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status2.executionStatus, 
		"Expected page 2 search to complete with 'Completed' status" )

	-- Pages should have different results

	if page1Count > 0 and page2Count > 0 then

		-- Compare first asset IDs (newResults contains {assetId, relevancyScore} pairs)

		local firstId1 = status1.newResults[1][1]  -- first element is assetId
		local firstId2 = status2.newResults[1][1]  -- first element is assetId
		rxTest:expectNotEqual( firstId1, firstId2, "First asset ID on each page should be different" )

	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFunctionFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Rating is a function filter (function:ratingFilter)
	-- 5-star only should be fewer than all assets
	validateFilterConstrainsResults( catUser, {
		rating = { 5 },
	}, "rating=5", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFetchFields_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test fetchFields conversion (v2 format -> v3 format)
	-- v2: { includes = { "lightroom_album_id" } }
	-- v3: [ "parent.id" ]

	local searchTerms = {
		q = "wedding",
		fetch_fields = {
			includes = { "lightroom_album_id" }
		},
		limit = 10
	}

	-- Execute search and wait for completion
	-- Use getLastValue to get the final Completed status

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify final status

	rxTest:expectTrue( status ~= nil, "Expected search status, got nil" )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Expected search to complete with 'Completed' status" )

	-- If request was malformed due to fetchFields issue, we'd get CompletedUnexpectedly
	-- Successful completion indicates fetchFields conversion worked

end

--------------------------------------------------------------------------------
-- Comprehensive Filter Tests for USS v3
-- Test ALL filter fields to ensure proper mapping and functionality
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCameraFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test camera filter (cameraAgg:raw)
	local searchTerms = {
		lightroom_camera = { "Canon" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion (not 400 error)
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Camera filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestLensFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test lens filter (lensAgg:raw)
	local searchTerms = {
		lightroom_lens = { "Canon EF 24-70mm f/2.8L II USM" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Lens filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestKeywordFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test keyword filter (keywords:lowercase)
	local searchTerms = {
		lightroom_keyword_lc = { "vacation" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Keyword filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestLocationFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test location filter (locationAgg:raw)
	local searchTerms = {
		lightroom_location = { "San Francisco" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Location filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestOrientationFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		lightroom_orientation = { "vertical" },
	}, "orientation=vertical", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestPeopleFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test people filter (people.personId)
	local searchTerms = {
		lightroom_person = { "person-uuid-123" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"People filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFlashFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		lightroom_flash = { true },
	}, "flash=true", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestEditedFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- All assets in the test catalog are edited, so this filter matches
	-- the full catalog. Validate the API accepts the filter.
	local searchTerms = {
		lightroom_edited = { true },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Edited filter should complete successfully" )
	rxTest:expectTrue( ( status.totalAvailable or 0 ) > 0,
		"Expected > 0 results for edited=true" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestEnhancedFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test enhanced filter (isEnhanced - boolean)
	local searchTerms = {
		lightroom_enhanced = { true },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Enhanced filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestDepthmapFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test depthmap filter (hasEmbeddedDepthMap - boolean)
	local searchTerms = {
		lightroom_depthmap = { true },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Depthmap filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestTypeFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		type = { "image" },
	}, "type=image", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAssetTypeFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		asset_type = { "image" },
	}, "asset_type=image", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFileExtensionFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		file_name_extension = { "jpg" },
	}, "file_extension=jpg", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAlbumFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test album filter (parent.id)
	local searchTerms = {
		lightroom_album_id = { "album-uuid-123" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Album filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCaptureDateFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- The test catalog has images captured between Aug 2011 and Mar 2012
	validateFilterConstrainsResults( catUser, {
		lightroom_capture_date_range = {
			"2011-08-01T00:00:00.000Z",
			"2012-03-31T23:59:59.999Z",
		},
	}, "capture_date_range=Aug2011-Mar2012", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCaptureDateFilterNoResults_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test capture date range filter with a range that should return 0 results
	local searchTerms = {
		lightroom_capture_date_range = {
			"1900-01-01T00:00:00.000Z",
			"1900-01-02T23:59:59.999Z"
		},
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion with no results for absurd date range
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Capture date filter with no matching dates should complete successfully" )
	rxTest:expectEqual( 0, status.totalAvailable,
		"Expected 0 results for date range with no matching assets" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCaptureDateNoDateFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- "No Date" filter: { "0", "0" } should use digitizedDateRangeFilter
	-- with includeNulls = true to find assets with missing capture date
	local searchTerms = {
		lightroom_capture_date_range = { "0", "0" },
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify the request completes successfully (server accepts includeNulls)
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"No date filter (includeNulls) should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCaptureDateNoDateWithRange_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Combo case: "No Date" OR a date range (smart album with two capture date
	-- rules). The client sends an array of { min, max } pairs:
	-- { { "0", "0" }, { realMin, realMax } }
	-- This should produce digitizedDateRangeFilter with rangeList + includeNulls
	local searchTerms = {
		lightroom_capture_date_range = {
			{ "0", "0" },
			{ "2011-08-01T00:00:00.000Z", "2012-03-31T23:59:59.999Z" }
		},
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify the request completes successfully (server accepts rangeList + includeNulls)
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"No date + date range combo filter should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------
-- Combined Filter Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestMultipleFilters_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Combining orientation + rating should be more restrictive than either alone
	validateFilterConstrainsResults( catUser, {
		rating = { 3, 4, 5 },
		lightroom_orientation = { "vertical" },
		type = { "image" },
	}, "rating+orientation+type combined", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestTextQueryWithFilters_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Text query + filters (search experience) should constrain vs unfiltered
	validateFilterConstrainsResults( catUser, {
		q = "sunset",
		lightroom_orientation = { "horizontal" },
		rating = { 4, 5 },
	}, "textQuery+orientation+rating", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestBrowseWithMultipleFilters_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Browse experience with multiple filters and sort
	validateFilterConstrainsResults( catUser, {
		lightroom_edited = { true },
		rating = { 3, 4, 5 },
		sort_orderby = "capture_date",
		sort_order = "desc",
	}, "edited+rating browse", rxTest )

end

--------------------------------------------------------------------------------
-- Additional Sort Field Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSortByImportDateDesc_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test import_date sort descending (newest first)
	local searchTerms = {
		sort_orderby = "import_date",
		sort_order = "desc",
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Import date desc sort should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSortByImportDateAsc_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test import_date sort ascending (oldest first)
	local searchTerms = {
		sort_orderby = "import_date",
		sort_order = "asc",
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Import date asc sort should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSortByUserUpdatedDate_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test user_updated_date sort
	local searchTerms = {
		sort_orderby = "user_updated_date",
		sort_order = "desc",
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"User updated date sort should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestSortByRelevancy_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test relevancy sort (requires text query for relevancy to work)
	local searchTerms = {
		q = "sunset",
		sort_orderby = "relevancy",
		limit = 10
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	-- Verify completion
	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Relevancy sort should complete successfully" )
	rxTest:expectTrue( status.totalAvailable >= 0, "Expected totalAvailable >= 0" )

end

--------------------------------------------------------------------------------
-- Import Date Function Filter Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestImportDateMinFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Assets imported after 2020 -- should be a subset if catalog has older imports
	validateFilterConstrainsResults( catUser, {
		lightroom_import_date_min = "2020-01-01T00:00:00.000Z",
	}, "import_date_min=2020", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestImportDateMaxFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Assets imported before 2020 -- should be a subset if catalog has newer imports
	validateFilterConstrainsResults( catUser, {
		lightroom_import_date_max = "2020-01-01T00:00:00.000Z",
	}, "import_date_max=2020", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestImportDateRangeFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Both min and max: assets imported in 2020
	validateFilterConstrainsResults( catUser, {
		lightroom_import_date_min = "2020-01-01T00:00:00.000Z",
		lightroom_import_date_max = "2020-12-31T23:59:59.999Z",
	}, "import_date_range=2020", rxTest )

end

--------------------------------------------------------------------------------
-- Additional Filter Field Tests
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCommentedFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test catalog has no commented assets; validate API accepts the filter
	local searchTerms = {
		lightroom_commented_on = { true },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Commented filter should complete successfully" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFavoritedFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test catalog has no favorited assets; validate API accepts the filter
	local searchTerms = {
		lightroom_favorited = { true },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Favorited filter should complete successfully" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFlagFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- 1 = pick flag; not all assets are picked so this constrains results
	validateFilterConstrainsResults( catUser, {
		lightroom_flag = { 1 },
	}, "flag=pick", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestImportedByFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Use the current user's ID -- this is a function filter (lrContributorsFilter)
	-- Note: The "owner" special value is tested separately and validates the filter works.
	-- Raw userId may not match contributor format in all test catalogs.
	local userId = catUser:userId()

	local searchTerms = {
		lightroom_imported = { userId },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Imported by userId filter should complete successfully" )

end

--------------------------------------------------------------------------------
-- USS v3 Autocomplete Tests
--------------------------------------------------------------------------------

--[[!
	Helper function to execute autocomplete request.

	\param catUser (WFCatUser) The catalog user for authentication.
	\param searchParams (table) Autocomplete parameters (text, locale, limit).
	\param rxTest (WFRxTest) The test context.
	\param shouldUseV3 (boolean) Whether v3 autocomplete should be used.

	\return (Observable) Observable that emits autocomplete response.
--]]

local function executeAutoComplete( catUser, searchParams, rxTest, shouldUseV3 )

	local isStage = true
	local url, isV3 = WFCatSearchAndSortConstants.getAutoCompleteUrlWithVersion( searchParams, isStage )

	rxTest:expectEqual( shouldUseV3, isV3, "Expected v3 mode to match" )

	local request = WFCatSearchOnlineRequest( {} )

	if isV3 then

		local searchOptions = WFCatSearchAndSortConstants.getAutoCompleteRequestArgsV3( isStage )
		return request:executeAutoCompleteV3( catUser, url, searchOptions, searchParams )

	else

		local searchOptions = WFCatSearchAndSortConstants.getAutoCompleteRequestArgs()
		return request:executeAutoComplete( catUser, url, searchOptions )

	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAutoComplete_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Basic autocomplete request using a common prefix that should yield results.
	local searchParams = {
		text = "cam",
		locale = "en_US",
		limit = 10
	}

	-- Execute autocomplete and wait for response
	local response = rxTest:getFirstValue( executeAutoComplete( catUser, searchParams, rxTest, true ) )

	-- Verify parsed response structure
	rxTest:expectTrue( response ~= nil, "Expected autocomplete response, got nil" )
	rxTest:expectTrue( type( response.suggestions ) == 'table', "Expected suggestions to be a table" )
	rxTest:expectTrue( type( response.metadata ) == 'table', "Expected metadata to be a table" )

	-- Verify metadata fields from response
	rxTest:expectTrue( response.metadata.url ~= nil, "Expected metadata to have url" )
	rxTest:expectTrue( type( response.metadata.responseTime ) == 'number', "Expected responseTime to be a number" )
	rxTest:expectTrue( type( response.metadata.count ) == 'number', "Expected count to be a number" )

	-- A query for "cam" should return at least some suggestions.
	rxTest:expectTrue( response.metadata.count > 0,
		"Expected at least one suggestion for 'cam', got " .. tostring( response.metadata.count ) )

	-- Verify that at least one suggestion group exists with entries.
	local foundSuggestionGroup = false

	for _, values in pairs( response.suggestions ) do

		if type( values ) == 'table' and #values > 0 then
			foundSuggestionGroup = true

			-- Verify the first entry has a display_name (basic structure check).
			rxTest:expectTrue( values[ 1 ].display_name ~= nil,
				"Expected suggestion entry to have display_name" )
		end

	end

	rxTest:expectTrue( foundSuggestionGroup, "Expected at least one non-empty suggestion group" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAutoCompleteWithAlbumFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Autocomplete with album filter.
	-- Using a fake album ID - the request should still succeed
	-- even if no results are found within the album.
	local searchParams = {
		text = "cam",
		locale = "en_US",
		limit = 5,
		album_ids = { "test-album-id-123" }
	}

	-- Execute autocomplete and wait for response
	local response = rxTest:getFirstValue( executeAutoComplete( catUser, searchParams, rxTest, true ) )

	-- Verify parsed response structure
	rxTest:expectTrue( response ~= nil, "Expected autocomplete response, got nil" )
	rxTest:expectTrue( type( response.suggestions ) == 'table', "Expected suggestions to be a table" )
	rxTest:expectTrue( type( response.metadata ) == 'table', "Expected metadata to be a table" )

	-- Verify metadata fields
	rxTest:expectTrue( response.metadata.url ~= nil, "Expected metadata to have url" )
	rxTest:expectTrue( type( response.metadata.count ) == 'number', "Expected count to be a number" )

	-- With a fake album ID the request should not error (count may be 0).
	rxTest:expectTrue( response.metadata.error == nil,
		"Expected no error for album filter request, got: " .. tostring( response.metadata.error ) )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAutoCompleteEmptyQuery_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Empty text query - the Discovery Guidance API rejects empty textQuery
	-- with a 400 status. Verify we get an empty response (matching v2 error
	-- behavior) and no crash.
	local searchParams = {
		text = "",
		locale = "en_US",
		limit = 10
	}

	-- Execute autocomplete and wait for response
	local response = rxTest:getFirstValue( executeAutoComplete( catUser, searchParams, rxTest, true ) )

	-- Error path returns empty table, matching v2 behavior.
	rxTest:expectTrue( response ~= nil, "Expected autocomplete response for empty query, got nil" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAutoCompleteLocale_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test with different locale.
	local searchParams = {
		text = "fleur",  -- French for "flower"
		locale = "fr_FR",
		limit = 10
	}

	-- Execute autocomplete and wait for response
	local response = rxTest:getFirstValue( executeAutoComplete( catUser, searchParams, rxTest, true ) )

	-- Verify parsed response structure
	rxTest:expectTrue( response ~= nil, "Expected autocomplete response with fr_FR locale, got nil" )
	rxTest:expectTrue( type( response.suggestions ) == 'table', "Expected suggestions to be a table" )
	rxTest:expectTrue( type( response.metadata ) == 'table', "Expected metadata to be a table" )
	rxTest:expectTrue( response.metadata.error == nil,
		"Expected no error for fr_FR locale, got: " .. tostring( response.metadata.error ) )

end

--------------------------------------------------------------------------------

--[[!
	Regression test for WF-2952: verify the negative boolean facet suggestion
	survives parsing against the live USS v3 (Discovery Guidance) endpoint.

	Before the fix, "local value = facetValue or item.id" silently dropped a
	boolean facet's negative value because "false or item.id" evaluates to
	item.id in Lua. The negative "Not edited" / flash "No" suggestion was then
	corrupted into a completion id (e.g. "completion_01"), so the client could
	no longer match it back to its filter and the suggestion disappeared.

	The boolean facets reverse-map to the lightroom_edited and lightroom_flash
	suggestion groups. This test queries the live endpoint and asserts every
	value in those groups stays a real boolean -- never a "completion_" id
	string -- and that the negative (false) value, the case that regressed,
	is present.
--]]

function WFCatSearchOnlineIntegrationTest.rxTestAutoCompleteBooleanFacetValue_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- "edited" surfaces the userUpdatedAgg boolean facet ("Edited" /
	-- "Not edited"), which reverse-maps to the lightroom_edited group.
	local searchParams = {
		text = "edited",
		locale = "en_US",
		limit = 25
	}

	-- Execute autocomplete and wait for response
	local response = rxTest:getFirstValue( executeAutoComplete( catUser, searchParams, rxTest, true ) )

	rxTest:expectTrue( response ~= nil, "Expected autocomplete response, got nil" )
	rxTest:expectTrue( type( response.suggestions ) == 'table', "Expected suggestions to be a table" )
	rxTest:expectTrue( response.metadata.error == nil,
		"Expected no error from guidance endpoint, got: " .. tostring( response.metadata.error ) )

	-- Boolean facets reverse-map to these UI suggestion keys.
	local booleanFacetKeys = { "lightroom_edited", "lightroom_flash" }

	local sawBooleanSuggestion = false
	local sawNegativeValue = false

	for _, facetKey in ipairs( booleanFacetKeys ) do

		local suggestions = response.suggestions[ facetKey ]

		if suggestions then

			for _, suggestion in ipairs( suggestions ) do

				-- A boolean facet value must remain a real boolean. The
				-- WF-2952 bug replaced the negative value with the item id
				-- (e.g. "completion_01"), so a non-boolean here is the
				-- corruption signature.
				rxTest:expectTrue( type( suggestion.value ) == 'boolean',
					string.format( "%s suggestion %q: expected boolean value, got %s (%s)",
						facetKey, tostring( suggestion.display_name ),
						type( suggestion.value ), tostring( suggestion.value ) ) )

				sawBooleanSuggestion = true

				if suggestion.value == false then
					sawNegativeValue = true
				end

			end

		end

	end

	rxTest:expectTrue( sawBooleanSuggestion,
		"Expected the guidance endpoint to return at least one boolean facet suggestion for 'edited'" )

	-- The negative value is the specific case that regressed under WF-2952.
	rxTest:expectTrue( sawNegativeValue,
		"Expected a negative (false) boolean facet suggestion to be preserved" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestColorLabelFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Test catalog has no color-labeled assets; validate API accepts the filter
	local searchTerms = {
		lightroom_color_label = { "red" },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"Color label filter should complete successfully" )

end

--------------------------------------------------------------------------------
-- Helper: Execute Facet Values Search
--------------------------------------------------------------------------------

local function executeFacetValuesSearch( catUser, searchTerms, rxTest, shouldUseV3Url )

	searchTerms.scope = searchTerms.scope or { "lightroom" }

	local request = WFCatSearchOnlineRequest( searchTerms )

	local isStage = true
	local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )
	local searchOptions = WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 )

	rxTest:expectEqual( shouldUseV3Url, isUrlV3 )

	return request:executeFacetValuesSearch( catUser, url, isUrlV3, searchOptions )

end

--------------------------------------------------------------------------------
-- Helper: Execute Category Keys Search
--------------------------------------------------------------------------------

local function executeCategoryKeysSearch( catUser, searchTerms, rxTest, shouldUseV3Url )

	searchTerms.scope = searchTerms.scope or { "lightroom" }

	local request = WFCatSearchOnlineRequest( searchTerms )

	local isStage = true
	local url, isUrlV3 = WFCatSearchAndSortConstants.getSearchUrl( isStage )
	local searchOptions = WFCatSearchAndSortConstants.getSearchRequestArgs( isStage, isUrlV3 )

	rxTest:expectEqual( shouldUseV3Url, isUrlV3 )

	return request:executeCategoryKeysSearch( catUser, url, isUrlV3, searchOptions )

end

--============================================================================--
-- Facet Values Tests - USS v2
--============================================================================--

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesSingleField_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values for a single field

	local searchTerms = {
		facets_fields = { "lightroom_camera" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, false ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet values" )

	local cameraValues = facetsMap[ "lightroom_camera" ]

	rxTest:expectTrue( #cameraValues > 0, "Expected at least one camera facet value" )

	-- Verify structure of facet value entries

	local firstEntry = cameraValues[ 1 ]

	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )
	rxTest:expectTrue( firstEntry.count > 0, "Facet count should be > 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesMultipleFields_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values for multiple fields

	local searchTerms = {
		facets_fields = { "lightroom_camera", "lightroom_orientation", "type" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, false ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- All requested facet fields should be present in the response

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_orientation" ], "Expected orientation facet" )
	rxTest:expectNotEqual( nil, facetsMap[ "type" ], "Expected type facet" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCategoryKeysBasic_v2_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Force v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "nil" )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get category keys (metadata about available facet fields)

	local searchTerms = {
		facets_fields = {
			"file_name_extension",
			"lightroom_camera",
			"lightroom_lens",
			"lightroom_location",
			"lightroom_orientation",
			"lightroom_keyword_lc",
			"lightroom_flash",
			"lightroom_edited",
			"lightroom_flag",
			"lightroom_iso",
			"lightroom_flength",
			"lightroom_fstop",
			"lightroom_ss",
			"rating",
			"type"
		}
	}

	local metadataMap = rxTest:getFirstValue( executeCategoryKeysSearch( catUser, searchTerms, rxTest, false ) )

	rxTest:expectNotEqual( nil, metadataMap, "Expected metadataMap, got nil" )

	-- Should have at least some metadata entries returned by the server

	local KSTableUtils = require 'KSTableUtils'
	local keys = KSTableUtils.extractKeys( metadataMap )

	rxTest:expectTrue( #keys > 0, "Expected at least one category key" )

end

--============================================================================--
-- Facet Values Tests - USS v3
--============================================================================--

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesSingleField_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values for a single field (camera)

	local searchTerms = {
		facets_fields = { "lightroom_camera" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- v3 response should be mapped back to v2 field names

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet values (v2 key)" )

	local cameraValues = facetsMap[ "lightroom_camera" ]

	rxTest:expectTrue( #cameraValues > 0, "Expected at least one camera facet value" )

	-- Verify structure of facet value entries (same format as v2)

	local firstEntry = cameraValues[ 1 ]

	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )
	rxTest:expectTrue( firstEntry.count > 0, "Facet count should be > 0" )
	rxTest:expectNotEqual( nil, firstEntry.display_name, "Facet entry should have 'display_name'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesMultipleFields_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values for multiple working fields at once

	local searchTerms = {
		facets_fields = { "lightroom_camera", "lightroom_lens", "type" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- All requested fields should be present, mapped back to v2 names

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet (v2 key)" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_lens" ], "Expected lens facet (v2 key)" )
	rxTest:expectNotEqual( nil, facetsMap[ "type" ], "Expected type facet (v2 key)" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesWithAlbumFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values scoped by an album filter (like Row 9 in spec)
	-- Use a fake album ID - request should still complete, just with 0 results

	local searchTerms = {
		facets_fields = { "lightroom_location" },
		lightroom_album_id = { "00000000000000000000000000000000" },
		limit = 0,
		locale = { "en_US" }
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- The fake album ID has no matching assets, so the server may return
	-- no facet entries. Just verify the request completes without error.

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesWithRatingFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get camera facet values scoped by a rating filter

	local searchTerms = {
		facets_fields = { "lightroom_camera" },
		rating = { 3, 4, 5 },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesWithMultipleFilters_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values with multiple filters (like Row 10 in spec)
	-- Use only working filter fields (type is confirmed working on stage)

	local searchTerms = {
		facets_fields = { "lightroom_camera", "lightroom_lens" },
		type = { "image" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ], "Expected camera facet" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_lens" ], "Expected lens facet" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesKeyword_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get keyword facet values (keywords:lowercase mapping)

	local searchTerms = {
		facets_fields = { "lightroom_keyword_lc" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_keyword_lc" ], "Expected keyword facet (v2 key)" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesAllFields_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Request facet values for all known facetable fields at once

	-- lightroom_color_label is excluded: not supported in USS v3 per spec

	local searchTerms = {
		facets_fields = {
			"asset_type",
			"file_name_extension",
			"lightroom_camera",
			"lightroom_depthmap",
			"lightroom_edited",
			"lightroom_enhanced",
			"lightroom_flag",
			"lightroom_flash",
			"lightroom_flength",
			"lightroom_fstop",
			"lightroom_imported",
			"lightroom_iso",
			"lightroom_keyword_lc",
			"lightroom_lens",
			"lightroom_location",
			"lightroom_orientation",
			"lightroom_person",
			"lightroom_ss",
			"rating",
			"type",
		},
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- Fields that use function-based facets or may have no data on the test account.
	-- These are allowed to be absent from the response.

	local optionalFields = {
		lightroom_depthmap = true,   -- lrFacet with excludes may return no data
		lightroom_imported = true,   -- lrContributors may return no data
		lightroom_person = true,     -- may have no people-tagged photos
		lightroom_enhanced = true,   -- may have no enhanced photos
	}

	-- Verify all requested fields are present as v2 keys in the response
	-- (unless they're optional function-based facets)

	for _, fieldName in ipairs( searchTerms.facets_fields ) do
		if not optionalFields[ fieldName ] then
			rxTest:expectNotEqual( nil, facetsMap[ fieldName ],
				string.format( "Expected facet for '%s'", fieldName ) )
		end
	end

end

--------------------------------------------------------------------------------
-- Individual Facet Value Tests - Working Fields (Confirmed on Stage)
-- These fields are confirmed deployed and functional on stage.
-- Each test requests a single facet field and verifies the response.
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesLocation_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "lightroom_location" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_location" ], "Expected location facet (v2 key)" )

	local values = facetsMap[ "lightroom_location" ]
	rxTest:expectTrue( #values > 0, "Expected at least one location facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesFileExtension_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "file_name_extension" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "file_name_extension" ], "Expected file extension facet" )

	local values = facetsMap[ "file_name_extension" ]
	rxTest:expectTrue( #values > 0, "Expected at least one file extension facet value" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesAssetType_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "asset_type" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "asset_type" ], "Expected asset_type facet" )

	local values = facetsMap[ "asset_type" ]
	rxTest:expectTrue( #values > 0, "Expected at least one asset_type facet value" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesLens_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "lightroom_lens" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_lens" ], "Expected lens facet (v2 key)" )

	local values = facetsMap[ "lightroom_lens" ]
	rxTest:expectTrue( #values > 0, "Expected at least one lens facet value" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesRating_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "rating" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "rating" ], "Expected rating facet" )

	local values = facetsMap[ "rating" ]
	rxTest:expectTrue( #values > 0, "Expected at least one rating facet value" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesType_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "type" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "type" ], "Expected type facet" )

	local values = facetsMap[ "type" ]
	rxTest:expectTrue( #values > 0, "Expected at least one type facet value" )

end

--------------------------------------------------------------------------------
-- Individual Facet Value Tests - Additional Fields
-- These fields are documented in the USS v3 spec. Each test requests a single
-- facet field and verifies the response contains values.
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesOrientation_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: orientation:raw

	local searchTerms = {
		facets_fields = { "lightroom_orientation" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_orientation" ], "Expected orientation facet (v2 key)" )

	local values = facetsMap[ "lightroom_orientation" ]
	rxTest:expectTrue( #values > 0, "Expected at least one orientation facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesDepthmap_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: hasEmbeddedDepthMap (via function:lrFacet)

	local searchTerms = {
		facets_fields = { "lightroom_depthmap" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- Depthmap facet data depends on test account having depth-map photos.
	-- The lrFacet function with excludes={false} may return no facet entry
	-- if no photos have depth maps. Verify structure if present.

	local values = facetsMap[ "lightroom_depthmap" ]

	if values and #values > 0 then
		local firstEntry = values[ 1 ]
		rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
		rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )
	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesImported_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: uses function:lrContributors for faceting

	local searchTerms = {
		facets_fields = { "lightroom_imported" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- lrContributors function facet may return no data for single-contributor accounts.
	-- Verify structure if present.

	local values = facetsMap[ "lightroom_imported" ]

	if values and #values > 0 then
		local firstEntry = values[ 1 ]
		rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
		rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )
	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesEdited_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: userUpdatedAgg

	local searchTerms = {
		facets_fields = { "lightroom_edited" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_edited" ], "Expected edited facet (v2 key)" )

	local values = facetsMap[ "lightroom_edited" ]
	rxTest:expectTrue( #values > 0, "Expected at least one edited facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesFlag_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: reviews.flag

	local searchTerms = {
		facets_fields = { "lightroom_flag" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_flag" ], "Expected flag facet (v2 key)" )

	local values = facetsMap[ "lightroom_flag" ]
	rxTest:expectTrue( #values > 0, "Expected at least one flag facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesFlash_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: flash

	local searchTerms = {
		facets_fields = { "lightroom_flash" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_flash" ], "Expected flash facet (v2 key)" )

	local values = facetsMap[ "lightroom_flash" ]
	rxTest:expectTrue( #values > 0, "Expected at least one flash facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesIso_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: isoSpeed

	local searchTerms = {
		facets_fields = { "lightroom_iso" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_iso" ], "Expected ISO facet (v2 key)" )

	local values = facetsMap[ "lightroom_iso" ]
	rxTest:expectTrue( #values > 0, "Expected at least one ISO facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesFocalLength_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: focalLength

	local searchTerms = {
		facets_fields = { "lightroom_flength" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_flength" ], "Expected focal length facet (v2 key)" )

	local values = facetsMap[ "lightroom_flength" ]
	rxTest:expectTrue( #values > 0, "Expected at least one focal length facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesAperture_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: fNumber

	local searchTerms = {
		facets_fields = { "lightroom_fstop" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_fstop" ], "Expected aperture facet (v2 key)" )

	local values = facetsMap[ "lightroom_fstop" ]
	rxTest:expectTrue( #values > 0, "Expected at least one aperture facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesExposureTime_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: exposureTime

	local searchTerms = {
		facets_fields = { "lightroom_ss" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_ss" ], "Expected exposure time facet (v2 key)" )

	local values = facetsMap[ "lightroom_ss" ]
	rxTest:expectTrue( #values > 0, "Expected at least one exposure time facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesPerson_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: peopleString (for faceting; people.personId is for filtering)

	local searchTerms = {
		facets_fields = { "lightroom_person" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- Person facet data depends on test account having people-tagged photos.
	-- Verify structure if present, but don't fail if no person data exists.

	local values = facetsMap[ "lightroom_person" ]

	if values and #values > 0 then
		local firstEntry = values[ 1 ]
		rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
		rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )
	end

end

--------------------------------------------------------------------------------

-- Color label (labelColor:raw) is not a facetable field in USS v3 per the spec.
-- This test verifies that the request completes without crashing, even though
-- the field is not supported for faceting. The facetsMap may be empty or nil
-- for this field.

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesColorLabel_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- labelColor:raw is not listed as a facetable field in the USS v3 spec.
	-- The server may reject the request or return empty results.
	-- This test verifies we handle either case gracefully.

	local searchTerms = {
		facets_fields = { "lightroom_color_label" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	-- We expect the request to complete (facetsMap is non-nil table),
	-- but the color label facet may not be present in the response.

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap table, got nil" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesEnhanced_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- v3 field: isEnhanced

	local searchTerms = {
		facets_fields = { "lightroom_enhanced" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_enhanced" ], "Expected enhanced facet (v2 key)" )

	local values = facetsMap[ "lightroom_enhanced" ]
	rxTest:expectTrue( #values > 0, "Expected at least one enhanced facet value" )

	local firstEntry = values[ 1 ]
	rxTest:expectNotEqual( nil, firstEntry.value, "Facet entry should have 'value'" )
	rxTest:expectNotEqual( nil, firstEntry.count, "Facet entry should have 'count'" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesWithLocale_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get facet values with a non-English locale
	-- Test with lightroom_location to verify locale handling

	local searchTerms = {
		facets_fields = { "lightroom_location" },
		locale = { "fr_FR" },
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_location" ], "Expected location facet" )

	-- Location values may have localized display_names

	local locationValues = facetsMap[ "lightroom_location" ]

	if #locationValues > 0 then
		rxTest:expectNotEqual( nil, locationValues[ 1 ].display_name,
			"Location facet entry should have display_name" )
	end

end

--============================================================================--
-- Category Keys Tests - USS v3
--============================================================================--

function WFCatSearchOnlineIntegrationTest.rxTestCategoryKeysBasic_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Get category keys for a few fields

	local searchTerms = {
		facets_fields = {
			"lightroom_camera",
			"lightroom_lens",
			"lightroom_location"
		}
	}

	local metadataMap = rxTest:getFirstValue( executeCategoryKeysSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, metadataMap, "Expected metadataMap, got nil" )

	-- Should have metadata entries mapped back to v2 field names

	local KSTableUtils = require 'KSTableUtils'
	local keys = KSTableUtils.extractKeys( metadataMap )

	rxTest:expectTrue( #keys > 0, "Expected at least one category key" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCategoryKeysAllFields_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Omit facets_fields to request category keys for all fields (Row 8 in spec)

	local searchTerms = {}

	local metadataMap = rxTest:getFirstValue( executeCategoryKeysSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, metadataMap, "Expected metadataMap, got nil" )

	local KSTableUtils = require 'KSTableUtils'
	local keys = KSTableUtils.extractKeys( metadataMap )

	rxTest:expectTrue( #keys > 0, "Expected category keys to be returned" )

	-- Each returned entry should have a display name

	for fieldName, displayName in pairs( metadataMap ) do
		rxTest:expectNotEqual( nil, displayName,
			string.format( "Display name for '%s' should not be nil", fieldName ) )
	end

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCategoryKeysDisplayNames_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Verify that display names contain locale-specific strings

	local searchTerms = {
		facets_fields = { "lightroom_camera" },
		locale = { "en_US" }
	}

	local metadataMap = rxTest:getFirstValue( executeCategoryKeysSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, metadataMap, "Expected metadataMap, got nil" )

	-- Check for camera field metadata with English display name

	local KSTableUtils = require 'KSTableUtils'
	local keys = KSTableUtils.extractKeys( metadataMap )

	rxTest:expectTrue( #keys > 0, "Expected at least one category key" )

	-- Each entry should be a locale-keyed table (parser wraps v3 strings)

	local firstKey = keys[ 1 ]
	local displayName = metadataMap[ firstKey ]

	rxTest:expectNotEqual( nil, displayName, "Display name should not be nil" )
	rxTest:expectTrue( type( displayName ) == 'table',
		"Display name should be a locale-keyed table" )
	rxTest:expectNotEqual( nil, displayName.en_US,
		"Display name table should have en_US key" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestCategoryKeysWithLocale_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Request category keys with French locale

	local searchTerms = {
		locale = { "fr_FR" }
	}

	local metadataMap = rxTest:getFirstValue( executeCategoryKeysSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, metadataMap, "Expected metadataMap, got nil" )

	local KSTableUtils = require 'KSTableUtils'
	local keys = KSTableUtils.extractKeys( metadataMap )

	rxTest:expectTrue( #keys > 0, "Expected at least one category key with fr_FR locale" )

end

--============================================================================--
-- V2/V3 Parity Tests - Verify v3 results match v2 structure
--============================================================================--

function WFCatSearchOnlineIntegrationTest.rxTestFacetValuesParity_v2v3_testNightly( rxTest )

	rxTest:setTimeLimit( 180 )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	local searchTerms = {
		facets_fields = { "lightroom_camera" },
		limit = 0
	}

	-- Execute in v2 mode

	WFCapabilities.setCapability( "useUSSV3", "false" )

	local v2FacetsMap = rxTest:getFirstValue(
		executeFacetValuesSearch( catUser, searchTerms, rxTest, false ) )

	-- Execute in v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	-- Need fresh search terms since the object may have been mutated
	local searchTermsV3 = {
		facets_fields = { "lightroom_camera" },
		scope = { "lightroom" },
		limit = 0
	}

	local v3FacetsMap = rxTest:getFirstValue(
		executeFacetValuesSearch( catUser, searchTermsV3, rxTest, true ) )

	-- Cleanup

	WFCapabilities.setCapability( "useUSSV3", "false" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( false )

	-- Both should have the same v2 key

	rxTest:expectNotEqual( nil, v2FacetsMap[ "lightroom_camera" ], "v2 should have camera facet" )
	rxTest:expectNotEqual( nil, v3FacetsMap[ "lightroom_camera" ], "v3 should have camera facet" )

	-- Both should return arrays of facet values with the same structure

	local v2Values = v2FacetsMap[ "lightroom_camera" ]
	local v3Values = v3FacetsMap[ "lightroom_camera" ]

	rxTest:expectTrue( #v2Values > 0, "v2 should have camera values" )
	rxTest:expectTrue( #v3Values > 0, "v3 should have camera values" )

	-- Verify v3 entries have same structure as v2

	rxTest:expectNotEqual( nil, v3Values[ 1 ].value, "v3 facet should have 'value'" )
	rxTest:expectNotEqual( nil, v3Values[ 1 ].count, "v3 facet should have 'count'" )

end

--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Camera Settings Range Preset Filters (lrCameraSettingsFilter)
-- These test the range preset values (-1, -2, -3) that map to predefined
-- ranges in USS v3 via the function:lrCameraSettingsFilter function.
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestIsoRangePresetFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- -1 = low range preset; should match a subset of assets
	validateFilterConstrainsResults( catUser, {
		lightroom_iso = -1,
	}, "iso=lowRange(-1)", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestApertureRangePresetFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- -2 = medium range preset
	validateFilterConstrainsResults( catUser, {
		lightroom_fstop = -2,
	}, "aperture=medRange(-2)", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestShutterSpeedRangePresetFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- -3 = high range preset
	validateFilterConstrainsResults( catUser, {
		lightroom_ss = -3,
	}, "shutter_speed=highRange(-3)", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFocalLengthRangePresetFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- -1 = low range preset
	validateFilterConstrainsResults( catUser, {
		lightroom_flength = -1,
	}, "focal_length=lowRange(-1)", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestIsoNormalValueFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Normal numeric ISO value -- only some photos will match this specific ISO
	validateFilterConstrainsResults( catUser, {
		lightroom_iso = 100,
	}, "iso=100", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestApertureNormalValueFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- f/2.8 is common enough to have results but not all assets
	validateFilterConstrainsResults( catUser, {
		lightroom_fstop = 2.8,
	}, "aperture=2.8", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestFocalLengthNormalValueFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		lightroom_flength = 18,
	}, "focal_length=18mm", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestShutterSpeedNormalValueFilter_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	validateFilterConstrainsResults( catUser, {
		lightroom_ss = 0.5988024,
	}, "shutter_speed=0.5988024", rxTest )

end

--============================================================================--
-- Facet Limit Test - Verify per-field facet limits are enforced in USS v3
--============================================================================--

function WFCatSearchOnlineIntegrationTest.rxTestFacetLimitsEnforced_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode

	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Request facets for fields with different limits in a single request:
	--   lightroom_camera: default limit (1024)
	--   lightroom_edited: boolean limit (2)
	--   lightroom_flash: boolean limit (2)
	--   lightroom_flag: small-cardinality limit (10)
	--   rating: small-cardinality limit (10)
	--   lightroom_orientation: function facet limit (5)
	--   lightroom_depthmap: function facet limit (3)

	local searchTerms = {
		facets_fields = {
			"lightroom_camera",
			"lightroom_edited",
			"lightroom_flash",
			"lightroom_flag",
			"rating",
			"lightroom_orientation",
			"lightroom_depthmap",
		},
		limit = 0
	}

	local facetsMap = rxTest:getFirstValue( executeFacetValuesSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectNotEqual( nil, facetsMap, "Expected facetsMap, got nil" )

	-- Verify each field respects its configured limit

	local expectations = {
		{ field = "lightroom_camera",      limit = 1024 },
		{ field = "lightroom_edited",      limit = 2 },
		{ field = "lightroom_flash",       limit = 2 },
		{ field = "lightroom_flag",        limit = 10 },
		{ field = "rating",                limit = 10 },
		{ field = "lightroom_orientation", limit = 5 },
		{ field = "lightroom_depthmap",    limit = 3 },
	}

	for _, entry in ipairs( expectations ) do

		local values = facetsMap[ entry.field ]

		if values then
			rxTest:expectTrue( #values <= entry.limit,
				entry.field .. " facet should have at most " .. entry.limit
				.. " values, got " .. #values )
		end

	end

end

--------------------------------------------------------------------------------
-- Special Value Filter Tests for USS v3
-- Album filter uses function:lrAlbumFilter with funcParams.albumId array
-- Contributor filter uses function:lrContributorsFilter with funcParams.importedBy array
-- Both support mixed special + normal values with OR semantics server-side
--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAlbumFilterNotInAnyAlbum_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- "not_in_any_album" should return a subset (some assets are in albums)
	validateFilterConstrainsResults( catUser, {
		lightroom_album_id = { "not_in_any_album" },
	}, "album=not_in_any_album", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestAlbumFilterNotInAnyAlbumCombined_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Combined special + normal value: OR semantics
	-- "not_in_any_album" OR specific album -- should still constrain vs all assets
	validateFilterConstrainsResults( catUser, {
		lightroom_album_id = { "not_in_any_album", "85aef4df01db4626a2d38fd651db917f" },
	}, "album=not_in_any_album+albumId", rxTest )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestContributorFilterOwner_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- In a single-owner test catalog, "owner" matches all assets and won't
	-- constrain results. Verify the API accepts the filter and returns results.
	local searchTerms = {
		lightroom_imported = { "owner" },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"owner contributor filter should complete successfully" )
	rxTest:expectTrue( ( status.totalAvailable or 0 ) > 0,
		"Expected > 0 results for owner filter" )

end

--------------------------------------------------------------------------------

function WFCatSearchOnlineIntegrationTest.rxTestContributorFilterOwnerCombined_v3_testNightly( rxTest )

	rxTest:setTimeLimit( 30 )

	-- Enable v3 mode
	WFCapabilities.setCapability( "useUSSV3", "true" )
	WFCatSearchAndSortConstants.setCanUseUSSV3( true )

	rxTest:finally( function()
		WFCapabilities.setCapability( "useUSSV3", "false" )
		WFCatSearchAndSortConstants.setCanUseUSSV3( false )
	end )

	local catUser = rxTest:getFirstValue( loginAndGetUserWithCatalog( rxTest ) )

	-- Combined "owner" + another contributor GUID with OR semantics
	-- In a single-owner test catalog, "owner" matches all assets, so comparative
	-- validation would false-alarm. Just verify the API accepts the combined values.
	local searchTerms = {
		lightroom_imported = { "owner", "af6e1bfb264ac7f8d961c5ffcc577f2c" },
		limit = 1,
	}

	local status = rxTest:getLastValue( executeSearch( catUser, searchTerms, rxTest, true ) )

	rxTest:expectEqual( WFCatSearchAndSortConstants.OnlineSearchStatus.Completed, status.executionStatus,
		"owner + contributor GUID combined filter should complete successfully" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchOnlineIntegrationTest', WFCatSearchOnlineIntegrationTest )