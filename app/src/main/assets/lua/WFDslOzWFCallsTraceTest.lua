--[[----------------------------------------------------------------------------

WFDslOzWFCallsTraceTest.lua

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


-- Trace test: shows what DSLOzQL / DSLOzPath scripts ULTIMATELY look like
-- after the resolver chains the parser + evaluator + WFDslOzWFResolver
-- and the script lands as concrete WF domain calls.
--
-- Each scenario:
--   1. Prints the script.
--   2. Runs it through the real WFDslOzWFResolver against recording fakes
--      (every WFCat* method call captured in a list).
--   3. Prints the indexStore SQL the resolver issued + the WF API calls
--      it produced + the resulting $1 value.
--
-- Output is routed through print() and shows in the test runner console.
-- This is a 'look at it' suite - tests assert the load-bearing facts so
-- regressions get caught, but the interesting output is the trace.


local Rx = require 'Rx'
local rapidjson = require 'rapidjson'
local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzPath       = require 'WFDslOzPath'
local WFDslOzWFResolver = require 'WFDslOzWFResolver'

local Observable = Rx.Observable


--============================================================================--
-- Recording-fakes rig (mirror of WFDslOzScenarioTest.makeRig)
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

local function makeFakeCatalog( docs, rows )
	docs = docs or {}
	rows = rows or {}
	local rowIdx = 0
	-- Capture every indexStore.query spec for the trace.
	local queryLog = {}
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
			query = function( _, args )
				queryLog[ #queryLog + 1 ] = args
				rowIdx = rowIdx + 1
				return Observable.just( rows[ rowIdx ] or {} )
			end,
		} end,
		_queryLog = function() return queryLog end,
	}
end

--------------------------------------------------------------------------------

local function makeRig( opts )
	opts = opts or {}
	local albumsApi, albumsCalls = makeFakeApi( opts.albumsReturns )
	local assetApi, assetCalls = makeFakeApi( opts.assetReturns )
	local versionsApi, versionsCalls = makeFakeApi( opts.versionsReturns )
	local trashApi, trashCalls = makeFakeApi( opts.trashReturns )
	local catalog = makeFakeCatalog( opts.docs, opts.indexRows )
	local resolver = WFDslOzWFResolver.new( catalog, {
		albumsApi = albumsApi,
		assetApi = assetApi,
		versionsApi = versionsApi,
		trashApi = trashApi,
	} )
	return resolver, catalog, {
		albums = albumsCalls,
		assets = assetCalls,
		versions = versionsCalls,
		trash = trashCalls,
	}
end

--------------------------------------------------------------------------------

local function runScript( script, resolver )
	local got, errMsg, done
	WFDslOzPath.run( script, resolver ):subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	assert( errMsg == nil,
		'observable errored: ' .. tostring( errMsg ) )
	assert( done, 'observable did not complete synchronously' )
	return got
end


--============================================================================--
-- Pretty-printer
--============================================================================--


local function scalar( v )
	if v == nil then return 'nil' end
	local t = type( v )
	if t == 'string' then return string.format( '%q', v ) end
	if t == 'number' or t == 'boolean' then return tostring( v ) end
	if t == 'table' then
		-- Special-case option-shape tables (named keys) for readability.
		if v.method or v.sql then return tostring( v ) end
		return tostring( v )
	end
	return '<' .. t .. '>'
end

--------------------------------------------------------------------------------

local function dump( v, indent )
	indent = indent or ''
	if type( v ) ~= 'table' then return scalar( v ) end
	local nextIndent = indent .. '  '
	if v[ 1 ] ~= nil and #v > 0 then
		local lines = { '[' }
		for i, item in ipairs( v ) do
			local sep = i < #v and ',' or ''
			lines[ #lines + 1 ] = nextIndent
					.. dump( item, nextIndent ) .. sep
		end
		lines[ #lines + 1 ] = indent .. ']'
		return table.concat( lines, '\n' )
	end
	local keys = {}
	for k in pairs( v ) do keys[ #keys + 1 ] = k end
	if #keys == 0 then return '{}' end
	table.sort( keys, function( a, b )
		return tostring( a ) < tostring( b )
	end )
	local lines = { '{' }
	for i, k in ipairs( keys ) do
		local sep = i < #keys and ',' or ''
		lines[ #lines + 1 ] = string.format( '%s%s = %s%s',
			nextIndent, tostring( k ),
			dump( v[ k ], nextIndent ), sep )
	end
	lines[ #lines + 1 ] = indent .. '}'
	return table.concat( lines, '\n' )
end

--------------------------------------------------------------------------------

local function header( title )
	print( '' )
	print( '============================================================' )
	print( '  ' .. title )
	print( '============================================================' )
end

local function subheader( title )
	print( '' )
	print( '------------------------------------------------------------' )
	print( '  ' .. title )
	print( '------------------------------------------------------------' )
end

--------------------------------------------------------------------------------

-- Print recorded WF API calls grouped by API.
local function printCalls( apiCalls )
	local apis = { 'albums', 'assets', 'versions', 'trash' }
	local total = 0
	for _, name in ipairs( apis ) do
		local calls = apiCalls[ name ]
		if calls and #calls > 0 then
			print( '  ' .. name .. ':' )
			for i, call in ipairs( calls ) do
				print( string.format( '    %d. %s.%s',
					i,
					name == 'trash' and 'WFCatTrash' or
					name == 'albums' and 'WFCatAlbums' or
					name == 'assets' and 'WFCatAsset' or
					name == 'versions' and 'WFCatVersions' or
					name,
					call.method ) )
				-- Skip the first arg (catalog) for readability.
				for j = 2, #call.args do
					local v = call.args[ j ]
					print( '         arg' .. ( j - 1 ) .. ': '
							.. dump( v, '              ' ) )
				end
				total = total + 1
			end
		end
	end
	if total == 0 then
		print( '  (no WF API calls)' )
	end
end

--------------------------------------------------------------------------------

local function printQueries( catalog )
	local q = catalog._queryLog()
	if #q == 0 then
		print( '  (no indexStore queries)' )
		return
	end
	for i, args in ipairs( q ) do
		print( string.format( '  %d. SELECT', i ) )
		print( '       sql:    ' .. tostring( args.sql ) )
		if args.params then
			print( '       params: ' .. dump( args.params, '               ' ) )
		end
		if args.quiesceUntilUpToDate then
			print( '       quiesceUntilUpToDate: true' )
		end
	end
end


--============================================================================--

local WFDslOzWFCallsTraceTest = {}


function WFDslOzWFCallsTraceTest.rxTestTraceFullStack()

	-- Some shared fake docs we'll seed for read-back tests.
	local seedDocs = {
		[ 'a1' ] = { _id = 'a1', subtype = 'collection', name = 'Trip' },
		[ 'asset1' ] = { _id = 'asset1', type = 'asset',
			rating = 4, captureDate = '2024-01-01' },
	}

	header( 'Lightkit DSL -> WF API Trace' )
	print( 'Each scenario shows: SCRIPT -> indexStore SQL + WFCat* calls -> final $1.' )
	print( 'No mocks below the resolver - WFDslOzWFResolver dispatches into' )
	print( 'real WFCatAlbums / WFCatAsset / WFCatVersions / WFCatTrash methods' )
	print( '(here recorded by recording-fakes; in production they hit the' )
	print( 'live WFCatalog).' )

	-- ============================================================
	-- Scenario 1: SIMPLE READ - 'catalog.albums.$1'
	-- ============================================================

	subheader( '1. Read: catalog.albums.$1 - PK lookup, no projection' )

	do
		local resolver, catalog, calls = makeRig{
			-- One matching row (PK 'a1') plus a seeded doc so the PK lookup
			-- resolves. A scalar PK read that matches nothing now throws
			-- not-found (#7), so an empty rows list is no longer a no-op.
			indexRows = { { { 'a1' } } },
			docs = seedDocs,
		}
		local script = '"a1" > $a\ncatalog.albums.$a'
		print( 'SCRIPT:' )
		print( '  ' .. script:gsub( '\n', '\n  ' ) )
		print( '' )
		print( 'indexStore queries:' )
		local result = runScript( script, resolver )
		printQueries( catalog )
		print( '' )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '$1 (resolved doc):' )
		print( '  ' .. dump( result, '  ' ) )
	end

	-- ============================================================
	-- Scenario 2a: WHOLE-DOC + CLIENT MAP - 'catalog.assets.$1.payload.captureDate'
	-- ============================================================

	subheader( '2a. Read: catalog.assets.$1.payload.captureDate '
			.. '- payload.X aliasing, projected client-side' )

	do
		local resolver, catalog, calls = makeRig{
			-- Milestone 4.4 relocates a plain trailing '.field' off an
			-- id-filtered root (no nav join) out of the query_expr and onto a
			-- trailing `map` pipe, so the resolver sees a no-projection
			-- whole-doc read: it SELECTs every indexed column for the id
			-- overlay, then fetches the doc. The index row must carry the
			-- primary key in slot 1.
			indexRows = {
				{ { 'asset1' } },
			},
			docs = seedDocs,
		}
			local script = '"asset1" > $a\ncatalog.assets.$a.payload.captureDate'
		print( 'SCRIPT:' )
		print( '  ' .. script:gsub( '\n', '\n  ' ) )
		print( '' )
		print( 'indexStore queries:' )
		local result = runScript( script, resolver )
		printQueries( catalog )
		print( '' )
		print( '  captureDate is an indexed column on the assets table, and WF' )
		print( '  docs store fields flat at the top level (no separate' )
		print( '  "payload" bag), so "payload.captureDate" reads the same' )
		print( '  value as "captureDate". The resolver fetches the whole doc' )
		print( '  (overlaid with its indexed columns) and the trailing `map`' )
		print( '  pipe then projects ".payload.captureDate" client-side.' )
		print( '' )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '$1 (script result):' )
		print( '  ' .. dump( result, '  ' ) )
		assert( type( result ) == 'table' or type( result ) == 'string' )
	end

	-- ============================================================
	-- Scenario 2b: DOC-FETCH READ - 'catalog.assets.$1.payload.aesthetics.score'
	-- ============================================================

	subheader( '2b. Read: catalog.assets.$1.payload.aesthetics.score '
			.. '- truly nested doc field, doc-fetch required' )

	do
		local resolver, catalog, calls = makeRig{
			-- doc-kind plan: SELECT assetId only, then bulkDocValue.
			indexRows = {
				{ { 'asset1' } },
			},
			docs = {
				[ 'asset1' ] = { _id = 'asset1', type = 'asset',
					aesthetics = { score = 0.85 } },
			},
		}
		local script =
				'"asset1" > $a\ncatalog.assets.$a.payload.aesthetics.score'
		print( 'SCRIPT:' )
		print( '  ' .. script:gsub( '\n', '\n  ' ) )
		print( '' )
		print( 'indexStore queries:' )
		local result = runScript( script, resolver )
		printQueries( catalog )
		print( '' )
		print( '  Then: docStore:bulkDocValue({"asset1"}) to fetch the' )
		print( '  payload. "aesthetics" is not an indexed column, so the' )
		print( '  three-segment path can only be answered from the doc.' )
		print( '' )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '$1 (script result):' )
		print( '  ' .. dump( result, '  ' ) )
		assert( type( result ) == 'table' or type( result ) == 'number' )
	end

	-- ============================================================
	-- Scenario 3: PUT-CREATE - 'put catalog.albums.uuid {...}'
	-- ============================================================

	subheader( '3. Mutation: {...} > catalog.albums.uuid - create album' )

	do
		local resolver, _, calls = makeRig{
			albumsReturns = {
				createAlbum = 'newly-generated-album-id',
			},
		}
		local script = [[
			{
				subtype: "collection",
				payload: { name: "Summer Trip", parent: { id: "folder-1" } }
			} > catalog.albums.uuid
		]]
		print( 'SCRIPT:' )
		print( script )
		local result = runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '$1 (script result, the newly-created album record):' )
		print( '  ' .. dump( result, '  ' ) )
		-- Verify the create call was recorded.
		local found
		for _, c in ipairs( calls.albums ) do
			if c.method == 'createAlbum' then found = c end
		end
		assert( found ~= nil )
	end

	-- ============================================================
	-- Scenario 4: PUT-UPDATE - per-field setter dispatch
	-- ============================================================

	subheader( '4. Mutation: { name: "X" } > catalog.albums.$1 '
			.. '- per-field setter dispatch' )

	do
		local resolver, _, calls = makeRig()
		local script = [[
			"album-7" > $w1
			{ payload: { name: "Renamed Album", parent: { id: "new-parent" } } } > catalog.albums.$w1
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> One call per field: payload.name -> renameAlbumOrFolder,' )
		print( '     payload.parent.id -> reparentAlbumOrFolder. Both are sequenced' )
		print( '     so the order is stable.' )
		-- Verify both calls happened.
		local sawRename, sawReparent
		for _, c in ipairs( calls.albums ) do
			if c.method == 'renameAlbumOrFolder' then sawRename = true end
			if c.method == 'reparentAlbumOrFolder' then sawReparent = true end
		end
		assert( sawRename and sawReparent )
	end

	-- ============================================================
	-- Scenario 5: ASSET BULK-RATE via filter+map+put
	-- ============================================================

	subheader( '5. Bulk update: { rating: 5 } > catalog.assets.$1 '
			.. 'with array $1 - native broadcast' )

	do
		local resolver, _, calls = makeRig()
		local script = [[
			["a1", "a2", "a3"] > $w1
			{ rating: 5 } > catalog.assets.$w1
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> WFCatAsset.setRatings(catalog, ids_array, 5).' )
		print( '     setRatings accepts an id-array natively, so the' )
		print( '     broadcast becomes ONE call, not three.' )
		local found
		for _, c in ipairs( calls.assets ) do
			if c.method == 'setRatings' then found = c end
		end
		assert( found ~= nil )
	end

	-- ============================================================
	-- Scenario 6: RELATION ADD - catalog.albums.$1.assets.$r2
	-- ============================================================

	subheader( '6. Relation add: {} > catalog.albums.$1.assets.$r2 '
			.. '- album-asset junction update' )

	do
		local resolver, _, calls = makeRig()
		local script = [[
			"album-9" > $anchor
			"asset-A" > $r2
			{} > catalog.albums.$anchor.assets.$r2
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> WFCatAlbums.addAssetsToAlbum(catalog, albumId, [assetId]).' )
		print( '     DSLOzPath expresses each membership as its own put;' )
		print( '     callers issue one script per asset to add several.' )
	end

	-- ============================================================
	-- Scenario 7: DELETE - assets via WFCatTrash
	-- ============================================================

	subheader( '7. Delete: null > catalog.assets.$1 - routes through WFCatTrash' )

	do
		local resolver, _, calls = makeRig()
		local script = [[
			["asset-x", "asset-y"] > $w1
			null > catalog.assets.$w1
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> WFCatTrash.moveAssetsToTrash(catalog, ids, ' )
		print( '       pusherControl, stackRelatedOverlays,' )
		print( '       gatherBinaryFilesToMoveFn, origin).' )
		print( '     All four trash-arg slots come from opts.trashOpts on' )
		print( '     the resolver - the caller wires them.' )
		local found
		for _, c in ipairs( calls.trash ) do
			if c.method == 'moveAssetsToTrash' then found = c end
		end
		assert( found ~= nil )
	end

	-- ============================================================
	-- Scenario 8: SIBLING-LOOKUP FILTER - the colleague's pattern
	-- ============================================================

	subheader( '8. Sibling-lookup filter (read shape - the colleague pattern)' )

	print( '  Script:' )
	print( '    "ALBUM_ID"' )
	print( '    catalog.albums.$1.assets' )
	print( '    ?(catalog.assets.(@.assetId).rating gt 3)' )
	print( '\n$1.assetId' )
	print( '' )
	print( '  Resolver flow (verified by WFDslOzPathIntegrationTest:' )
	print( '  rxTestSiblingLookupFilterByRating against a real WFCatalog):' )
	print( '' )
	print( '  Query 1: SELECT album-asset junction rows for the album.' )
	print( '             SELECT albumId, assetId, sortOrder, fullDocId' )
	print( '             FROM album_asset_v2 a WHERE (albumId = ?)' )
	print( '' )
	print( '  Query 2: ONE batched sibling-lookup for the rating field.' )
	print( '             collectLookups sees cond_lookup_binop(assets, ' )
	print( '             [assetId], [rating]); prefetchLookups gathers the' )
	print( '             distinct assetId values from the upstream rows and' )
	print( '             issues:' )
	print( '             SELECT assetId, rating FROM assets a' )
	print( '             WHERE (assetId IN (?, ?, ?))' )
	print( '' )
	print( '  Then: filter + map run synchronously over the prefetched' )
	print( '        key->rating map. No per-row queries.' )
	print( '' )
	print( '  Total: 2 indexStore queries. No WF API mutations (read-only).' )

	-- ============================================================
	-- Scenario 9: CAPTURE + DEPENDENT QUERY
	-- ============================================================

	subheader( '9. Capture flow: capture an id, then create a sibling' )

	do
		local resolver, _, calls = makeRig{
			albumsReturns = { createAlbum = 'new-id' },
		}
		-- Simpler: capture a literal id (no resolver query needed) and
		-- use it in the create body. Same shape end-to-end as a
		-- read-then-create flow, just without the read query.
		local script = [[
			{ id: "parent-id" } > $r2
			{
				subtype: "collection",
				payload: { name: "Sibling Album", parent: { id: $r2.id } }
			} > catalog.albums.uuid
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> $r2 holds a captured object, payload.parent.id = $r2.id' )
		print( '     is materialised to "parent-id" at freeze time and' )
		print( '     passed straight into WFCatAlbums.createAlbum.' )
	end

	-- ============================================================
	-- Scenario 10: REL REMOVE
	-- ============================================================

	subheader( '10. Relation remove: null > catalog.albums.$1.assets.$r2' )

	do
		local resolver, _, calls = makeRig()
		local script = [[
			"album-1" > $anchor
			"asset-9" > $r2
			null > catalog.albums.$anchor.assets.$r2
		]]
		print( 'SCRIPT:' )
		print( script )
		runScript( script, resolver )
		print( 'WF API calls:' )
		printCalls( calls )
		print( '' )
		print( '  -> WFCatAlbums.removeAssetsFromAlbum(catalog, albumId, [asset]).' )
	end

end


--------------------------------------------------------------------------------

-- A broadcast put zips a value array with the path array, so their lengths
-- must agree. The resolver rejects a mismatch up front - mirroring the TS
-- interpreter's broadcastPut - instead of silently writing the whole value
-- array into every record (the defect that previously clobbered real assets'
-- importSource.fileName with an array).
function WFDslOzWFCallsTraceTest.rxTestBroadcastValueLengthMismatchRejected()

	-- Object-body mismatch: 2 path ids, 3 values in an object field. This takes
	-- the object branch, whose message reads 'value array has N elements' - the
	-- assertion pins that wording so it stays distinct from the array branch
	-- below. Must error and make no WF calls.
	do
		local resolver, _, calls = makeRig()
		local script = [[
			["a1", "a2"] > $anchor
			["x.jpg", "y.jpg", "z.jpg"] > $r2
			{ filename: $r2 } > catalog.assets.$anchor
		]]
		local errMsg
		WFDslOzPath.run( script, resolver ):subscribe(
			function() end,
			function( e ) errMsg = e end,
			function() end )
		assert( errMsg ~= nil,
			'expected a length-mismatch error, got none' )
		assert( string.find( tostring( errMsg ),
				'value array has 3 elements', 1, true ) ~= nil,
			'expected the object-branch "value array has" message: '
					.. tostring( errMsg ) )
		assert( #calls.assets == 0,
			'guard must reject before any WFCatAsset call' )
	end

	-- Bare-array-body mismatch: the value is itself an array that zips
	-- element-wise with the path array, so it takes the array branch, whose
	-- message reads 'value has N elements' (no 'array') - distinct from the
	-- object branch above. 3 values against 2 path ids must error, make no
	-- WF calls.
	do
		local resolver, _, calls = makeRig()
		local script = [[
			["a1", "a2"] > $w1
			["x.jpg", "y.jpg", "z.jpg"] > catalog.assets.$w1
		]]
		local errMsg
		WFDslOzPath.run( script, resolver ):subscribe(
			function() end,
			function( e ) errMsg = e end,
			function() end )
		assert( errMsg ~= nil,
			'expected an array-body length-mismatch error, got none' )
		assert( string.find( tostring( errMsg ),
				'value has 3 elements', 1, true ) ~= nil,
			'expected the array-branch "value has" message: '
					.. tostring( errMsg ) )
		assert( #calls.assets == 0,
			'guard must reject before any WFCatAsset call' )
	end

	-- Nav-filter broadcast width: the album id is scalar, so the path width
	-- has to come from the '.assets' nav filter rather than the root filter.
	-- 2 asset ids in the nav against 3 payload values must error, make no WF
	-- calls. (The values are arbitrary - only the count matters.)
	do
		local resolver, _, calls = makeRig()
		local script = [[
			"album-1" > $anchor
			["asset-1", "asset-2"] > $r2
			["v1", "v2", "v3"] > $r3
			{ addedOrder: $r3 } > catalog.albums.$anchor.assets.$r2.payload
		]]
		local errMsg
		WFDslOzPath.run( script, resolver ):subscribe(
			function() end,
			function( e ) errMsg = e end,
			function() end )
		assert( errMsg ~= nil,
			'expected a nav-filter length-mismatch error, got none' )
		assert( string.find( tostring( errMsg ),
				'path has 2 elements', 1, true ) ~= nil,
			'width should come from the 2-id nav filter: '
					.. tostring( errMsg ) )
		assert( #calls.albums == 0 and #calls.assets == 0,
			'guard must reject before any WF call' )
	end

	-- Equal lengths: 2 path ids, 2 filename values - the guard allows it and
	-- the write dispatches to WFCatAsset.setFilename as usual.
	do
		local resolver, _, calls = makeRig()
		local script = [[
			["a1", "a2"] > $anchor
			["x.jpg", "y.jpg"] > $r2
			{ filename: $r2 } > catalog.assets.$anchor
		]]
		local errMsg, done
		WFDslOzPath.run( script, resolver ):subscribe(
			function() end,
			function( e ) errMsg = e end,
			function() done = true end )
		assert( errMsg == nil,
			'equal-length broadcast should not error: '
					.. tostring( errMsg ) )
		assert( done, 'observable did not complete' )
		local found
		for _, c in ipairs( calls.assets ) do
			if c.method == 'setFilename' then found = c end
		end
		assert( found ~= nil,
			'equal-length broadcast should call setFilename' )
	end

end


--------------------------------------------------------------------------------

-- Total projection is JSON-valued at the resolver boundary. SQL NULL from an
-- index projection must occupy its requested slot rather than becoming a Lua
-- nil hole and collapsing the result array.
--
-- A plain trailing '.field' off an id-filtered root (no nav join) is now a
-- Milestone 4.4 path-parser relocation: it lands on the resolver as a
-- no-projection whole-doc read (with the id-overlay columns attached), and
-- the '.payload.rating' projection itself runs client-side as a trailing
-- `map` pipe. So the index row must carry the primary key in slot 1 (like
-- the doc-projection sibling below), and the docs fixture must supply a doc
-- per id for the doc-fetch leg of that read.
function WFDslOzWFCallsTraceTest.rxTestIndexProjectionNullPreservesSlots()
	local resolver = makeRig{
		indexRows = { { { 'asset-1' }, { 'asset-2' } } },
		docs = {
			[ 'asset-1' ] = { _id = 'asset-1', type = 'asset' },
			[ 'asset-2' ] = { _id = 'asset-2', type = 'asset' },
		},
	}
	local result = runScript( [[
		["asset-1", "asset-2"] > $ids
		catalog.assets.$ids.payload.rating
	]], resolver )
	assert( #result == 2, 'expected two preserved index-projection slots' )
	assert( result[ 1 ] == rapidjson.null
		and result[ 2 ] == rapidjson.null,
		'expected explicit JSON null for each SQL NULL' )
end


--------------------------------------------------------------------------------

-- A missing nested document field follows the doc-fetch path. Its shaper must
-- also emit JSON null for every row, preserving input order and cardinality.
function WFDslOzWFCallsTraceTest.rxTestDocProjectionNullPreservesSlots()
	local resolver = makeRig{
		indexRows = { { { 'asset-1' }, { 'asset-2' } } },
		docs = {
			[ 'asset-1' ] = { _id = 'asset-1', type = 'asset' },
			[ 'asset-2' ] = { _id = 'asset-2', type = 'asset' },
		},
	}
	local result = runScript( [[
		["asset-1", "asset-2"] > $ids
		catalog.assets.$ids.payload.nope.deep
	]], resolver )
	assert( #result == 2, 'expected two preserved doc-projection slots' )
	assert( result[ 1 ] == rapidjson.null
		and result[ 2 ] == rapidjson.null,
		'expected explicit JSON null for each missing document field' )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzWFCallsTraceTest', WFDslOzWFCallsTraceTest )
