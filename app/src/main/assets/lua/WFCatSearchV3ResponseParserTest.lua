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
local WFCatSearchV3ResponseParser = require 'WFCatSearchV3ResponseParser'

--------------------------------------------------------------------------------

local WFCatSearchV3ResponseParserTest = {}

--------------------------------------------------------------------------------
-- Test Empty Response
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseSearchResults_NilResponse( rxTest )

	local items, currentCount, totalHits = WFCatSearchV3ResponseParser.parseSearchResults( nil )

	rxTest:expectEqual( nil, items )
	rxTest:expectEqual( 0, currentCount )
	rxTest:expectEqual( 0, totalHits )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseSearchResults_EmptyResponse( rxTest )

	local v3Response = {
		queryResults = {}
	}

	local items, currentCount, totalHits = WFCatSearchV3ResponseParser.parseSearchResults( v3Response )

	rxTest:expectEqual( nil, items )
	rxTest:expectEqual( 0, currentCount )
	rxTest:expectEqual( 0, totalHits )

end

--------------------------------------------------------------------------------
-- Test Basic Item Parsing
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseSearchResults_SingleItem( rxTest )

	local v3Response = {
		queryResults = {
			{
				items = {
					{ id = "asset-123", _score = 1.5 }
				},
				metadata = {
					totalHits = 1
				}
			}
		}
	}

	local items, currentCount, totalHits = WFCatSearchV3ResponseParser.parseSearchResults( v3Response )

	rxTest:expectEqual( 1, #items )
	rxTest:expectEqual( 1, currentCount )
	rxTest:expectEqual( 1, totalHits )
	rxTest:expectEqual( 'asset-123', items[1].asset_id )
	rxTest:expectEqual( 1.5, items[1].score )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseSearchResults_MultipleItems( rxTest )

	local v3Response = {
		queryResults = {
			{
				items = {
					{ id = "asset-1" },
					{ id = "asset-2" },
					{ id = "asset-3" }
				},
				metadata = {
					totalHits = 3
				}
			}
		}
	}

	local items, currentCount, totalHits = WFCatSearchV3ResponseParser.parseSearchResults( v3Response )

	rxTest:expectEqual( 3, #items )
	rxTest:expectEqual( 3, currentCount )
	rxTest:expectEqual( 3, totalHits )
	rxTest:expectEqual( 'asset-1', items[1].asset_id )
	rxTest:expectEqual( 'asset-2', items[2].asset_id )
	rxTest:expectEqual( 'asset-3', items[3].asset_id )

end

--------------------------------------------------------------------------------
-- Test Pagination
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestGetPaginationInfo( rxTest )

	local v3Response = {
		queryResults = {
			{
				metadata = {
					start = 50,
					limit = 100,
					totalHits = 500
				}
			}
		}
	}

	local start, limit, totalHits = WFCatSearchV3ResponseParser.getPaginationInfo( v3Response )

	rxTest:expectEqual( 50, start )
	rxTest:expectEqual( 100, limit )
	rxTest:expectEqual( 500, totalHits )

end

--------------------------------------------------------------------------------
-- Test Tracking Info Parsing
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseTrackingInfo_HappyPath( rxTest )

	-- Full tracking payload as documented: ner, embeddings, offensive.
	-- Only queryResults[1].metadata.tracking is consulted; later entries
	-- are ignored.

	local v3Response = {
		queryResults = {
			{
				metadata = {
					tracking = { ner = 1, embeddings = 0, offensive = 1 }
				}
			},
			{
				metadata = {
					tracking = { ner = 0, embeddings = 1 }
				}
			}
		}
	}

	local tracking = WFCatSearchV3ResponseParser.parseTrackingInfo( v3Response )

	rxTest:expectNotEqual( nil, tracking )
	rxTest:expectEqual( 1, tracking.ner )
	rxTest:expectEqual( 0, tracking.embeddings )
	rxTest:expectEqual( 1, tracking.offensive )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseTrackingInfo_MissingPaths( rxTest )

	-- All paths that should yield nil: nil response, empty queryResults,
	-- queryResults[1] without metadata, metadata without tracking.

	rxTest:expectEqual( nil, WFCatSearchV3ResponseParser.parseTrackingInfo( nil ) )
	rxTest:expectEqual( nil, WFCatSearchV3ResponseParser.parseTrackingInfo( { queryResults = {} } ) )
	rxTest:expectEqual( nil, WFCatSearchV3ResponseParser.parseTrackingInfo(
		{ queryResults = { { items = {} } } } ) )
	rxTest:expectEqual( nil, WFCatSearchV3ResponseParser.parseTrackingInfo(
		{ queryResults = { { metadata = { totalHits = 10 } } } } ) )

end

--------------------------------------------------------------------------------

--------------------------------------------------------------------------------
-- Test Facet Values Parsing
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_NilResponse( rxTest )

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( nil )

	rxTest:expectNotEqual( nil, facetsMap )
	rxTest:expectEqual( 0, #( require 'KSTableUtils' ).extractKeys( facetsMap ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_EmptyResponse( rxTest )

	local v3Response = {
		queryResults = {}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	rxTest:expectNotEqual( nil, facetsMap )
	rxTest:expectEqual( 0, #( require 'KSTableUtils' ).extractKeys( facetsMap ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_SingleFacet( rxTest )

	local v3Response = {
		queryResults = {
			{
				metadata = {
					totalHits = 100,
					start = 0,
					limit = 0
				},
				facets = {
					{
						facet = "cameraAgg:raw",
						displayName = "Camera",
						buckets = {
							{ canonicalName = "Canon EOS 5D Mark III", count = 50 },
							{ canonicalName = "Apple iPhone 14 Pro", count = 30 }
						}
					}
				}
			}
		}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	-- Should map v3 "cameraAgg:raw" back to v2 "lightroom_camera"
	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ] )
	rxTest:expectEqual( 2, #facetsMap[ "lightroom_camera" ] )

	local firstValue = facetsMap[ "lightroom_camera" ][ 1 ]
	rxTest:expectEqual( "Canon EOS 5D Mark III", firstValue.value )
	rxTest:expectEqual( 50, firstValue.count )
	rxTest:expectEqual( "Canon EOS 5D Mark III", firstValue.display_name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_MultipleFacets( rxTest )

	local v3Response = {
		queryResults = {
			{
				metadata = {
					totalHits = 100,
					start = 0,
					limit = 0
				},
				facets = {
					{
						facet = "cameraAgg:raw",
						displayName = "Camera",
						buckets = {
							{ canonicalName = "Canon EOS 5D", count = 10 }
						}
					},
					{
						facet = "locationAgg:raw",
						displayName = "Location",
						buckets = {
							{ canonicalName = "California", count = 5 },
							{ canonicalName = "New York", count = 3 }
						}
					}
				}
			}
		}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_camera" ] )
	rxTest:expectEqual( 1, #facetsMap[ "lightroom_camera" ] )

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_location" ] )
	rxTest:expectEqual( 2, #facetsMap[ "lightroom_location" ] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_WithLocalizedDisplayName( rxTest )

	-- Some facets like orientation have per-bucket displayName (localized)

	local v3Response = {
		queryResults = {
			{
				facets = {
					{
						facet = "orientation:raw",
						displayName = "Orientation",
						buckets = {
							{ canonicalName = "horizontal", displayName = "Paysage", count = 8 },
							{ canonicalName = "vertical", displayName = "Portrait", count = 2 }
						}
					}
				}
			}
		}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_orientation" ] )
	rxTest:expectEqual( 2, #facetsMap[ "lightroom_orientation" ] )

	-- Verify localized display_name is used when available
	local firstValue = facetsMap[ "lightroom_orientation" ][ 1 ]
	rxTest:expectEqual( "horizontal", firstValue.value )
	rxTest:expectEqual( "Paysage", firstValue.display_name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_NumericCanonicalNamesConvertedToNumbers( rxTest )

	-- USS v3 returns canonicalName as strings in JSON, but numeric values
	-- (e.g. camera settings like ISO, focal length) must be converted to
	-- numbers for correct downstream filtering via lrCameraSettingsFilter.

	local v3Response = {
		queryResults = {
			{
				facets = {
					{
						facet = "focalLength",
						displayName = "Focal Length",
						buckets = {
							{ canonicalName = "-1", count = 10 },
							{ canonicalName = "18", count = 5 },
							{ canonicalName = "50.5", count = 3 }
						}
					},
					{
						facet = "cameraAgg:raw",
						displayName = "Camera",
						buckets = {
							{ canonicalName = "Canon EOS R8", count = 20 }
						}
					}
				}
			}
		}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	-- Numeric canonicalName strings should be converted to numbers
	local flValues = facetsMap[ "lightroom_flength" ]
	rxTest:expectNotEqual( nil, flValues )
	rxTest:expectEqual( 3, #flValues )
	rxTest:expectEqual( -1, flValues[ 1 ].value )
	rxTest:expectEqual( 'number', type( flValues[ 1 ].value ) )
	rxTest:expectEqual( 18, flValues[ 2 ].value )
	rxTest:expectEqual( 50.5, flValues[ 3 ].value )

	-- display_name should remain as the original string
	rxTest:expectEqual( "-1", flValues[ 1 ].display_name )

	-- Non-numeric canonicalName should remain as strings
	local cameraValues = facetsMap[ "lightroom_camera" ]
	rxTest:expectEqual( "Canon EOS R8", cameraValues[ 1 ].value )
	rxTest:expectEqual( 'string', type( cameraValues[ 1 ].value ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseFacetValuesResults_WithFilters( rxTest )

	-- Row 10 from spec: Facets with filters

	local v3Response = {
		queryResults = {
			{
				metadata = {
					totalHits = 703,
					start = 0,
					limit = 0
				},
				facets = {
					{
						facet = "locationAgg:raw",
						displayName = "Emplacement",
						buckets = {
							{ canonicalName = "Alaska", count = 182 },
							{ canonicalName = "United States", count = 182 },
							{ canonicalName = "Seward", count = 134 }
						}
					}
				}
			}
		}
	}

	local facetsMap = WFCatSearchV3ResponseParser.parseFacetValuesResults( v3Response )

	rxTest:expectNotEqual( nil, facetsMap[ "lightroom_location" ] )
	rxTest:expectEqual( 3, #facetsMap[ "lightroom_location" ] )
	rxTest:expectEqual( "Alaska", facetsMap[ "lightroom_location" ][ 1 ].value )
	rxTest:expectEqual( 182, facetsMap[ "lightroom_location" ][ 1 ].count )

end

--------------------------------------------------------------------------------
-- Test Category Keys (Metadata) Parsing
--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_NilResponse( rxTest )

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( nil )

	rxTest:expectNotEqual( nil, metadataMap )
	rxTest:expectEqual( 0, #( require 'KSTableUtils' ).extractKeys( metadataMap ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_EmptyResponse( rxTest )

	local v3Response = {
		queryResults = {}
	}

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response )

	rxTest:expectNotEqual( nil, metadataMap )
	rxTest:expectEqual( 0, #( require 'KSTableUtils' ).extractKeys( metadataMap ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_BasicMetadata( rxTest )

	-- Response canonicalName values match the v3 field names we sent in the request

	local v3Response = {
		queryResults = {
			{
				status = {
					httpCode = 200
				},
				metadata = {
					data = {
						fieldInfo = {
							{
								canonicalName = "flash",
								displayName = "Flash"
							},
							{
								canonicalName = "cameraAgg:raw",
								displayName = "Camera"
							},
							{
								canonicalName = "ratings.rating",
								displayName = "Rating"
							}
						}
					}
				},
				items = {}
			}
		}
	}

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response )

	-- Should map v3 field names back to v2 field names
	rxTest:expectNotEqual( nil, metadataMap[ "lightroom_flash" ] )
	rxTest:expectEqual( "Flash", metadataMap[ "lightroom_flash" ].en_US )

	rxTest:expectNotEqual( nil, metadataMap[ "lightroom_camera" ] )
	rxTest:expectEqual( "Camera", metadataMap[ "lightroom_camera" ].en_US )

	-- "ratings.rating" maps back to "rating" via reverse mapping
	rxTest:expectNotEqual( nil, metadataMap[ "rating" ] )
	rxTest:expectEqual( "Rating", metadataMap[ "rating" ].en_US )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_FullSpecResponse( rxTest )

	-- Full set of metadata fields using v3 field names (matching what we send)

	local v3Response = {
		queryResults = {
			{
				status = {
					httpCode = 200
				},
				metadata = {
					data = {
						fieldInfo = {
							{ canonicalName = "flash", displayName = "Flash" },
							{ canonicalName = "userUpdatedAgg", displayName = "Edited" },
							{ canonicalName = "importedByAccountGuid", displayName = "Contributors" },
							{ canonicalName = "focalLength", displayName = "Focal Length" },
							{ canonicalName = "isoSpeed", displayName = "ISO" },
							{ canonicalName = "assetNameExtension", displayName = "Extension" },
							{ canonicalName = "ratings.rating", displayName = "Rating" },
							{ canonicalName = "reviews.flag", displayName = "Flag" },
							{ canonicalName = "exposureTime", displayName = "Shutter Speed" },
							{ canonicalName = "people.personId", displayName = "People" },
							{ canonicalName = "cameraAgg:raw", displayName = "Camera" },
							{ canonicalName = "keywords:lowercase", displayName = "Keyword" },
							{ canonicalName = "lensAgg:raw", displayName = "Lens" },
							{ canonicalName = "fNumber", displayName = "F-Stop" },
							{ canonicalName = "hasEmbeddedDepthMap", displayName = "DepthMap" },
							{ canonicalName = "locationAgg:raw", displayName = "Location" },
						}
					}
				},
				items = {}
			}
		}
	}

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response )

	-- Verify all v3 field names map back to v2
	rxTest:expectEqual( "Flash", metadataMap[ "lightroom_flash" ].en_US )
	rxTest:expectEqual( "Edited", metadataMap[ "lightroom_edited" ].en_US )
	rxTest:expectEqual( "Contributors", metadataMap[ "lightroom_imported" ].en_US )
	rxTest:expectEqual( "Focal Length", metadataMap[ "lightroom_flength" ].en_US )
	rxTest:expectEqual( "ISO", metadataMap[ "lightroom_iso" ].en_US )
	rxTest:expectEqual( "Extension", metadataMap[ "file_name_extension" ].en_US )
	rxTest:expectEqual( "Rating", metadataMap[ "rating" ].en_US )
	rxTest:expectEqual( "Flag", metadataMap[ "lightroom_flag" ].en_US )
	rxTest:expectEqual( "Shutter Speed", metadataMap[ "lightroom_ss" ].en_US )
	rxTest:expectEqual( "People", metadataMap[ "lightroom_person" ].en_US )
	rxTest:expectEqual( "Camera", metadataMap[ "lightroom_camera" ].en_US )
	rxTest:expectEqual( "Keyword", metadataMap[ "lightroom_keyword_lc" ].en_US )
	rxTest:expectEqual( "Lens", metadataMap[ "lightroom_lens" ].en_US )
	rxTest:expectEqual( "F-Stop", metadataMap[ "lightroom_fstop" ].en_US )
	rxTest:expectEqual( "DepthMap", metadataMap[ "lightroom_depthmap" ].en_US )
	rxTest:expectEqual( "Location", metadataMap[ "lightroom_location" ].en_US )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_StringDisplayNameWrapped( rxTest )

	-- V3 API returns displayName as a flat string; verify it gets wrapped
	-- into a locale-keyed table with en_US as the default key

	local v3Response = {
		queryResults = {
			{
				metadata = {
					data = {
						fieldInfo = {
							{
								canonicalName = "cameraAgg:raw",
								displayName = "Camera"
							}
						}
					}
				}
			}
		}
	}

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response )

	rxTest:expectNotEqual( nil, metadataMap[ "lightroom_camera" ] )
	rxTest:expectEqual( 'table', type( metadataMap[ "lightroom_camera" ] ) )
	rxTest:expectEqual( "Camera", metadataMap[ "lightroom_camera" ].en_US )

end

--------------------------------------------------------------------------------

function WFCatSearchV3ResponseParserTest.rxTestParseCategoryKeysResults_NonEnglishLocale( rxTest )

	-- V3 API returns displayName already localized for the requested locale

	local v3Response = {
		queryResults = {
			{
				metadata = {
					data = {
						fieldInfo = {
							{
								canonicalName = "cameraAgg:raw",
								displayName = "Appareil photo"
							}
						}
					}
				}
			}
		}
	}

	local metadataMap = WFCatSearchV3ResponseParser.parseCategoryKeysResults( v3Response, 'fr_FR' )

	rxTest:expectNotEqual( nil, metadataMap[ "lightroom_camera" ] )
	rxTest:expectEqual( 'table', type( metadataMap[ "lightroom_camera" ] ) )
	rxTest:expectEqual( "Appareil photo", metadataMap[ "lightroom_camera" ].fr_FR )
	rxTest:expectEqual( nil, metadataMap[ "lightroom_camera" ].en_US )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchV3ResponseParserTest', WFCatSearchV3ResponseParserTest )
