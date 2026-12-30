--[[----------------------------------------------------------------------------

WFDslOzPathScenarioTest.lua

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


-- DSLOzPath scenario tests at parity with WFDslOzScenarioTest's QL
-- coverage. Each test pairs a small path-style DSL script with
-- assertions against the recorded WFCat* calls. Reuses the same fake
-- WF catalog + recording-API rig used in the QL scenario tests.


local Rx = require 'Rx'
local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzPath           = require 'WFDslOzPath'
local WFDslOzResolver       = require 'WFDslOzResolver'
local WFDslOzWFResolver     = require 'WFDslOzWFResolver'

local Observable = Rx.Observable
local MockResolver = WFDslOzResolver.MockResolver


--============================================================================--
-- Test rig (mirror of the QL scenario tests' rig)
--============================================================================--


local function makeFakeApi( fakeReturns )
	local calls = {}
	local stub = setmetatable( {}, {
		__index = function( _, name )
			return function( ... )
				calls[ #calls + 1 ] = { method = name, args = { ... } }
				if fakeReturns and fakeReturns[ name ] ~= nil then
					return Observable.just( fakeReturns[ name ] )
				end
				return Observable.just( nil )
			end
		end,
	} )
	return stub, calls
end

--------------------------------------------------------------------------------

local function makeFakeCatalog( docs )
	docs = docs or {}
	return {
		docStore = function() return {
			docValue = function( _, docId )
				return Observable.just( docs[ docId ] )
			end,
			bulkDocValue = function( _, docIds )
				local out = {}
				for i, id in ipairs( docIds ) do
					out[ i ] = docs[ id ]
				end
				return Observable.just( out )
			end,
		} end,
		indexStore = function() return {
			query = function() return Observable.just( {} ) end,
		} end,
	}
end

--------------------------------------------------------------------------------

local function makeRig( opts )
	opts = opts or {}
	local albumsApi, albumsCalls = makeFakeApi( opts.albumsReturns )
	local assetApi, assetCalls = makeFakeApi( opts.assetReturns )
	local versionsApi, versionsCalls = makeFakeApi( opts.versionsReturns )
	local catalog = makeFakeCatalog( opts.docs )
	local resolver = WFDslOzWFResolver.new( catalog, {
		albumsApi = albumsApi,
		assetApi = assetApi,
		versionsApi = versionsApi,
	} )
	return resolver, {
		albums = albumsCalls,
		assets = assetCalls,
		versions = versionsCalls,
	}
end

--------------------------------------------------------------------------------

local function run( script, resolver )
	local got, errMsg, done
	WFDslOzPath.run( script, resolver ):subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	assert( errMsg == nil,
		'script errored: ' .. tostring( errMsg ) )
	assert( done, 'script did not complete synchronously' )
	return got
end

--------------------------------------------------------------------------------

local function callTo( calls, methodName )
	for _, c in ipairs( calls ) do
		if c.method == methodName then return c.args end
	end
	error( 'no call recorded to method ' .. methodName )
end


--============================================================================--

local WFDslOzPathScenarioTest = {}


--============================================================================--
-- Direct mirrors of QL scenario tests, reshaped for path syntax
--============================================================================--


-- Scenario: rename + reparent in one shot.
function WFDslOzPathScenarioTest.rxTestRenameAndReparent()

	local script = [[
		"alb-1" > $anchor
		"new-parent-id" > $r2
		"Renamed Album" > $r3
		{ payload: { name: $r3, parent: { id: $r2 } } } > catalog.albums.$anchor
	]]

	local resolver, calls = makeRig{
		docs = {
			[ 'alb-1' ] = { _id = 'alb-1', name = 'Renamed Album' },
		},
	}
	local result = run( script, resolver )

	local renameArgs = callTo( calls.albums, 'renameAlbumOrFolder' )
	assert( renameArgs[ 2 ] == 'alb-1' )
	assert( renameArgs[ 3 ] == 'Renamed Album' )

	local reparentArgs = callTo( calls.albums, 'reparentAlbumOrFolder' )
	assert( reparentArgs[ 2 ] == 'alb-1' )
	assert( reparentArgs[ 3 ] == 'new-parent-id' )

	-- A catalog redirect consumes $1 and yields no value (DSL V2 S7.2).
	assert( result == nil )

end

--------------------------------------------------------------------------------

-- Scenario: relation-add + relation-remove via path syntax.
-- 'put catalog.albums.$1.assets.$r2 {}' = QL 'put albums[$1].assets += $2'.
function WFDslOzPathScenarioTest.rxTestAddThenRemoveAssets()

	local script = [[
		"album-x" > $anchor
		"a1" > $r2
		{} > catalog.albums.$anchor.assets.$r2
		null > catalog.albums.$anchor.assets.$r2
	]]

	local resolver, calls = makeRig{}
	run( script, resolver )

	local addArgs = callTo( calls.albums, 'addAssetsToAlbumWithOrder' )
	assert( addArgs[ 2 ] == 'album-x' )
	assert( addArgs[ 3 ][ 1 ] == 'a1' )

	local removeArgs = callTo( calls.albums, 'removeAssetsFromAlbum' )
	assert( removeArgs[ 2 ] == 'album-x' )
	assert( removeArgs[ 3 ][ 1 ] == 'a1' )

end

--------------------------------------------------------------------------------

-- Scenario: bulk-rate single asset.
function WFDslOzPathScenarioTest.rxTestBulkRateAsset()

	local script = [[
		"asset-1" > $w1
		{ rating: 5 } > catalog.assets.$w1
	]]

	local resolver, calls = makeRig{
		docs = { [ 'asset-1' ] = { _id = 'asset-1' } },
	}
	run( script, resolver )

	local args = callTo( calls.assets, 'setRatings' )
	assert( args[ 2 ][ 1 ] == 'asset-1' )
	assert( args[ 3 ] == 5 )

end

--------------------------------------------------------------------------------

-- Scenario: delete an album.
function WFDslOzPathScenarioTest.rxTestDeleteAlbum()

	local script = [[
		"album-x" > $w1
		null > catalog.albums.$w1
	]]

	local resolver, calls = makeRig{}
	local result = run( script, resolver )

	local args = callTo( calls.albums, 'deleteAlbumOrFolder' )
	assert( args[ 2 ] == 'album-x' )
	assert( result == nil )

end

--------------------------------------------------------------------------------

-- Scenario: rename a version.
function WFDslOzPathScenarioTest.rxTestRenameVersion()

	local script = [[
		"ver-1" > $ver
		"Wedding Edit v2" > $r2
		{ versionName: $r2 } > catalog.versions.$ver
	]]

	local resolver, calls = makeRig{
		docs = { [ 'ver-1' ] = { _id = 'ver-1' } },
	}
	run( script, resolver )

	local args = callTo( calls.versions, 'renameVersion' )
	assert( args[ 2 ] == 'ver-1' )
	assert( args[ 3 ] == 'Wedding Edit v2' )

end


--============================================================================--
-- Path-distinctive scenarios
--============================================================================--


-- Multi-statement filter chain - the LrPath idiom that drove this
-- whole front end. Each `filter` / `map` is a top-level operator_stmt.
function WFDslOzPathScenarioTest.rxTestMultiStatementFilterChain()

	local rows = {
		{
			asset = { id = 'a-keep-1', subtype = 'image' },
			payload = {
				[ 'X-semantics' ] = { caption = nil },
			},
		},
		{
			asset = { id = 'a-skip-section', subtype = 'layout_segment' },
			payload = {
				[ 'X-semantics' ] = { caption = nil },
			},
		},
		{
			asset = { id = 'a-skip-captioned', subtype = 'image' },
			payload = {
				[ 'X-semantics' ] = { caption = 'Already captioned' },
			},
		},
		{
			asset = { id = 'a-keep-2', subtype = 'video' },
			payload = {},
		},
	}
	local mock = MockResolver.new{
		onQuery = function() return rows end,
	}

	local result = run( [[
		"alb-1" > $alb
		catalog.albums.$alb.assets?(@.asset.subtype ne "layout_segment")?(@.payload.X-semantics.caption eq null).asset.id
	]], mock )

	assert( type( result ) == 'table' )
	assert( #result == 2 )
	assert( result[ 1 ] == 'a-keep-1' )
	assert( result[ 2 ] == 'a-keep-2' )

end

--------------------------------------------------------------------------------

-- Operator chain: count after filter.
function WFDslOzPathScenarioTest.rxTestCountAfterFilter()

	local rows = {
		{ id = 'a', score = 0.9 },
		{ id = 'b', score = 0.4 },
		{ id = 'c', score = 0.85 },
	}
	local mock = MockResolver.new{
		onQuery = function() return rows end,
	}

	local result = run( [[
		catalog.albums?(@.score ge 0.8)
		| count
	]], mock )

	assert( result == 2,
		'expected count of 2, got ' .. tostring( result ) )

end

--------------------------------------------------------------------------------

-- Inline expression: ($name.field) splices a register-projected value
-- into a path segment.
function WFDslOzPathScenarioTest.rxTestInlineExpressionInPath()

	local recordedSpec
	local mock = MockResolver.new{
		onQuery = function( spec )
			recordedSpec = spec
			-- Non-empty: a scalar-PK read that matches nothing now throws
			-- not-found; this test only checks the frozen filter shape.
			return { { _id = 'album-from-capture', id = 'album-from-capture' } }
		end,
	}

	-- Set $r3 to an album-shaped record, then use ($r3.id) in a path.
	run( [[
		{ id: "album-from-capture" } > $r3
		catalog.albums.($r3.id)
	]], mock )

	-- The frozen filter should have a value_string with the looked-up
	-- id from $r3.id.
	assert( recordedSpec.filter.type == 'cond_pk' )
	assert( recordedSpec.filter.ref.type == 'value_string' )
	assert( recordedSpec.filter.ref.value == 'album-from-capture' )

end

--------------------------------------------------------------------------------

-- Sibling-table lookup '.(@.expr)' (DSLOzQL Section 11.1) - the colleague's
-- script. The mock distinguishes the upstream album-asset query from
-- the prefetched sibling lookup against catalog.assets and returns
-- record-projected rows for the latter (id + __v with the score).
function WFDslOzPathScenarioTest.rxTestSiblingLookupFilterByScore()

	local upstream = {
		{ asset = { id = 'a-keep-1' } },
		{ asset = { id = 'a-skip-1' } },
		{ asset = { id = 'a-keep-2' } },
		{ asset = { id = 'a-skip-2' } },
	}
	local scoreByAsset = {
		[ 'a-keep-1' ] = 0.95,
		[ 'a-skip-1' ] = 0.50,
		[ 'a-keep-2' ] = 0.85,
		[ 'a-skip-2' ] = 0.20,
	}
	local mock = MockResolver.new{
		onQuery = function( spec )
			-- Upstream: catalog.albums.$1.assets - emit the rows.
			if spec.root == 'albums' and #spec.navs > 0
					and spec.navs[ #spec.navs ].name == 'assets' then
				return upstream
			end
			-- Prefetched sibling lookup: cond_in on assets root with a
			-- proj_record { id, __v } shape per makeLookupSpec.
			if spec.root == 'assets'
					and spec.filter
					and spec.filter.type == 'cond_in'
					and spec.projection
					and spec.projection.type == 'proj_record' then
				local out = {}
				for _, item in ipairs( spec.filter.values.items ) do
					local id = item.value
					out[ #out + 1 ] = { id = id, __v = scoreByAsset[ id ] }
				end
				return out
			end
			return {}
		end,
	}

	local result = run( [[
		"alb-1" > $alb
		catalog.albums.$alb.assets?(catalog.assets.(@.asset.id).payload.aesthetics.score gt 0.80).asset.id
	]], mock )

	assert( type( result ) == 'table', 'expected an array result' )
	assert( #result == 2,
		'expected 2 surviving ids, got ' .. tostring( #result ) )
	assert( result[ 1 ] == 'a-keep-1', 'first id should be a-keep-1' )
	assert( result[ 2 ] == 'a-keep-2', 'second id should be a-keep-2' )

end

--------------------------------------------------------------------------------

-- The DSLOzQL Section 11.1 example shape, in path syntax: per-row record
-- assembled from a current-element field plus a sibling-lookup value.
-- Proves the object_literal map body composes element_path and
-- sibling_lookup descriptors against the same prefetch.
function WFDslOzPathScenarioTest.rxTestSiblingLookupInsideMapObjectLiteral()

	local upstream = {
		{ asset = { id = 'a1' } },
		{ asset = { id = 'a2' } },
	}
	local scoreByAsset = {
		[ 'a1' ] = 0.91,
		[ 'a2' ] = 0.42,
	}
	local mock = MockResolver.new{
		onQuery = function( spec )
			if spec.root == 'albums' and spec.navs
					and spec.navs[ #spec.navs ]
					and spec.navs[ #spec.navs ].name == 'assets' then
				return upstream
			end
			if spec.root == 'assets'
					and spec.filter
					and spec.filter.type == 'cond_in'
					and spec.projection
					and spec.projection.type == 'proj_record' then
				local out = {}
				for _, item in ipairs( spec.filter.values.items ) do
					local id = item.value
					out[ #out + 1 ] = { id = id, __v = scoreByAsset[ id ] }
				end
				return out
			end
			return {}
		end,
	}

	local result = run( [[
		"alb-1" > $alb
		catalog.albums.$alb.assets.{ id: @.asset.id,
			score: catalog.assets.(@.asset.id).payload.aesthetics.score }
	]], mock )

	assert( type( result ) == 'table' )
	assert( #result == 2 )
	assert( result[ 1 ].id == 'a1' )
	assert( result[ 1 ].score == 0.91 )
	assert( result[ 2 ].id == 'a2' )
	assert( result[ 2 ].score == 0.42 )

end

--------------------------------------------------------------------------------

function WFDslOzPathScenarioTest.rxTestSiblingLookupPipelinesInMapAndFilter()

	local upstream = {
		{ id = 'parent-1', name = 'Has child', subtype = 'collection_set' },
		{ id = 'parent-2', name = 'Empty', subtype = 'collection_set' },
	}
	local childrenByAlbum = {
		[ 'parent-1' ] = { { id = 'child-1' } },
		[ 'parent-2' ] = {},
	}
	local mock = MockResolver.new{
		onQuery = function( spec )
			if spec.root == 'albums' and spec.filter
					and spec.filter.type == 'cond_pk'
					and spec.navs[ 1 ] and spec.navs[ 1 ].name == 'albums' then
				assert( spec.projection == nil )
				return childrenByAlbum[ spec.filter.ref.value ]
			end
			return upstream
		end,
	}

	local mapped = run( [[
		catalog.albums.{
			id: @.id,
			name: @.name,
			subtype: @.subtype,
			childCount: catalog.albums.(@.id).albums | count
		}
	]], mock )
	assert( mapped[ 1 ].childCount == 1 )
	assert( mapped[ 2 ].childCount == 0 )

	local filtered = run( [[
		catalog.albums?(catalog.albums.(@.id).albums | count gt 0).id
	]], mock )
	assert( #filtered == 1 )
	assert( filtered[ 1 ] == 'parent-1' )

end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzPathScenarioTest', WFDslOzPathScenarioTest )
