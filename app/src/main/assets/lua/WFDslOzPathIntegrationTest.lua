--[[----------------------------------------------------------------------------

WFDslOzPathIntegrationTest.lua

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


-- Real WFCatalog integration tests for DSLOzPath. Mirrors
-- WFDslOzIntegrationTest's QL coverage: each test runs a path-style
-- DSL script against an in-memory WFCatalog produced by
-- WFCatMockCatalog.createFakeWFCatalog and verifies the catalog
-- state by reading docStore / indexStore back.


local WFRxTestCase = require 'WFRxTestCase'

local WFCatMockCatalog    = require 'WFCatMockCatalog'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local WFCatAlbums         = require 'WFCatAlbums'

local WFDslOzPath       = require 'WFDslOzPath'
local WFDslOzWFResolver = require 'WFDslOzWFResolver'
local WFDslOzWFRuntime  = require 'WFDslOzWFRuntime'

local Rx                     = require 'Rx'
local WFSQLiteDatabase       = require 'WFSQLiteDatabase'
local WFSQLiteDatabaseSchema = require 'WFSQLiteDatabaseSchema'

local WFDslOzResolverRouter = require 'WFDslOzResolverRouter'
local LightKitGuardrail     = require 'LightKitGuardrail'


--============================================================================--

local WFDslOzPathIntegrationTest = {}


local function newRig( rxTest )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local resolver = WFDslOzWFResolver.new( wfCatalog,
		{ quiesceForReads = true } )
	return wfCatalog, resolver
end

local function runScript( rxTest, resolver, script )
	return rxTest:getFirstValue( WFDslOzPath.run( script, resolver ) )
end

local function getDoc( rxTest, wfCatalog, docId )
	return rxTest:getFirstValue(
		wfCatalog:docStore():docValue( docId ):take( 1 ) )
end

local function querySql( rxTest, wfCatalog, sql, ... )
	local args = { sql = sql, quiesceUntilUpToDate = true }
	for i = 1, select( '#', ... ) do
		args[ i ] = select( i, ... )
	end
	return rxTest:getFirstValue(
		wfCatalog:indexStore():query( args ):take( 1 ) )
end

-- Synchronously drain an observable. Returns (value, errMsg). Used for
-- operations expected to fail so the error can be asserted on rather than
-- rethrowing.
local function pull( obs )
	local got, errMsg
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end )
	return got, errMsg
end

-- Drain an observable whose failure arrives asynchronously (e.g. after a
-- docStore round trip, which a bare subscribe would miss). getFirstValue
-- pumps the message queue; the :catch turns the async error into a value so
-- the pump terminates. Returns the captured error message (or nil).
local function expectAsyncError( rxTest, obs )
	local errMsg
	rxTest:getFirstValue(
		obs:catch( function( e )
			errMsg = e
			return Rx.Observable.just( 'caught' )
		end ) )
	return errMsg
end

-- Build a resolver router backed by the real WFCatalog resolver and the
-- real LightKitGuardrail approval callback. Mirrors the production
-- wiring in WFAgentHttpHandlers / NmbRootModel.
local function newGuardedRouter( wfCatalog )
	return WFDslOzResolverRouter.newWithCore( wfCatalog, {
		quiesceForReads  = true,
		approvalCallback = LightKitGuardrail.makeApprovalCallback( wfCatalog ),
	} )
end


--============================================================================--
-- Tests at parity with WFDslOzIntegrationTest (QL)
--============================================================================--


function WFDslOzPathIntegrationTest.rxTestCreateAndDeleteAlbum( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local created = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Path Test Album" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local newId = created.id
	assert( type( newId ) == 'string' )

	local doc = getDoc( rxTest, wfCatalog, newId )
	assert( doc.name == 'Path Test Album' )
	assert( doc.subtype == 'collection' )

	runScript( rxTest, resolver, string.format(
		'%q > $w1\nnull > catalog.albums.$w1', newId ) )

	local docAfter = getDoc( rxTest, wfCatalog, newId )
	assert( docAfter == nil or docAfter._deleted )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestRenameAlbum( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local created = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Original Path Name" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = created.id

	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		{ payload: { name: "Renamed via Path" } } > catalog.albums.$w1
	]], albumId ) )

	local doc = getDoc( rxTest, wfCatalog, albumId )
	assert( doc.name == 'Renamed via Path' )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestAddAndRemoveAssets( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Path Bucket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	-- Add three assets via path syntax: one statement per asset id.
	-- (Multi-id broadcast in path syntax would require the array form,
	-- which we don't yet auto-translate; plain single-id form per asset
	-- is the simplest portable shape.)
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	local addedRows = querySql( rxTest, wfCatalog,
		[[SELECT assetId FROM album_asset_v2 WHERE albumId = ?]],
		albumId )
	assert( #addedRows == 3 )

	-- Remove the middle asset via path delete.
	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		null > catalog.albums.$anchor.assets.$r2
	]], albumId, assetIds[ 2 ] ) )

	local afterRows = querySql( rxTest, wfCatalog,
		[[SELECT assetId FROM album_asset_v2 WHERE albumId = ?]],
		albumId )
	assert( #afterRows == 2 )
	for _, row in ipairs( afterRows ) do
		assert( row[ 1 ] ~= assetIds[ 2 ] )
	end

end

--------------------------------------------------------------------------------

-- albumAsset (junction) payload write. The scalar-tail form
-- 'put ...assets.$r2.payload.order 99' is parser-normalised to { order = 99 }
-- and routed to the albumAsset update path; the object form
-- 'put ...assets.$r2.payload { order: N }' must reach the same place.
function WFDslOzPathIntegrationTest.rxTestSetAlbumAssetPayloadOrder( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )
	local assetId = assetIds[ 1 ]

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Path Order Bucket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		{} > catalog.albums.$anchor.assets.$r2
	]], albumId, assetId ) )

	local function orderOnJunction()
		local aaDocIds = rxTest:getFirstValue(
			WFCatAlbums.getAlbumAssetIdFromAlbumIdAssetId(
				wfCatalog, albumId, { assetId } ) )
		assert( #aaDocIds == 1, 'expected one album_asset doc' )
		return getDoc( rxTest, wfCatalog, aaDocIds[ 1 ] ).order
	end

	-- Scalar-tail form.
	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		99 > catalog.albums.$anchor.assets.$r2.payload.order
	]], albumId, assetId ) )
	assert( orderOnJunction() == 99,
		'scalar-tail: expected order 99, got ' .. tostring( orderOnJunction() ) )

	-- Object-body form must route to the same write path.
	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		{ order: 42 } > catalog.albums.$anchor.assets.$r2.payload
	]], albumId, assetId ) )
	assert( orderOnJunction() == 42,
		'object form: expected order 42, got ' .. tostring( orderOnJunction() ) )

	-- Junction read-shaping: a no-projection '.assets' read returns the
	-- canonical { id, asset, payload } form, so '.asset.id' and
	-- '.payload.order' are navigable off each row (not flat index columns).
	local rows = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets
	]], albumId ) )
	assert( type( rows ) == 'table' and #rows == 1,
		'expected one album_asset row, got ' .. tostring( rows and #rows ) )
	assert( rows[ 1 ].asset and rows[ 1 ].asset.id == assetId,
		'expected asset.id ' .. assetId .. ', got '
				.. tostring( rows[ 1 ].asset and rows[ 1 ].asset.id ) )
	assert( rows[ 1 ].payload and rows[ 1 ].payload.order == 42,
		'expected payload.order 42, got '
				.. tostring( rows[ 1 ].payload and rows[ 1 ].payload.order ) )

	-- 'map .asset.id' projects the underlying asset ids off the junction.
	local mappedIds = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.asset.id
	]], albumId ) )
	assert( type( mappedIds ) == 'table' and mappedIds[ 1 ] == assetId,
		'expected mapped asset id ' .. assetId .. ', got '
				.. tostring( mappedIds and mappedIds[ 1 ] ) )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestMapTupleProjectionIsRemoved( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	for _, name in ipairs( { 'Tup A', 'Tup B' } ) do
		runScript( rxTest, resolver, string.format( [[
			{
				subtype: "collection",
				payload: { name: %q }
			} > catalog.albums.uuid
		]], name ) )
	end

	-- Tuple-shaped map body ('map [ a, b ]' as the whole per-element output
	-- shape) was removed in DSL V2 (design decision 1,
	-- DSL_V2_MIGRATION_PLAN.md Milestone 1 Step 1.3). By the time this script
	-- parses, the bare `map` statement itself is already rejected (Milestone
	-- 7.1) before its body shape is ever inspected, so the surfaced error is
	-- the generic bare-map-removed migration message, not a tuple-specific
	-- one. Surfaced through the run() Observable's error channel.
	local _, errMsg = pull( WFDslOzPath.run( [[
		catalog.albums
		map [.id, .subtype]
	]], resolver ) )
	assert( errMsg ~= nil, 'expected a parse error, got a value instead' )
	assert( string.find( errMsg, '`map` is no longer a statement', 1, true ),
		'expected a bare-map-removed rejection, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestMapObjectProjection( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	for _, name in ipairs( { 'Obj A', 'Obj B' } ) do
		runScript( rxTest, resolver, string.format( [[
			{
				subtype: "collection",
				payload: { name: %q }
			} > catalog.albums.uuid
		]], name ) )
	end

	-- Object shape is the sole replacement for the removed tuple map body:
	-- each row -> { id, subtype }.
	local rows = runScript( rxTest, resolver, [[
		catalog.albums.{ id: @.id, subtype: @.subtype }
	]] )
	assert( type( rows ) == 'table' and #rows == 2,
		'expected 2 records, got ' .. tostring( rows and #rows ) )
	for _, row in ipairs( rows ) do
		assert( type( row ) == 'table', 'each row should be a record' )
		assert( type( row.id ) == 'string',
			'row.id should be the id string' )
		assert( row.subtype == 'collection',
			'row.subtype should be the subtype, got ' .. tostring( row.subtype ) )
	end

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestMapBareIdentifierProjection( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Bare Map" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	-- Bare-identifier projection (no leading dot): a trailing `.asset.id`
	-- projects the member ids, like the old `map asset.id` / `map .asset.id`.
	local ids = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.asset.id
	]], album.id ) )
	assert( type( ids ) == 'table' and #ids == 3,
		'expected 3 asset ids from ".asset.id" projection, got '
				.. tostring( ids and #ids ) )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestCreateAlbumByExplicitId( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	local hexId = '032cc030aeea4389aee0d4943a2fcac4'
	-- Create-by-explicit-id: the 'subtype' field signals create even though
	-- the id is an explicit literal (not the 'uuid' builtin).
	runScript( rxTest, resolver, string.format( [[
		{
			subtype: "collection",
			payload: { name: "Hex Album" }
		} > catalog.albums.%s
	]], hexId ) )

	-- Read it back by the same id - it must exist (previously this whole
	-- form was misrouted to an update and threw AlbumDoesNotExist).
	local album = runScript( rxTest, resolver, string.format(
		'catalog.albums.%s', hexId ) )
	assert( type( album ) == 'table',
		'expected the created album, got ' .. type( album ) )
	assert( album.id == hexId,
		'expected id ' .. hexId .. ', got ' .. tostring( album.id ) )
	assert( album.payload and album.payload.name == 'Hex Album',
		'expected name "Hex Album"' )

end

--------------------------------------------------------------------------------

-- Regression: a collection_set (folder) create must honor the client-supplied
-- id. writeAlbumsCreate called createFolder with createAlbum's argument order,
-- but createFolder has no optHidden parameter, so newId was misrouted into
-- optManifestSourceId, optDocId came back nil, and the folder was created with
-- a server-generated id instead of the requested one. Before the fix this
-- read-back by the requested id would not find the folder.
function WFDslOzPathIntegrationTest.rxTestCreateFolderByExplicitId( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	local hexId = '0d5f2c9b6a1e4f7c8b3d2e1a0c9f8e7d'
	runScript( rxTest, resolver, string.format( [[
		{
			subtype: "collection_set",
			payload: { name: "Hex Folder" }
		} > catalog.albums.%s
	]], hexId ) )

	local folder = runScript( rxTest, resolver, string.format(
		'catalog.albums.%s', hexId ) )
	assert( type( folder ) == 'table',
		'expected the created folder, got ' .. type( folder ) )
	assert( folder.id == hexId,
		'expected folder id ' .. hexId .. ', got ' .. tostring( folder.id ) )
	assert( folder.subtype == 'collection_set',
		'expected subtype collection_set, got ' .. tostring( folder.subtype ) )
	assert( folder.payload and folder.payload.name == 'Hex Folder',
		'expected name "Hex Folder"' )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestSiblingLookupDotBracket( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )
	for i, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $w1
			{ rating: %d } > catalog.assets.$w1
		]], assetId, i + 2 ) )  -- ratings 3, 4
	end

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Dot Bracket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	-- Dot-bracket sibling lookup ('.(@.asset.id)') with a tail projection.
	local rows = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.{ id: @.asset.id, rating: catalog.assets.(@.asset.id).rating }
	]], album.id ) )
	assert( type( rows ) == 'table' and #rows == 2,
		'expected 2 rows, got ' .. tostring( rows and #rows ) )
	local got = {}
	for _, r in ipairs( rows ) do got[ r.id ] = r.rating end
	assert( got[ assetIds[ 1 ] ] == 3,
		'expected rating 3, got ' .. tostring( got[ assetIds[ 1 ] ] ) )
	assert( got[ assetIds[ 2 ] ] == 4,
		'expected rating 4, got ' .. tostring( got[ assetIds[ 2 ] ] ) )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestSiblingLookupNoTailWholeDoc( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "No Tail Lookup" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	-- A no-tail sibling lookup returns the WHOLE looked-up asset doc.
	local docs = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.{ x: catalog.assets.(@.asset.id) }.x
	]], album.id ) )
	assert( type( docs ) == 'table' and #docs == 2,
		'expected 2 looked-up asset docs, got ' .. tostring( docs and #docs ) )
	local seen = {}
	for _, d in ipairs( docs ) do
		assert( type( d ) == 'table' and d.id ~= nil,
			'each result should be a whole asset doc with an id' )
		seen[ d.id ] = true
	end
	assert( seen[ assetIds[ 1 ] ] and seen[ assetIds[ 2 ] ],
		'expected both asset ids among the looked-up docs' )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestArrayBroadcastRead( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	-- LrPath dot + array-literal broadcast: read two of the three assets by
	-- id. The read broadcasts over the array (cond_pk value_array) and stays
	-- an array (no scalar unbox, no not-found).
	local r = runScript( rxTest, resolver, string.format(
		'catalog.assets.[%q, %q]', assetIds[ 1 ], assetIds[ 3 ] ) )

	assert( type( r ) == 'table' and #r == 2,
		'expected 2 assets from array broadcast, got ' .. tostring( r and #r ) )
	local ids = {}
	for _, d in ipairs( r ) do ids[ d.id ] = true end
	assert( ids[ assetIds[ 1 ] ] and ids[ assetIds[ 3 ] ],
		'expected the two requested asset ids in the broadcast result' )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestSetAssetRating( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )
	local assetId = assetIds[ 1 ]

	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		{ rating: 4 } > catalog.assets.$w1
	]], assetId ) )

	local indexRows = querySql( rxTest, wfCatalog,
		[[SELECT rating FROM assets WHERE assetId = ?]],
		assetId )
	local indexRating = indexRows[ 1 ] and indexRows[ 1 ][ 1 ]
	assert( indexRating == 4,
		'expected rating 4, got ' .. tostring( indexRating ) )

end

--------------------------------------------------------------------------------

-- Path-distinctive: a multi-statement filter chain reading back from
-- an album, exercising the operator_stmt path.
function WFDslOzPathIntegrationTest.rxTestFilterChainReadAfterWrite( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "PathReadFlow" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	-- Read all asset ids in the album using the path-style projection
	-- '.assetId' (single-segment tail).
	local list = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.assetId
	]], albumId ) )

	assert( type( list ) == 'table' )
	assert( #list == 3 )

end

--------------------------------------------------------------------------------

-- The colleague's filter shape running against a real WFCatalog: walk
-- the album's assets, then use a sibling-table lookup on
-- catalog.assets.(@.asset.id).rating to filter by per-asset rating, then
-- project to .asset.id. The junction row's underlying asset id lives at
-- .asset.id (canonical shape). Proves the .(@.expr) form (DSLOzQL Section 11.1)
-- drives the real resolver's batched bulkDocValue / index path correctly,
-- not just a MockResolver fixture.
function WFDslOzPathIntegrationTest.rxTestSiblingLookupFilterByRating( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- Insert 4 assets, then assign ratings via DSL: 5, 1, 4, 0.
	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 4 ) )
	local ratings = { 5, 1, 4, 0 }
	for i, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $w1
			{ rating: %d } > catalog.assets.$w1
		]], assetId, ratings[ i ] ) )
	end

	-- Album with all four assets attached.
	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Sibling Lookup Test" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	-- Diagnostic: confirm upstream nav returns a 4-row array of
	-- junction records with .asset.id accessible.
	local upstream = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets
	]], album.id ) )
	assert( type( upstream ) == 'table',
		'upstream catalog.albums.$1.assets should return a table, got '
				.. type( upstream ) )
	assert( #upstream == 4,
		'expected 4 upstream rows, got ' .. tostring( #upstream ) )
	assert( type( upstream[ 1 ] ) == 'table'
			and upstream[ 1 ].asset ~= nil
			and upstream[ 1 ].asset.id ~= nil,
		'expected upstream row to have .asset.id, got '
				.. tostring( upstream[ 1 ] and upstream[ 1 ].asset
					and upstream[ 1 ].asset.id ) )

	-- Filter the album-asset rows by sibling-lookup against the
	-- assets root, then project to the asset id. Expect the ids of the
	-- two assets we rated >= 4 (positions 1 and 3 in our insert order).
	local kept = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets?(catalog.assets.(@.asset.id).rating ge 4).asset.id
	]], album.id ) )

	assert( type( kept ) == 'table',
		'expected an array result from "map .assetId", got '
				.. type( kept ) .. ' (value: '
				.. tostring( kept ) .. ')' )
	assert( #kept == 2,
		'expected 2 surviving asset ids (rating >= 4), got '
				.. tostring( #kept ) )
	-- The result ordering follows the album's asset order, which
	-- matches insert order. So kept[1] must be assetIds[1] (rating 5)
	-- and kept[2] must be assetIds[3] (rating 4).
	assert( kept[ 1 ] == assetIds[ 1 ] or kept[ 1 ] == assetIds[ 3 ],
		'first kept id should be one of the rating-5 / rating-4 assets' )
	assert( kept[ 2 ] == assetIds[ 1 ] or kept[ 2 ] == assetIds[ 3 ],
		'second kept id should be one of the rating-5 / rating-4 assets' )
	assert( kept[ 1 ] ~= kept[ 2 ],
		'distinct ids expected' )

end

--------------------------------------------------------------------------------

-- Object-literal map body composing a current-element field with a
-- sibling-lookup value (DSLOzQL Section 11.1's spec example, against the real
-- catalog). Each row is shaped as { assetId, rating } where rating is
-- joined in via the prefetch query.
function WFDslOzPathIntegrationTest.rxTestSiblingLookupInsideMapObjectLiteral( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )
	local ratings = { 3, 5 }
	for i, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $w1
			{ rating: %d } > catalog.assets.$w1
		]], assetId, ratings[ i ] ) )
	end

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Object Literal Test" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	local rows = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.{ id: @.asset.id,
			rating: catalog.assets.(@.asset.id).rating }
	]], album.id ) )

	assert( type( rows ) == 'table' )
	assert( #rows == 2 )
	-- Build a quick id -> rating map so we don't depend on order.
	local got = {}
	for _, r in ipairs( rows ) do got[ r.id ] = r.rating end
	assert( got[ assetIds[ 1 ] ] == 3,
		'expected rating 3 for first asset, got '
				.. tostring( got[ assetIds[ 1 ] ] ) )
	assert( got[ assetIds[ 2 ] ] == 5,
		'expected rating 5 for second asset, got '
				.. tostring( got[ assetIds[ 2 ] ] ) )

end


--============================================================================--
-- 2026-05-14-DSLOzAST.md Scripts 1-4: behavioural coverage
--
-- Each test mirrors the "Test setup" and "Observed result" sections of the
-- corresponding script in 2026-05-14-DSLOzAST.md. Scripts 5-14 already have
-- direct counterparts elsewhere in this file; Scripts 15-16 are documented
-- as parser-only coverage in the doc.
--============================================================================--


-- Script 1: catalog.albums.$1.assets.asset / filter .rating >= 4 / map .id
function WFDslOzPathIntegrationTest.rxTestDocScript01_HighRatedAssetIds( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- Three assets seeded; ratings will be set via DSL below.
	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	-- Asset 1 -> 5, asset 2 -> 4, asset 3 left unrated (0).
	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		{ rating: 5 } > catalog.assets.$w1
	]], assetIds[ 1 ] ) )
	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		{ rating: 4 } > catalog.assets.$w1
	]], assetIds[ 2 ] ) )

	-- Album with all three assets attached.
	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{ subtype: "collection", payload: { name: "Rated" } } > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], album.id, assetId ) )
	end

	-- The script under test.
	local list = runScript( rxTest, resolver, string.format( [[
		%q > $alb
		catalog.albums.$alb.assets.asset?(@.payload.rating ge 4).id
	]], album.id ) )

	assert( type( list ) == 'table',
		'expected array result, got ' .. type( list ) )
	assert( #list == 2,
		'expected 2 ids (assets rated >= 4), got ' .. tostring( #list ) )
	-- Order follows the junction insert order: asset 1 (rating 5) before
	-- asset 2 (rating 4). Asset 3 (rating 0) is filtered out.
	local got = {}
	for _, id in ipairs( list ) do got[ id ] = true end
	assert( got[ assetIds[ 1 ] ],
		'expected rating-5 asset id in result' )
	assert( got[ assetIds[ 2 ] ],
		'expected rating-4 asset id in result' )
	assert( not got[ assetIds[ 3 ] ],
		'unrated asset id should not appear in result' )

end

--------------------------------------------------------------------------------

-- Script 2: catalog.albums / filter subtype = "collection" / map .id
function WFDslOzPathIntegrationTest.rxTestDocScript02_CollectionSubtypeAlbums( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	-- Three albums: two 'collection', one 'collection_set'.
	local colA = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{ subtype: "collection", payload: { name: "ColA" } } > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local colB = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{ subtype: "collection", payload: { name: "ColB" } } > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	runScript( rxTest, resolver, [[
		{ subtype: "collection_set", payload: { name: "SetC" } } > catalog.albums.uuid
	]] )

	local list = runScript( rxTest, resolver, [[
		catalog.albums?(subtype eq "collection").id
	]] )

	assert( type( list ) == 'table' )
	assert( #list == 2,
		'expected 2 collection albums, got ' .. tostring( #list ) )
	local got = {}
	for _, id in ipairs( list ) do got[ id ] = true end
	assert( got[ colA.id ], 'expected ColA id in result' )
	assert( got[ colB.id ], 'expected ColB id in result' )

end

--------------------------------------------------------------------------------

-- Script 3: catalog.assets / filter captureDate != undefined and rating = 0 / map .id
function WFDslOzPathIntegrationTest.rxTestDocScript03_UnratedAssetsWithCaptureDate( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- WFCatAssetTestUtils.insertAssets populates captureDate on all of
	-- them by default. Asset 1 will be rated; assets 2 and 3 stay at 0.
	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		{ rating: 3 } > catalog.assets.$w1
	]], assetIds[ 1 ] ) )

	local list = runScript( rxTest, resolver, [[
		catalog.assets?(payload.captureDate ne null and payload.rating eq 0).id
	]] )

	assert( type( list ) == 'table' )
	assert( #list == 2,
		'expected 2 unrated assets, got ' .. tostring( #list ) )
	local got = {}
	for _, id in ipairs( list ) do got[ id ] = true end
	assert( not got[ assetIds[ 1 ] ],
		'rated asset should not appear in result' )
	assert( got[ assetIds[ 2 ] ] and got[ assetIds[ 3 ] ],
		'expected both unrated asset ids in result' )

end

--------------------------------------------------------------------------------

-- Script 4: catalog.albums / filter subtype = "collection_set" / map { id, name, subtype }
function WFDslOzPathIntegrationTest.rxTestDocScript04_AlbumSummaryRecords( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	local created = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "Summary Set" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )

	local list = runScript( rxTest, resolver, [[
		catalog.albums?(subtype eq "collection_set").{ id: @.id, name: @.payload.name, subtype: @.subtype }
	]] )

	assert( type( list ) == 'table' )
	assert( #list == 1,
		'expected 1 record, got ' .. tostring( #list ) )
	local rec = list[ 1 ]
	assert( type( rec ) == 'table',
		'expected record object, got ' .. type( rec ) )
	assert( rec.id == created.id,
		'expected id ' .. created.id .. ', got ' .. tostring( rec.id ) )
	assert( rec.name == 'Summary Set',
		'expected name "Summary Set", got ' .. tostring( rec.name ) )
	assert( rec.subtype == 'collection_set',
		'expected subtype "collection_set", got ' .. tostring( rec.subtype ) )

end


--============================================================================--
-- db statement: real SQLite execution
--============================================================================--


-- Seeds an in-memory SQLite database with a 'scores' table, then runs a
-- 'db' DSL statement with a register-bound threshold parameter and verifies
-- the filtered result set comes back as $1.
function WFDslOzPathIntegrationTest.rxTestDbSelectAgainstRealSqlite( rxTest )

	rxTest:setTimeLimit( 30 )

	local schema = WFSQLiteDatabaseSchema( '1.0' )
	schema:addTable( [[
		CREATE TABLE scores ( assetId TEXT PRIMARY KEY, score REAL )
	]] )
	local db = WFSQLiteDatabase( ':memory:', schema )

	db:exec( [[INSERT INTO scores VALUES ( 'a1', 0.9 )]] )
	db:exec( [[INSERT INTO scores VALUES ( 'a2', 0.4 )]] )
	db:exec( [[INSERT INTO scores VALUES ( 'a3', 0.8 )]] )

	local fixture = {
		exec = function( _, sql, params )
			local rows = db:gatherArrayOfArray( sql, unpack( params ) )
			return Rx.Observable.just( rows )
		end,
	}

	local _, resolver = newRig( rxTest )

	local result = rxTest:getFirstValue( WFDslOzPath.run( [[
		0.7 > $thr
		sql`SELECT assetId FROM scores WHERE score > $thr ORDER BY score DESC`
	]], resolver, { dbFixture = fixture } ) )

	db:close()

	assert( type( result ) == 'table',
		'expected table from db SELECT, got ' .. type( result ) )
	assert( #result == 2,
		'expected 2 rows with score > 0.7, got ' .. tostring( #result ) )
	assert( result[ 1 ][ 1 ] == 'a1',
		'expected a1 first (score 0.9), got ' .. tostring( result[ 1 ][ 1 ] ) )
	assert( result[ 2 ][ 1 ] == 'a3',
		'expected a3 second (score 0.8), got ' .. tostring( result[ 2 ][ 1 ] ) )

end


-- Full pipeline: WF reads and puts interleaved with a scratch-db lookup.
--
-- Scenario: an agent has a scratch database of pre-computed AI scores. The
-- script rates a catalog asset via a WF put, reads it back to confirm the
-- write landed, then fetches the AI score from the scratch db to verify
-- both the WF and db legs produced the right results.
--
-- Register layout:
--   $1 - intermediate / final db result
--   $r2 - stable asset id (captured before put overwrites $1)
--   $r3 - catalog doc read back after the put
function WFDslOzPathIntegrationTest.rxTestDbWithCatalogReadsAndPuts( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )
	local assetId = assetIds[ 1 ]

	local schema = WFSQLiteDatabaseSchema( '1.0' )
	schema:addTable( [[
		CREATE TABLE ai_scores ( assetId TEXT PRIMARY KEY, score REAL )
	]] )
	local db = WFSQLiteDatabase( ':memory:', schema )
	db:exec( string.format( [[INSERT INTO ai_scores VALUES ( %q, 0.85 )]], assetId ) )
	db:exec( [[INSERT INTO ai_scores VALUES ( 'unrelated-asset', 0.12 )]] )

	local fixture = {
		exec = function( _, sql, params )
			return Rx.Observable.just(
				db:gatherArrayOfArray( sql, unpack( params ) ) )
		end,
	}

	local result = rxTest:getFirstValue( WFDslOzPath.run(
		string.format( [[
			%q > $r2
			{ rating: 4 } > catalog.assets.$r2
			catalog.assets.$r2 > $r3
			sql`SELECT score FROM ai_scores WHERE assetId = $r2`
		]], assetId ),
		resolver,
		{ dbFixture = fixture } ) )

	db:close()

	assert( type( result ) == 'table',
		'expected table from db SELECT, got ' .. type( result ) )
	assert( #result == 1,
		'expected 1 score row, got ' .. tostring( #result ) )
	assert( result[ 1 ][ 1 ] == 0.85,
		'expected score 0.85, got ' .. tostring( result[ 1 ][ 1 ] ) )

	local indexRows = querySql( rxTest, wfCatalog,
		[[SELECT rating FROM assets WHERE assetId = ?]], assetId )
	assert( indexRows[ 1 ] and indexRows[ 1 ][ 1 ] == 4,
		'expected rating 4 in WF index, got '
				.. tostring( indexRows[ 1 ] and indexRows[ 1 ][ 1 ] ) )

end


--============================================================================--
-- WFDslOzWFRuntime: wired runtime smoke test
--============================================================================--


-- Verifies that WFDslOzWFRuntime.new auto-wires both the WFDslOzWFResolver
-- and an empty scratch database without the caller constructing either.
--
-- (a) WF leg: a put against the auto-wired resolver sets the asset rating
--     and the change lands in the index.
-- (b) Scratch db leg: 'db' statements create a table, insert the asset id,
--     and select it back -- all against the auto-provisioned in-memory db.
--
-- Register layout:
--   $1 - bare-literal asset id, then the final SELECT result
--   $r2 - stable asset id (captured before the put clobbers $1)
function WFDslOzPathIntegrationTest.rxTestExecuteScript( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )
	local assetId = assetIds[ 1 ]

	local runtime = WFDslOzWFRuntime.new( wfCatalog )

	local result = rxTest:getFirstValue( runtime:execute(
		string.format( [[
			%q > $r2
			{ rating: 3 } > catalog.assets.$r2
			sql`CREATE TABLE rated (assetId TEXT)`
			sql`INSERT INTO rated VALUES ($r2)`
			sql`SELECT assetId FROM rated`
		]], assetId ) ) )

	runtime:close()

	assert( type( result ) == 'table',
		'expected table from scratch db SELECT, got ' .. type( result ) )
	assert( #result == 1,
		'expected 1 row from scratch db, got ' .. tostring( #result ) )
	assert( result[ 1 ] == assetId,
		'expected assetId in scratch row, got '
				.. tostring( result[ 1 ] ) )

	local indexRows = querySql( rxTest, wfCatalog,
		[[SELECT rating FROM assets WHERE assetId = ?]], assetId )
	assert( indexRows[ 1 ] and indexRows[ 1 ][ 1 ] == 3,
		'expected rating 3 in WF index, got '
				.. tostring( indexRows[ 1 ] and indexRows[ 1 ][ 1 ] ) )

end


--============================================================================--
-- LightKitGuardrail: end-to-end integration with real DSL evaluation
--
-- These tests verify that the guardrail approval callback is correctly
-- threaded through WFDslOzResolverRouter.newWithCore and enforced when DSL
-- scripts run against a live WFCatalog. Coverage:
--   * put inside the sandbox folder is approved; catalog state changes
--   * put with no parent (outside workspace) is denied
--   * categorical rejection: assets and versions writes are always blocked
--   * delete inside sandbox is approved; the doc disappears
--   * delete of the sandbox root itself is denied
--============================================================================--


-- Create the '00 Lightroom Assistant Scratch Folder' sandbox folder via the
-- unguarded resolver so the guardrail's ensureLoaded sees it on the first
-- guarded write.
function WFDslOzPathIntegrationTest.rxTestGuardrailAllowsPutInsideSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	local child = runScript( rxTest, guardedRouter, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "AI Picks", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )

	assert( type( child.id ) == 'string',
		'expected album id from guarded create, got ' .. type( child.id ) )
	local doc = getDoc( rxTest, wfCatalog, child.id )
	assert( doc ~= nil and doc.name == 'AI Picks',
		'expected "AI Picks" doc in catalog after guarded create' )

end

--------------------------------------------------------------------------------

-- No parent specified -> outside any sandbox -> must be denied.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksPutNoParent( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local guardedRouter = newGuardedRouter( wfCatalog )

	-- The guardrail calls ensureLoaded (real catalog I/O) before deciding,
	-- so we convert the error to a value via :catch so rxTest:getFirstValue
	-- pumps the message queue and we capture the error without pcall.
	local errMsg
	rxTest:getFirstValue(
		WFDslOzPath.run( [[
			{
				subtype: "collection",
				payload: { name: "Top Level" }
			} > catalog.albums.uuid
		]], guardedRouter )
			:catch( function( e )
				errMsg = e
				return Rx.Observable.just( 'caught' )
			end ) )

	assert( errMsg ~= nil,
		'expected guardrail to block put with no parent' )
	assert(
		string.find( tostring( errMsg ), 'workspace', 1, true ) ~= nil
			or string.find( tostring( errMsg ), 'inside', 1, true ) ~= nil,
		'expected error to mention workspace/inside, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

-- Writes to catalog.assets are categorically rejected regardless of the
-- target asset id or the body contents.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksAssetsWrite( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local guardedRouter = newGuardedRouter( wfCatalog )

	local _, errMsg = pull( WFDslOzPath.run( [[
		"fake-asset-id" > $w1
		{ rating: 5 } > catalog.assets.$w1
	]], guardedRouter ) )

	assert( errMsg ~= nil,
		'expected guardrail to block put catalog.assets' )
	assert(
		string.find( tostring( errMsg ), 'metadata', 1, true ) ~= nil
			or string.find( tostring( errMsg ), 'asset', 1, true ) ~= nil,
		'expected error to mention metadata or asset, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

-- Writes to catalog.versions are categorically rejected.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksVersionsWrite( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local guardedRouter = newGuardedRouter( wfCatalog )

	local _, errMsg = pull( WFDslOzPath.run( [[
		"fake-version-id" > $w1
		{ payload: { name: "v1" } } > catalog.versions.$w1
	]], guardedRouter ) )

	assert( errMsg ~= nil,
		'expected guardrail to block put catalog.versions' )

end

--------------------------------------------------------------------------------

-- Create a child album inside the sandbox, then delete it. Both operations
-- must be approved by the guardrail and the catalog state must reflect the
-- deletion.
function WFDslOzPathIntegrationTest.rxTestGuardrailAllowsDeleteInsideSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	local child = runScript( rxTest, guardedRouter, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Temp", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )
	local childId = child.id

	-- Delete must be approved because childId is inside the sandbox.
	runScript( rxTest, guardedRouter,
		string.format( '%q > $w1\nnull > catalog.albums.$w1', childId ) )

	local doc = getDoc( rxTest, wfCatalog, childId )
	assert( doc == nil or doc._deleted,
		'expected album doc to be deleted after guarded delete' )

end

--------------------------------------------------------------------------------

-- Deleting the sandbox root itself must always be denied.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksDeleteSandboxRoot( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	-- ensureLoaded involves a real index query; convert the error to a value
	-- via :catch so rxTest:getFirstValue pumps the queue properly.
	local errMsg
	rxTest:getFirstValue(
		WFDslOzPath.run(
			string.format( '%q > $w1\nnull > catalog.albums.$w1', sandboxId ),
			guardedRouter )
				:catch( function( e )
					errMsg = e
					return Rx.Observable.just( 'caught' )
				end ) )

	assert( errMsg ~= nil,
		'expected guardrail to block deletion of the sandbox root' )
	assert(
		string.find( tostring( errMsg ), 'workspace', 1, true ) ~= nil
			or string.find( tostring( errMsg ), 'folder', 1, true ) ~= nil,
		'expected error to mention workspace or folder, got: ' .. tostring( errMsg ) )

end


--------------------------------------------------------------------------------

-- Reparenting an album to another album also inside the sandbox must be
-- approved; only the new parent being outside the sandbox is blocked.
function WFDslOzPathIntegrationTest.rxTestGuardrailAllowsReparentInsideSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- Create the sandbox and a sub-folder inside it via the unguarded resolver
	-- so the guardrail finds them in the index when it first loads.
	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local subFolder = runScript( rxTest, resolver, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "Sub", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )
	local subFolderId = subFolder.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	local album = runScript( rxTest, guardedRouter, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Photos", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )
	local albumId = album.id

	-- Reparent to the sub-folder; both are inside the sandbox, so the
	-- guardrail must approve.
	runScript( rxTest, guardedRouter, string.format( [[
		%q > $w1
		{ payload: { parent: { id: %q } } } > catalog.albums.$w1
	]], albumId, subFolderId ) )

	local rows = querySql( rxTest, wfCatalog,
		'SELECT parentId FROM albums WHERE albumId = ?', albumId )
	assert(
		rows[ 1 ] and rows[ 1 ][ 1 ] == subFolderId,
		'expected album to be reparented to the sub-folder inside the sandbox' )

end

--------------------------------------------------------------------------------

-- Reparenting an album from inside the sandbox to a folder that lives
-- outside the sandbox must be denied.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksReparentOutOfSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	-- Create a folder outside the sandbox to serve as the reparent target.
	local outside = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "Outside" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local outsideId = outside.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	local album = runScript( rxTest, guardedRouter, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Photos", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )
	local albumId = album.id

	-- Attempt to reparent the album out of the sandbox; ensureLoaded involves
	-- a real index query so the error arrives via the observable chain --
	-- use :catch to capture it.
	local errMsg
	rxTest:getFirstValue(
		WFDslOzPath.run(
			string.format( [[
				%q > $w1
				{ payload: { parent: { id: %q } } } > catalog.albums.$w1
			]], albumId, outsideId ),
			guardedRouter )
				:catch( function( e )
					errMsg = e
					return Rx.Observable.just( 'caught' )
				end ) )

	assert( errMsg ~= nil,
		'expected guardrail to block reparenting album out of the sandbox' )
	assert(
		string.find( tostring( errMsg ), 'move', 1, true ) ~= nil
			or string.find( tostring( errMsg ), 'workspace', 1, true ) ~= nil,
		'expected error to mention move or workspace, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

-- Renaming (updating) an album that lives outside the sandbox must be denied.
function WFDslOzPathIntegrationTest.rxTestGuardrailBlocksUpdateOutsideSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- Create sandbox and a separate root-level album that is outside it.
	runScript( rxTest, resolver, [[
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.uuid
	]] )

	local outside = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "User Album" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local outsideId = outside.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	-- Attempt to rename the outside album; the guardrail must deny because
	-- outsideId does not reach the sandbox root.
	local errMsg
	rxTest:getFirstValue(
		WFDslOzPath.run(
			string.format( [[
				%q > $w1
				{ payload: { name: "Renamed" } } > catalog.albums.$w1
			]], outsideId ),
			guardedRouter )
				:catch( function( e )
					errMsg = e
					return Rx.Observable.just( 'caught' )
				end ) )

	assert( errMsg ~= nil,
		'expected guardrail to block update of album outside the sandbox' )
	assert(
		string.find( tostring( errMsg ), 'workspace', 1, true ) ~= nil
			or string.find( tostring( errMsg ), 'inside', 1, true ) ~= nil,
		'expected error to mention workspace or inside, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

-- Renaming (updating) an album inside the sandbox must be approved.
function WFDslOzPathIntegrationTest.rxTestGuardrailAllowsUpdateInsideSandbox( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	local album = runScript( rxTest, guardedRouter, string.format( [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Original", parent: { id: %q } }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]], sandboxId ) )
	local albumId = album.id

	-- Rename the album; it's inside the sandbox so the guardrail must approve.
	runScript( rxTest, guardedRouter,
		string.format( [[
			%q > $w1
			{ payload: { name: "Renamed" } } > catalog.albums.$w1
		]], albumId ) )

	local rows = querySql( rxTest, wfCatalog,
		'SELECT name FROM albums WHERE albumId = ?', albumId )
	assert(
		rows[ 1 ] and rows[ 1 ][ 1 ] == 'Renamed',
		'expected album name to be updated inside the sandbox' )

end

--------------------------------------------------------------------------------

-- Regression: a folder hierarchy created in a SINGLE guarded script -- a
-- parent folder under the sandbox, then a child folder under the parent's
-- captured id ($r2.id) -- must be approved. This failed when collection_set
-- creates did not honor the client id: the guardrail recorded the requested
-- uuid in parentById, but the folder was created under a different
-- (server-generated) id, so the child's reachesRoot($r2.id) found nothing and
-- the child was denied.
function WFDslOzPathIntegrationTest.rxTestGuardrailAllowsNestedFolderCreateInOneScript( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	-- Create the sandbox via the unguarded resolver so ensureLoaded finds it.
	local sandbox = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "00 Lightroom Assistant Scratch Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local sandboxId = sandbox.id

	local guardedRouter = newGuardedRouter( wfCatalog )

	-- One script: parent folder under the sandbox, then child folder under the
	-- parent's captured id. The trailing read returns a value so the run emits.
	runScript( rxTest, guardedRouter, string.format( [[
		uuid > $trips
		{
		subtype: "collection_set",
		payload: { name: "Trips", parent: { id: %q } }
		} > catalog.albums.($trips)
		uuid > $y2022
		{
		subtype: "collection_set",
		payload: { name: "2022", parent: { id: $trips } }
		} > catalog.albums.($y2022)
		catalog.albums.$y2022
	]], sandboxId ) )

	-- Both folders exist and "2022" is parented under "Trips".
	local rows = querySql( rxTest, wfCatalog,
		[[SELECT albumId, name, parentId FROM albums
			WHERE name = 'Trips' OR name = '2022']] )
	local byName = {}
	for _, row in ipairs( rows ) do
		byName[ row[ 2 ] ] = { id = row[ 1 ], parentId = row[ 3 ] }
	end
	assert( byName[ 'Trips' ], 'expected the "Trips" folder to be created' )
	assert( byName[ '2022' ], 'expected the "2022" folder to be created' )
	assert( byName[ '2022' ].parentId == byName[ 'Trips' ].id,
		'expected "2022" to be parented under "Trips", got parentId '
				.. tostring( byName[ '2022' ].parentId ) )

end


--============================================================================--
-- WFResolver write patches: per-asset order zip (#4c), broadcast delete
-- completion (#9), filename zip (#4a), nested-PK rejection (#4b).
--============================================================================--


function WFDslOzPathIntegrationTest.rxTestAlbumAssetOrderZipsPerAsset( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Order Zip Bucket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	-- Object-value zip: '{ order: $r3 }' over the asset array $r2 assigns each
	-- asset its OWN order ($r2[k] <-> $r3[k]) -- not the same order broadcast,
	-- and not the wrong member from a batched-resolve row order.
	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		[%q, %q, %q] > $r2
		["c", "a", "b"] > $r3
		{ order: $r3 } > catalog.albums.$anchor.assets.$r2.payload
	]], albumId, assetIds[ 1 ], assetIds[ 2 ], assetIds[ 3 ] ) )

	local function orderFor( assetId )
		local aaDocIds = rxTest:getFirstValue(
			WFCatAlbums.getAlbumAssetIdFromAlbumIdAssetId(
				wfCatalog, albumId, { assetId } ) )
		assert( #aaDocIds == 1, 'expected one album_asset doc' )
		return getDoc( rxTest, wfCatalog, aaDocIds[ 1 ] ).order
	end

	assert( orderFor( assetIds[ 1 ] ) == 'c',
		'asset 1 order, got ' .. tostring( orderFor( assetIds[ 1 ] ) ) )
	assert( orderFor( assetIds[ 2 ] ) == 'a',
		'asset 2 order, got ' .. tostring( orderFor( assetIds[ 2 ] ) ) )
	assert( orderFor( assetIds[ 3 ] ) == 'b',
		'asset 3 order, got ' .. tostring( orderFor( assetIds[ 3 ] ) ) )

end

--------------------------------------------------------------------------------

-- Parallel-payload array form: each body entry's order zips with its asset by
-- position ( $r2[ k ] <-> body[ k ].order ), the third accepted order shape
-- alongside scalar broadcast and object-value zip.
function WFDslOzPathIntegrationTest.rxTestAlbumAssetParallelPayloadZipsPerAsset( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Parallel Payload Bucket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		[%q, %q] > $r2
		[ { order: "x" }, { order: "y" } ] > catalog.albums.$anchor.assets.$r2.payload
	]], albumId, assetIds[ 1 ], assetIds[ 2 ] ) )

	local function orderFor( assetId )
		local aaDocIds = rxTest:getFirstValue(
			WFCatAlbums.getAlbumAssetIdFromAlbumIdAssetId(
				wfCatalog, albumId, { assetId } ) )
		assert( #aaDocIds == 1, 'expected one album_asset doc' )
		return getDoc( rxTest, wfCatalog, aaDocIds[ 1 ] ).order
	end

	assert( orderFor( assetIds[ 1 ] ) == 'x',
		'asset 1 order, got ' .. tostring( orderFor( assetIds[ 1 ] ) ) )
	assert( orderFor( assetIds[ 2 ] ) == 'y',
		'asset 2 order, got ' .. tostring( orderFor( assetIds[ 2 ] ) ) )

end

--------------------------------------------------------------------------------

-- Regression: a parallel payload whose first entry carries no 'order' yields a
-- nil order for asset 1. Previously the nil append was a no-op on the orders
-- vector while docIds still grew, desyncing the two so asset 2's order landed
-- on asset 1's junction (and asset 2 was cleared). A missing order must now be
-- rejected up front rather than silently misassigned.
function WFDslOzPathIntegrationTest.rxTestAlbumAssetMissingOrderRejected( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Order Hole Bucket" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	local _, errMsg = pull( WFDslOzPath.run( string.format( [[
		%q > $anchor
		[%q, %q] > $r2
		[ {}, { order: "a" } ] > catalog.albums.$anchor.assets.$r2.payload
	]], albumId, assetIds[ 1 ], assetIds[ 2 ] ), resolver ) )

	assert( errMsg ~= nil,
		'expected a missing junction order to be rejected' )
	assert( string.find( tostring( errMsg ), 'order', 1, true ) ~= nil,
		'expected error to mention order, got: ' .. tostring( errMsg ) )

	-- The orders that DID exist must not have leaked onto the wrong junction:
	-- neither asset should have been assigned 'a'.
	local function orderFor( assetId )
		local aaDocIds = rxTest:getFirstValue(
			WFCatAlbums.getAlbumAssetIdFromAlbumIdAssetId(
				wfCatalog, albumId, { assetId } ) )
		assert( #aaDocIds == 1, 'expected one album_asset doc' )
		return getDoc( rxTest, wfCatalog, aaDocIds[ 1 ] ).order
	end
	assert( orderFor( assetIds[ 1 ] ) ~= 'a',
		'asset 1 must not inherit asset 2 order after a rejected write' )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestBroadcastDeleteRemovesAllAlbums( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local ids = {}
	for _, name in ipairs( { 'Del A', 'Del B', 'Del C' } ) do
		local a = runScript( rxTest, resolver, string.format( [[
			uuid > $newAlbum
			{
				subtype: "collection",
				payload: { name: %q }
			} > catalog.albums.($newAlbum)
			catalog.albums.$newAlbum
		]], name ) )
		ids[ #ids + 1 ] = a.id
	end

	-- A broadcast delete over an array of ids must remove EVERY album. The
	-- per-id delete thunks emit nothing (the domain delete ends in takeLast 0),
	-- so without sequence's :defaultIfEmpty the chain would stop after the
	-- first and leave the rest behind.
	runScript( rxTest, resolver, string.format( [[
		[%q, %q, %q] > $w1
		null > catalog.albums.$w1
	]], ids[ 1 ], ids[ 2 ], ids[ 3 ] ) )

	for _, id in ipairs( ids ) do
		local doc = getDoc( rxTest, wfCatalog, id )
		assert( doc == nil or doc._deleted,
			'expected album ' .. id .. ' to be deleted' )
	end

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestAssetFilenameArrayZips( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 2 ) )

	-- An array filename zips 1:1 with the id list. Broadcasting the whole
	-- array into each id's string fileName would make the indexer call
	-- string.lower on a table and wedge the assets reindex.
	runScript( rxTest, resolver, string.format( [[
		[%q, %q] > $anchor
		["first.jpg", "second.jpg"] > $r2
		{ filename: $r2 } > catalog.assets.$anchor.payload
	]], assetIds[ 1 ], assetIds[ 2 ] ) )

	local name1 = runScript( rxTest, resolver, string.format(
		'%q > $a\ncatalog.assets.$a.payload.filename', assetIds[ 1 ] ) )
	local name2 = runScript( rxTest, resolver, string.format(
		'%q > $a\ncatalog.assets.$a.payload.filename', assetIds[ 2 ] ) )
	assert( name1 == 'first.jpg',
		'asset 1 filename, got ' .. tostring( name1 ) )
	assert( name2 == 'second.jpg',
		'asset 2 filename, got ' .. tostring( name2 ) )

end

--------------------------------------------------------------------------------

function WFDslOzPathIntegrationTest.rxTestNestedArrayPkKeyRejected( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	-- A primary-key key that is an array of arrays is rejected (section 4.1)
	-- rather than silently flattened into a mismatched parameter list.
	local got, errMsg
	local ok = pcall( function()
		got, errMsg = pull( WFDslOzPath.run( [=[
			[["a", "b"]] > $ids
			catalog.assets.$ids
		]=], resolver ) )
	end )
	assert( ( not ok ) or errMsg ~= nil,
		'expected a nested-array PK key to be rejected, got value: '
				.. tostring( got ) )

end


--============================================================================--
-- Resolver write/guard paths reached only through the real WFCatalog (the
-- scenario suite's MockResolver bypasses SQL and the domain APIs):
--   * collection_set asset read/write rejection (rejectCollectionSets)
--   * payload-field delete -- album and junction (writeAlbumsFieldDelete)
--   * setAssetSortOrder on create (writeAlbumsCreate)
--   * the assetId-vs-fullDocId WHERE swap on a junction read (navFilterKey)
--============================================================================--


-- A collection_set (folder) has no assets, so both reading its assets and
-- adding an asset to it must be rejected before touching album_asset_v2.
function WFDslOzPathIntegrationTest.rxTestCollectionSetRejectsAssetReadAndWrite( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )

	local folder = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection_set",
			payload: { name: "Folder" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local folderId = folder.id

	-- Read path: catalog.albums.$1.assets on a folder is rejected. The reject
	-- arrives after a docStore round trip, so capture it asynchronously.
	local readErr = expectAsyncError( rxTest, WFDslOzPath.run( string.format( [[
		%q > $alb
		catalog.albums.$alb.assets
	]], folderId ), resolver ) )
	assert( readErr ~= nil,
		'expected reading the assets of a collection_set to be rejected' )
	assert( string.find( tostring( readErr ), 'collection_set', 1, true ) ~= nil,
		'expected a collection_set error on read, got: ' .. tostring( readErr ) )

	-- Write path: adding an asset to a folder is rejected.
	local writeErr = expectAsyncError( rxTest, WFDslOzPath.run( string.format( [[
		%q > $anchor
		%q > $r2
		{} > catalog.albums.$anchor.assets.$r2
	]], folderId, assetIds[ 1 ] ), resolver ) )
	assert( writeErr ~= nil,
		'expected adding an asset to a collection_set to be rejected' )
	assert( string.find( tostring( writeErr ), 'collection_set', 1, true ) ~= nil,
		'expected a collection_set error on write, got: ' .. tostring( writeErr ) )

	-- The folder must remain assetless after the rejected write.
	local rows = querySql( rxTest, wfCatalog,
		[[SELECT assetId FROM album_asset_v2 WHERE albumId = ?]], folderId )
	assert( #rows == 0,
		'expected no album_asset rows on a folder, got ' .. tostring( #rows ) )

end

--------------------------------------------------------------------------------

-- 'put catalog.albums.uuid { payload: { assetSortOrder } }' must run the
-- create's setAssetSortOrder leg (whose internal takeLast(0) emits nothing,
-- guarded by :defaultIfEmpty) so the value lands on the new album.
function WFDslOzPathIntegrationTest.rxTestCreateAlbumWithAssetSortOrder( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Sorted Album", assetSortOrder: "customAsc" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	local doc = getDoc( rxTest, wfCatalog, albumId )
	assert( doc ~= nil and doc.assetSortOrder == 'customAsc',
		'expected assetSortOrder "customAsc" to persist on create, got '
				.. tostring( doc and doc.assetSortOrder ) )

end

--------------------------------------------------------------------------------

-- 'delete catalog.albums.$1.payload.assetSortOrder' clears the album field.
function WFDslOzPathIntegrationTest.rxTestDeleteAlbumAssetSortOrderField( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "To Clear", assetSortOrder: "ratingDesc" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id
	assert( getDoc( rxTest, wfCatalog, albumId ).assetSortOrder == 'ratingDesc',
		'precondition: assetSortOrder should be set before delete' )

	runScript( rxTest, resolver, string.format( [[
		%q > $w1
		null > catalog.albums.$w1.payload.assetSortOrder
	]], albumId ) )

	assert( getDoc( rxTest, wfCatalog, albumId ).assetSortOrder == nil,
		'expected assetSortOrder to be cleared after delete, got '
				.. tostring( getDoc( rxTest, wfCatalog, albumId ).assetSortOrder ) )

end

--------------------------------------------------------------------------------

-- 'delete catalog.albums.$1.assets.$r2.payload.order' clears the order on the
-- junction doc (the assetSortOrder field's junction sibling).
function WFDslOzPathIntegrationTest.rxTestDeleteJunctionOrderField( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 1 ) )
	local assetId = assetIds[ 1 ]

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Junction Clear" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id

	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		{} > catalog.albums.$anchor.assets.$r2
	]], albumId, assetId ) )
	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		99 > catalog.albums.$anchor.assets.$r2.payload.order
	]], albumId, assetId ) )

	-- Resolve the junction docId BEFORE the delete and read it back directly:
	-- getAlbumAssetIdFromAlbumIdAssetId no longer matches the membership once
	-- its order is cleared, so re-resolving after the delete would find nothing.
	local aaDocIds = rxTest:getFirstValue(
		WFCatAlbums.getAlbumAssetIdFromAlbumIdAssetId(
			wfCatalog, albumId, { assetId } ) )
	assert( #aaDocIds == 1, 'expected one album_asset doc' )
	local junctionDocId = aaDocIds[ 1 ]
	assert( getDoc( rxTest, wfCatalog, junctionDocId ).order == 99,
		'precondition: junction order should be 99 before delete' )

	runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		null > catalog.albums.$anchor.assets.$r2.payload.order
	]], albumId, assetId ) )

	local cleared = getDoc( rxTest, wfCatalog, junctionDocId )
	assert( cleared ~= nil,
		'expected the junction doc to still exist after clearing its order' )
	assert( cleared.order == nil,
		'expected junction order to be cleared after delete, got '
				.. tostring( cleared.order ) )

end

--------------------------------------------------------------------------------

-- A non-deletable album payload field hard-errors rather than silently
-- no-op'ing (writeAlbumsFieldDelete's reject branch).
function WFDslOzPathIntegrationTest.rxTestDeleteNonDeletableAlbumFieldRejected( rxTest )

	rxTest:setTimeLimit( 60 )
	local _, resolver = newRig( rxTest )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Keep My Name" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )

	local _, errMsg = pull( WFDslOzPath.run( string.format( [[
		%q > $w1
		null > catalog.albums.$w1.payload.name
	]], album.id ), resolver ) )
	assert( errMsg ~= nil,
		'expected deleting a non-deletable album field to be rejected' )
	assert( string.find( tostring( errMsg ), 'not deletable', 1, true ) ~= nil,
		'expected a "not deletable" error, got: ' .. tostring( errMsg ) )

end

--------------------------------------------------------------------------------

-- A single-asset junction read 'catalog.albums.$1.assets.$r2' must filter on
-- the asset id (navFilterKey swaps the WHERE column from the junction's
-- fullDocId to assetId), returning exactly the one junction row for that asset.
function WFDslOzPathIntegrationTest.rxTestJunctionReadFiltersByAssetId( rxTest )

	rxTest:setTimeLimit( 60 )
	local wfCatalog, resolver = newRig( rxTest )

	local assetIds = rxTest:getFirstValue(
		WFCatAssetTestUtils.insertAssets( rxTest, wfCatalog, 3 ) )

	local album = runScript( rxTest, resolver, [[
		uuid > $newAlbum
		{
			subtype: "collection",
			payload: { name: "Filter By Asset" }
		} > catalog.albums.($newAlbum)
		catalog.albums.$newAlbum
	]] )
	local albumId = album.id
	for _, assetId in ipairs( assetIds ) do
		runScript( rxTest, resolver, string.format( [[
			%q > $anchor
			%q > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]], albumId, assetId ) )
	end

	-- Read the junction for ONE specific asset (the middle one).
	local result = runScript( rxTest, resolver, string.format( [[
		%q > $anchor
		%q > $r2
		catalog.albums.$anchor.assets.$r2
	]], albumId, assetIds[ 2 ] ) )

	-- A single cond_pk may unbox to a record or stay a 1-element array.
	local rec = result
	if type( result ) == 'table' and result[ 1 ] ~= nil then
		assert( #result == 1,
			'expected exactly one junction row, got ' .. tostring( #result ) )
		rec = result[ 1 ]
	end
	assert( type( rec ) == 'table' and rec.asset and rec.asset.id == assetIds[ 2 ],
		'expected the junction row for asset 2, got '
				.. tostring( rec and rec.asset and rec.asset.id ) )

end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzPathIntegrationTest', WFDslOzPathIntegrationTest )
