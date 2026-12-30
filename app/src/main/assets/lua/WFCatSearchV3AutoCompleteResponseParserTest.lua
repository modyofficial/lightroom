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
local WFCatSearchV3AutoCompleteResponseParser = require 'WFCatSearchV3AutoCompleteResponseParser'

--------------------------------------------------------------------------------

--[[!
	USSv3 Autocomplete API Spec:
	https://wiki.corp.adobe.com/display/adobesearch/Discovery+Guidance+Lightroom+AC+API+Specs
--]]

local WFCatSearchV3AutoCompleteResponseParserTest = {}

--------------------------------------------------------------------------------

--[[!
	Verify parsing of a basic response matching wiki sample response_1.
	Items without metadata are grouped under "search".
	Items with metadata.facetName are grouped by that facet.
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseBasicResponse( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				id = "lightroom_autocomplete",
				status = { httpCode = 200 },
				metadata = {
					totalHits = 4575,
					start = 0,
					limit = 5,
					maxScore = 1759.2218
				},
				items = {
					{
						_score = 730.8838,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "camera" },
						entity = "DMeLrAsset"
					},
					{
						_score = 0.3320,
						id = "completion_2",
						suggestionType = "completion",
						text = { [ "i-default" ] = "camel" },
						entity = "DMeLrAsset"
					},
					{
						_score = 0.331,
						id = "completion_3",
						suggestionType = "completion",
						text = { [ "i-default" ] = "camp" },
						entity = "DMeLrAsset"
					}
				}
			}
		}
	}

	local headers = { [ 'x-request-id' ] = "test-request-123" }
	local url = "https://lightroom-guidance-stage.adobe.io/uss/v3/query"
	local responseTime = 150

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, headers, url, responseTime )

	-- Verify response structure
	rxTest:expectTrue( response ~= nil, "Expected response" )
	rxTest:expectTrue( response.suggestions ~= nil, "Expected suggestions" )
	rxTest:expectTrue( response.metadata ~= nil, "Expected metadata" )

	-- Verify metadata
	rxTest:expectEqual( "test-request-123", response.metadata.requestId, "Expected requestId" )
	rxTest:expectEqual( url, response.metadata.url, "Expected url" )
	rxTest:expectEqual( 3, response.metadata.count, "Expected count of 3" )
	rxTest:expectEqual( responseTime, response.metadata.responseTime, "Expected responseTime" )
	rxTest:expectEqual( 4575, response.metadata.totalHits, "Expected totalHits" )
	rxTest:expectEqual( 1759.2218, response.metadata.maxScore, "Expected maxScore" )

	-- Items without metadata.facetName go under "search"
	rxTest:expectTrue( response.suggestions.search ~= nil, "Expected search suggestions" )
	rxTest:expectEqual( 3, #response.suggestions.search, "Expected 3 search suggestions" )

	rxTest:expectEqual( "camera", response.suggestions.search[ 1 ].display_name )
	rxTest:expectEqual( "camel", response.suggestions.search[ 2 ].display_name )
	rxTest:expectEqual( "camp", response.suggestions.search[ 3 ].display_name )

	-- Verify score is carried through
	rxTest:expectEqual( 730.8838, response.suggestions.search[ 1 ].score, "Expected score" )

end

--------------------------------------------------------------------------------

--[[!
	Verify items with metadata.facetName are grouped by facet.
	Matches wiki sample response_1 camera items with metadata.
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseResponseWithFacets( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				id = "lightroom_autocomplete",
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.231,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "iPhone" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "iphone",
							facetName = "cameraAgg:raw",
							facetDisplayName = "Camera"
						}
					},
					{
						_score = 0.211,
						id = "completion_2",
						suggestionType = "completion",
						text = { [ "i-default" ] = "Nikon" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "nikon",
							facetName = "cameraAgg:raw",
							facetDisplayName = "Camera"
						}
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	-- Verify suggestions grouped by v2 key after reverse mapping
	rxTest:expectTrue( response.suggestions.lightroom_camera ~= nil, "Expected lightroom_camera suggestions" )
	rxTest:expectEqual( 2, #response.suggestions.lightroom_camera, "Expected 2 camera suggestions" )

	rxTest:expectEqual( "iPhone", response.suggestions.lightroom_camera[ 1 ].display_name )
	rxTest:expectEqual( "iphone", response.suggestions.lightroom_camera[ 1 ].value )
	rxTest:expectEqual( "Camera", response.suggestions.lightroom_camera[ 1 ].facet_display_name )

	rxTest:expectEqual( "Nikon", response.suggestions.lightroom_camera[ 2 ].display_name )
	rxTest:expectEqual( "nikon", response.suggestions.lightroom_camera[ 2 ].value )

end

--------------------------------------------------------------------------------

--[[!
	Verify mixed response with items in different facets and some without.
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseResponseWithMixedFacets( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				id = "lightroom_autocomplete",
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.33,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "camera" },
						entity = "DMeLrAsset"
					},
					{
						_score = 0.25,
						id = "completion_2",
						suggestionType = "completion",
						text = { [ "i-default" ] = "Canon EOS" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "Canon EOS",
							facetName = "cameraAgg:raw",
							facetDisplayName = "Camera"
						}
					},
					{
						_score = 0.20,
						id = "completion_3",
						suggestionType = "completion",
						text = { [ "i-default" ] = "landscape" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "landscape",
							facetName = "keywords:lowercase",
							facetDisplayName = "Keywords"
						}
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	-- Should have 3 different facet groups
	rxTest:expectTrue( response.suggestions.search ~= nil, "Expected search suggestions" )
	rxTest:expectTrue( response.suggestions.lightroom_camera ~= nil, "Expected lightroom_camera suggestions" )
	rxTest:expectTrue( response.suggestions.lightroom_keyword_lc ~= nil, "Expected lightroom_keyword_lc suggestions" )

	rxTest:expectEqual( 1, #response.suggestions.search )
	rxTest:expectEqual( 1, #response.suggestions.lightroom_camera )
	rxTest:expectEqual( 1, #response.suggestions.lightroom_keyword_lc )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseEmptyResponse( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				id = "lightroom_autocomplete",
				status = { httpCode = 200 },
				items = {}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	rxTest:expectTrue( response ~= nil, "Expected response" )
	rxTest:expectTrue( response.suggestions ~= nil, "Expected empty suggestions table" )
	rxTest:expectEqual( 0, response.metadata.count, "Expected count of 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseNilResponse( rxTest )

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( nil, nil, nil, nil )

	rxTest:expectTrue( response ~= nil, "Expected response object even for nil input" )
	rxTest:expectTrue( response.suggestions ~= nil, "Expected empty suggestions" )
	rxTest:expectEqual( 0, response.metadata.count, "Expected count of 0" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseErrorResponse( rxTest )

	local v3Response = {
		status = { httpCode = 500 }
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	rxTest:expectTrue( response ~= nil, "Expected response object" )
	rxTest:expectTrue( response.metadata.error ~= nil, "Expected error in metadata" )
	rxTest:expectEqual( 0, response.metadata.count, "Expected count of 0 for error" )

end

--------------------------------------------------------------------------------

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseQueryLevelError( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				id = "lightroom_autocomplete",
				status = { httpCode = 400 }
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	rxTest:expectTrue( response ~= nil, "Expected response object" )
	rxTest:expectTrue( response.metadata.error ~= nil, "Expected error for query-level failure" )

end

--------------------------------------------------------------------------------

--[[!
	Verify numeric facetValue strings are converted to numbers.
	Matches wiki sample response_2 (shutter speed).
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseValueAsNumber( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.3,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "1/20" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "0.05",
							facetDisplayName = "Shutter Speed",
							facetName = "exposureTime"
						}
					},
					{
						_score = 0.2,
						id = "completion_2",
						suggestionType = "completion",
						text = { [ "i-default" ] = "f/2.8" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "2.8",
							facetDisplayName = "Aperture",
							facetName = "fNumber"
						}
					},
					{
						_score = 0.1,
						id = "completion_3",
						suggestionType = "completion",
						text = { [ "i-default" ] = "landscape" },
						entity = "DMeLrAsset"
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	-- Numeric facetValues should be converted to numbers
	rxTest:expectEqual( 0.05, response.suggestions.lightroom_ss[ 1 ].value, "Expected numeric value 0.05" )
	rxTest:expectEqual( 2.8, response.suggestions.lightroom_fstop[ 1 ].value, "Expected numeric value 2.8" )

	-- Items without metadata fall back to item.id (non-numeric stays string)
	rxTest:expectEqual( "completion_3", response.suggestions.search[ 1 ].value, "Expected id as fallback value" )

end

--------------------------------------------------------------------------------

--[[!
	Verify people facet with facetValue containing a user ID and href.
	Matches wiki sample response_3 (people).
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParsePeopleFacet( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.3,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "Twisha" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = "userId_123",
							facetName = "people.personId",
							facetDisplayName = "People",
							href = "https://example.com/userId_123.jpg"
						}
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	rxTest:expectTrue( response.suggestions.lightroom_person ~= nil, "Expected lightroom_person suggestions" )
	rxTest:expectEqual( 1, #response.suggestions.lightroom_person, "Expected 1 person" )

	local person = response.suggestions.lightroom_person[ 1 ]
	rxTest:expectEqual( "Twisha", person.display_name, "Expected display name" )
	rxTest:expectEqual( "userId_123", person.value, "Expected user id as value" )
	rxTest:expectEqual( "People", person.facet_display_name, "Expected facet display name" )
	rxTest:expectEqual( "https://example.com/userId_123.jpg", person.href, "Expected href" )

end

--------------------------------------------------------------------------------

--[[!
	Verify fallback chain for value: facetValue -> item.id -> display_name.
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseValueFallback( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.5,
						id = "completion_1",
						suggestionType = "completion",
						text = { [ "i-default" ] = "sunset" },
						entity = "DMeLrAsset"
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	-- Without metadata.facetValue, should fall back to item.id
	rxTest:expectEqual( "completion_1", response.suggestions.search[ 1 ].value,
		"Expected value from item id" )

	-- Test with nil id as well
	local v3ResponseNoId = {
		status = { httpCode = 200 },
		queryResults = {
			{
				status = { httpCode = 200 },
				items = {
					{
						_score = 0.5,
						suggestionType = "completion",
						text = { [ "i-default" ] = "sunset" },
						entity = "DMeLrAsset"
					}
				}
			}
		}
	}

	local response2 = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3ResponseNoId, nil, nil, nil )

	-- Without facetValue or id, should fall back to display_name
	rxTest:expectEqual( "sunset", response2.suggestions.search[ 1 ].value,
		"Expected value from display name" )

end

--------------------------------------------------------------------------------

--[[!
	Verify boolean facet values are preserved, including the negative (false)
	value. Regression test for WF-2952: "facetValue or item.id" silently
	dropped the negative value because "false or X" evaluates to X in Lua,
	so "Not edited" / flash "No" suggestions disappeared under USS v3.
--]]

function WFCatSearchV3AutoCompleteResponseParserTest.rxTestParseBooleanFacetValues( rxTest )

	local v3Response = {
		status = { httpCode = 200 },
		queryResults = {
			{
				status = { httpCode = 200 },
				items = {
					{
						_score = 245.48074,
						id = "completion_01",
						suggestionType = "completion",
						text = { [ "i-default" ] = "No" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = false,
							facetName = "userUpdatedAgg",
							facetDisplayName = "edited"
						}
					},
					{
						_score = 240.0,
						id = "completion_02",
						suggestionType = "completion",
						text = { [ "i-default" ] = "Yes" },
						entity = "DMeLrAsset",
						metadata = {
							facetValue = true,
							facetName = "userUpdatedAgg",
							facetDisplayName = "edited"
						}
					}
				}
			}
		}
	}

	local response = WFCatSearchV3AutoCompleteResponseParser.parseResponse( v3Response, nil, nil, nil )

	local suggestions = response.suggestions.lightroom_edited

	rxTest:expectTrue( suggestions ~= nil, "Expected lightroom_edited suggestions" )
	rxTest:expectEqual( 2, #suggestions, "Expected both boolean suggestions" )

	-- The negative value must remain false, not be replaced by item.id.

	rxTest:expectEqual( "No", suggestions[ 1 ].display_name )
	rxTest:expectEqual( false, suggestions[ 1 ].value, "Expected negative facet value to stay false" )

	rxTest:expectEqual( "Yes", suggestions[ 2 ].display_name )
	rxTest:expectEqual( true, suggestions[ 2 ].value, "Expected positive facet value to stay true" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchV3AutoCompleteResponseParserTest', WFCatSearchV3AutoCompleteResponseParserTest )
