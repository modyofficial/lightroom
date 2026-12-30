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

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.utils
local KSPathUtils = require 'KSPathUtils'
local WFArguments = require 'WFArguments'
local WFCloseSupport = require 'WFCloseSupport'
local WFFileUtils = require 'WFFileUtils'
local WFStruct = require 'WFStruct'

	-- WF.sqlite
local WFRxDatabase = require 'WFRxDatabase'

	-- WF.ml
local WFMLEmbeddingsImp = require 'WFMLEmbeddingsImp'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )

--------------------------------------------------------------------------------

-- Predefined embedding type configurations
-- Each type contains all the parameters needed for the model

local kEmbeddingTypes = {

	mobileCLIP_KETO_S2 = {
		modelName = "mobileCLIP",
		modelVersion = "KETO_S2",
		dimensions = 512,
		quantization = "float32",
		normalized = true
	}
	
}

--------------------------------------------------------------------------------

--[[!
	\brief Gets the configuration for a predefined or dynamically created embedding type.

	\param embeddingStore (WFRxEmbeddingStore) The embedding store instance
	\param embeddingType (string) The embedding type identifier
	\return (table) The embedding type configuration, or nil if not found
--]]

local function getEmbeddingTypeConfig( embeddingStore, embeddingType )

	check( 'WFRxEmbeddingStore', '+string' )

	-- Check predefined types first
	
	local config = kEmbeddingTypes[ embeddingType ]
	
	if config then
		return config
	end

	-- Check dynamically created types
	
	if embeddingStore._dynamicEmbeddingTypes then
		return embeddingStore._dynamicEmbeddingTypes[ embeddingType ]
	end

	return nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Validates an embedding type configuration.

	\param config (table) The configuration to validate
	\return (boolean, string) Success flag and error message if validation fails
--]]

local function validateEmbeddingTypeConfig( config )

	if type( config ) ~= 'table' then
		return false, "Config must be a table"
	end

	if type( config.modelName ) ~= 'string' or config.modelName == '' then
		return false, "modelName must be a non-empty string"
	end

	if type( config.modelVersion ) ~= 'string' or config.modelVersion == '' then
		return false, "modelVersion must be a non-empty string"
	end

	if type( config.dimensions ) ~= 'number' or config.dimensions <= 0 then
		return false, "dimensions must be a positive number"
	end

	if type( config.quantization ) ~= 'string' or config.quantization == '' then
		return false, "quantization must be a non-empty string"
	end

	if config.normalized ~= nil and type( config.normalized ) ~= 'boolean' then
		return false, "normalized must be a boolean or nil"
	end

	return true, nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Gets or creates a WFMLEmbeddings instance for the given embedding type.

	\param self (WFRxEmbeddingStore) The embedding store instance
	\param embeddingType (string) The embedding type identifier
	\return (WFMLEmbeddings) The embeddings instance for this type
--]]

local function getEmbeddingsInstance( self, embeddingType )

	check( 'WFRxEmbeddingStore', 'string' )

	if not self._embeddingsInstances[ embeddingType ] then

		local config = getEmbeddingTypeConfig( self, embeddingType )

		if not config then
			error( "Unknown embedding type: " .. embeddingType )
		end

		local path = KSPathUtils.child( self._embeddingsBasePath, embeddingType )

		if not WFFileUtils.exists( path ) then
			WFFileUtils.mkdir( path )
		end

		self._embeddingsInstances[ embeddingType ] = WFMLEmbeddingsImp.WFMLEmbeddings( path, config.dimensions )

	end

	return self._embeddingsInstances[ embeddingType ]

end

--------------------------------------------------------------------------------
-- @mark WFRxEmbeddingStore APIs
--------------------------------------------------------------------------------

local WFRxEmbeddingStoreMethods = {

	_catalog = false,
		-- (WFCatalog)

	_embeddingsBasePath = false,
		-- (string) Base path for embedding store files

	_embeddingMetadataDb = false,
		-- (WFRxDatabase)

	_embeddingsInstances = false,
		-- (table)
		-- (key:string) Unique key for embeddings instance (modelName_modelVersion_dimensions)
		-- (value:object) WFMLEmbeddings instance

	_dynamicEmbeddingTypes = false,
		-- (table) Registry for dynamically created embedding types
		-- (key:string) Embedding type identifier
		-- (value:table) Embedding type configuration

	WFCloseSupport.addCloseSupportMethods,

}

--------------------------------------------------------------------------------

--[[!
	\brief Initializes a new embedding store instance.

	\param catalog (WFCatalog) The catalog instance
--]]

function WFRxEmbeddingStoreMethods:__init( catalog )

	check( 'WFRxEmbeddingStore', 'WFCatalog' )

	self._catalog = assert( catalog )
	self._embeddingsInstances = {}
	self._dynamicEmbeddingTypes = {}

	-- Create base path for embedding store files

	local embeddingStorePath = catalog:docStore():path():gsub( '%.[^./\\]*$', '' )

	-- Base Path for embedding store files

	self._embeddingsBasePath = catalog:fileSpec():catalogPath()

	-- Create SQLite database for metadata

	local embeddingMetadataDb = WFRxDatabase( embeddingStorePath .. '.vecstore', 'WFRxEmbeddingStoreSchema.lua' )

	self:setOwned {
		_embeddingMetadataDb = embeddingMetadataDb,
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Closes the embedding store
--]]

function WFRxEmbeddingStoreMethods:close()

	-- Close all embeddings instances
	
	if self._embeddingsInstances then
	
		for _, embeddings in pairs( self._embeddingsInstances ) do
			embeddings:offloadIndex()
		end
		
		self._embeddingsInstances = {}
		
	end

	if self._embeddingMetadataDb then
		self._embeddingMetadataDb:close()
	end

end

--------------------------------------------------------------------------------

--[[!
	\brief Gets the embedding metadata database instance.

	\return (WFRxDatabase) The embedding metadata database instance
--]]

function WFRxEmbeddingStoreMethods:getDb()

	return self._embeddingMetadataDb

end

--------------------------------------------------------------------------------

--[[!
	\brief Stores multiple embeddings in the database

	\param embeddingType (string) The embedding type identifier
	\param embeddings (table) Array of embedding arrays, each containing:
		1. id (string) Unique Embedding ID (GUID)
		2. docId (string) Asset document ID associated with the embedding
		3. contentId (string) Hash of input image develop settings, orientation, long edge, etc.
		4. data (table) Array of numbers representing the embedding

	\return (Observable) Observable that completes when all embeddings are stored
		- onNext: (boolean) true if successful
		- onError: (string) Error message if unsuccessful
--]]

function WFRxEmbeddingStoreMethods:storeEmbeddings( embeddingType, embeddings )

	check( 'WFRxEmbeddingStore', 'string', 'table' )

	-- Get the embedding type configuration
	
	local config = getEmbeddingTypeConfig( self, embeddingType )
	
	if not config then
		return Rx.Observable.throw( "Unknown embedding type: " .. embeddingType )
	end

	local metadataRows = {}
	local embeddingData = {}

	-- First pass: Validate all embeddings and prepare all data without making any changes
	
	for _, embedding in ipairs( embeddings ) do

		if type( embedding ) ~= 'table' or #embedding < 4 then
			return Rx.Observable.throw( "Invalid embedding data: must be an array with 4 elements [id, docId, contentId, data]" )
		end

		local id = embedding[ 1 ]
		local docId = embedding[ 2 ]
		local contentId = embedding[ 3 ]
		local data = embedding[ 4 ]

		if not id or not docId or not contentId or not data then
			return Rx.Observable.throw( "Invalid embedding data: missing required fields" )
		end

		-- Validate embedding ID is a GUID string
		
		if type( id ) ~= 'string' or #id == 0 then
			return Rx.Observable.throw( "Embedding ID must be a non-empty GUID string" )
		end

		if #data == 0 then
			return Rx.Observable.throw( "Embedding data cannot be empty" )
		end

		if #data ~= config.dimensions then
			return Rx.Observable.throw( string.format( 
				"Embedding dimensions mismatch: expected %d, got %d", 
				config.dimensions, #data 
			) )
		end

		-- Pack embedding data for storage in memory-mapped file
		
		local packedData = WFStruct.pack( string.format( '%df', config.dimensions ), unpack( data ) )

		-- Store prepared data for later insertion
		
		table.insert( embeddingData, {
			id = id,
			packedData = packedData
		} )

		-- Prepare metadata for SQLite storage
		
		table.insert( metadataRows, {
			id,					-- embeddingId (GUID string)
			docId,				-- docId
			contentId,			-- contentId
			config.modelName,	-- modelName
			config.modelVersion,-- modelVersion
			config.dimensions,	-- dimensions
			config.quantization	-- quantization
		} )
		
	end

	-- Second pass: If all validation passed, insert all embeddings into WFMLEmbeddings
	
	local getInstanceSuccess, wfMlEmbeddings = pcall( function()
		return getEmbeddingsInstance( self, embeddingType )
	end )
	
	if not getInstanceSuccess then
		return Rx.Observable.throw( "Failed to get embeddings instance for type: " .. embeddingType )
	end

	for _, item in ipairs( embeddingData ) do
	
		local success = wfMlEmbeddings:insert( item.id, item.packedData )

		if not success then
			return Rx.Observable.throw( "Failed to store embedding data in embeddings file" )
		end

	end

	-- Third step: Store metadata in SQLite

	return self._embeddingMetadataDb:bulkInsertOrReplace( 'embeddings', metadataRows )

		:map( function()
			return true
		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Internal implementation for vector search that can be used by both search and searchAll.

	\param self (WFRxEmbeddingStore) The embedding store instance
	\param embeddingType (string) The embedding type identifier
	\param queryEmbedding (table) Query embedding
	\param k (number) Number of nearest neighbors to find
	\param optUseLuaImplementation (boolean) Optional. Not used with WFMLEmbeddings (kept for API compatibility)
	\param optDocIds (table) Optional. If provided, only search among these document IDs
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of {docId, distance} pairs
--]]

local function searchImpl( self, embeddingType, queryEmbedding, k, optUseLuaImplementation, optDocIds, optFilters )

	-- Get the embedding type configuration

	local config = getEmbeddingTypeConfig( self, embeddingType )

	if not config then
		return Rx.Observable.throw( "Unknown embedding type: " .. embeddingType )
	end

	-- Validate query embedding dimensions

	if #queryEmbedding ~= config.dimensions then
		return Rx.Observable.throw( string.format( 
			"Query embedding dimensions mismatch: expected %d, got %d", 
			config.dimensions, #queryEmbedding 
		) )
	end

	-- Get the embeddings instance for this type

	local getInstanceSuccess, embeddings = pcall( function()
		return getEmbeddingsInstance( self, embeddingType )
	end )
	
	if not getInstanceSuccess then
		return Rx.Observable.throw( "Failed to get embeddings instance for type: " .. embeddingType )
	end

	-- Pack query vector for WFMLEmbeddings

	local packedQuery = WFStruct.pack( string.format( '%df', config.dimensions ), unpack( queryEmbedding ) )

	-- Use WFMLEmbeddings for fast similarity search

	-- Future Enhancement: Update the new WFMLEmbeddings to track docIds so we can easily filter within WFMLEmbeddings
	-- and not have to do it in via the SQLite database.

	local minSimilarity = 0.0  -- Get all results, let us filter and sort
	local maxResults = 0  -- Get all results

	local findClosestSuccess, embeddingResults = pcall( function()
		return embeddings:findClosest( packedQuery, maxResults, minSimilarity )
	end )
	
	if not findClosestSuccess then
		return Rx.Observable.throw( "Failed to search embeddings for type: " .. embeddingType )
	end

	-- Now we need to map embedding keys back to document IDs and apply filters

	local sql = [[ SELECT embeddingId, docId FROM embeddings ]]
	local conditions = {}
	local params = {}

	-- Apply additional filters

	local filters = optFilters or {}

	if filters.quantization then
		table.insert( conditions, "quantization = ?" )
		table.insert( params, filters.quantization )
	end

	local docIds = optDocIds or {}

	if #docIds > 0 then
		table.insert( conditions, "docId IN CARRAY( ?, ?, 'char*' )" )
		table.insert( params, docIds )
		table.insert( params, #docIds )
	end

	if #conditions > 0 then
		sql = sql .. " WHERE " .. table.concat( conditions, " AND " )
	end

	return self._embeddingMetadataDb:query( {
			sql = sql,
			queryOnce = true,
			unpack( params )
		} )

		:take( 1 )

		:map( function( rows )

			-- Create mapping from embeddingKey to metadata

			local embeddingIdToDocId = {}

			for _, row in ipairs( rows ) do

				local embeddingId = row[ 1 ]
				local docId = row[ 2 ]

				embeddingIdToDocId[ embeddingId ] = {
					docId = docId
				}

			end

			-- Convert embedding results to our format

			local results = {}

			for _, result in ipairs( embeddingResults ) do

				local embeddingId = result.id
				local similarity = result.similarity
				local docId = embeddingIdToDocId[ embeddingId ]

				if docId then  -- Only include results that match our filters

					results[ #results + 1 ] = {
						embeddingId = embeddingId,
						docId = docId,
						distance = 1.0 - similarity  -- Convert similarity to distance
					}

				end

			end

			-- Sort by distance (lower is better) and return top k

			table.sort( results, function( a, b ) return a.distance < b.distance end )

			local topResults = {}

			for i = 1, math.min( k, #results ) do
				topResults[ #topResults + 1 ] = results[ i ]
			end

			return topResults

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Performs exact nearest neighbor search using brute force over all embeddings.

	\param embeddingType (string) The embedding type identifier
	\param queryEmbedding (table) Query embedding
	\param k (number) Number of nearest neighbors to find
	\param optUseLuaImplementation (boolean) Optional. If true, uses pure Lua implementation instead of WFVectorUtils
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of {docId, distance} pairs
--]]

function WFRxEmbeddingStoreMethods:searchAll( embeddingType, queryEmbedding, k, optUseLuaImplementation, optFilters )

	check( 'WFRxEmbeddingStore', '+string', 'table', 'number', '?boolean', '?table' )

	local docIds = nil -- Search Everything

	return searchImpl( self, embeddingType, queryEmbedding, k, optUseLuaImplementation, docIds, optFilters )

end

--------------------------------------------------------------------------------

--[[!
	\brief Performs exact nearest neighbor search using brute force over specified document IDs.

	\param embeddingType (string) The embedding type identifier
	\param queryEmbedding (table) Query embedding
	\param docIds (table) Array of document IDs to search across
	\param k (number) Number of nearest neighbors to find
	\param optUseLuaImplementation (boolean) Optional. If true, uses pure Lua implementation instead of WFVectorUtils
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of {docId, distance} pairs
--]]

function WFRxEmbeddingStoreMethods:search( embeddingType, queryEmbedding, docIds, k, optUseLuaImplementation, optFilters )

	check( 'WFRxEmbeddingStore', '+string', 'table', 'table', 'number', '?boolean', '?table' )

	return searchImpl( self, embeddingType, queryEmbedding, k, optUseLuaImplementation, docIds, optFilters )

end

--------------------------------------------------------------------------------

--[[!
	\brief Internal implementation for embedding clustering that can be used by both cluster and clusterAll.

	\param self (WFRxEmbeddingStore) The embedding store instance
	\param embeddingType (string) The embedding type identifier
	\param epsilon (number) Maximum distance between points in a cluster
	\param minPoints (number) Minimum number of points required to form a cluster
	\param optDocIds (table) Optional. If provided, only cluster among these document IDs
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of clusters, where each cluster is an array of document IDs
--]]

local function clusterImpl( self, embeddingType, epsilon, minPoints, optDocIds, optFilters )

	-- Get the embedding type configuration

	local config = getEmbeddingTypeConfig( self, embeddingType )

	if not config then
		return Rx.Observable.throw( "Unknown embedding type: " .. embeddingType )
	end

	-- Get the embeddings instance for this type
	
	local getInstanceSuccess, embeddings = pcall( function()
		return getEmbeddingsInstance( self, embeddingType )
	end )
	
	if not getInstanceSuccess then
		return Rx.Observable.throw( "Failed to get embeddings instance for type: " .. embeddingType )
	end

	-- Query metadata to get the embeddings we need to cluster

	local sql = [[ SELECT embeddingId, docId FROM embeddings ]]
	local conditions = {}
	local params = {}

	-- Apply additional filters

	local filters = optFilters or {}

	if filters.quantization then
		table.insert( conditions, "quantization = ?" )
		table.insert( params, filters.quantization )
	end

	optDocIds = optDocIds or {}

	if #optDocIds > 0 then
		table.insert( conditions, "docId IN CARRAY( ?, ?, 'char*' )" )
		table.insert( params, optDocIds )
		table.insert( params, #optDocIds )
	end

	if #conditions > 0 then
		sql = sql .. " WHERE " .. table.concat( conditions, " AND " )
	end

	return self._embeddingMetadataDb:query( {
			sql = sql,
			queryOnce = true,
			unpack( params )
		} )

		:take( 1 )

		:map( function( rows )

			if #rows == 0 then
				return {}  -- No embeddings to cluster
			end

			-- Create mapping from embeddingId to docId

			local embeddingIdToDocId = {}
			local validEmbeddingIds = {}

			for _, row in ipairs( rows ) do

				local embeddingId = row[ 1 ]
				local docId = row[ 2 ]

				-- Only include embeddings that exist in the memory-mapped file

				local hasKeySuccess, hasKey = pcall( function()
					return embeddings:hasKey( embeddingId )
				end )

				if hasKeySuccess and hasKey then
					embeddingIdToDocId[ embeddingId ] = docId
					table.insert( validEmbeddingIds, embeddingId )
				end

			end

			if #validEmbeddingIds < minPoints then
				return {}  -- Not enough valid embeddings to form any clusters
			end

			-- Use WFMLEmbeddings clustering API

			local clusterSuccess, clusterResults = pcall( function()
				return embeddings:cluster( epsilon, minPoints )
			end )
			
			if not clusterSuccess then
				return {}  -- Return empty clusters if clustering fails
			end

			-- Convert embedding IDs to document IDs

			local documentClusters = {}

			for _, cluster in ipairs( clusterResults ) do

				local docCluster = {}

				for _, embeddingId in ipairs( cluster ) do
					local docId = embeddingIdToDocId[ embeddingId ]
					if docId then
						table.insert( docCluster, docId )
					end
				end

				if #docCluster > 0 then
					table.insert( documentClusters, docCluster )
				end

			end

			return documentClusters

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Performs DBSCAN clustering on all embeddings in the store.

	\param embeddingType (string) The embedding type identifier
	\param epsilon (number) Maximum distance between points in a cluster
	\param minPoints (number) Minimum number of points required to form a cluster
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of clusters, where each cluster is an array of document IDs
--]]

function WFRxEmbeddingStoreMethods:clusterAll( embeddingType, epsilon, minPoints, optFilters )

	check( 'WFRxEmbeddingStore', '+string', 'number', 'number', '?table' )

	local docIds = nil -- Cluster Everything

	return clusterImpl( self, embeddingType, epsilon, minPoints, docIds, optFilters )

end

--------------------------------------------------------------------------------

--[[!
	\brief Performs DBSCAN clustering on specified document IDs.

	\param embeddingType (string) The embedding type identifier
	\param docIds (table) Array of document IDs to cluster
	\param epsilon (number) Maximum distance between points in a cluster
	\param minPoints (number) Minimum number of points required to form a cluster
	\param optFilters (table) Optional. Additional filters to apply (beyond the embedding type)

	\return (Observable) Observable that fires with:
		- onNext: (table) Array of clusters, where each cluster is an array of document IDs
--]]

function WFRxEmbeddingStoreMethods:cluster( embeddingType, docIds, epsilon, minPoints, optFilters )

	check( 'WFRxEmbeddingStore', '+string', 'table', 'number', 'number', '?table' )

	return clusterImpl( self, embeddingType, epsilon, minPoints, docIds, optFilters )

end

--------------------------------------------------------------------------------

--[[!
	\brief Creates a new embedding type with the specified configuration.

	\param embeddingType (string) Unique identifier for the embedding type
	\param config (table) Configuration for the embedding type containing:
		- modelName (string) Name of the model
		- modelVersion (string) Version of the model
		- dimensions (number) Number of dimensions in the embeddings
		- quantization (string) Quantization type (e.g., "float32", "int8")
		- normalized (boolean, optional) Whether embeddings are normalized

	\return (boolean, string) Success flag and error message if creation fails
--]]

function WFRxEmbeddingStoreMethods:createEmbeddingType( embeddingType, config )

	check( 'WFRxEmbeddingStore', '+string', 'table' )

	-- Check if embedding type already exists

	if kEmbeddingTypes[ embeddingType ] or self._dynamicEmbeddingTypes[ embeddingType ] then
		return false, "Embedding type '" .. embeddingType .. "' already exists"
	end

	-- Validate the configuration

	local isValid, validationError = validateEmbeddingTypeConfig( config )

	if not isValid then
		return false, "Invalid configuration: " .. validationError
	end

	-- Create a copy of the config to avoid external modifications

	local configCopy = {
		modelName = config.modelName,
		modelVersion = config.modelVersion,
		dimensions = config.dimensions,
		quantization = config.quantization,
		normalized = config.normalized ~= false  -- Default to true if not specified
	}

	-- Register the new embedding type

	self._dynamicEmbeddingTypes[ embeddingType ] = configCopy

	return true, nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Gets the available embedding types.

	\return (table) Table of available embedding types with their configurations
--]]

function WFRxEmbeddingStoreMethods:getAvailableEmbeddingTypes()

	check( 'WFRxEmbeddingStore' )

	local availableTypes = {}

	-- Add predefined types

	for embeddingTypeId, config in pairs( kEmbeddingTypes ) do
		availableTypes[ embeddingTypeId ] = config
	end

	-- Add dynamically created types

	for embeddingTypeId, config in pairs( self._dynamicEmbeddingTypes ) do
		availableTypes[ embeddingTypeId ] = config
	end

	return availableTypes

end

--------------------------------------------------------------------------------

--[[!
	\brief Gets the configuration for a specific embedding type.

	\param embeddingType (string) The embedding type identifier
	\return (table) The embedding type configuration, or nil if not found
--]]

function WFRxEmbeddingStoreMethods:getEmbeddingTypeConfig( embeddingType )

	check( 'WFRxEmbeddingStore', '+string' )

	return getEmbeddingTypeConfig( self, embeddingType )

end

--------------------------------------------------------------------------------

--[[!
	\brief Halts and deletes the embedding store.

	\return (Observable) Observable that completes when the store is deleted
--]]

function WFRxEmbeddingStoreMethods:haltAndDelete()

	check( 'WFRxEmbeddingStore' )

	-- Close all embeddings instances first

	if self._embeddingsInstances then

		for _, embeddings in pairs( self._embeddingsInstances ) do
			embeddings:offloadIndex()
		end

		self._embeddingsInstances = {}
		
	end

	-- Delete the SQLite database

	return self._embeddingMetadataDb:haltAndDelete()

		:map( function()

			-- Delete the memory mapped WFMLEmbeddings file(s)

			for _, embeddingType in pairs( self._embeddingsInstances ) do

				local path = KSPathUtils.child( self._embeddingsBasePath, embeddingType )

				WFFileUtils.delete( path .. '.idx' )
				WFFileUtils.delete( path .. '.dat' )

			end

			return true

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Simulates corruption of the embedding store.

	\return (Observable) Observable that completes when corruption is simulated
--]]

function WFRxEmbeddingStoreMethods:_DEBUG_simulateCorruption()

	check( 'WFRxEmbeddingStore' )

	return self._embeddingMetadataDb:_DEBUG_simulateCorruption()

end

--------------------------------------------------------------------------------

--[[!
	\brief Deletes multiple embeddings from the database by embedding IDs

	\param embeddingIds (table) Array of embedding IDs (GUIDs) to delete

	\return (Observable) Observable that completes when all embeddings are deleted
		- onNext: (number) Number of embeddings successfully deleted
		- onError: (string) Error message if unsuccessful
--]]

function WFRxEmbeddingStoreMethods:deleteEmbeddingsByEmbeddingIds( embeddingIds )

	check( 'WFRxEmbeddingStore', 'table' )

	-- Validate input
	
	if #embeddingIds == 0 then
		return Rx.Observable.just( 0 )
	end

	-- Validate all embedding IDs are strings
	
	for _, id in ipairs( embeddingIds ) do
		if type( id ) ~= 'string' or #id == 0 then
			return Rx.Observable.throw( "All embedding IDs must be non-empty strings" )
		end
	end

	-- Query SQLite database to find which embedding types these IDs belong to
	
	local sql = [[ SELECT embeddingId, modelName, modelVersion, dimensions FROM embeddings WHERE embeddingId IN CARRAY( ?, ?, 'char*' ) ]]
	local params = { embeddingIds, #embeddingIds }

	return self._embeddingMetadataDb:query( {
			sql = sql,
			queryOnce = true,
			unpack( params )
		} )

		:take( 1 )

		:flatMap( function( rows )

			if #rows == 0 then
				return Rx.Observable.just( 0 )
			end

			-- Group embedding IDs by embedding type and delete from WFMLEmbeddings
			
			local embeddingsByType = {}
			local totalDeleted = 0
			
			for _, row in ipairs( rows ) do
				local embeddingId = row[ 1 ]
				local modelName = row[ 2 ]
				local modelVersion = row[ 3 ]
				local dimensions = row[ 4 ]
				
				-- Create embedding type key
				local typeKey = modelName .. "_" .. modelVersion .. "_" .. dimensions
				
				if not embeddingsByType[ typeKey ] then
					embeddingsByType[ typeKey ] = {
						embeddingType = nil,  -- Will be resolved later
						embeddingIds = {}
					}
				end
				
				table.insert( embeddingsByType[ typeKey ].embeddingIds, embeddingId )
			end

			-- Find the actual embedding type keys and delete from WFMLEmbeddings
			
			local availableTypes = self:getAvailableEmbeddingTypes()
			
			for typeKey, group in pairs( embeddingsByType ) do
				for embeddingType, config in pairs( availableTypes ) do
					local candidateKey = config.modelName .. "_" .. config.modelVersion .. "_" .. config.dimensions
					if candidateKey == typeKey then
						group.embeddingType = embeddingType
						
						-- Delete from WFMLEmbeddings memory-mapped file
						local getInstanceSuccess, embeddings = pcall( function()
							return getEmbeddingsInstance( self, embeddingType )
						end )
						
						if not getInstanceSuccess then
							-- Skip this embedding type if we can't get the instance
							break
						end
						
						for _, id in ipairs( group.embeddingIds ) do
							local hasKeySuccess, hasKey = pcall( function()
								return embeddings:hasKey( id )
							end )
							
							if hasKeySuccess and hasKey then
								local success, result = pcall( function()
									return embeddings:erase( id )
								end )
								
								if success and result == true then
									totalDeleted = totalDeleted + 1
								end
							end
						end
						
						break
					end
				end
			end

			-- Delete metadata from SQLite database
			
			return self._embeddingMetadataDb:deleteWhereIn( 'embeddings', 'embeddingId', embeddingIds )
				:map( function( result )
					-- Return the number of embeddings deleted from the memory-mapped file
					return totalDeleted
				end )

		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Deletes multiple embeddings from the database by document IDs

	\param docIds (table) Array of document IDs whose embeddings should be deleted
	\param optEmbeddingType (string) Optional. If provided, only delete embeddings of this type.
		If not provided, deletes ALL embeddings for the specified document IDs.

	\return (Observable) Observable that completes when all embeddings are deleted
		- onNext: (number) Number of embeddings successfully deleted
		- onError: (string) Error message if unsuccessful
--]]

function WFRxEmbeddingStoreMethods:deleteEmbeddingsByDocIds( docIds, optEmbeddingType )

	check( 'WFRxEmbeddingStore', 'table', '?string' )

	-- Validate input
	
	if #docIds == 0 then
		return Rx.Observable.just( 0 )
	end

	-- Validate all document IDs are strings
	
	for _, docId in ipairs( docIds ) do
		if type( docId ) ~= 'string' or #docId == 0 then
			return Rx.Observable.throw( "All document IDs must be non-empty strings" )
		end
	end

	-- If embeddingType is provided, validate it exists
	
	if optEmbeddingType then
		local config = getEmbeddingTypeConfig( self, optEmbeddingType )
		if not config then
			return Rx.Observable.throw( "Unknown embedding type: " .. optEmbeddingType )
		end
	end

	-- Query SQLite database to find embedding IDs that match the criteria
	
	local sql = [[ SELECT embeddingId FROM embeddings ]]
	local conditions = { "docId IN CARRAY( ?, ?, 'char*' )" }
	local params = { docIds, #docIds }

	-- Add embedding type filter if provided
	
	if optEmbeddingType then
		local config = getEmbeddingTypeConfig( self, optEmbeddingType )
		table.insert( conditions, "modelName = ?" )
		table.insert( conditions, "modelVersion = ?" )
		table.insert( conditions, "dimensions = ?" )
		table.insert( params, config.modelName )
		table.insert( params, config.modelVersion )
		table.insert( params, config.dimensions )
	end

	sql = sql .. " WHERE " .. table.concat( conditions, " AND " )

	return self._embeddingMetadataDb:query( {
			sql = sql,
			queryOnce = true,
			unpack( params )
		} )

		:take( 1 )

		:flatMap( function( rows )

			if #rows == 0 then
				return Rx.Observable.just( 0 )
			end

			-- Extract embedding IDs from the query results
			
			local embeddingIds = {}
			
			for _, row in ipairs( rows ) do
				table.insert( embeddingIds, row[ 1 ] )
			end

			-- Use the simplified deleteEmbeddingsByEmbeddingIds method
			
			return self:deleteEmbeddingsByEmbeddingIds( embeddingIds )

		end )

end

--------------------------------------------------------------------------------

return Rx.Class( 'WFRxEmbeddingStore', WFRxEmbeddingStoreMethods )
