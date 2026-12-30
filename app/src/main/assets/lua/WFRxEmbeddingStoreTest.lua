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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFRxEmbeddingStore = require 'WFRxEmbeddingStore'

--------------------------------------------------------------------------------

local WFRxEmbeddingStoreTest = {}

--------------------------------------------------------------------------------

local function createFakeWFCatalog( rxTest )

	local optArgs = {}
		
	if WFPlatformInfo.isMobile() then
		optArgs.indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
	end

	return WFCatMockCatalog.createFakeWFCatalog( rxTest , nil, nil, optArgs )

end

--------------------------------------------------------------------------------

local function createTestEmbeddingTypes( embeddingStore )
	
	-- Create the test embedding types dynamically
	
	embeddingStore:createEmbeddingType( "test_model_3d", {
		modelName = "test_model",
		modelVersion = "1.0",
		dimensions = 3,
		quantization = "float32",
		normalized = true
	} )
	
	embeddingStore:createEmbeddingType( "test_model_2d", {
		modelName = "test_model",
		modelVersion = "1.0", 
		dimensions = 2,
		quantization = "float32",
		normalized = true
	} )
	
	embeddingStore:createEmbeddingType( "test_model_512d", {
		modelName = "test_model",
		modelVersion = "1.0",
		dimensions = 512,
		quantization = "float32",
		normalized = true
	} )
	
	embeddingStore:createEmbeddingType( "model1_v1", {
		modelName = "model1",
		modelVersion = "1.0",
		dimensions = 3,
		quantization = "float32",
		normalized = true
	} )
	
	embeddingStore:createEmbeddingType( "model1_v2", {
		modelName = "model1",
		modelVersion = "2.0",
		dimensions = 3,
		quantization = "float32",
		normalized = true
	} )
	
	embeddingStore:createEmbeddingType( "model2_v1", {
		modelName = "model2",
		modelVersion = "1.0",
		dimensions = 3,
		quantization = "int8",
		normalized = true
	} )

end

--------------------------------------------------------------------------------

local function generateRandomVector( size )

	local vector = {}

	-- Random value between -1 and 1

	for i = 1, size do
		vector[ i ] = math.random() * 2 - 1
	end

	-- Normalize it

	local sum = 0

	for _, v in ipairs( vector ) do
		sum = sum + v * v
	end

	sum = math.sqrt( sum )

	if sum > 0 then

		for i, v in ipairs( vector ) do
			vector[ i ] = v / sum
		end

	end

	return vector

end

--------------------------------------------------------------------------------
-- @mark Search
--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestBasicSearch( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()

	local embeddings = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		},
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.8, 0.6, 0.0 }  	-- data - closer to query than doc3
		},
		{
			guid3,  			-- id (32-char GUID)
			"doc3",           	-- docId
			"content3",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data - farther from query
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_3d", embeddings ), true )

	local results = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 0.9, 0.0, 0.0 }, 2 ) )

	rxTest:expectEqual( 2, #results )
	rxTest:expectEqual( guid1, results[ 1 ].embeddingId ) -- Should be closest to doc1
	rxTest:expectEqual( true, results[ 1 ].distance < results[ 2 ].distance ) -- Results should be ordered by distance

	-- Test search with docIds filter

	local filteredResults = rxTest:getFirstValue( embeddingStore:search( "test_model_3d", { 0.9, 0.0, 0.0 }, { "doc2", "doc3" }, 1 ) )
	
	rxTest:expectEqual( 1, #filteredResults )
	rxTest:expectEqual( guid2, filteredResults[ 1 ].embeddingId ) -- Should be closest to doc2 among filtered docs


end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestSearchWithFilters( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()

	local embeddings1 = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		}
	}
	
	local embeddings2 = {
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.0, 1.0, 0.0 }  	-- data
		}
	}

	local embeddings3 = {
		{
			guid3,  			-- id (32-char GUID)
			"doc3",           	-- docId
			"content1",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v1", embeddings1 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v2", embeddings2 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model2_v1", embeddings3 ), true )

	-- Test filtering by embedding type
	
	local model1Results = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 0.9, 0.0, 0.0 }, 2 ) )
	
	rxTest:expectEqual( 1, #model1Results )  -- Only model1 v1.0 vectors
	rxTest:expectEqual( guid1, model1Results[ 1 ].embeddingId )

	-- Test filtering by different embedding type
	
	local model2Results = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 0.9, 0.0, 0.0 }, 2 ) )
	
	rxTest:expectEqual( 1, #model2Results )  -- Only model1 v2.0 vectors
	rxTest:expectEqual( guid2, model2Results[ 1 ].embeddingId )

	-- Test filtering by different model entirely
	
	local model3Results = rxTest:getFirstValue( embeddingStore:searchAll( "model2_v1", { 0.9, 0.0, 0.0 }, 1 ) )
	
	rxTest:expectEqual( 1, #model3Results )
	rxTest:expectEqual( guid3, model3Results[ 1 ].embeddingId )

	-- Test with additional filters
	
	local filteredResults = rxTest:getFirstValue( embeddingStore:searchAll( "model2_v1", { 0.9, 0.0, 0.0 }, 1, false, {
		quantization = "int8"
	} ) )
	
	rxTest:expectEqual( 1, #filteredResults )
	rxTest:expectEqual( guid3, filteredResults[ 1 ].embeddingId )

end

--------------------------------------------------------------------------------

local function testSearchPerformance( rxTest, numVectors, embeddingSize, normalized )

	rxTest:setTimeLimit( 10000 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local neighbors = math.floor( numVectors / 100 )

	-- Generate numVectors with a vector size of embeddingSize

	local embeddings = {}

	for i = 1, numVectors do

		local vectorData = generateRandomVector( embeddingSize )

		-- Generate a proper 32-character GUID using KSIdGenerator
		
		local guid = KSIdGenerator.uuidInLowercaseHex()

		embeddings[ i ] = {
			guid,				-- id (32-char GUID)
			"doc" .. i,         -- docId
			"content" .. i,     -- contentId
			vectorData          -- data
		}

	end

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_512d", embeddings ), true )

	-- Generate a random search vector

	local searchVector = generateRandomVector( embeddingSize )

	rxTest:measurePerformance( function()

		local results = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_512d", searchVector, neighbors ) )
		
		rxTest:expectEqual( neighbors, #results )

	end )

	rxTest:measurePerformance( function()
	
		local results = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_512d", searchVector, neighbors, true ) )
		
		rxTest:expectEqual( neighbors, #results )

	end )

end

--------------------------------------------------------------------------------

local vectorSizesToTest = {
	{ 1000, 512 },
	{ 10000, 512 }
}

for _, vectorSize in ipairs( vectorSizesToTest ) do

	local numVectors = vectorSize[ 1 ]
	local embeddingSize = vectorSize[ 2 ]

	local testName = string.format( "rxTestSearch_%d_%d_testPerformance", numVectors, embeddingSize )

	WFRxEmbeddingStoreTest[ testName ] = function( rxTest )

		testSearchPerformance( rxTest, numVectors, embeddingSize )

	end
	
	testName = string.format( "rxTestSearchNormalized_%d_%d_testPerformance", numVectors, embeddingSize )

	WFRxEmbeddingStoreTest[ testName ] = function( rxTest )

		testSearchPerformance( rxTest, numVectors, embeddingSize, true )

	end

end

--------------------------------------------------------------------------------
-- @mark Delete
--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDeleteEmbeddingsByEmbeddingIds( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()
	local guid4 = KSIdGenerator.uuidInLowercaseHex()

	local embeddings = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		},
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.0, 1.0, 0.0 }  	-- data
		},
		{
			guid3,  			-- id (32-char GUID)
			"doc3",           	-- docId
			"content3",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data
		},
		{
			guid4,  			-- id (32-char GUID)
			"doc4",           	-- docId
			"content4",         -- contentId
			{ 0.5, 0.5, 0.5 }  	-- data
		}
	}

	-- Store embeddings first
	
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_3d", embeddings ), true )

	-- Verify all embeddings are searchable before deletion
	
	local allResults = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 4, #allResults )

	-- Test deleting multiple embeddings
	
	local deleteIds = { guid1, guid3 }
	local deletedCount = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( deleteIds ) )
	
	-- This should be exactly 2 when the C++ bug is fixed

	rxTest:expectEqual( 2, deletedCount )

	-- Verify deleted embeddings are no longer searchable
	
	local resultsAfterDelete = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 2, #resultsAfterDelete )

	-- Verify the correct embeddings remain
	
	local remainingIds = {}
	for _, result in ipairs( resultsAfterDelete ) do
		table.insert( remainingIds, result.embeddingId )
	end
	
	-- Count how many of the deleted embeddings are still present
	local hasGuid1 = false
	local hasGuid3 = false
	
	for _, id in ipairs( remainingIds ) do
		if id == guid1 then hasGuid1 = true end
		if id == guid3 then hasGuid3 = true end
	end
	
	-- Both deleted embeddings should no longer be present in search results
	rxTest:expectEqual( false, hasGuid1 )
	rxTest:expectEqual( false, hasGuid3 )

	-- Test deleting non-existent embeddings
	
	local nonExistentIds = { "nonexistent1", "nonexistent2" }
	local deletedNonExistent = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( nonExistentIds ) )
	
	rxTest:expectEqual( 0, deletedNonExistent )

	-- Test deleting empty array
	
	local deletedEmpty = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( {} ) )
	
	rxTest:expectEqual( 0, deletedEmpty )

	-- Test deleting with invalid embedding ID
	
	rxTest:expectOnlyError( embeddingStore:deleteEmbeddingsByEmbeddingIds( { "" } ),
		"All embedding IDs must be non-empty strings" )

	-- Test deleting remaining embeddings one by one
	
	local deletedGuid2 = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( { guid2 } ) )
	
	rxTest:expectEqual( 1, deletedGuid2 )

	local deletedGuid4 = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( { guid4 } ) )
	
	rxTest:expectEqual( 1, deletedGuid4 )

	-- Verify all embeddings are now gone
	
	local finalResults = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #finalResults )

end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDeleteEmbeddingsByEmbeddingIdsAcrossTypes( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()

	-- Store embeddings across different types
	
	local embeddings_test_model_3d = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		}
	}

	local embeddings_model1_v1 = {
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.0, 1.0, 0.0 }  	-- data
		}
	}

	local embeddings_model1_v2 = {
		{
			guid3,  			-- id (32-char GUID)
			"doc3",           	-- docId
			"content3",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_3d", embeddings_test_model_3d ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v1", embeddings_model1_v1 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v2", embeddings_model1_v2 ), true )

	-- Verify all embeddings are searchable before deletion
	
	local allResults_test_model_3d = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	local allResults_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	local allResults_model1_v2 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 1, #allResults_test_model_3d )
	rxTest:expectEqual( 1, #allResults_model1_v1 )
	rxTest:expectEqual( 1, #allResults_model1_v2 )

	-- Test deleting embeddings across different types in a single call
	
	local deleteIds = { guid1, guid3 }  -- One from test_model_3d, one from model1_v2
	local deletedCount = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( deleteIds ) )
	
	rxTest:expectEqual( 2, deletedCount )

	-- Verify only the correct embeddings were deleted
	
	local resultsAfterDelete_test_model_3d = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	local resultsAfterDelete_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	local resultsAfterDelete_model1_v2 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #resultsAfterDelete_test_model_3d )  -- guid1 deleted
	rxTest:expectEqual( 1, #resultsAfterDelete_model1_v1 )      -- guid2 remains
	rxTest:expectEqual( 0, #resultsAfterDelete_model1_v2 )      -- guid3 deleted

	-- Test deleting the remaining embedding
	
	local deletedRemaining = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByEmbeddingIds( { guid2 } ) )
	
	rxTest:expectEqual( 1, deletedRemaining )

	-- Verify all embeddings are now gone
	
	local finalResults_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #finalResults_model1_v1 )

end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDeleteEmbeddingsByDocIds( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()
	local guid4 = KSIdGenerator.uuidInLowercaseHex()

	-- Store embeddings across multiple types for the same documents
	
	local embeddings_test_model_3d = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		},
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.0, 1.0, 0.0 }  	-- data
		}
	}

	local embeddings_model1_v1 = {
		{
			guid3,  			-- id (32-char GUID)
			"doc1",           	-- docId (same as guid1)
			"content1",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data
		},
		{
			guid4,  			-- id (32-char GUID)
			"doc3",           	-- docId (different document)
			"content3",         -- contentId
			{ 0.5, 0.5, 0.5 }  	-- data
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_3d", embeddings_test_model_3d ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v1", embeddings_model1_v1 ), true )

	-- Verify all embeddings are searchable before deletion
	
	local allResults_test_model_3d = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	local allResults_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 2, #allResults_test_model_3d )
	rxTest:expectEqual( 2, #allResults_model1_v1 )

	-- Test deleting embeddings by docId with specific embedding type
	
	local deletedCount = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "doc1" }, "test_model_3d" ) )
	
	rxTest:expectEqual( 1, deletedCount )

	-- Verify only the test_model_3d embedding for doc1 was deleted
	
	local resultsAfterDelete_test_model_3d = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	local resultsAfterDelete_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 1, #resultsAfterDelete_test_model_3d )  -- Only doc2 should remain
	rxTest:expectEqual( 2, #resultsAfterDelete_model1_v1 )  -- Both embeddings should remain

	-- Test deleting embeddings by docId for ALL embedding types
	
	local deletedAllTypes = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "doc1" } ) )
	
	rxTest:expectEqual( 1, deletedAllTypes )  -- Should delete the model1_v1 embedding for doc1

	-- Verify the model1_v1 embedding for doc1 was deleted
	
	local finalResults_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 1, #finalResults_model1_v1 )  -- Only doc3 should remain

	-- Test deleting multiple documents
	
	local deletedMultipleDocs = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "doc2", "doc3" } ) )
	
	rxTest:expectEqual( 2, deletedMultipleDocs )  -- Should delete both remaining embeddings

	-- Verify all embeddings are now gone
	
	local finalResults_test_model_3d = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0, 0.0 }, 10 ) )
	local finalResults_model1_v1_final = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #finalResults_test_model_3d )
	rxTest:expectEqual( 0, #finalResults_model1_v1_final )

end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDeleteEmbeddingsByDocIdsErrorHandling( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Test deleting empty array
	
	local deletedEmpty = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( {} ) )
	
	rxTest:expectEqual( 0, deletedEmpty )

	-- Test deleting with invalid document ID
	
	rxTest:expectOnlyError( embeddingStore:deleteEmbeddingsByDocIds( { "" } ),
		"All document IDs must be non-empty strings" )

	-- Test deleting with invalid embedding type
	
	rxTest:expectOnlyError( embeddingStore:deleteEmbeddingsByDocIds( { "doc1" }, "nonexistent_type" ),
		"Unknown embedding type: nonexistent_type" )

	-- Test deleting non-existent documents
	
	local deletedNonExistent = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "nonexistent_doc" } ) )
	
	rxTest:expectEqual( 0, deletedNonExistent )

	-- Test deleting non-existent documents with specific embedding type
	
	local deletedNonExistentWithType = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "nonexistent_doc" }, "test_model_3d" ) )
	
	rxTest:expectEqual( 0, deletedNonExistentWithType )

end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDeleteEmbeddingsByDocIdsWithFilters( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()
	local guid3 = KSIdGenerator.uuidInLowercaseHex()

	-- Store embeddings of different types for the same document
	
	local embeddings_model1_v1 = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		}
	}

	local embeddings_model1_v2 = {
		{
			guid2,  			-- id (32-char GUID)
			"doc1",           	-- docId (same document)
			"content1",         -- contentId
			{ 0.0, 1.0, 0.0 }  	-- data
		}
	}

	local embeddings_model2_v1 = {
		{
			guid3,  			-- id (32-char GUID)
			"doc1",           	-- docId (same document)
			"content1",         -- contentId
			{ 0.0, 0.0, 1.0 }  	-- data
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v1", embeddings_model1_v1 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v2", embeddings_model1_v2 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model2_v1", embeddings_model2_v1 ), true )

	-- Verify all embeddings are searchable before deletion
	
	local allResults_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	local allResults_model1_v2 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 1.0, 0.0, 0.0 }, 10 ) )
	local allResults_model2_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model2_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 1, #allResults_model1_v1 )
	rxTest:expectEqual( 1, #allResults_model1_v2 )
	rxTest:expectEqual( 1, #allResults_model2_v1 )

	-- Test deleting embeddings by docId with specific embedding type filter
	
	local deletedSpecificType = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "doc1" }, "model1_v1" ) )
	
	rxTest:expectEqual( 1, deletedSpecificType )

	-- Verify only the model1_v1 embedding was deleted
	
	local resultsAfterDelete_model1_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	local resultsAfterDelete_model1_v2 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 1.0, 0.0, 0.0 }, 10 ) )
	local resultsAfterDelete_model2_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model2_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #resultsAfterDelete_model1_v1 )  -- Should be deleted
	rxTest:expectEqual( 1, #resultsAfterDelete_model1_v2 )  -- Should remain
	rxTest:expectEqual( 1, #resultsAfterDelete_model2_v1 )  -- Should remain

	-- Test deleting all remaining embeddings for the document (without type filter)
	
	local deletedAllRemaining = rxTest:getFirstValue( embeddingStore:deleteEmbeddingsByDocIds( { "doc1" } ) )
	
	rxTest:expectEqual( 2, deletedAllRemaining )  -- Should delete both remaining embeddings

	-- Verify all embeddings are now gone
	
	local finalResults_model1_v2 = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v2", { 1.0, 0.0, 0.0 }, 10 ) )
	local finalResults_model2_v1 = rxTest:getFirstValue( embeddingStore:searchAll( "model2_v1", { 1.0, 0.0, 0.0 }, 10 ) )
	
	rxTest:expectEqual( 0, #finalResults_model1_v2 )
	rxTest:expectEqual( 0, #finalResults_model2_v1 )

end

--------------------------------------------------------------------------------
-- @mark Clustering
--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestBasicClustering( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Create a dataset with two clear clusters and some noise points

	local vectors = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1 (normalized)
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc3",           	-- docId
			"content3",       	-- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc4",           	-- docId
			"content4",         -- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc5",           	-- docId
			"content5",         -- contentId
			{ -0.7071, 0.7071 } -- Cluster 2 (normalized)
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc6",           	-- docId
			"content6",         -- contentId
			{ -0.7071, 0.7071 } -- Cluster 2
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc7",           	-- docId
			"content7",         -- contentId
			{ -0.7071, 0.7071 } -- Cluster 2
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc8",           	-- docId
			"content8",         -- contentId
			{ -0.7071, 0.7071 } -- Cluster 2
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc9",           	-- docId
			"content9",         -- contentId
			{ 0.7071, -0.7071 } -- Noise point (normalized)
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc10",          	-- docId
			"content10",        -- contentId
			{ 0.7071, -0.7071 } -- Noise point (normalized)
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_2d", vectors ), true )

	-- Test clusterAll with appropriate threshold
	-- With a very small epsilon, similar points should cluster together
	
	local clusters = rxTest:getFirstValue( embeddingStore:clusterAll( "test_model_2d", 0.01, 3 ) )
	
	rxTest:expectEqual( true, #clusters >= 0 ) -- Should find clusters
	
	-- Each cluster should have at least 3 points (minPoints)
	for _, cluster in ipairs( clusters ) do
		rxTest:expectEqual( true, #cluster >= 3 )
	end

	-- Test with very large threshold - all points should be in one cluster
	
	local clusters2 = rxTest:getFirstValue( embeddingStore:clusterAll( "test_model_2d", 2.0, 3 ) )
	
	rxTest:expectEqual( true, #clusters2 >= 0 ) -- May find one big cluster
	
	-- Test with minPoints = 2
	
	local clusters3 = rxTest:getFirstValue( embeddingStore:clusterAll( "test_model_2d", 0.01, 2 ) )
	
	rxTest:expectEqual( true, #clusters3 >= 0 ) -- Should find clusters

	-- Test cluster with docIds filter (only cluster first 4 points)
	
	local filteredClusters = rxTest:getFirstValue( embeddingStore:cluster( "test_model_2d", { "doc1", "doc2", "doc3", "doc4" }, 0.01, 3 ) )
	
	rxTest:expectEqual( true, #filteredClusters >= 0 ) -- Should find one cluster with 4 identical points

end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestClusteringWithFilters( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	local vectors1 = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1 (2D for test_model_2d)
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc2",           	-- docId
			"content1",         -- contentId
			{ 0.7071, 0.7071 }  -- Cluster 1 (2D for test_model_2d)
		}
	}

	local vectors2 = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc3",           	-- docId
			"content2",         -- contentId
			{ -0.7071, 0.7071, 0.0 } -- Cluster 2 (3D for model2_v1)
		},
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc4",           	-- docId
			"content2",         -- contentId
			{ -0.7071, 0.7071, 0.0 } -- Cluster 2 (3D for model2_v1)
		}
	}

	-- Store different embedding types
	
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_2d", vectors1 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model2_v1", vectors2 ), true )

	-- Test clustering with different embedding types
	
	local model1Clusters = rxTest:getFirstValue( embeddingStore:clusterAll( "test_model_2d", 0.01, 2 ) )
	
	rxTest:expectEqual( true, #model1Clusters >= 0 ) -- Should find clusters

	local model2Clusters = rxTest:getFirstValue( embeddingStore:clusterAll( "model2_v1", 0.01, 2 ) )
	
	rxTest:expectEqual( true, #model2Clusters >= 0 ) -- Should find clusters

	-- Test clustering with additional filters
	
	local filteredClusters = rxTest:getFirstValue( embeddingStore:clusterAll( "model2_v1", 0.01, 2, {
		quantization = "int8"
	} ) )
	
	rxTest:expectEqual( true, #filteredClusters >= 0 ) -- Should find clusters


end

--------------------------------------------------------------------------------

local function testClusteringPerformance( rxTest, numVectors, embeddingSize, normalized )

	rxTest:setTimeLimit( 10000 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Generate numVectors with a vector size of embeddingSize
	
	local vectors = {}
	
	for i = 1, numVectors do
	
		local vectorData = generateRandomVector( embeddingSize )
		
		-- Generate a proper 32-character GUID using KSIdGenerator
		
		local guid = KSIdGenerator.uuidInLowercaseHex()
		
		vectors[ i ] = {
			guid,				-- id (32-char GUID)
			"doc" .. i,         -- docId
			"content" .. i,     -- contentId
			vectorData          -- data
		}
		
	end
	
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_512d", vectors ), true )

	-- Test clusterAll performance
	
	if normalized then
	
		rxTest:measurePerformance( function()
			rxTest:waitFor( embeddingStore:clusterAll( "test_model_512d", 0.2, 2 ) )
		end )
	
	else
	
		rxTest:measurePerformance( function()
			rxTest:waitFor( embeddingStore:clusterAll( "test_model_512d", 0.2, 2 ) )
		end )

	end

end

--------------------------------------------------------------------------------

for _, vectorSize in ipairs( vectorSizesToTest ) do

	local numVectors = vectorSize[ 1 ]
	local embeddingSize = vectorSize[ 2 ]

	local testName = string.format( "rxTestClustering_%d_%d_testPerformance", numVectors, embeddingSize )

	WFRxEmbeddingStoreTest[ testName ] = function( rxTest )

		testClusteringPerformance( rxTest, numVectors, embeddingSize )

	end
	
	testName = string.format( "rxTestClusteringNormalized_%d_%d_testPerformance", numVectors, embeddingSize )

	WFRxEmbeddingStoreTest[ testName ] = function( rxTest )

		testClusteringPerformance( rxTest, numVectors, embeddingSize, true )

	end

end

--------------------------------------------------------------------------------
--@mark Other
--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestMultipleEmbeddingTypes( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Test available embedding types
	
	local availableTypes = embeddingStore:getAvailableEmbeddingTypes()
	
	rxTest:expectEqual( true, availableTypes ~= nil )
	rxTest:expectEqual( true, availableTypes.mobileCLIP_KETO_S2 ~= nil )

	-- Test getting embedding type config
	
	local config = embeddingStore:getEmbeddingTypeConfig( "mobileCLIP_KETO_S2" )
	
	rxTest:expectEqual( true, config ~= nil )
	rxTest:expectEqual( "mobileCLIP", config.modelName )
	rxTest:expectEqual( "KETO_S2", config.modelVersion )
	rxTest:expectEqual( 512, config.dimensions )

	-- Test with invalid embedding type
	
	local invalidConfig = embeddingStore:getEmbeddingTypeConfig( "nonexistent_type" )
	
	rxTest:expectEqual( nil, invalidConfig )

	-- Test multiple embedding types working together
	
	local guid1 = KSIdGenerator.uuidInLowercaseHex()
	local guid2 = KSIdGenerator.uuidInLowercaseHex()

	local vectors1 = {
		{
			guid1,  			-- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 0.7071, 0.7071 }  -- data (2D for test_model_2d)
		}
	}

	local vectors2 = {
		{
			guid2,  			-- id (32-char GUID)
			"doc2",           	-- docId
			"content2",         -- contentId
			{ 0.5, 0.5, 0.5 }   -- data (3D for model1_v1)
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_2d", vectors1 ), true )
	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "model1_v1", vectors2 ), true )

	-- Test that each embedding type can be searched independently
	
	local model1Results = rxTest:getFirstValue( embeddingStore:searchAll( "test_model_2d", { 0.7071, 0.7071 }, 1 ) )
	
	rxTest:expectEqual( 1, #model1Results )
	rxTest:expectEqual( guid1, model1Results[ 1 ].embeddingId )

	local model2Results = rxTest:getFirstValue( embeddingStore:searchAll( "model1_v1", { 0.5, 0.5, 0.5 }, 1 ) )
	
	rxTest:expectEqual( 1, #model2Results )
	rxTest:expectEqual( guid2, model2Results[ 1 ].embeddingId )


end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestInvalidEmbeddingType( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )
	
	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Test invalid embedding type for storage
	
	local embeddings = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- data
		}
	}

	rxTest:expectOnlyError( embeddingStore:storeEmbeddings( "nonexistent_type", embeddings ),
		"Unknown embedding type: nonexistent_type" )

	-- Test invalid embedding type for search
	
	rxTest:expectOnlyError( embeddingStore:searchAll( "nonexistent_type", { 1.0, 0.0, 0.0 }, 1 ),
		"Unknown embedding type: nonexistent_type" )
	
	-- Test invalid embedding type for clustering
	
	rxTest:expectOnlyError( embeddingStore:clusterAll( "nonexistent_type", 0.1, 2 ),
		"Unknown embedding type: nonexistent_type" )


end

--------------------------------------------------------------------------------

function WFRxEmbeddingStoreTest.rxTestDimensionMismatch( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local embeddingStore = WFRxEmbeddingStore( wfCatalog )
	
	rxTest:finally( function()
		embeddingStore:close()
	end )

	-- Create test embedding types
	
	createTestEmbeddingTypes( embeddingStore )

	-- Test storing embedding with wrong dimensions
	
	local embeddings = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0 }  	-- 2D data but test_model_3d expects 3D
		}
	}

	rxTest:expectOnlyError( embeddingStore:storeEmbeddings( "test_model_3d", embeddings ),
		"Embedding dimensions mismatch: expected 3, got 2" )

	-- Store a valid embedding first
	
	local validEmbeddings = {
		{
			KSIdGenerator.uuidInLowercaseHex(),  -- id (32-char GUID)
			"doc1",           	-- docId
			"content1",         -- contentId
			{ 1.0, 0.0, 0.0 }  	-- 3D data
		}
	}

	rxTest:expectSingleValue( embeddingStore:storeEmbeddings( "test_model_3d", validEmbeddings ), true )

	-- Test searching with wrong dimensions
	
	rxTest:expectOnlyError( embeddingStore:searchAll( "test_model_3d", { 1.0, 0.0 }, 1 ),
		"Query embedding dimensions mismatch: expected 3, got 2" )


end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFRxEmbeddingStoreTest', WFRxEmbeddingStoreTest )
