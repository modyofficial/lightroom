--[[----------------------------------------------------------------------------

WFDslOzClipBridge.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe and its suppliers, if any. The intellectual and technical concepts
contained herein are proprietary to Adobe and its suppliers and are protected
by all applicable intellectual property laws, including trade secret and
copyright laws. Dissemination of this information or reproduction of this
material is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]


-- ML/ACR bridge backing the `clip` operator (DSLSemanticExt.md Section 2-3).
--
-- This is the WF-coupled companion to the WF-free interpreter: like
-- WFDslOzWFResolver, it imports WF modules and is constructed in the WF layer
-- (WFDslOzWFRuntime), then injected into the interpreter as an abstract
-- capability (ctx.mlBridge). The interpreter only knows the `clip( ids, ref )`
-- contract; everything ACR / catalog lives behind this object.
--
-- Contract:
--
--     bridge:clip( imageIds, ref ) -> array (aligned to imageIds) of
--         number | rapidjson.null       -- null == no embedding, never a hole
--
-- `clip` reduces `ref` to ONE query vector (the centroid of its L2-normalized
-- leaves) and returns the raw cosine of each image against it. Mirrors the wf
-- reference MobileClipClip (packages/libs-node/lrvmwf/src/MobileClipClip.ts).
--
-- IMAGE tower: by default, the REAL production embeddings from
-- `cullingScores.db` (SimilarityEmbeddings, MsgPack-packed float32, keyed by
-- localAssetId; the Oz asset id -> localAssetId map comes from the catalog's
-- `.wfindex`). This is the same store `packages/libs-node/mlscores` reads.
-- NOT the experimental WFRxEmbeddingStore.
--
-- TEXT tower (a non-ID string ref leaf): by default, the ACR MobileClip text
-- encoder, reached lazily through AgImageIO.getTextEmbeddings (a Lua binding
-- over GetTextEmbeddingsFromText). Same joint space as the image embeddings,
-- so cosine( text, image ) is a relevance score. If the binding is
-- unavailable the text leaf embeds to nil (a purely-text ref then yields
-- all-null scores).
--
-- Providers: cullingScores.db / the wfindex / AgImageIO are the only LrD- and
-- catalog-specific knowledge in this file, and both are isolated behind the
-- default providers below. WFDslOzClipBridge.new( catalog, opts ) accepts
-- opts.imageEmbeddingProvider and opts.textEmbeddingProvider to replace
-- either one; everything else here (caching, centroid math, the clip
-- contract itself) is plain, catalog-agnostic orchestration. A caller that
-- wants to own the data access entirely (e.g. Nimbus) can supply both and
-- this file never touches cullingScores.db, the wfindex, or AgImageIO.


local rapidjson             = require 'rapidjson'
local KSPathUtils           = require 'KSPathUtils'
local WFMsgPack             = require 'WFMsgPack'
local WFSQLiteDatabase      = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local WFVectorUtils         = require 'WFVectorUtils'
local WFLogger              = require 'WFLogger'

local logger = WFLogger 'WFDslOzClipBridge'


local WFDslOzClipBridge = {}


--============================================================================--
-- Vector math: delegates to WFVectorUtils (ml/embeddings/WFVectorUtils.lua)
-- for the hardware-optimized cosine similarity / normalization rather than
-- reimplementing them. WFVectorUtils.cosineSimilarity throws on a zero-norm
-- vector (division by zero) and WFVectorUtils.normalizeVector throws on an
-- empty vector; callers pcall both and treat a failure the same as "no
-- embedding" (the coverage story, DSLSemanticExt.md Section 7).
--============================================================================--


-- Arithmetic mean of a set of equal-length, already-normalized vectors (NOT
-- itself renormalized -- cosineSim divides by both norms, so an unnormalized
-- centroid works fine as a query vector).
local function centroid( vecs )
	local dim = #vecs[ 1 ]
	local c = {}
	for i = 1, dim do c[ i ] = 0 end
	for _, e in ipairs( vecs ) do
		for i = 1, dim do c[ i ] = c[ i ] + e[ i ] end
	end
	local m = #vecs
	for i = 1, dim do c[ i ] = c[ i ] / m end
	return c
end


--============================================================================--
-- Default image-embedding provider.
--
-- The only piece of this file that knows about cullingScores.db / the
-- wfindex. Contract (matches what WFDslOzClipBridge.new's
-- opts.imageEmbeddingProvider must implement):
--
--     provider:get( ozAssetId ) -> vector | nil
--     provider:batchGet( ozAssetIds ) -> { [ozAssetId] = vector, ... }
--         (misses are simply absent from the returned map)
--     provider:close()   -- optional; called from bridge:close() if present
--============================================================================--


local defaultImageEmbeddingProviderMethods = {}
defaultImageEmbeddingProviderMethods.__index = defaultImageEmbeddingProviderMethods

-- wfindex sits beside the doc store with a '.wfindex' extension; the culling
-- scores db is 'cullingScores.db' in the same folder. Exposed on the module
-- (not just a local) so tests derive fixture paths from the one source of
-- truth rather than re-implementing this derivation themselves.
function WFDslOzClipBridge.siblingPathsFor( docStorePath )
	local base = docStorePath:gsub( '%.[^./\\]*$', '' )
	local wfindexPath = base .. '.wfindex'
	local cullingPath = KSPathUtils.child(
		KSPathUtils.parent( docStorePath ), 'cullingScores.db' )
	return wfindexPath, cullingPath
end

-- A sibling connection that just closed (e.g. a test fixture seeding these
-- same files) can leave the OS file lock held until Lua finalizes its
-- lingering prepared-statement userdata -- see the tearDown in
-- WFSQLiteReadOnlyDatabaseImpTest.lua for the same close-then-touch-again
-- Windows hazard. Force that GC and retry once before giving up. Exposed on
-- the module (like siblingPathsFor) since WFDslOzScoreBridge shares this same
-- read-only-open-with-retry policy for its own wfindex/cullingScores.db pair.
function WFDslOzClipBridge.openReadOnlyRetrying( path, schema )
	local ok, dbOrErr = pcall( WFSQLiteDatabase, path, schema, { readOnly = true } )
	if ok then return ok, dbOrErr end

	collectgarbage()
	collectgarbage()

	return pcall( WFSQLiteDatabase, path, schema, { readOnly = true } )
end

-- Open the read-only db handles lazily and defensively: a catalog without a
-- culling run (no cullingScores.db) or a missing wfindex must NOT break the
-- runtime -- it just means every image scores null (the coverage story, Section 7).
local function ensureDbs( self )
	if self._opened then return end
	self._opened = true

	local ok, docStorePath = pcall( function()
		return self._catalog:docStore():path()
	end )
	if not ok or type( docStorePath ) ~= 'string' then
		logger:errorf( 'clip: cannot resolve catalog docStore path: %s',
			tostring( docStorePath ) )
		return
	end

	local wfindexPath, cullingPath =
		WFDslOzClipBridge.siblingPathsFor( docStorePath )

	local schema = WFSQLiteDatabaseSchema( '1.0' )

	local okIndex, indexDb = WFDslOzClipBridge.openReadOnlyRetrying( wfindexPath, schema )
	if okIndex then
		self._wfindexDb = indexDb
	else
		logger:errorf( 'clip: cannot open wfindex (%s): %s', wfindexPath,
			tostring( indexDb ) )
	end

	local okCulling, cullingDb = WFDslOzClipBridge.openReadOnlyRetrying( cullingPath, schema )
	if okCulling then
		self._cullingDb = cullingDb
	else
		logger:errorf( 'clip: cannot open cullingScores.db (%s): %s', cullingPath,
			tostring( cullingDb ) )
	end
end

-- Oz asset id (32-char hex) -> local (int32) assetId via wfindex, or nil.
local function resolveLocalId( self, ozAssetId )
	if self._wfindexDb == nil then return nil end
	local ok, rows = pcall( function()
		return self._wfindexDb:gatherArray(
			'SELECT docId FROM assets WHERE assetId = ?', ozAssetId )
	end )
	if not ok then
		logger:errorf( 'clip: wfindex lookup failed for %s: %s',
			tostring( ozAssetId ), tostring( rows ) )
		return nil
	end
	if rows and rows[ 1 ] ~= nil then return rows[ 1 ] end
	return nil
end

-- Single-id lookup: the fallback path for an id outside a prior batchGet
-- (e.g. an image leaf inside `ref`, rather than one of the queried imageIds).
function defaultImageEmbeddingProviderMethods:get( ozAssetId )
	ensureDbs( self )

	local localId = resolveLocalId( self, ozAssetId )
	if localId == nil or self._cullingDb == nil then return nil end

	local ok, rows = pcall( function()
		return self._cullingDb:gatherArray(
			'SELECT data FROM SimilarityEmbeddings WHERE localAssetId = ?',
			localId )
	end )
	if not ok or not rows or rows[ 1 ] == nil then return nil end

	-- A spot check on the first element is enough (the whole vector comes
	-- from one msgpack blob): a corrupt row that unpacks into a table of
	-- non-numbers would otherwise flow into cosineSimilarity and throw,
	-- rather than degrading to a null score.
	local okUnpack, vec = pcall( WFMsgPack.unpack, rows[ 1 ] )
	if okUnpack and type( vec ) == 'table' and type( vec[ 1 ] ) == 'number' then
		return vec
	end
	return nil
end

-- SQLite's bound-variable limit (SQLITE_MAX_VARIABLE_NUMBER) defaults as low
-- as 999 on some builds; stay well under that per IN(...) query.
local SQL_IN_CHUNK_SIZE = 500

-- Exposed on the module (like siblingPathsFor / openReadOnlyRetrying) since
-- WFDslOzScoreBridge chunks its own IN(...) queries the same way.
function WFDslOzClipBridge.chunked( list, size )
	local chunks = {}
	for i = 1, #list, size do
		local c = {}
		for j = i, math.min( i + size - 1, #list ) do
			c[ #c + 1 ] = list[ j ]
		end
		chunks[ #chunks + 1 ] = c
	end
	return chunks
end

function WFDslOzClipBridge.placeholdersFor( n )
	local parts = {}
	for i = 1, n do parts[ i ] = '?' end
	return table.concat( parts, ', ' )
end

-- Batch lookup: resolves every id in ozAssetIds via two IN(...) queries
-- (chunked per SQL_IN_CHUNK_SIZE) instead of two prepared-statement round
-- trips per id -- a 1000-asset corpus otherwise costs ~2000 statement
-- executions. Returns a map of ozAssetId -> embedding for every id that has
-- one (misses are simply absent from the returned map).
function defaultImageEmbeddingProviderMethods:batchGet( ozAssetIds )
	ensureDbs( self )

	-- Pass 1: batch-resolve local ids via the wfindex.
	local localIdByOzId = {}
	if self._wfindexDb ~= nil then
		for _, ids in ipairs( WFDslOzClipBridge.chunked( ozAssetIds, SQL_IN_CHUNK_SIZE ) ) do
			local ok, rows = pcall( function()
				return self._wfindexDb:gatherArrayOfArray(
					'SELECT assetId, docId FROM assets WHERE assetId IN ('
							.. WFDslOzClipBridge.placeholdersFor( #ids ) .. ')',
					unpack( ids ) )
			end )
			if ok and rows then
				for _, row in ipairs( rows ) do
					localIdByOzId[ row[ 1 ] ] = row[ 2 ]
				end
			else
				logger:errorf( 'clip: batch wfindex lookup failed: %s',
					tostring( rows ) )
			end
		end
	end

	-- Pass 2: batch-fetch embeddings for every resolved local id.
	local embByLocalId = {}
	local localIds = {}
	for _, localId in pairs( localIdByOzId ) do
		localIds[ #localIds + 1 ] = localId
	end
	if #localIds > 0 and self._cullingDb ~= nil then
		for _, ids in ipairs( WFDslOzClipBridge.chunked( localIds, SQL_IN_CHUNK_SIZE ) ) do
			local ok, rows = pcall( function()
				return self._cullingDb:gatherArrayOfArray(
					'SELECT localAssetId, data FROM SimilarityEmbeddings '
							.. 'WHERE localAssetId IN ('
							.. WFDslOzClipBridge.placeholdersFor( #ids ) .. ')',
					unpack( ids ) )
			end )
			if ok and rows then
				for _, row in ipairs( rows ) do
					local okUnpack, vec = pcall( WFMsgPack.unpack, row[ 2 ] )
					if okUnpack and type( vec ) == 'table'
							and type( vec[ 1 ] ) == 'number' then
						embByLocalId[ row[ 1 ] ] = vec
					end
				end
			else
				logger:errorf( 'clip: batch culling-score lookup failed: %s',
					tostring( rows ) )
			end
		end
	end

	local embByOzId = {}
	for _, ozAssetId in ipairs( ozAssetIds ) do
		local localId = localIdByOzId[ ozAssetId ]
		local emb = localId ~= nil and embByLocalId[ localId ] or nil
		if emb ~= nil then embByOzId[ ozAssetId ] = emb end
	end
	return embByOzId
end

function defaultImageEmbeddingProviderMethods:close()
	if self._wfindexDb then
		pcall( function() self._wfindexDb:close() end )
		self._wfindexDb = nil
	end
	if self._cullingDb then
		pcall( function() self._cullingDb:close() end )
		self._cullingDb = nil
	end
end

local function newDefaultImageEmbeddingProvider( catalog )
	return setmetatable( {
		_catalog   = catalog,
		_opened    = false,
		_wfindexDb = nil,
		_cullingDb = nil,
	}, defaultImageEmbeddingProviderMethods )
end


--============================================================================--
-- Default text-embedding provider.
--
-- The only other piece of this file with LrD-specific knowledge. Contract
-- (matches what WFDslOzClipBridge.new's opts.textEmbeddingProvider must
-- implement): a plain function( text ) -> vector | nil.
--============================================================================--


-- AgImageIO is required lazily, once per provider instance, so a host
-- without the binding degrades to nil rather than crashing.
local function newDefaultTextEmbeddingProvider()
	local agImageIO
	local tried = false

	return function( text )
		if not tried then
			tried = true
			local ok, mod = pcall( require, 'AgImageIO' )
			if ok then agImageIO = mod end
		end

		if agImageIO ~= nil and agImageIO.getTextEmbeddings ~= nil then
			local ok, vec = pcall( agImageIO.getTextEmbeddings, text )
			if ok and type( vec ) == 'table' and type( vec[ 1 ] ) == 'number' then
				return vec
			end
		end
		return nil
	end
end


--============================================================================--
-- Bridge object
--============================================================================--


local bridgeMethods = {}
bridgeMethods.__index = bridgeMethods


-- Cached image embedding (number array) for an Oz asset id, or nil when the
-- asset has no current-version embedding.
local function imageEmbedding( self, ozAssetId )
	local cache = self._imageCache
	if cache[ ozAssetId ] ~= nil then
		local v = cache[ ozAssetId ]
		if v == false then return nil end    -- cached miss
		return v
	end

	local emb = self._imageEmbeddingProvider:get( ozAssetId )

	cache[ ozAssetId ] = emb ~= nil and emb or false
	return emb
end

-- Batch pre-fetch: populates self._imageCache for every not-yet-cached id in
-- ozAssetIds via a single provider:batchGet call (including the 'false'
-- miss sentinel), so the per-id lookups in clip() below become pure cache
-- hits.
local function batchPrefetchImageEmbeddings( self, ozAssetIds )
	local cache = self._imageCache
	local uncached, seen = {}, {}
	for _, ozAssetId in ipairs( ozAssetIds ) do
		if cache[ ozAssetId ] == nil and not seen[ ozAssetId ] then
			seen[ ozAssetId ] = true
			uncached[ #uncached + 1 ] = ozAssetId
		end
	end
	if #uncached == 0 then return end

	local embByOzId = self._imageEmbeddingProvider:batchGet( uncached )

	for _, ozAssetId in ipairs( uncached ) do
		local emb = embByOzId[ ozAssetId ]
		cache[ ozAssetId ] = emb ~= nil and emb or false
	end
end

-- Cached MobileClip TEXT embedding via the text-embedding provider.
-- Text->embedding is deterministic, so caching is both correct and free of
-- staleness.
local function textEmbedding( self, text )
	local cache = self._textCache
	if cache[ text ] ~= nil then
		local v = cache[ text ]
		if v == false then return nil end    -- cached miss
		return v
	end

	local emb = self._textEmbeddingProvider( text )

	cache[ text ] = emb ~= nil and emb or false
	return emb
end

-- Embed one ref leaf: a lowercase 32-hex asset id uses the image tower;
-- every other string uses the text tower. Objects are unembeddable. A text
-- prompt that happens to be exactly 32 lowercase-hex characters is
-- indistinguishable from an asset id by this heuristic and is classified as
-- one; log which branch was taken at debug level so that misclassification is
-- diagnosable rather than silently scoring null.
local function leafEmbedding( self, leaf )
	if type( leaf ) ~= 'string' then return nil end
	if #leaf == 32 and leaf:match( '^[0-9a-f]+$' ) then
		logger:debugf( 'clip: leaf %s classified as an asset id (image tower)', leaf )
		return imageEmbedding( self, leaf )
	end
	logger:debugf( 'clip: leaf %s classified as text (text tower)', leaf )
	return textEmbedding( self, leaf )
end

-- Reduce ref to ONE query vector: the centroid of its embedded leaves, each
-- L2-normalized first so a text leaf (norm ~27) can't swamp an image leaf
-- (norm ~1.2). nil if no leaf could be embedded.
local function refEmbedding( self, ref )
	local leaves
	if type( ref ) == 'table' and ref[ 1 ] ~= nil then
		leaves = ref
	else
		leaves = { ref }
	end

	local vecs = {}
	for _, leaf in ipairs( leaves ) do
		local emb = leafEmbedding( self, leaf )
		if emb ~= nil then
			local ok, normalized = pcall( WFVectorUtils.normalizeVector, emb )
			if ok then
				vecs[ #vecs + 1 ] = normalized
			else
				logger:errorf( 'clip: normalizeVector failed for a ref leaf: %s',
					tostring( normalized ) )
			end
		end
	end

	if #vecs == 0 then return nil end
	if #vecs == 1 then return vecs[ 1 ] end
	return centroid( vecs )
end

-- The capability contract. Returns one aligned score per id: a number, or the
-- rapidjson null sentinel when the image (or the whole ref) has no embedding.
function bridgeMethods:clip( imageIds, ref )
	batchPrefetchImageEmbeddings( self, imageIds )
	local refCentroid = refEmbedding( self, ref )
	local scores = {}
	for i = 1, #imageIds do
		local emb = imageEmbedding( self, imageIds[ i ] )
		if emb == nil or refCentroid == nil then
			scores[ i ] = rapidjson.null
		else
			local ok, score = pcall(
				WFVectorUtils.cosineSimilarity, emb, refCentroid )
			if ok then
				scores[ i ] = score
			else
				logger:errorf( 'clip: cosineSimilarity failed for %s: %s',
					tostring( imageIds[ i ] ), tostring( score ) )
				scores[ i ] = rapidjson.null
			end
		end
	end
	return scores
end

function bridgeMethods:close()
	-- Duck-typed: the default provider always has one (its open db handles
	-- need it); an injected provider's own close() -- if it declares one --
	-- is called the same way. An injected provider with no close() is left
	-- alone, matching how WFDslOzWFRuntime never closes an external
	-- opts.mlBridge/opts.dbFixture either -- the supplier owns that lifecycle.
	local provider = self._imageEmbeddingProvider
	if provider and provider.close then
		pcall( function() provider:close() end )
	end
	-- Unbounded otherwise: _imageCache scales as numAssets * embeddingDim
	-- over the bridge's lifetime.
	self._imageCache = {}
	self._textCache = {}
end


--============================================================================--
-- Construction
--============================================================================--


-- catalog - a WFCatalog (supplies docStore():path() for locating the read-only
--           wfindex + cullingScores.db). Only consulted by the default
--           imageEmbeddingProvider; still required even if both providers
--           below are overridden, so the bridge always has a stable identity
--           to log against.
-- opts (optional):
--     imageEmbeddingProvider - object with get(ozAssetId) / batchGet(ozAssetIds)
--         methods (see the default provider above for the exact contract),
--         replacing the built-in cullingScores.db / wfindex lookup.
--     textEmbeddingProvider - function( text ) -> vector | nil, replacing the
--         built-in AgImageIO.getTextEmbeddings lookup.
function WFDslOzClipBridge.new( catalog, opts )
	assert( catalog ~= nil, 'WFDslOzClipBridge.new: catalog required' )
	opts = opts or {}

	return setmetatable( {
		_imageEmbeddingProvider =
			opts.imageEmbeddingProvider or newDefaultImageEmbeddingProvider( catalog ),
		_textEmbeddingProvider =
			opts.textEmbeddingProvider or newDefaultTextEmbeddingProvider(),
		_imageCache = {},
		_textCache  = {},
	}, bridgeMethods )
end


--============================================================================--

return WFDslOzClipBridge
