--[[----------------------------------------------------------------------------

WFDslOzScoreBridge.lua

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


-- ML bridge backing the `score` operator (DSLScoreExt.md). The WF-coupled
-- companion to the WF-free interpreter: like WFDslOzClipBridge it reads
-- cullingScores.db and is constructed in the WF layer (WFDslOzWFRuntime), then
-- injected into the interpreter as an abstract capability (ctx.scoreBridge). The
-- interpreter only knows the `score( requests )` contract.
--
-- Contract:
--
--     bridge:score( requests ) -> array (aligned to requests) of
--         number | rapidjson.null       -- null == unscoreable, never a hole
--
--   where each request is { id = ozAssetId, model = <name>, params = <table?> }.
--
-- Models are REGISTERED here (a name -> how-to-compute table), never baked into
-- the language: to add a model, register it; the interpreter is model-agnostic.
-- Two families, both computed DYNAMICALLY on demand (caching is a private
-- detail, never precomputed):
--
--   - scalar models (aesthetic_overall, severe_blur, the cleanup detectors,
--     eye_sharpness) -- one cached column read from cullingScores.db, keyed by
--     localAssetId (Oz id -> localAssetId via the sibling '.wfindex', exactly
--     like WFDslOzClipBridge). Mirrors the wf reference `@lrsdk/mlscores`.
--   - the `clip` model -- delegated to a WFDslOzClipBridge (params.ref reduced
--     to a centroid), so score and clip share one embedding/text lifecycle.
--
-- `null` for an unscoreable request (no stored row, no embedding, or the
-- eye_sharpness -1 "no face" sentinel) -- never a silent 0. An UNKNOWN model is
-- a hard error that names what IS registered.


local rapidjson              = require 'rapidjson'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'
local WFDslOzClipBridge      = require 'WFDslOzClipBridge'
local WFLogger               = require 'WFLogger'

local logger = WFLogger 'WFDslOzScoreBridge'


local WFDslOzScoreBridge = {}


--============================================================================--
-- The registered scalar models: name -> { table, column, dropIfNegative? }.
--
-- This is the model registry (the SET of models lives here, not in the
-- language). Column names match `@lrsdk/mlscores` (CleanupScores columns are
-- snake_case; Aesthetics/CullingScore are camelCase). eye_sharpness carries a
-- -1 "no face" sentinel that maps to null.
--============================================================================--

local SCALAR_MODELS = {
	aesthetic_overall      = { tbl = 'Aesthetics',    col = 'overallScore' },
	severe_blur            = { tbl = 'CleanupScores', col = 'severe_blur_prob' },
	accidental_ground_shot = { tbl = 'CleanupScores', col = 'accidental_ground_shot_prob' },
	animal_visible         = { tbl = 'CleanupScores', col = 'animal_visible_prob' },
	human_visible          = { tbl = 'CleanupScores', col = 'human_visible_prob' },
	sky_visible            = { tbl = 'CleanupScores', col = 'sky_visible_prob' },
	cutoff_subject         = { tbl = 'CleanupScores', col = 'cutoff_subject_prob' },
	subject_obstruction    = { tbl = 'CleanupScores', col = 'subject_obstruction_prob' },
	unwanted_occlusion     = { tbl = 'CleanupScores', col = 'unwanted_occlusion_prob' },
	eye_sharpness          = { tbl = 'CullingScore',  col = 'eyeSharpnessScore',
	                           dropIfNegative = true },
}

-- Sorted registered model names (scalars + clip) for the unknown-model error.
local function registeredNames()
	local names = { 'clip' }
	for name in pairs( SCALAR_MODELS ) do names[ #names + 1 ] = name end
	table.sort( names )
	return names
end


--============================================================================--
-- Default scalar provider: the only piece that knows cullingScores.db / the
-- wfindex. Contract (matches opts.scalarProvider):
--     provider:batchRead( tbl, col, ozAssetIds ) -> { [ozAssetId] = number }
--         (misses simply absent from the returned map)
--     provider:close()   -- optional
--============================================================================--


-- TODO [sewillia 2026-08-06]: consolidate the culling-db plumbing this bridge
-- shares with WFDslOzClipBridge (PR #6261 review, tracked as a fast-follow):
--   * SQL_IN_CHUNK_SIZE below, plus chunked / placeholdersFor /
--     openReadOnlyRetrying / siblingPathsFor -- currently reused from
--     WFDslOzClipBridge's now-public API -- belong in a shared WFDslOzSqlUtils
--     (or WFSQLiteUtils) so ClipBridge stops growing an API for this bridge.
--   * ensureDbs / resolveLocalIds below near-clone WFDslOzClipBridge's; pull the
--     "open wfindex + cullingScores.db read-only, then batch-resolve
--     ozId -> localAssetId" flow into a shared factory
--     (openCatalogSqliteSiblings + resolveLocalIdsFor).
--   * score() batches scalars per MODEL; group by spec.tbl so models sharing a
--     table (e.g. multiple CleanupScores columns) issue one multi-column SELECT.
local SQL_IN_CHUNK_SIZE = 500

local scalarProviderMethods = {}
scalarProviderMethods.__index = scalarProviderMethods

-- Open the read-only handles lazily and defensively: a catalog without a
-- culling run (no cullingScores.db) or a missing wfindex must NOT break the
-- runtime -- every scalar then scores null.
local function ensureDbs( self )
	if self._opened then return end
	self._opened = true

	local ok, docStorePath = pcall( function()
		return self._catalog:docStore():path()
	end )
	if not ok or type( docStorePath ) ~= 'string' then
		logger:errorf( 'score: cannot resolve catalog docStore path: %s',
			tostring( docStorePath ) )
		return
	end

	-- Reuse the clip bridge's single source of truth for the sibling paths.
	local wfindexPath, cullingPath =
		WFDslOzClipBridge.siblingPathsFor( docStorePath )

	local schema = WFSQLiteDatabaseSchema( '1.0' )

	local okIndex, indexDb = WFDslOzClipBridge.openReadOnlyRetrying( wfindexPath, schema )
	if okIndex then
		self._wfindexDb = indexDb
	else
		logger:errorf( 'score: cannot open wfindex (%s): %s', wfindexPath,
			tostring( indexDb ) )
	end

	local okCulling, cullingDb = WFDslOzClipBridge.openReadOnlyRetrying( cullingPath, schema )
	if okCulling then
		self._cullingDb = cullingDb
	else
		logger:errorf( 'score: cannot open cullingScores.db (%s): %s', cullingPath,
			tostring( cullingDb ) )
	end
end

-- Batch Oz id -> localAssetId via the wfindex (misses absent). Cached on self
-- for the provider's lifetime: the mapping is a property of the catalog, not
-- the model, so a single score() call spanning N scalar models -- each with
-- its own batchRead -- must not re-run this same wfindex lookup once per
-- model for the same id set. 'false' marks a known miss (queried, no row) so
-- it isn't re-queried either.
local function resolveLocalIds( self, ozAssetIds )
	self._localIdCache = self._localIdCache or {}
	local cache = self._localIdCache
	local localIdByOzId = {}
	if self._wfindexDb == nil then return localIdByOzId end

	local uncached = {}
	for _, ozId in ipairs( ozAssetIds ) do
		local cached = cache[ ozId ]
		if cached == nil then
			uncached[ #uncached + 1 ] = ozId
		elseif cached ~= false then
			localIdByOzId[ ozId ] = cached
		end
	end

	for _, ids in ipairs( WFDslOzClipBridge.chunked( uncached, SQL_IN_CHUNK_SIZE ) ) do
		local ok, rows = pcall( function()
			return self._wfindexDb:gatherArrayOfArray(
				'SELECT assetId, docId FROM assets WHERE assetId IN ('
					.. WFDslOzClipBridge.placeholdersFor( #ids ) .. ')',
				unpack( ids ) )
		end )
		local found = {}
		if ok and rows then
			for _, row in ipairs( rows ) do
				found[ row[ 1 ] ] = true
				cache[ row[ 1 ] ] = row[ 2 ]
				localIdByOzId[ row[ 1 ] ] = row[ 2 ]
			end
		else
			logger:errorf( 'score: batch wfindex lookup failed: %s', tostring( rows ) )
		end
		for _, ozId in ipairs( ids ) do
			if not found[ ozId ] then cache[ ozId ] = false end
		end
	end
	return localIdByOzId
end

-- Read one column of one table for a set of Oz ids. Returns { [ozId] = number }
-- for every id that has a stored value; misses are simply absent.
function scalarProviderMethods:batchRead( tbl, col, ozAssetIds )
	-- tbl/col come only from the fixed SCALAR_MODELS table today (never user
	-- input), but this is a public method whose parameters aren't otherwise
	-- validated at that boundary -- guard against a future refactor
	-- interpolating an unvalidated identifier into the SQL text below.
	if not ( col:match( '^[%a_][%w_]*$' ) and tbl:match( '^[%a_][%w_]*$' ) ) then
		error( 'batchRead: invalid identifier ' .. tostring( col ) .. '/' .. tostring( tbl ) )
	end

	ensureDbs( self )
	local out = {}
	if self._cullingDb == nil then return out end

	local localIdByOzId = resolveLocalIds( self, ozAssetIds )
	local ozIdByLocalId, localIds = {}, {}
	for ozId, localId in pairs( localIdByOzId ) do
		ozIdByLocalId[ localId ] = ozId
		localIds[ #localIds + 1 ] = localId
	end
	if #localIds == 0 then return out end

	for _, ids in ipairs( WFDslOzClipBridge.chunked( localIds, SQL_IN_CHUNK_SIZE ) ) do
		local ok, rows = pcall( function()
			return self._cullingDb:gatherArrayOfArray(
				'SELECT localAssetId, ' .. col .. ' FROM ' .. tbl
					.. ' WHERE localAssetId IN ('
					.. WFDslOzClipBridge.placeholdersFor( #ids ) .. ')',
				unpack( ids ) )
		end )
		if ok and rows then
			for _, row in ipairs( rows ) do
				local ozId = ozIdByLocalId[ row[ 1 ] ]
				local val = row[ 2 ]
				if ozId ~= nil and type( val ) == 'number' then
					out[ ozId ] = val
				end
			end
		else
			logger:errorf( 'score: batch read %s.%s failed: %s', tbl, col,
				tostring( rows ) )
		end
	end
	return out
end

function scalarProviderMethods:close()
	if self._wfindexDb then
		pcall( function() self._wfindexDb:close() end )
		self._wfindexDb = nil
	end
	if self._cullingDb then
		pcall( function() self._cullingDb:close() end )
		self._cullingDb = nil
	end
end

local function newDefaultScalarProvider( catalog )
	return setmetatable( {
		_catalog   = catalog,
		_opened    = false,
		_wfindexDb = nil,
		_cullingDb = nil,
	}, scalarProviderMethods )
end


--============================================================================--
-- Bridge object
--============================================================================--


local bridgeMethods = {}
bridgeMethods.__index = bridgeMethods


-- Stable grouping key for a clip `ref` (string / array / object). Groups
-- requests that share a query so the query vector is embedded once.
local function refKey( ref )
	local ok, encoded = pcall( rapidjson.encode, ref )
	if ok and type( encoded ) == 'string' then return encoded end
	return tostring( ref )
end

-- Score the `clip`-model requests by delegating to the clip bridge, grouped by
-- ref. Writes aligned results (number | rapidjson.null) into `out` at the
-- requests' original indices.
local function scoreClipGroup( self, group, out )
	if self._clipBridge == nil then
		for _, idx in ipairs( group.idxs ) do out[ idx ] = rapidjson.null end
		return
	end
	-- Sub-group by ref so a shared query embeds once.
	local byRef = {}
	for j = 1, #group.idxs do
		local params = group.params[ j ]
		local ref = type( params ) == 'table' and params.ref or nil
		local key = refKey( ref )
		local sub = byRef[ key ]
		if sub == nil then
			sub = { ref = ref, idxs = {}, ids = {} }
			byRef[ key ] = sub
		end
		sub.idxs[ #sub.idxs + 1 ] = group.idxs[ j ]
		sub.ids[ #sub.ids + 1 ] = group.ids[ j ]
	end
	for _, sub in pairs( byRef ) do
		local scores = self._clipBridge:clip( sub.ids, sub.ref )
		for k = 1, #sub.idxs do
			out[ sub.idxs[ k ] ] = ( type( scores ) == 'table' and scores[ k ] )
				or rapidjson.null
		end
	end
end

-- Dedup ids within a model group before batchRead: a map that emits parallel
-- scoring rows can easily repeat the same (id, model) pair, which would
-- otherwise widen the SQL IN(...) chunk for no reason -- the result map
-- batchRead returns is keyed by id, so a duplicate look-up is free.
local function dedupIds( ids )
	local seen, out = {}, {}
	for _, id in ipairs( ids ) do
		if not seen[ id ] then
			seen[ id ] = true
			out[ #out + 1 ] = id
		end
	end
	return out
end

-- The capability contract. Returns one aligned score per request: a number, or
-- the rapidjson null sentinel when unscoreable.
function bridgeMethods:score( requests )
	local out = {}
	for i = 1, #requests do out[ i ] = rapidjson.null end

	-- Group by model so each model sees its whole batch (coalescing).
	local groups = {}
	for i = 1, #requests do
		local req = requests[ i ]
		local model = req.model
		local group = groups[ model ]
		if group == nil then
			group = { idxs = {}, ids = {}, params = {} }
			groups[ model ] = group
		end
		group.idxs[ #group.idxs + 1 ] = i
		group.ids[ #group.ids + 1 ] = req.id
		group.params[ #group.params + 1 ] = req.params
	end

	for model, group in pairs( groups ) do
		if model == 'clip' then
			scoreClipGroup( self, group, out )
		else
			local spec = SCALAR_MODELS[ model ]
			if spec == nil then
				error( "score: unknown model '" .. tostring( model )
					.. "' - not registered. Registered: "
					.. table.concat( registeredNames(), ', ' ) )
			end
			local vals = self._scalarProvider:batchRead(
				spec.tbl, spec.col, dedupIds( group.ids ) )
			for j = 1, #group.idxs do
				local v = vals[ group.ids[ j ] ]
				if v == nil then
					out[ group.idxs[ j ] ] = rapidjson.null
				elseif spec.dropIfNegative and v < 0 then
					-- eye_sharpness -1 == no face detected -> unscoreable, not 0.
					out[ group.idxs[ j ] ] = rapidjson.null
				else
					out[ group.idxs[ j ] ] = v
				end
			end
		end
	end

	return out
end

function bridgeMethods:close()
	local provider = self._scalarProvider
	if provider and provider.close then
		pcall( function() provider:close() end )
	end
	-- The clip bridge is owned by the runtime (shared with the `clip`
	-- capability), so it is NOT closed here.
end


--============================================================================--
-- Construction
--============================================================================--


-- catalog - a WFCatalog (supplies docStore():path() for the read-only wfindex +
--           cullingScores.db). Only consulted by the default scalarProvider.
-- opts (optional):
--     clipBridge     - a WFDslOzClipBridge (or any object with clip(ids, ref))
--                      backing the `clip` model. When absent, `clip` requests
--                      score all-null. Owned by the caller (not closed here).
--     scalarProvider - object with batchRead(tbl, col, ozAssetIds), replacing
--                      the built-in cullingScores.db / wfindex lookup.
function WFDslOzScoreBridge.new( catalog, opts )
	assert( catalog ~= nil, 'WFDslOzScoreBridge.new: catalog required' )
	opts = opts or {}
	return setmetatable( {
		_scalarProvider = opts.scalarProvider or newDefaultScalarProvider( catalog ),
		_clipBridge     = opts.clipBridge,
	}, bridgeMethods )
end


--============================================================================--

return WFDslOzScoreBridge
