--[[----------------------------------------------------------------------------

WFDslOzEvaluatorTest.lua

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


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzPath       = require 'WFDslOzPath'
local WFDslOzEvaluator  = require 'WFDslOzEvaluator'
local WFDslOzResolver   = require 'WFDslOzResolver'
local rapidjson         = require 'rapidjson'
local Rx                = require 'Rx'


local MockResolver = WFDslOzResolver.MockResolver
local Observable    = Rx.Observable


--============================================================================--

local WFDslOzEvaluatorTest = {}


-- Helper: build a mock that returns 'rows' for every query, regardless of
-- spec. Records every incoming spec in mock.calls.
local function mockReturning( rows )
	return MockResolver.new{ onQuery = function() return rows end }
end

--------------------------------------------------------------------------------

-- Helper: subscribe to an observable synchronously and pull out the single
-- emitted value. The evaluator's observables are synchronous when fed from
-- a MockResolver that returns Observable.just, so this is guaranteed to
-- complete before subscribe() returns.
local function runSync( obs )
	local got, errMsg, done
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	assert( errMsg == nil,
		'observable errored: ' .. tostring( errMsg ) )
	assert( done, 'observable did not complete synchronously' )
	return got
end

-- Inverse of runSync: asserts the observable DID error and returns the
-- error message, for negative tests (e.g. removed/unregistered operators).
local function runSyncErr( obs )
	local got, errMsg, done
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	assert( errMsg ~= nil,
		'expected observable to error, got: ' .. tostring( got ) )
	return errMsg
end


--============================================================================--
-- prepopulation (bare literal + named captures) and literal statements
--============================================================================--


function WFDslOzEvaluatorTest.rxTestBareLiteralSetsR1()
	local result = runSync( WFDslOzPath.run(
		'"abc"', mockReturning( {} ) ) )
	assert( result == 'abc' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestNamedRedirectsBindRegisters()
	-- Prepopulation replaces the removed 'args' directive: values are stashed
	-- into named registers via `expr > $name` redirects. Each redirect is a SINK
	-- (it consumes $1), so the script value is read back from a register.
	local result = runSync( WFDslOzPath.run(
		'"a" > $r2\n"b" > $r3\n$r2', mockReturning( {} ) ) )
	assert( result == 'a' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestManySynchronousStatementsDoNotOverflowCStack()
	-- Every redirect below parses as literal + sink (two evaluator stages).
	-- This intentionally exceeds the stage count that previously overflowed
	-- while subscribing to evalScript's left-deep flatMap chain.
	local lines = {}
	for i = 1, 100 do
		lines[ #lines + 1 ] = string.format( '"v%d" > $r%d', i, i )
	end
	lines[ #lines + 1 ] = '$r100'
	local result = runSync( WFDslOzPath.run(
		table.concat( lines, '\n' ), mockReturning( {} ) ) )
	assert( result == 'v100',
		'expected final register after 201 stages, got: ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestStatementSequencerCarriesRegistersIntoFilter()
	-- Regression for the rejected concatMap sequencer: later statements were
	-- mapped before currentState advanced, so $target read as null and the
	-- filter rejected every element.
	local result = runSync( WFDslOzPath.run( [[
		3 > $target
		([2, 3, 4])?(@ eq $target)
	]], mockReturning( {} ) ) )
	assert( #result == 1 and result[ 1 ] == 3,
		'expected later filter to observe $target=3' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestBareArrayLiteralSetsR1()
	local result = runSync( WFDslOzPath.run(
		'["a","b","c"]', mockReturning( {} ) ) )
	assert( type( result ) == 'table' )
	assert( result[ 1 ] == 'a' and result[ 3 ] == 'c' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestEmptyObjectFieldNavIsEmptyArray()
	-- DSL V2: an empty table is an empty ARRAY, so a field projection over it
	-- maps across zero elements and yields [], NOT an object to navigate into
	-- (which would give null). Locks walkRegPath's empty-table-is-array
	-- convention (PR #6261 review).
	local result = runSync( WFDslOzPath.run(
		'{} > $doc\n$doc.field', mockReturning( {} ) ) )
	assert( type( result ) == 'table' and next( result ) == nil,
		'expected an empty array, got: ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestLiteralObjectSetsR1()
	local result = runSync( WFDslOzPath.run(
		'{ id: "abc", name: "My Album" }', mockReturning( {} ) ) )
	assert( result.id == 'abc' )
	assert( result.name == 'My Album' )
end


--============================================================================--
-- 'assign' was removed with no replacement (DSL V2 migration, Milestone 1
-- Step 1.1). With extension operators also removed (Milestone 7.1), a bare
-- 'assign' now parses as an ordinary path root (see
-- WFDslOzPathParserTest.lua's testAssignIsUnregisteredOperator); it is an
-- unknown root that fails at resolution against a real resolver. The former
-- rxTestAssignIsUnknownOperatorAtRuntime asserted the old "unknown pipe
-- operator 'assign'" extension-operator error and was deleted with that
-- feature (the MockResolver used here returns rows for any root, so the
-- unknown-root path is not observable at this layer).
--============================================================================--


--============================================================================--
-- Named registers survive a query (DSLEnhancements Section 7)
--============================================================================--


function WFDslOzEvaluatorTest.rxTestNamedRegisterSurvivesQuery()
	-- $r2 stays "b2" after a subsequent query overwrites $1. We verify this by
	-- reading $r2 back via a literal_stmt that overwrites $1.
	local result = runSync( WFDslOzPath.run( [[
		"b2" > $r2
		catalog.albums
		$r2
	]], mockReturning( { 'row1' } ) ) )
	assert( result == 'b2' )
end


--============================================================================--
-- Redirects -- a sink (DSL V2 Section 2, Section 3.4)
--============================================================================--


function WFDslOzEvaluatorTest.rxTestRedirectConsumesPipelineValue()
	-- A redirect is a SINK: it binds the current pipeline value into a register
	-- and consumes it. The stash survives re-rooting; the pipeline value does not.
	local result = runSync( WFDslOzPath.run( [[
		"kept" > $r2
		catalog.albums
		$r2
	]], mockReturning( { 'anything' } ) ) )
	assert( result == 'kept',
		'the register should survive re-rooting, got: ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestRedirectWritesToNamedRegister()
	-- After `catalog.albums > $r2`, reading $r2 yields the query result (the
	-- pipeline value at the sink).
	local result = runSync( WFDslOzPath.run( [[
		catalog.albums > $r2
		$r2
	]], mockReturning( { 'row1', 'row2' } ) ) )
	assert( type( result ) == 'table' )
	assert( result[ 1 ] == 'row1' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestSequentialRedirects()
	-- Sequential redirects write independent registers (replacing nested
	-- captures). Each binds the query result into its own register.
	local mock = mockReturning( { 'x' } )
	local result = runSync( WFDslOzPath.run( [[
		catalog.albums > $r4
		catalog.albums > $r3
		$r4
	]], mock ) )
	-- $r4 holds the query result of the first redirect.
	assert( type( result ) == 'table' )
	assert( result[ 1 ] == 'x' )
end


--============================================================================--
-- Pipe chains
--============================================================================--


function WFDslOzEvaluatorTest.rxTestSinglePipeUnwraps()
	local result = runSync( WFDslOzPath.run(
		'catalog.albums\n| single',
		mockReturning( { 'only' } ) ) )
	assert( result == 'only' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestSinglePipeErrorsOnMultiple()
	local mock = mockReturning( { 'a', 'b' } )
	local obs = WFDslOzPath.run( 'catalog.albums\n| single', mock )
	local errMsg
	obs:subscribe(
		function() end,
		function( e ) errMsg = tostring( e ) end,
		function() end )
	assert( errMsg ~= nil, 'expected error' )
	assert( string.find( errMsg, 'single' ),
		'error should mention single, got: ' .. errMsg )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMapProjection()
	-- 'map .id' projects the 'id' field from each element.
	local rows = {
		{ id = 'a1', name = 'A' },
		{ id = 'a2', name = 'B' },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.albums.id', mockReturning( rows ) ) )
	assert( result[ 1 ] == 'a1' and result[ 2 ] == 'a2' )
end

--------------------------------------------------------------------------------

-- Step 7.3a: a per-row `(@.field | op)` sub-pipeline in a map body is
-- evaluated once per element with `@` seeded (an `element_pipe` map-body
-- descriptor). Here each row's `tags` array is counted per element.
function WFDslOzEvaluatorTest.rxTestPerRowElementPipeCount()
	local rows = {
		{ id = 'a1', tags = { 'x', 'y', 'z' } },
		{ id = 'a2', tags = { 'w' } },
		{ id = 'a3', tags = {} },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets.{ id: @.id, n: (@.tags | count) }',
		mockReturning( rows ) ) )
	assert( #result == 3 )
	assert( result[ 1 ].id == 'a1' and result[ 1 ].n == 3,
		'row a1 tags count should be 3, got ' .. tostring( result[ 1 ].n ) )
	assert( result[ 2 ].id == 'a2' and result[ 2 ].n == 1 )
	assert( result[ 3 ].id == 'a3' and result[ 3 ].n == 0,
		'empty tags array counts 0, got ' .. tostring( result[ 3 ].n ) )
end

--------------------------------------------------------------------------------

-- A per-row `(@.field | single)` unwraps each element's single-item array.
function WFDslOzEvaluatorTest.rxTestPerRowElementPipeSingle()
	local rows = {
		{ id = 'a1', tags = { 'only1' } },
		{ id = 'a2', tags = { 'only2' } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets.{ t: (@.tags | single) }',
		mockReturning( rows ) ) )
	assert( result[ 1 ].t == 'only1', 'got ' .. tostring( result[ 1 ].t ) )
	assert( result[ 2 ].t == 'only2' )
end

--------------------------------------------------------------------------------

-- `(@.x).tail` with NO pipe still folds to a plain element path (unchanged).
function WFDslOzEvaluatorTest.rxTestElementRootFoldsWithoutPipe()
	local rows = {
		{ asset = { id = 'a1' } },
		{ asset = { id = 'a2' } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.albums.{ aid: (@.asset).id }',
		mockReturning( rows ) ) )
	assert( result[ 1 ].aid == 'a1' and result[ 2 ].aid == 'a2' )
end

--------------------------------------------------------------------------------

-- `uuid` inside a `.{ }` map body regenerates PER ELEMENT (spec Section 4.4 "inside a
-- per-element body it generates once per element"), while `sandboxuuid` (a
-- per-run constant) stays the SAME for every element.
function WFDslOzEvaluatorTest.rxTestMapBodyUuidPerElementSandboxConstant()
	local rows = { { id = 'a1' }, { id = 'a2' }, { id = 'a3' } }
	local result = runSync( WFDslOzPath.run(
		'catalog.assets.{ id: @.id, u: uuid, s: sandboxuuid }',
		mockReturning( rows ),
		{ sandboxAlbumId = 'a0b1c2d3e4f50617829304a5b6c7d8e9' } ) )
	assert( #result == 3 )
	local seen = {}
	for _, row in ipairs( result ) do
		assert( #row.u == 32, 'uuid must be a 32-char id, got ' .. tostring( row.u ) )
		assert( seen[ row.u ] == nil, 'uuid must be distinct per element' )
		seen[ row.u ] = true
		assert( row.s == 'a0b1c2d3e4f50617829304a5b6c7d8e9',
			'sandboxuuid must be constant per element, got ' .. tostring( row.s ) )
	end
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestFilterPipe()
	local rows = {
		{ rating = 5 },
		{ rating = 3 },
		{ rating = 4 },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.albums?(@.rating ge 4)', mockReturning( rows ) ) )
	assert( #result == 2 )
	assert( result[ 1 ].rating == 5 )
end

--------------------------------------------------------------------------------

-- Step 7.3a: a per-row `(@.field | op)` sub-pipeline used as a comparison
-- LHS inside a `?(cond)` filter predicate (a `cond_pipe_binop`). Each row's
-- `tags` array is counted per element and compared to a literal; only rows
-- whose count satisfies the comparison survive.
function WFDslOzEvaluatorTest.rxTestFilterPredicatePerRowPipe()
	local rows = {
		{ id = 'a1', tags = { 'x', 'y', 'z' } },
		{ id = 'a2', tags = { 'w' } },
		{ id = 'a3', tags = {} },
		{ id = 'a4', tags = { 'p', 'q' } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets?((@.tags | count) ge 2).id',
		mockReturning( rows ) ) )
	assert( #result == 2, 'expected 2 rows with >=2 tags, got '
		.. tostring( #result ) )
	assert( result[ 1 ] == 'a1' and result[ 2 ] == 'a4',
		'expected a1 and a4' )
end

--------------------------------------------------------------------------------

-- The per-row pipe may also appear on the RHS (a `value_element_pipe`
-- operand), with a literal on the left; the comparison is symmetric.
function WFDslOzEvaluatorTest.rxTestFilterPredicatePerRowPipeRhs()
	local rows = {
		{ id = 'a1', tags = { 'x' } },
		{ id = 'a2', tags = { 'y', 'z' } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets?(1 eq (@.tags | count)).id',
		mockReturning( rows ) ) )
	assert( #result == 1 and result[ 1 ] == 'a1',
		'expected only a1 (exactly 1 tag)' )
end


--============================================================================--
-- Freezing: register refs in filter become concrete values
--============================================================================--


function WFDslOzEvaluatorTest.rxTestFilterReferencesRegister()
	-- With a bare literal "abc" stashed in $a and catalog.albums.$a, the resolver
	-- should see a frozen spec where the filter's ref is value_string "abc"
	-- (not value_reg).
	local mock = MockResolver.new{
		onQuery = function( spec )
			assert( spec.filter ~= nil )
			assert( spec.filter.type == 'cond_pk' )
			assert( spec.filter.ref.type == 'value_string' )
			assert( spec.filter.ref.value == 'abc' )
			-- Non-empty: a scalar-PK read that matches nothing now throws
			-- not-found; this test only checks the frozen filter shape.
			return { { _id = 'abc', id = 'abc' } }
		end,
	}
	runSync( WFDslOzPath.run( '"abc" > $a\ncatalog.albums.$a', mock ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestPrimaryKeyShorthandBroadcast()
	-- catalog.albums.$ids where $ids is an array should freeze to cond_pk
	-- with a value_array ref.
	local mock = MockResolver.new{
		onQuery = function( spec )
			assert( spec.filter.type == 'cond_pk' )
			assert( spec.filter.ref.type == 'value_array' )
			assert( #spec.filter.ref.items == 2 )
			return {}
		end,
	}
	runSync( WFDslOzPath.run( '["a","b"] > $ids\ncatalog.albums.$ids', mock ) )
end

--------------------------------------------------------------------------------

-- Multiple array-valued path dimensions share ONE broadcast axis. They zip by
-- index rather than compiling to independent IN clauses (Cartesian product).
function WFDslOzEvaluatorTest.rxTestMultidimensionalReadZipsByIndex()
	local calls = {}
	local ids = { 'asset-a', 'asset-b' }
	local mock = MockResolver.new{
		onQuery = function( spec )
			calls[ #calls + 1 ] = spec
			assert( spec.filter.type == 'cond_pk' )
			assert( spec.filter.ref.type == 'value_string' )
			assert( spec.projection.type == 'proj_single' )
			local id = spec.filter.ref.value
			local field = spec.projection.path[ 1 ]
			if id == ids[ 1 ] and field == 'id' then return { ids[ 1 ] } end
			if id == ids[ 2 ] and field == 'subtype' then return { 'image' } end
			error( 'unexpected concrete zipped read: ' .. tostring( id )
				.. '.' .. tostring( field ) )
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		["asset-a", "asset-b"] > $ids
		["id", "subtype"] > $fields
		catalog.assets.$ids.$fields
	]], mock ) )
	assert( #calls == 2, 'expected two scalar resolver calls, got '
		.. tostring( #calls ) )
	assert( result[ 1 ] == 'asset-a' and result[ 2 ] == 'image' )
end

--------------------------------------------------------------------------------

-- Three/four dimensions, with static segments interleaved, lower to an
-- ordered scalar projection path per index.
function WFDslOzEvaluatorTest.rxTestFourPathDimensionsZipWithScalarLifting()
	local calls = {}
	local mock = MockResolver.new{
		onQuery = function( spec )
			calls[ #calls + 1 ] = spec
			assert( spec.projection.type == 'proj_single' )
			assert( table.concat( spec.projection.path, '.' )
				== 'payload.importSource.fileName' )
			local id = spec.filter.ref.value
			return { id == 'asset-a' and 'a.jpg' or 'b.jpg' }
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		["asset-a", "asset-b"] > $ids
		["payload", "payload"] > $payload
		["importSource", "importSource"] > $source
		["fileName", "fileName"] > $field
		catalog.assets.$ids.$payload.$source.$field
	]], mock ) )
	assert( #calls == 2 )
	assert( result[ 1 ] == 'a.jpg' and result[ 2 ] == 'b.jpg' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMultidimensionalReadMismatchRejectsBeforeResolver()
	local calls = 0
	local mock = MockResolver.new{
		onQuery = function()
			calls = calls + 1
			return {}
		end,
	}
	local err = runSyncErr( WFDslOzPath.run( [[
		["asset-a", "asset-b"] > $ids
		["id"] > $fields
		catalog.assets.$ids.$fields
	]], mock ) )
	assert( string.find( tostring( err ), 'Array length mismatch', 1, true ) )
	assert( calls == 0, 'mismatch must reject before resolver dispatch' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMultidimensionalEmptyReadDoesNotDispatch()
	local calls = 0
	local mock = MockResolver.new{
		onQuery = function()
			calls = calls + 1
			return {}
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		[] > $ids
		[] > $fields
		catalog.assets.$ids.$fields
	]], mock ) )
	assert( type( result ) == 'table' and #result == 0 )
	assert( calls == 0, 'empty shared axis must not dispatch a read' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMembershipWriteZipsAlbumAndAssetDimensions()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["asset-a", "asset-b"] > $assets
		{} > catalog.albums.$albums.assets.$assets
	]], mock ) )
	assert( #calls == 2, 'expected two zipped membership writes, got '
		.. tostring( #calls ) )
	assert( calls[ 1 ].spec.filter.ref.value == 'album-a' )
	assert( calls[ 1 ].spec.relationOp == 'add' )
	assert( calls[ 1 ].body == 'asset-a' )
	assert( calls[ 2 ].spec.filter.ref.value == 'album-b' )
	assert( calls[ 2 ].body == 'asset-b' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMembershipWriteMismatchHasNoSideEffect()
	local calls = 0
	local mock = MockResolver.new{
		onPut = function()
			calls = calls + 1
			return true
		end,
	}
	local err = runSyncErr( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["asset-a"] > $assets
		{} > catalog.albums.$albums.assets.$assets
	]], mock ) )
	assert( string.find( tostring( err ), 'Array length mismatch', 1, true ) )
	assert( calls == 0, 'mismatch must reject before the first write' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMembershipDeleteZipsAlbumAndAssetDimensions()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["asset-a", "asset-b"] > $assets
		null > catalog.albums.$albums.assets.$assets
	]], mock ) )
	assert( #calls == 2, 'expected two zipped membership deletes' )
	assert( calls[ 1 ].spec.relationOp == 'remove' )
	assert( calls[ 1 ].spec.filter.ref.value == 'album-a' )
	assert( calls[ 1 ].body == 'asset-a' )
	assert( calls[ 2 ].spec.filter.ref.value == 'album-b' )
	assert( calls[ 2 ].body == 'asset-b' )
end

--------------------------------------------------------------------------------

-- A scalar album plus one asset-array dimension is ordinary scalar lifting,
-- not a multidimensional zip. Keep it as one native bulk relation call rather
-- than lowering 100 assets to 100 round trips.
function WFDslOzEvaluatorTest.rxTestSingleArrayMembershipWriteStaysBatched()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		"album-a" > $album
		["asset-a", "asset-b", "asset-c"] > $assets
		{} > catalog.albums.$album.assets.$assets
	]], mock ) )
	assert( #calls == 1, 'single-array relation should stay one bulk call' )
	assert( calls[ 1 ].spec.relationOp == 'add' )
	assert( #calls[ 1 ].body == 3 and calls[ 1 ].body[ 2 ] == 'asset-b' )
end

--------------------------------------------------------------------------------

-- A one-array membership payload remains intact for the WF resolver's own
-- target/value zip implementation. Scalarizing it would give every target the
-- first payload entry and turn bulk writes into N round trips.
function WFDslOzEvaluatorTest.rxTestSingleArrayParallelPayloadStaysBatched()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		"album-a" > $album
		["asset-a", "asset-b", "asset-c"] > $assets
		[{ order: "1" }, { order: "2" }, { order: "3" }]
			> catalog.albums.$album.assets.$assets.payload
	]], mock ) )
	assert( #calls == 1, 'parallel payload should stay one resolver call' )
	assert( #calls[ 1 ].body == 3 and calls[ 1 ].body[ 2 ].order == '2' )
end

--------------------------------------------------------------------------------

-- A direct value array against an array target is a value-axis zip. Generic
-- album updates do not understand DSL rank, so the evaluator must lower this
-- to concrete scalar target/body pairs before resolver dispatch.
function WFDslOzEvaluatorTest.rxTestDirectValueArrayZipsWithTargetArray()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		[{ name: "name-a" }, { name: "name-b" }]
			> catalog.albums.$albums.payload
	]], mock ) )
	assert( #calls == 2, 'expected two concrete value-zip writes' )
	assert( calls[ 1 ].spec.filter.ref.value == 'album-a' )
	assert( calls[ 1 ].body.name == 'name-a' )
	assert( calls[ 2 ].spec.filter.ref.value == 'album-b' )
	assert( calls[ 2 ].body.name == 'name-b' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScalarPayloadFieldValueArrayZips()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["name-a", "name-b"] > $names
		$names > catalog.albums.$albums.payload.name
	]], mock ) )
	assert( #calls == 2, 'expected two concrete scalar-field writes' )
	assert( calls[ 1 ].body.name == 'name-a' )
	assert( calls[ 2 ].body.name == 'name-b' )
end

--------------------------------------------------------------------------------

-- Immediate array-valued object fields zip; scalar siblings lift unchanged.
function WFDslOzEvaluatorTest.rxTestObjectValueArraysZipAndScalarsLift()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["name-a", "name-b"] > $names
		{ name: $names, assetSortOrder: "customAsc" }
			> catalog.albums.$albums.payload
	]], mock ) )
	assert( #calls == 2, 'expected two concrete object-value writes' )
	assert( calls[ 1 ].body.name == 'name-a' )
	assert( calls[ 2 ].body.name == 'name-b' )
	assert( calls[ 1 ].body.assetSortOrder == 'customAsc' )
	assert( calls[ 2 ].body.assetSortOrder == 'customAsc' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestValueArrayMismatchRejectsBeforeResolver()
	local calls = 0
	local mock = MockResolver.new{
		onPut = function()
			calls = calls + 1
			return true
		end,
	}
	local err = runSyncErr( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		[{ name: "only-one" }] > catalog.albums.$albums.payload
	]], mock ) )
	assert( string.find( tostring( err ), 'Array length mismatch', 1, true ) )
	assert( calls == 0, 'value mismatch must reject before resolver dispatch' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestObjectValueMismatchRejectsBeforeResolver()
	local calls = 0
	local mock = MockResolver.new{
		onPut = function()
			calls = calls + 1
			return true
		end,
	}
	local err = runSyncErr( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["only-one"] > $names
		{ name: $names, assetSortOrder: "customAsc" }
			> catalog.albums.$albums.payload
	]], mock ) )
	assert( string.find( tostring( err ), 'Array length mismatch', 1, true ) )
	assert( calls == 0, 'object mismatch must reject before resolver dispatch' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestEmptyTargetAndValueAxesDoNotDispatchWrite()
	local calls = 0
	local mock = MockResolver.new{
		onPut = function()
			calls = calls + 1
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		[] > $albums
		[] > $names
		$names > catalog.albums.$albums.payload.name
	]], mock ) )
	assert( calls == 0, 'empty target/value axes must not dispatch a write' )
end

--------------------------------------------------------------------------------

-- Value zipping composes with path zipping: each concrete album/asset pair
-- receives the payload at the same shared-axis index.
function WFDslOzEvaluatorTest.rxTestValueArrayZipsWithTwoPathDimensions()
	local calls = {}
	local mock = MockResolver.new{
		onPut = function( spec, body )
			calls[ #calls + 1 ] = { spec = spec, body = body }
			return true
		end,
	}
	runSync( WFDslOzPath.run( [[
		["album-a", "album-b"] > $albums
		["asset-a", "asset-b"] > $assets
		[{ order: "order-a" }, { order: "order-b" }]
			> catalog.albums.$albums.assets.$assets.payload
	]], mock ) )
	assert( #calls == 2, 'expected two concrete path/value writes' )
	assert( calls[ 1 ].spec.filter.ref.value == 'album-a' )
	assert( calls[ 1 ].spec.navs[ 1 ].filter.ref.value == 'asset-a' )
	assert( calls[ 1 ].body.order == 'order-a' )
	assert( calls[ 2 ].spec.filter.ref.value == 'album-b' )
	assert( calls[ 2 ].spec.navs[ 1 ].filter.ref.value == 'asset-b' )
	assert( calls[ 2 ].body.order == 'order-b' )
end

--------------------------------------------------------------------------------

-- A quoted reserved spelling is an ordinary key. When that record does not
-- exist but the source continues with `.id`, total projection returns explicit
-- JSON null instead of throwing record-not-found or leaking nil/no-emission.
function WFDslOzEvaluatorTest.rxTestQuotedReservedSubstitutionProjectionIsTotal()
	local result = runSync( WFDslOzPath.run(
		'catalog.albums.("sandboxuuid").id',
		mockReturning( {} ) ) )
	assert( result == rapidjson.null )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScalarPkNotFoundThrows()
	-- A scalar primary-key read that matches no rows is a not-found: the
	-- record addressed by id does not exist, so the read throws (whereas a
	-- filtered/collection read would return []).
	local mock = MockResolver.new{ onQuery = function() return {} end }
	local errMsg
	WFDslOzPath.run( '"missing" > $a\ncatalog.albums.$a', mock ):subscribe(
		function() end,
		function( e ) errMsg = e end,
		function() end )
	assert( errMsg ~= nil, 'expected a not-found error for a missing PK' )
	assert( string.find( tostring( errMsg ), 'not found' ),
		'expected "not found" in error, got: ' .. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestArrayPkMissingDoesNotThrow()
	-- An array (broadcast) primary-key read is NOT a scalar by-id read, so
	-- an empty result stays [] rather than throwing not-found. runSync
	-- asserts the observable completes without error.
	local result = runSync( WFDslOzPath.run(
		'["a","b"] > $ids\ncatalog.albums.$ids', mockReturning( {} ) ) )
	assert( type( result ) == 'table' and result[ 1 ] == nil,
		'array PK read of missing ids should be an empty array' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestFilterFieldToField()
	-- A filter pipe whose RHS is another field path ('.payload.h > .payload.w')
	-- keeps rows where the two fields compare true, dropping the rest.
	local rows = {
		{ id = 'p', payload = { h = 10, w = 4 } },  -- 10 > 4  -> keep
		{ id = 'l', payload = { h = 4, w = 10 } },  -- 4 > 10  -> drop
		{ id = 'e', payload = { h = 5, w = 5 } },   -- 5 > 5   -> drop
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets?(@.payload.h gt @.payload.w)',
		mockReturning( rows ) ) )
	assert( type( result ) == 'table' and #result == 1,
		'expected 1 row where h > w, got ' .. tostring( result and #result ) )
	assert( result[ 1 ].id == 'p',
		'expected the h>w row, got ' .. tostring( result[ 1 ] and result[ 1 ].id ) )
end


--============================================================================--
-- Direct unit tests for helpers (no Rx)
--============================================================================--


function WFDslOzEvaluatorTest.testWrapLuaValueScalars()
	assert( WFDslOzEvaluator.wrapLuaValue( 'x' ).type == 'value_string' )
	assert( WFDslOzEvaluator.wrapLuaValue( 42 ).type == 'value_number' )
	assert( WFDslOzEvaluator.wrapLuaValue( true ).type == 'value_bool' )
	assert( WFDslOzEvaluator.wrapLuaValue( nil ).type == 'value_null' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.testWrapLuaValueArray()
	local n = WFDslOzEvaluator.wrapLuaValue( { 'a', 'b' } )
	assert( n.type == 'value_array' )
	assert( #n.items == 2 )
	assert( n.items[ 1 ].type == 'value_string' )
end


--============================================================================--
-- put / del statement dispatch (phase 2)
--============================================================================--


function WFDslOzEvaluatorTest.rxTestPutDispatchesWithVerbAndBody()
	local recorded
	local mock = MockResolver.new{
		onPut = function( spec, body )
			recorded = { spec = spec, body = body }
			return { _id = 'new-album', name = 'X' }
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		"p1" > $w1
		{ name: "X" } > catalog.albums.$w1
	]], mock ) )
	assert( recorded ~= nil )
	assert( recorded.spec.verb == 'put' )
	assert( recorded.spec.root == 'albums' )
	assert( recorded.spec.createMode == false )
	assert( recorded.spec.relationOp == nil )
	assert( recorded.body.name == 'X' )
	-- A catalog redirect consumes $1 and yields no value (DSL V2 S7.2).
	assert( result == nil )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestPutCreateModeFromUuid()
	local recorded
	local mock = MockResolver.new{
		onPut = function( spec )
			recorded = spec
			return { _id = 'created' }
		end,
	}
	runSync( WFDslOzPath.run(
		'{ subtype: "collection", name: "X" } > catalog.albums.uuid',
		mock ) )
	assert( recorded.createMode == true )
	-- The frozen filter should carry the generated uuid as a value_string.
	assert( recorded.filter.type == 'cond_pk' )
	assert( recorded.filter.ref.type == 'value_string' )
	assert( #recorded.filter.ref.value == 32 )  -- 32-char hex
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestSandboxUuidResolvesToSeededId()
	-- `sandboxuuid` resolves to the write-sandbox album id seeded via
	-- opts.sandboxAlbumId (the runtime resolves it once per run).
	local result = runSync( WFDslOzPath.run(
		'sandboxuuid', mockReturning( {} ),
		{ sandboxAlbumId = 'a0b1c2d3e4f50617829304a5b6c7d8e9' } ) )
	assert( result == 'a0b1c2d3e4f50617829304a5b6c7d8e9' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestSandboxUuidNestedInObject()
	-- `sandboxuuid` in an object-entry value (the canonical create idiom
	-- `parent: { id: sandboxuuid }`); `uuid` alongside it stays a fresh id.
	local result = runSync( WFDslOzPath.run(
		'{ id: uuid, parent: { id: sandboxuuid } }', mockReturning( {} ),
		{ sandboxAlbumId = 'a0b1c2d3e4f50617829304a5b6c7d8e9' } ) )
	assert( #result.id == 32 )
	assert( result.parent.id == 'a0b1c2d3e4f50617829304a5b6c7d8e9' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestSandboxUuidUnconfiguredErrors()
	-- With no sandbox id configured, `sandboxuuid` errors (mirrors the TS side).
	local err = runSyncErr( WFDslOzPath.run( 'sandboxuuid', mockReturning( {} ) ) )
	assert( string.find( tostring( err ), 'sandboxuuid', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestRelationPutSetsRelationOp()
	-- DSLOzPath expresses relation-add as 'put catalog.albums.$1.assets.$r2 {}'.
	-- Verify the evaluator frozen spec carries relationOp = 'add' and
	-- the 'assets' nav in the path.
	local recorded
	local mock = MockResolver.new{
		onPut = function( spec, body )
			recorded = { spec = spec, body = body }
			return nil
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1" > $alb
		"a1" > $r2
		{} > catalog.albums.$alb.assets.$r2
	]], mock ) )
	assert( recorded.spec.relationOp == 'add',
		'expected relationOp = add, got '
				.. tostring( recorded.spec.relationOp ) )
	assert( #recorded.spec.navs >= 1 )
	assert( recorded.spec.navs[ 1 ].name == 'assets' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestRelationPutPreservesNamedRegister()
	-- A relation put has no 'record' to write back. Named registers survive it,
	-- so the album id stashed in $w1 is still readable after the put (the asset
	-- id is stashed in $r2 first).
	local mock = MockResolver.new{
		onPut = function() return nil end,
	}
	local result = runSync( WFDslOzPath.run( [[
		"asset-a" > $r2
		"album-x" > $w1
		{} > catalog.albums.$w1.assets.$r2
		$w1
	]], mock ) )
	assert( result == 'album-x',
		'$w1 should remain "album-x" across relation puts, got: '
				.. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDelDispatchesWithVerbDel()
	local recorded
	local mock = MockResolver.new{
		onDel = function( spec )
			recorded = spec
			return nil
		end,
	}
	local result = runSync( WFDslOzPath.run(
		'"alb1" > $w1\nnull > catalog.albums.$w1', mock ) )
	assert( recorded.verb == 'del' )
	assert( recorded.root == 'albums' )
	-- the redirect consumes the pipeline; the script yields nil.
	assert( result == nil )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDelSpecCarriesProjection()
	-- 'null > catalog.albums.$1.payload.assetSortOrder' must forward the
	-- projection through freezeDelSpec so the resolver can identify
	-- junction-field deletes (e.g. order) vs bare record deletes.
	local recorded
	local mock = MockResolver.new{
		onDel = function( spec )
			recorded = spec
			return nil
		end,
	}
	runSync( WFDslOzPath.run(
		'"alb1" > $w1\nnull > catalog.albums.$w1.payload.assetSortOrder', mock ) )
	assert( recorded ~= nil, 'onDel was not called' )
	assert( recorded.projection ~= nil,
		'projection must be present on del spec for field-path deletes' )
	assert( recorded.projection.type == 'proj_single' )
	assert( recorded.projection.path[ 2 ] == 'assetSortOrder',
		'expected assetSortOrder in projection path, got: '
				.. tostring( recorded.projection.path[ 2 ] ) )
end


--============================================================================--
-- _dirty / forceQuiesce propagation (phase 2.2)
--
-- Once any statement in a script writes, subsequent query specs carry
-- forceQuiesce = true so the resolver can wait for index catch-up. The
-- flag is monotonic per script and propagates out of capture bodies.
--============================================================================--


function WFDslOzEvaluatorTest.rxTestForceQuiesceFalseBeforeWrites()
	local recorded
	local mock = MockResolver.new{
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( 'catalog.albums', mock ) )
	assert( recorded.forceQuiesce == false,
		'pre-write read should have forceQuiesce = false' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestForceQuiesceTrueAfterPut()
	local recorded
	local mock = MockResolver.new{
		onPut = function() return { _id = 'a1', id = 'a1' } end,
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1" > $w1
		{ name: "X" } > catalog.albums.$w1
		catalog.albums
	]], mock ) )
	assert( recorded.forceQuiesce == true,
		'post-write read should carry forceQuiesce = true' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestForceQuiesceTrueAfterDel()
	local recorded
	local mock = MockResolver.new{
		onDel = function() return nil end,
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1" > $w1
		null > catalog.albums.$w1
		catalog.albums
	]], mock ) )
	assert( recorded.forceQuiesce == true,
		'post-del read should carry forceQuiesce = true' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestForceQuiesceTrueAfterRelationPut()
	-- Relation puts count as writes for the dirty flag.
	local recorded
	local mock = MockResolver.new{
		onPut = function() return nil end,
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1" > $alb
		"a1" > $r2
		{} > catalog.albums.$alb.assets.$r2
		catalog.albums
	]], mock ) )
	assert( recorded.forceQuiesce == true )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestForceQuiesceFalsePropagatesAcrossLiterals()
	-- literal statements are not writes; should not flip the flag.
	local recorded
	local mock = MockResolver.new{
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1"
		{ foo: "bar" }
		catalog.albums
	]], mock ) )
	assert( recorded.forceQuiesce == false )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestForceQuiescePropagatesFromWrite()
	-- A write (put) marks the script dirty so subsequent reads see
	-- forceQuiesce = true. _dirty is carried through the intervening redirect.
	local recorded
	local mock = MockResolver.new{
		onPut = function() return { _id = 'x', id = 'x' } end,
		onQuery = function( spec )
			recorded = spec
			return {}
		end,
	}
	runSync( WFDslOzPath.run( [[
		"alb1" > $alb
		{ name: "X" } > catalog.albums.$alb
		catalog.albums
	]], mock ) )
	assert( recorded.forceQuiesce == true,
		'a write should propagate dirty to subsequent reads' )
end


--============================================================================--
-- Operator extensions were REMOVED in DSL V2 (Milestone 7.1). There is no
-- `opts.operators` registration any more; the array-level operator set is the
-- closed BUILTIN_OPS { single, count, deal, slice, score } chained with `|`.
-- The former phase-3a tests (rxTestArrayLevelOperatorRunsOnce,
-- rxTestElementLevelOperatorMapsOverArray,
-- rxTestElementLevelOperatorReturningObservable,
-- rxTestExtensionAlongsideBuiltins, rxTestUnknownOperatorErrors) registered
-- custom operators via opts.operators and were deleted with that feature.
--============================================================================--


--============================================================================--
-- 'payload' as a no-op alias for the doc itself (DSLOzQL spec Section 11
-- examples assume payload-namespaced fields; WF docs store fields
-- flat top-level; the DSL aliases the two so spec scripts run as
-- written).
--============================================================================--


function WFDslOzEvaluatorTest.rxTestPayloadAliasesDocOnFilter()
	-- Doc rows have flat 'name' (no real .payload field). The script
	-- writes '.payload.name', the DSL skips the 'payload' segment.
	local rows = {
		{ id = 'a1', name = 'Vacation' },
		{ id = 'a2', name = 'Other' },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.albums?(@.payload.name eq "Vacation").id',
		MockResolver.new{ onQuery = function() return rows end } ) )
	assert( type( result ) == 'table' )
	assert( #result == 1 )
	assert( result[ 1 ] == 'a1' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestPayloadAliasOnNestedField()
	-- Multi-segment '.payload.develop.processingModel' should walk
	-- straight into the doc's '.develop.processingModel'.
	local rows = {
		{ id = 'asset-1',
			develop = { processingModel = 'lightroom' } },
		{ id = 'asset-2',
			develop = { processingModel = 'manual' } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.assets?(@.payload.develop.processingModel eq "lightroom") > $r'
				.. '\n$r.id',
		MockResolver.new{ onQuery = function() return rows end } ) )
	assert( #result == 1 )
	assert( result[ 1 ] == 'asset-1' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestRealPayloadFieldStillWorks()
	-- If the row genuinely has a 'payload' field (e.g. an album_asset
	-- junction with caption metadata under .payload.X-semantics), the
	-- DSL respects it and does NOT skip the segment.
	local rows = {
		{ id = 'aa1', payload = {
			[ 'X-semantics' ] = { caption = 'kept' } } },
		{ id = 'aa2', payload = {
			[ 'X-semantics' ] = { caption = 'dropped' } } },
	}
	local result = runSync( WFDslOzPath.run(
		'catalog.albumAssets?(@.payload.X-semantics.caption eq "kept") > $r\n'
				.. '\n$r.id',
		MockResolver.new{ onQuery = function() return rows end } ) )
	assert( #result == 1 )
	assert( result[ 1 ] == 'aa1' )
end


--============================================================================--
-- db statement
--============================================================================--


function WFDslOzEvaluatorTest.rxTestDbStmtWithNoFixtureErrors()
	local mock = mockReturning( {} )
	local errMsg
	WFDslOzPath.run( 'sql`SELECT 1`', mock ):subscribe(
		function() end,
		function( e ) errMsg = tostring( e ) end,
		function() end )
	assert( errMsg ~= nil, 'expected error with no dbFixture' )
	assert( string.find( errMsg, 'dbFixture' ) or string.find( errMsg, 'db' ),
		'error should mention dbFixture, got: ' .. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtWithStubFixtureSetsR1()
	local capturedSql, capturedParams
	local stubFixture = {
		exec = function( _, sql, params )
			capturedSql = sql
			capturedParams = params
			return Observable.just( { { id = 'row1' } } )
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		"target-id" > $id
		sql`SELECT * FROM scratch WHERE id = $id`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	assert( capturedSql == 'SELECT * FROM scratch WHERE id = ?',
		'expected parameterised SQL, got: ' .. tostring( capturedSql ) )
	assert( capturedParams[ 1 ] == 'target-id',
		'expected bound value "target-id", got: '
				.. tostring( capturedParams[ 1 ] ) )
	assert( type( result ) == 'table' )
	assert( result[ 1 ].id == 'row1' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtFieldPathBindingIsRejected()
	local fixtureCalled = false
	local stubFixture = {
		exec = function( _, _, _ )
			fixtureCalled = true
			return Observable.just( {} )
		end,
	}
	local errMsg
	WFDslOzPath.run( [[
		{ key: "mykey" } > $obj
		sql`INSERT INTO t (k) VALUES ($obj.key)`
	]], mockReturning( {} ), { dbFixture = stubFixture } ):subscribe(
		function() end,
		function( e ) errMsg = tostring( e ) end,
		function() end )
	assert( errMsg ~= nil and string.find( errMsg, 'must be bare', 1, true ),
		'expected dotted SQL register rejection, got: ' .. tostring( errMsg ) )
	assert( not fixtureCalled, 'DB fixture must not run after dotted binding rejection' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtNamedRegisterBinding()
	-- Bare named registers bind in a db template as query parameters.
	local capturedSql, capturedParams
	local stubFixture = {
		exec = function( _, sql, params )
			capturedSql = sql
			capturedParams = params
			return Observable.just( {} )
		end,
	}
	runSync( WFDslOzPath.run( [[
		"scalar-id" > $r2
		"nested-id" > $r3
		sql`SELECT * FROM t WHERE a = $r2 AND b = $r3`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	assert( capturedSql == 'SELECT * FROM t WHERE a = ? AND b = ?',
		'expected named-register refs replaced with placeholders, got: '
				.. tostring( capturedSql ) )
	assert( capturedParams[ 1 ] == 'scalar-id',
		'expected $r2 bound to "scalar-id", got: '
				.. tostring( capturedParams[ 1 ] ) )
	assert( capturedParams[ 2 ] == 'nested-id',
		'expected $r3 bound to "nested-id", got: '
				.. tostring( capturedParams[ 2 ] ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtInListExpansion()
	local capturedSql, capturedParams
	local stubFixture = {
		exec = function( _, sql, params )
			capturedSql = sql
			capturedParams = params
			return Observable.just( {} )
		end,
	}
	runSync( WFDslOzPath.run( [[
		["a", "b", "c"] > $ids
		sql`SELECT id FROM scratch WHERE id IN $ids`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	assert( capturedSql == 'SELECT id FROM scratch WHERE id IN (?, ?, ?)',
		'expected IN-list expansion, got: ' .. tostring( capturedSql ) )
	assert( #capturedParams == 3
			and capturedParams[ 1 ] == 'a'
			and capturedParams[ 3 ] == 'c',
		'expected 3 bound IN params' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtEmptyInListUsesNull()
	local capturedSql
	local stubFixture = {
		exec = function( _, sql )
			capturedSql = sql
			return Observable.just( {} )
		end,
	}
	runSync( WFDslOzPath.run( [[
		[] > $ids
		sql`SELECT id FROM scratch WHERE id IN $ids`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	-- An empty array must become IN (NULL); IN () is a SQLite syntax error.
	assert( capturedSql == 'SELECT id FROM scratch WHERE id IN (NULL)',
		'expected empty IN-list to become IN (NULL), got: '
				.. tostring( capturedSql ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtInListNormalizesItems()
	local capturedParams
	local stubFixture = {
		exec = function( _, _, params )
			capturedParams = params
			return Observable.just( {} )
		end,
	}
	runSync( WFDslOzPath.run( [[
		[true, false] > $ids
		sql`SELECT id FROM scratch WHERE flag IN $ids`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	-- Booleans inside an IN list get the same coercion as scalar binds.
	assert( capturedParams[ 1 ] == 1 and capturedParams[ 2 ] == 0,
		'expected booleans normalized to 1/0 in IN list' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestDbStmtInListWithEmbeddedNullBindsSqlNull()
	-- materializeValue preserves an explicit array null as the rapidjson.null
	-- sentinel (not a bare Lua nil hole); the IN-list builder must still
	-- recognise it and emit a literal SQL NULL, not the JSON text "null".
	local capturedSql, capturedParams
	local stubFixture = {
		exec = function( _, sql, params )
			capturedSql = sql
			capturedParams = params
			return Observable.just( {} )
		end,
	}
	runSync( WFDslOzPath.run( [[
		["a", null, "b"] > $ids
		sql`SELECT id FROM scratch WHERE id IN $ids`
	]], mockReturning( {} ), { dbFixture = stubFixture } ) )
	assert( capturedSql == 'SELECT id FROM scratch WHERE id IN (?, NULL, ?)',
		'expected the null slot to bind literal SQL NULL, got: '
				.. tostring( capturedSql ) )
	assert( #capturedParams == 2
			and capturedParams[ 1 ] == 'a'
			and capturedParams[ 2 ] == 'b',
		'expected only the non-null items bound as params' )
end


--============================================================================--
-- scalar primary-key unboxing + json-null sentinel wrapping (patches #8, #1)
--============================================================================--


function WFDslOzEvaluatorTest.rxTestScalarPkReadUnboxesMidScript()
	-- A scalar primary-key read held in a register mid-script is unboxed to a
	-- scalar record, so a following register projection ($rec.id) reads the
	-- field directly instead of mapping over a stray 1-element array (patch
	-- #8). The read here is NOT the final statement -- exactly the case the
	-- old isFinal gate mishandled.
	local mock = mockReturning( { { id = 'asset-1', subtype = 'image' } } )
	local result = runSync( WFDslOzPath.run( [[
		"asset-1" > $a
		catalog.assets.$a > $rec
		$rec.id
	]], mock ) )
	assert( result == 'asset-1',
		'expected scalar id "asset-1", got: ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestTwoKeyScalarPkUnboxesToRecord()
	-- catalog.albums.$1.assets.$r2 addresses a single junction row via a
	-- compound scalar PK (album + asset). The result must be unboxed to the
	-- record itself, not wrapped in a 1-element array.
	local row = { id = 'aa1', order = '001' }
	local result = runSync( WFDslOzPath.run( [[
		"alb1" > $alb
		"aa1" > $r2
		catalog.albums.$alb.assets.$r2
	]], mockReturning( { row } ) ) )
	assert( type( result ) == 'table', 'expected a table, got: ' .. type( result ) )
	assert( result.id == 'aa1',
		'expected the row unboxed, got: ' .. tostring( result and result.id ) )
	assert( result[ 1 ] == nil, 'result must be a record, not an array' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestWrapLuaValueMapsJsonNullSentinel()
	-- The rapidjson.null sentinel (emitted by a map projection for a missing
	-- field) freezes to an explicit value_null rather than erroring on its
	-- Lua type when interpolated into a put/db body (patch #1).
	local node = WFDslOzEvaluator.wrapLuaValue( rapidjson.null )
	assert( node ~= nil and node.type == 'value_null',
		'expected value_null, got: ' .. tostring( node and node.type ) )
end


--============================================================================--
-- scalar PK read with a field-path projection
--============================================================================--


function WFDslOzEvaluatorTest.rxTestScalarPkWithProjectionAbsentFieldIsJsonNull()
	-- catalog.assets.$a.payload.nope: the record exists but the projected
	-- field is absent, so the resolver emits empty rows for the projection.
	-- This must NOT throw "Record not found" or leak nil/no-emission -- total
	-- projection is a JSON value and must return explicit JSON null.
	-- (throwNotFound is suppressed when spec.projection is non-nil.)
	local result = runSync( WFDslOzPath.run( [[
		"asset-1" > $a
		catalog.assets.$a.payload.nope
	]], MockResolver.new{ onQuery = function() return {} end } ) )
	assert( result == rapidjson.null,
		'expected JSON null for absent projection field, got: '
				.. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScalarPkWithProjectionDealThrows()
	-- JSON null is not an array, so deal must still throw after total projection
	-- stops representing an absent field as nil/no-emission.
	local errMsg
	WFDslOzPath.run( [[
		"asset-1" > $a
		catalog.assets.$a.payload.nope
		| deal 3
	]], MockResolver.new{ onQuery = function() return {} end } ):subscribe(
		function() end,
		function( e ) errMsg = e end,
		function() end )
	assert( errMsg ~= nil,
		'expected deal to throw when projection field is JSON null' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScalarTotalProjectionNullCountsZero()
	local result = runSync( WFDslOzPath.run( [[
		"asset-1" > $a
		catalog.assets.$a.payload.nope
		| count
	]], MockResolver.new{ onQuery = function() return {} end } ) )
	assert( result == 0, 'JSON null projection must count as zero' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMapMissingProjectionKeepsNullKeys()
	local result = runSync( WFDslOzPath.run( [[
		[{ id: "a" }, { id: "b" }] > $rows
		$rows.{ id: @.id, missing: @.nope }
	]], mockReturning( {} ) ) )
	assert( #result == 2 )
	assert( result[ 1 ].id == 'a' and result[ 1 ].missing == rapidjson.null )
	assert( result[ 2 ].id == 'b' and result[ 2 ].missing == rapidjson.null )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestNestedValueQueriesResolveBeforeMaterialize()
	-- Regression: collectValueQueries must find holes at every object/array
	-- depth. An unresolved value_query reaching materializeValue is a hard crash.
	local result = runSync( WFDslOzPath.run( [[{
		literalCount: ([1, 2, 3]) | count,
		catalogCount: catalog.albums | count,
		nested: { first: (["ok"]) | single },
		checks: [([4, 5]) | count, true]
	}]], mockReturning( { { id = 'a' }, { id = 'b' } } ) ) )
	assert( result.literalCount == 3 )
	assert( result.catalogCount == 2 )
	assert( result.nested.first == 'ok' )
	assert( result.checks[ 1 ] == 2 and result.checks[ 2 ] == true )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestMultidimensionalMissingProjectionKeepsNullSlots()
	local calls = 0
	local mock = MockResolver.new{
		onQuery = function()
			calls = calls + 1
			return {}
		end,
	}
	local result = runSync( WFDslOzPath.run( [[
		["asset-a", "asset-b"] > $ids
		["nope", "nope"] > $fields
		catalog.assets.$ids.payload.$fields
	]], mock ) )
	assert( calls == 2 )
	assert( #result == 2 and result[ 1 ] == rapidjson.null
		and result[ 2 ] == rapidjson.null )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestEmptyArrayLiteralSerializesAsJsonArray()
	-- The DSL value '[]' must round-trip as a JSON array, not a JSON object.
	-- Without the json_array_mt metatable on the empty Lua table, rapidjson
	-- encodes {} as '{}' instead of '[]'.
	local result = runSync( WFDslOzPath.run( '[]', mockReturning( {} ) ) )
	assert( type( result ) == 'table', 'expected a table' )
	local encoded = rapidjson.encode( result )
	assert( encoded == '[]',
		'expected empty array to encode as "[]", got: ' .. tostring( encoded ) )
end


--============================================================================--
-- clip is gone (DSL V2 migration, Milestone 1 Step 1.2). The standalone
-- `clip { image, ref }` statement and its evaluator path (evalClipStmt,
-- resolveClipImage, validateClipRef) were removed with no replacement --
-- `score` with `model: "clip"` is the sole language-level surface for
-- semantic scoring now (see the score-statement tests elsewhere in this
-- file). `ctx.mlBridge` itself is untouched (still wired through for any
-- extension operator that wants it); only the bare `clip` statement's
-- grammar and evaluation are gone. See WFDslOzPathParserTest.lua's
-- testClipWithDotExpressionIsNowAParseError /
-- testClipWithoutDotExpressionIsUnregisteredOperator for the parse-level
-- behavior (a Lua-specific wrinkle: most former clip scripts now fail at
-- PARSE time, not evaluation time, since the generic extension-operator
-- argument parser has no dot-expression case).
--============================================================================--


--============================================================================--
-- `score` (bare) error paths (DSLScoreExt.md). evalScoreStmt has six distinct
-- guards, checked in order: no capability configured, $1 undefined, $1 null,
-- a non-request-record element, a non-string id/model field, and a
-- capability that returns the wrong number of scores. Each is exercised here
-- with a negative test, mirroring the evalCondOnRow unknown-op test style.
--============================================================================--


-- A scoreBridge stub that always succeeds, aligning one score per request.
-- Used by tests below whose guard fires before the bridge would ever be
-- called, but which still need a non-nil ctx.scoreBridge to get past the
-- "no capability configured" check.
local function stubScoreBridge()
	return { score = function( _, requests )
		local out = {}
		for i = 1, #requests do out[ i ] = 1 end
		return out
	end }
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreNoCapabilityConfiguredErrors()
	local err = runSyncErr( WFDslOzPath.run(
		'{ id: "a1", model: "severe_blur" } | score', mockReturning( {} ) ) )
	assert( string.find( tostring( err ),
		'`score` operator requires a DslScore capability', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreUndefinedInputErrors()
	-- A bare `null` literal freezes to Lua nil (materializeValue's top-level
	-- value_null case), not the rapidjson.null sentinel -- so this exercises
	-- the "got undefined" guard specifically, distinct from "got null" below.
	local err = runSyncErr( WFDslOzPath.run( 'null | score',
		mockReturning( {} ), { scoreBridge = stubScoreBridge() } ) )
	assert( string.find( tostring( err ), 'got undefined', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreNullInputErrors()
	-- A total projection of an absent field is the rapidjson.null sentinel
	-- (rxTestScalarPkWithProjectionAbsentFieldIsJsonNull above), not Lua nil.
	local err = runSyncErr( WFDslOzPath.run( [[
		"asset-1" > $a
		catalog.assets.$a.payload.nope | score
	]], MockResolver.new{ onQuery = function() return {} end },
		{ scoreBridge = stubScoreBridge() } ) )
	assert( string.find( tostring( err ), 'got null', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreNonRequestRecordElementErrors()
	local err = runSyncErr( WFDslOzPath.run( '[1, 2] | score',
		mockReturning( {} ), { scoreBridge = stubScoreBridge() } ) )
	assert( string.find( tostring( err ), 'must be a request record', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreNonStringIdErrors()
	local err = runSyncErr( WFDslOzPath.run(
		'{ id: 5, model: "severe_blur" } | score',
		mockReturning( {} ), { scoreBridge = stubScoreBridge() } ) )
	assert( string.find( tostring( err ),
		"needs a string 'id', got number", 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreNonStringModelErrors()
	local err = runSyncErr( WFDslOzPath.run(
		'{ id: "a1", model: 5 } | score',
		mockReturning( {} ), { scoreBridge = stubScoreBridge() } ) )
	assert( string.find( tostring( err ),
		"needs a string 'model', got number", 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestScoreMisalignedCapabilityResultErrors()
	-- Two requests in, but the stub bridge returns only one score.
	local badBridge = { score = function( _, _ ) return { 1 } end }
	local err = runSyncErr( WFDslOzPath.run( [[
		[{ id: "a1", model: "severe_blur" }, { id: "a2", model: "severe_blur" }] | score
	]], mockReturning( {} ), { scoreBridge = badBridge } ) )
	assert( string.find( tostring( err ),
		'expected one aligned score per request', 1, true ) )
end

--------------------------------------------------------------------------------

--============================================================================--
-- `(expr)` as a full path ROOT (DSL V2 Section 3.1 / Milestone 7.2). The inner
-- expression runs as a self-contained sub-pipeline (fresh $1, shared named
-- registers) and its result becomes $1; trailing segments / `| op` project off
-- that value. See WFDslOzPathParserTest.lua for the parse-level AST.
--============================================================================--


function WFDslOzEvaluatorTest.rxTestExprRootPipelineThenCount()
	-- `(catalog.albums | count)` counts the fetched rows.
	local result = runSync( WFDslOzPath.run(
		'(catalog.albums | count)', mockReturning( { 'a', 'b', 'c' } ) ) )
	assert( result == 3, 'expected 3, got ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestExprRootProjectAfterRoot()
	-- `(catalog.albums).id` projects `.id` off the root value (rank-polymorphic).
	local rows = { { id = 'a1' }, { id = 'a2' } }
	local result = runSync( WFDslOzPath.run(
		'(catalog.albums).id', mockReturning( rows ) ) )
	assert( result[ 1 ] == 'a1' and result[ 2 ] == 'a2' )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestExprRootArrayLiteralOuterPipe()
	-- `([1,2,3]) | count` - a primitive root with an OUTER pipe. No resolver.
	local result = runSync( WFDslOzPath.run(
		'([1, 2, 3]) | count', mockReturning( {} ) ) )
	assert( result == 3, 'expected 3, got ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestExprRootNested()
	-- `(([10,20,30])) | count` - a nested (expr) root.
	local result = runSync( WFDslOzPath.run(
		'(([10, 20, 30])) | count', mockReturning( {} ) ) )
	assert( result == 3, 'expected 3, got ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestExprRootRegisterValue()
	-- Register root: bind an object into $a, then project a field off `($a)`.
	local result = runSync( WFDslOzPath.run(
		'{ id: "z", sub: "image" } > $a\n($a.sub)', mockReturning( {} ) ) )
	assert( result == 'image', 'expected "image", got ' .. tostring( result ) )
end

--------------------------------------------------------------------------------

function WFDslOzEvaluatorTest.rxTestExprRootIgnoresInboundPipelineValue()
	-- A root IS its own value: it starts a fresh sub-pipeline and ignores any
	-- inbound $1. Seed $1 with a 4-element array, then an (expr) root over a
	-- DIFFERENT 2-element literal must count 2, not 4.
	local result = runSync( WFDslOzPath.run(
		'["x", "y", "z", "w"]\n([1, 2]) | count', mockReturning( {} ) ) )
	assert( result == 2, 'expected 2 (fresh pipeline), got ' .. tostring( result ) )
end


--============================================================================--
return WFRxTestCase.wrapSuite( 'WFDslOzEvaluatorTest', WFDslOzEvaluatorTest )
