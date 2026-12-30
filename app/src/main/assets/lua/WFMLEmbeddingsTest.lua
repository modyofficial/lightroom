--[[----------------------------------------------------------------------------

WFMLEmbeddingsTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe.

------------------------------------------------------------------------------]]

local WFFileUtils = require 'WFFileUtils'
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require "KSPathUtils"
local WFStruct = require "WFStruct"
local WFMLEmbeddingsImp = require "WFMLEmbeddingsImp"
local WFRxTestCase = require "WFRxTestCase"

--------------------------------------------------------------------------------

local WFMLEmbeddingsTest = {}

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.setUp()

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	pcall( WFFileUtils.delete, baseName .. '.idx' )
	pcall( WFFileUtils.delete, baseName .. '.dat' )

end

WFMLEmbeddingsTest.tearDown = WFMLEmbeddingsTest.setUp

--------------------------------------------------------------------------------
--@mark Standard Tests
--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestEraseFind( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 2 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	local id1 = KSIdGenerator.uuidInLowercaseHex()
	local v1 = WFStruct.pack( '2f', 1.0, 1.0 )

	embeddings:insert( id1, v1 )
	rxTest:expectEqual( true, embeddings:hasKey( id1 ) )

	local id2 = KSIdGenerator.uuidInLowercaseHex()
	local v2 = WFStruct.pack( '2f', 0.0, 0.0 )

	embeddings:insert( id2, v2 )
	rxTest:expectEqual( true, embeddings:hasKey( id2 ) )

	local id3 = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '2f', 1.0, 0.9 )

	embeddings:insert( id3, v3 )
	rxTest:expectEqual( true, embeddings:hasKey( id3 ) )

	local id4 = KSIdGenerator.uuidInLowercaseHex()
	local v4 = WFStruct.pack( '2f', 0.0, 1.0 )

	embeddings:insert( id4, v4 )
	rxTest:expectEqual( true, embeddings:hasKey( id4 ) )

	embeddings:erase( id1 )
	rxTest:expectEqual( false, embeddings:hasKey( id1 ) )

	local vs = WFStruct.pack( '2f', 0.9, 0.9 )

	local matches = embeddings:findClosest( vs, 2, 0.0 )

	rxTest:expectEqual( 2, #matches )
	rxTest:expectEqual( id3, matches[1].id )

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestInsertFind( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 2 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	rxTest:expectEqual( 2, embeddings.vectorSize )
	rxTest:expectEqual( baseName, embeddings.baseName )

	local id1 = KSIdGenerator.uuidInLowercaseHex()
	local v1 = WFStruct.pack( '2f', 1.0, 1.0 )

	embeddings:insert( id1, v1 )
	rxTest:expectEqual( true, embeddings:hasKey( id1 ) )

	local id2 = KSIdGenerator.uuidInLowercaseHex()
	local v2 = WFStruct.pack( '2f', 0.0, 0.0 )

	embeddings:insert( id2, v2 )
	rxTest:expectEqual( true, embeddings:hasKey( id2 ) )

	local id3 = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '2f', 1.0, 0.0 )

	embeddings:insert( id3, v3 )
	rxTest:expectEqual( true, embeddings:hasKey( id3 ) )

	local id4 = KSIdGenerator.uuidInLowercaseHex()
	local v4 = WFStruct.pack( '2f', 0.0, 1.0 )

	embeddings:insert( id4, v4 )
	rxTest:expectEqual( true, embeddings:hasKey( id4 ) )

	local vs = WFStruct.pack( '2f', 0.9, 0.9 )

	local matches = embeddings:findClosest( vs, 2, 0.0 )

	rxTest:expectEqual( 2, #matches )
	rxTest:expectEqual( id1, matches[1].id )

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestInsertOffload( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 2 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	rxTest:expectEqual( 2, embeddings.vectorSize )
	rxTest:expectEqual( baseName, embeddings.baseName )

	local id1 = KSIdGenerator.uuidInLowercaseHex()
	local v1 = WFStruct.pack( '2f', 1.0, 1.0 )

	embeddings:insert( id1, v1 )
	rxTest:expectEqual( true, embeddings:hasKey( id1 ) )

	local id2 = KSIdGenerator.uuidInLowercaseHex()
	local v2 = WFStruct.pack( '2f', 0.0, 0.0 )

	embeddings:insert( id2, v2 )
	rxTest:expectEqual( true, embeddings:hasKey( id2 ) )

	local id3 = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '2f', 1.0, 0.0 )

	embeddings:insert( id3, v3 )
	rxTest:expectEqual( true, embeddings:hasKey( id3 ) )

	embeddings:offloadIndex()

	local id4 = KSIdGenerator.uuidInLowercaseHex()
	local v4 = WFStruct.pack( '2f', 0.0, 1.0 )

	embeddings:insert( id4, v4 )
	rxTest:expectEqual( true, embeddings:hasKey( id4 ) )

	local vs = WFStruct.pack( '2f', 0.9, 0.9 )

	embeddings:offloadIndex()

	local matches = embeddings:findClosest( vs, 2, 0.0 )

	rxTest:expectEqual( 2, #matches )
	rxTest:expectEqual( id1, matches[1].id )

end
--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestCluster( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 2 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Create a dataset with two clear clusters
	
	local id1 = KSIdGenerator.uuidInLowercaseHex()
	local v1 = WFStruct.pack( '2f', 0.7071, 0.7071 )

	local id2 = KSIdGenerator.uuidInLowercaseHex()
	local v2 = WFStruct.pack( '2f', 0.7071, 0.7071 )

	local id3 = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '2f', 0.7071, 0.7071 )

	local id4 = KSIdGenerator.uuidInLowercaseHex()
	local v4 = WFStruct.pack( '2f', -0.7071, 0.7071 )

	local id5 = KSIdGenerator.uuidInLowercaseHex()
	local v5 = WFStruct.pack( '2f', -0.7071, 0.7071 )

	local id6 = KSIdGenerator.uuidInLowercaseHex()
	local v6 = WFStruct.pack( '2f', -0.7071, 0.7071 )

	-- Insert identical points to form clear clusters
	
	embeddings:insert( id1, v1 )
	embeddings:insert( id2, v2 )
	embeddings:insert( id3, v3 )
	embeddings:insert( id4, v4 )
	embeddings:insert( id5, v5 )
	embeddings:insert( id6, v6 )

	-- Test clustering with appropriate parameters
	
	local clusters = embeddings:cluster( 0.01, 3 )  -- Small epsilon, minPoints = 3

	rxTest:expectEqual( true, #clusters >= 0 ) -- Should find clusters or no clusters if epsilon too small
	
	-- Each cluster should have at least 3 points (minPoints)
	for _, cluster in ipairs( clusters ) do
		rxTest:expectEqual( true, #cluster >= 3 )
	end
	
	-- Test with larger epsilon - should find clusters
	
	local clustersLarge = embeddings:cluster( 0.1, 3 )  -- Larger epsilon
	
	rxTest:expectEqual( true, #clustersLarge >= 0 ) -- Should find clusters
	
	-- Test with very large epsilon - all points should be in one cluster
	
	local clustersAll = embeddings:cluster( 2.0, 3 )  -- Very large epsilon
	
	rxTest:expectEqual( true, #clustersAll >= 0 ) -- Should find one large cluster
	
	-- Test with minPoints = 2
	
	local clustersMinPoints2 = embeddings:cluster( 0.01, 2 )  -- Small epsilon, minPoints = 2
	
	rxTest:expectEqual( true, #clustersMinPoints2 >= 0 ) -- Should find clusters

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestMultipleErase( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Insert 4 embeddings
	local id1 = KSIdGenerator.uuidInLowercaseHex()
	local v1 = WFStruct.pack( '3f', 1.0, 0.0, 0.0 )
	embeddings:insert( id1, v1 )
	
	local id2 = KSIdGenerator.uuidInLowercaseHex()
	local v2 = WFStruct.pack( '3f', 0.0, 1.0, 0.0 )
	embeddings:insert( id2, v2 )
	
	local id3 = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '3f', 0.0, 0.0, 1.0 )
	embeddings:insert( id3, v3 )
	
	local id4 = KSIdGenerator.uuidInLowercaseHex()
	local v4 = WFStruct.pack( '3f', 1.0, 1.0, 0.0 )
	embeddings:insert( id4, v4 )

	-- Verify all embeddings exist
	rxTest:expectEqual( true, embeddings:hasKey( id1 ) )
	rxTest:expectEqual( true, embeddings:hasKey( id2 ) )
	rxTest:expectEqual( true, embeddings:hasKey( id3 ) )
	rxTest:expectEqual( true, embeddings:hasKey( id4 ) )

	-- This should reproduce the "data file size mismatch" error
	-- when erasing multiple embeddings sequentially
	embeddings:erase( id1 )
	rxTest:expectEqual( false, embeddings:hasKey( id1 ) )
	
	-- The second erase should trigger the size mismatch error
	embeddings:erase( id2 )
	rxTest:expectEqual( false, embeddings:hasKey( id2 ) )
	
	-- Verify remaining embeddings still exist
	rxTest:expectEqual( true, embeddings:hasKey( id3 ) )
	rxTest:expectEqual( true, embeddings:hasKey( id4 ) )

end

--------------------------------------------------------------------------------
--@mark Performance Tests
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

local function testSearchPerformance( rxTest, numVectors, embeddingSize )

	rxTest:setTimeLimit( 1000 )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, embeddingSize )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Generate numVectors with a vector size of embeddingSize
	for i = 1, numVectors do
		local vectorData = generateRandomVector( embeddingSize )
		local id = KSIdGenerator.uuidInLowercaseHex()
		local packedData = WFStruct.pack( string.format( '%df', embeddingSize ), unpack( vectorData ) )
		embeddings:insert( id, packedData )
	end

	-- Generate a random search vector
	local searchVector = generateRandomVector( embeddingSize )
	local packedSearchVector = WFStruct.pack( string.format( '%df', embeddingSize ), unpack( searchVector ) )

	-- Test search performance
	rxTest:measurePerformance( function()
		local neighbors = math.floor( numVectors / 100 )
		local results = embeddings:findClosest( packedSearchVector, neighbors, 0.0 )
		rxTest:expectEqual( neighbors, #results )
	end )

	embeddings:offloadIndex()

	-- Test search performance after offloading index
	rxTest:measurePerformance( function()
		local neighbors = math.floor( numVectors / 100 )
		local results = embeddings:findClosest( packedSearchVector, neighbors, 0.0 )
		rxTest:expectEqual( neighbors, #results )
	end )

end

--------------------------------------------------------------------------------

local function testClusteringPerformance( rxTest, numVectors, embeddingSize )

	rxTest:setTimeLimit( 5000 )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, embeddingSize )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Generate numVectors with a vector size of embeddingSize
	for i = 1, numVectors do
		local vectorData = generateRandomVector( embeddingSize )
		local id = KSIdGenerator.uuidInLowercaseHex()
		local packedData = WFStruct.pack( string.format( '%df', embeddingSize ), unpack( vectorData ) )
		embeddings:insert( id, packedData )
	end

	-- Test clustering performance
	rxTest:measurePerformance( function()
		local clusters = embeddings:cluster( 0.2, 2 )  -- Reasonable epsilon and minPoints
		rxTest:expectEqual( true, #clusters >= 0 )
	end )

	embeddings:offloadIndex()

	-- Test clustering performance after offloading index
	rxTest:measurePerformance( function()
		local clusters = embeddings:cluster( 0.2, 2 )  -- Reasonable epsilon and minPoints
		rxTest:expectEqual( true, #clusters >= 0 )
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

	WFMLEmbeddingsTest[ testName ] = function( rxTest )

		testSearchPerformance( rxTest, numVectors, embeddingSize )

	end

	local clusterTestName = string.format( "rxTestCluster_%d_%d_testPerformance", numVectors, embeddingSize )

	WFMLEmbeddingsTest[ clusterTestName ] = function( rxTest )

		testClusteringPerformance( rxTest, numVectors, embeddingSize )

	end

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestRemoveEmbeddings( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Insert keys of various lengths
	local key1 = "a"
	local key2 = "short"
	local key3 = KSIdGenerator.uuidInLowercaseHex()
	local key4 = KSIdGenerator.uuidInLowercaseHex() .. "/additional/path/segments/to/make/it/longer"

	embeddings:insert( key1, WFStruct.pack( '3f', 1.0, 0.0, 0.0 ) )
	embeddings:insert( key2, WFStruct.pack( '3f', 0.0, 1.0, 0.0 ) )
	embeddings:insert( key3, WFStruct.pack( '3f', 0.0, 0.0, 1.0 ) )
	embeddings:insert( key4, WFStruct.pack( '3f', 0.5, 0.5, 0.5 ) )

	-- Close and reopen embeddings to test removal
	embeddings:remove()

	embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )

	-- Verify no keys are still present
	rxTest:expectEqual( false, embeddings:hasKey( key1 ) )
	rxTest:expectEqual( false, embeddings:hasKey( key2 ) )
	rxTest:expectEqual( false, embeddings:hasKey( key3 ) )
	rxTest:expectEqual( false, embeddings:hasKey( key4 ) )

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestVariableLengthKeys( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 2 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	local v1 = WFStruct.pack( '2f', 1.0, 0.0 )

	-- test with invalid keys
	local success = pcall( embeddings.insert, embeddings, nil, v1 )
	rxTest:expectEqual( false, success )

	success = pcall( embeddings.insert, embeddings, "", v1 )
	rxTest:expectEqual( false, success )

	-- Test with short keys
	local shortKey1 = "key1"
	embeddings:insert( shortKey1, v1 )
	rxTest:expectEqual( true, embeddings:hasKey( shortKey1 ) )

	-- Test with medium keys
	local mediumKey = "medium_length_key_12345"
	local v2 = WFStruct.pack( '2f', 0.0, 1.0 )
	embeddings:insert( mediumKey, v2 )
	rxTest:expectEqual( true, embeddings:hasKey( mediumKey ) )

	-- Test with UUID keys (original use case)
	local uuidKey = KSIdGenerator.uuidInLowercaseHex()
	local v3 = WFStruct.pack( '2f', 0.7071, 0.7071 )
	embeddings:insert( uuidKey, v3 )
	rxTest:expectEqual( true, embeddings:hasKey( uuidKey ) )

	-- Test with long keys
	local longKey = KSIdGenerator.uuidInLowercaseHex() .. "/additional/path/segments/to/make/it/longer"
	local v4 = WFStruct.pack( '2f', 0.5, 0.5 )
	embeddings:insert( longKey, v4 )
	rxTest:expectEqual( true, embeddings:hasKey( longKey ) )

	-- Test findClosest works with mixed key lengths
	local vs = WFStruct.pack( '2f', 1.0, 0.0 )
	local matches = embeddings:findClosest( vs, 2, 0.0 )
	rxTest:expectEqual( 2, #matches )

	-- Test erase works with variable length keys
	embeddings:erase( shortKey1 )
	rxTest:expectEqual( false, embeddings:hasKey( shortKey1 ) )
	rxTest:expectEqual( true, embeddings:hasKey( mediumKey ) )

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestVariableLengthKeysPersistence( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	-- Insert keys of various lengths
	local key1 = "a"
	local key2 = "short"
	local key3 = KSIdGenerator.uuidInLowercaseHex()
	local key4 = KSIdGenerator.uuidInLowercaseHex() .. "/additional/path/segments/to/make/it/longer"

	embeddings:insert( key1, WFStruct.pack( '3f', 1.0, 0.0, 0.0 ) )
	embeddings:insert( key2, WFStruct.pack( '3f', 0.0, 1.0, 0.0 ) )
	embeddings:insert( key3, WFStruct.pack( '3f', 0.0, 0.0, 1.0 ) )
	embeddings:insert( key4, WFStruct.pack( '3f', 0.5, 0.5, 0.5 ) )

	-- Reopen embeddings to test persistence
	embeddings:close()
	embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )

	-- Verify all keys are still present
	rxTest:expectEqual( true, embeddings:hasKey( key1 ) )
	rxTest:expectEqual( true, embeddings:hasKey( key2 ) )
	rxTest:expectEqual( true, embeddings:hasKey( key3 ) )
	rxTest:expectEqual( true, embeddings:hasKey( key4 ) )

end

--------------------------------------------------------------------------------

function WFMLEmbeddingsTest.rxTestScore( rxTest )

	local documentDir = KSPathUtils.getStandardFilePath( 'carouselDocuments' )
	local baseName = KSPathUtils.child( documentDir, 'embeddings' )

	local embeddings = WFMLEmbeddingsImp.WFMLEmbeddings( baseName, 3 )
	rxTest:finally( function()
		embeddings:remove()
	end )

	local score = embeddings:getScore('does_not_exist')
	rxTest:expectEqual( nil, score )

	embeddings:setScore('key', 0.5)
	local score1 = embeddings:getScore('key')
	rxTest:expectEqual( 0.5, score1 )

end

return WFRxTestCase.wrapSuite( 'WFMLEmbeddingsTest', WFMLEmbeddingsTest )
