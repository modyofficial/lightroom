--[[----------------------------------------------------------------------------

WFDslOzPathParserTest.lua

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

local WFDslOzLexer       = require 'WFDslOzLexer'
local WFDslOzPathParser  = require 'WFDslOzPathParser'
local WFDslOzAstPrinter  = require 'WFDslOzAstPrinter'


--============================================================================--

local WFDslOzPathParserTest = {}


-- Parse helper.
local function parse( source )
	local tokens, lexErr = WFDslOzLexer.tokenize( source )
	assert( lexErr == nil, lexErr )
	local ast, err = WFDslOzPathParser.parse( tokens )
	assert( err == nil, 'parse error: ' .. tostring( err ) )
	return ast
end

local function parseErr( source )
	local tokens, lexErr = WFDslOzLexer.tokenize( source )
	assert( lexErr == nil, lexErr )
	local _, err = WFDslOzPathParser.parse( tokens )
	assert( err ~= nil, 'expected parse error for: ' .. source )
	return err
end

local function parseStmt( source )
	local ast = parse( source )
	assert( #ast.statements == 1, 'expected exactly one statement' )
	return ast.statements[ 1 ]
end

-- V2 (Milestone 4.3): the `filter` operator was relocated to a `?(...)` path
-- segment. Parsing `<path>?(<predicate>)` yields the path statement followed by
-- a `filter` pipe operator statement (the pipe machinery is unchanged). This
-- helper returns that filter pipe for tests that assert on the predicate AST.
local function parseFilterPipe( source )
	local ast = parse( source )
	for _, s in ipairs( ast.statements ) do
		if s.type == 'operator_stmt' and s.pipe and s.pipe.name == 'filter' then
			return s
		end
	end
	error( 'no filter pipe parsed from: ' .. source )
end

-- V2 (Milestone 4.4): the `map` operator was relocated to a `.{ ... }` record
-- segment (object body) and to a trailing `.field.path` projection after a
-- pipe; both emit a `map` pipe. This helper returns that map pipe.
local function parseMapPipe( source )
	local ast = parse( source )
	for _, s in ipairs( ast.statements ) do
		if s.type == 'operator_stmt' and s.pipe and s.pipe.name == 'map' then
			return s
		end
	end
	error( 'no map pipe parsed from: ' .. source )
end


--============================================================================--
-- args removal / capture / literal / assign (mirrors of QL parser tests)
--============================================================================--


-- The 'args' directive has been removed (DSLEnhancements Section 6). It now lexes as a
-- plain identifier and is rejected at statement scope with a migration message.
function WFDslOzPathParserTest.testArgsIsRejected()
	local err = parseErr( 'args "album123"' )
	assert( string.find( err, "'args' has been removed", 1, true ),
		"expected 'args' removal error, got: " .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testArgsWithMultipleValuesIsRejected()
	local err = parseErr( 'args "a" ["b","c"] 0.5' )
	assert( string.find( err, "'args' has been removed", 1, true ),
		"expected 'args' removal error, got: " .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testRedirect()
	-- Redirect (sink): `expr > $name` (DSL V2 Section 2, Section 3.4). A redirect is a
	-- standalone statement, so `catalog.albums > $r2` parses as two statements.
	local ast = parse( 'catalog.albums > $r2' )
	assert( ast.statements[ 1 ].type == 'query_expr' )
	-- 'catalog' prefix is stripped; root is 'albums'.
	assert( ast.statements[ 1 ].root == 'albums' )
	local red = ast.statements[ 2 ]
	assert( red.type == 'redirect' )
	assert( red.regIndex == 'r2' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testRedirectIntoR1IsError()
	-- `$1` is not a register name (a name is an identifier), so it is a lexer
	-- syntax error wherever it appears -- including a redirect sink.
	local _, lexErr = WFDslOzLexer.tokenize( 'catalog.albums > $1' )
	assert( lexErr ~= nil and ( string.find( lexErr, 'register name' )
			or string.find( lexErr, "'%$'" ) ),
		'expected register-name-after-$ lex error, got: ' .. tostring( lexErr ) )
end

--------------------------------------------------------------------------------

-- Numeric registers do not exist; `$2` (like `$1`) is a lexer syntax error
-- wherever it appears, including a redirect sink.
function WFDslOzPathParserTest.testRedirectIntoNumericIsError()
	local _, lexErr = WFDslOzLexer.tokenize( 'catalog.albums > $2' )
	assert( lexErr ~= nil and ( string.find( lexErr, 'register name' )
			or string.find( lexErr, "'%$'" ) ),
		'expected register-name-after-$ lex error, got: ' .. tostring( lexErr ) )
end

--------------------------------------------------------------------------------

-- 'assign' was removed with no replacement (DSL V2 migration, Milestone 1
-- Step 1.1). Unlike 'clip' (which still falls through to an ordinary,
-- unregistered path root - see testClipWithDotExpressionIsNowAParseError
-- below), a bare 'assign' gets a pointed parse-time migration error, since
-- former scripts commonly opened with 'assign { ... }' and the deep-merge
-- redirect is the direct replacement.
function WFDslOzPathParserTest.testAssignIsUnregisteredOperator()
	local err = parseErr( 'assign' )
	assert( string.find( err, '`assign` is removed', 1, true ),
		'expected assign removal error, got: ' .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testLiteralObject()
	local s = parseStmt( '{ id: "abc" }' )
	assert( s.type == 'literal_stmt' )
	assert( s.value.type == 'value_object' )
end

--------------------------------------------------------------------------------

-- The scratchpad tag was renamed 'db' -> 'sql' (DSL V2 migration, Milestone 2).
-- 'sql`...`' is the scratchpad statement now.
function WFDslOzPathParserTest.testSqlStatement()
	local s = parseStmt( 'sql`SELECT id FROM scratch`' )
	assert( s.type == 'sql_stmt', 'expected sql_stmt, got ' .. tostring( s.type ) )
	assert( s.sqlTemplate == 'SELECT id FROM scratch' )
end

--------------------------------------------------------------------------------

-- `sql` is a JS-style tagged template: the backtick must be contiguous. V1
-- allowed `db `...`` with a space; V2 rejects `sql `...``.
function WFDslOzPathParserTest.testSqlRequiresContiguousBacktick()
	local err = parseErr( 'sql `SELECT id FROM scratch`' )
	assert( string.find( err, 'tagged template', 1, true ),
		'expected tagged-template contiguity error, got: ' .. tostring( err ) )
end

--------------------------------------------------------------------------------

-- 'db' is no longer a keyword: with extension operators removed (Milestone
-- 7.1) a bare 'db' parses as an ordinary path root (an unknown root that fails
-- at resolution), not the old scratchpad verb. The scratchpad statement is now
-- spelled 'sql`...`' (see testSqlStatement).
function WFDslOzPathParserTest.testDbKeywordIsGoneRenamedToSql()
	local s = parseStmt( 'db' )
	assert( s.type == 'query_expr',
		'expected query_expr, got ' .. tostring( s.type ) )
	assert( s.root == 'db',
		"expected path root 'db', got " .. tostring( s.root ) )
end


--============================================================================--
-- Path expressions
--============================================================================--


function WFDslOzPathParserTest.testCatalogPrefixStripped()
	-- 'catalog.albums' parses to root='albums'.
	local s = parseStmt( 'catalog.albums' )
	assert( s.type == 'query_expr' )
	assert( s.root == 'albums' )
	assert( s.filter == nil )
	assert( #s.navs == 0 )
	assert( s.projection == nil )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPathWithRegisterFilterOnRoot()
	-- 'catalog.albums.$album' = albums[$album].
	local s = parseStmt( 'catalog.albums.$album' )
	assert( s.root == 'albums' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_reg' )
	assert( s.filter.ref.index == 'album' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPathWithUuidFilterMarksCreate()
	-- 'catalog.albums.uuid' has cond_pk(value_uuid) on the filter -
	-- when used in a put, the put detects createMode by walking the
	-- filter for value_uuid.
	local s = parseStmt( 'catalog.albums.uuid' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_uuid' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testBareSandboxUuidIsValueLiteral()
	-- `sandboxuuid` is a reserved value primitive (DSL V2 Section 3.0): it resolves at
	-- eval time to the write-sandbox folder id, distinct from `uuid` (a fresh id
	-- each occurrence).
	local s = parseStmt( 'sandboxuuid' )
	assert( s.type == 'literal_stmt' )
	assert( s.value.type == 'value_sandboxuuid' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPathWithSandboxUuidSegment()
	-- 'catalog.albums.sandboxuuid' routes the sandbox folder id as a dynamic key
	-- (cond_pk(value_sandboxuuid)), mirroring the uuid segment. Unlike uuid it is
	-- NOT a create signal (the sandbox folder already exists).
	local s = parseStmt( 'catalog.albums.sandboxuuid' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_sandboxuuid' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPathWithArrayBroadcastFilter()
	-- LrPath dot + array-literal segment: 'catalog.assets.["a","b"]'
	-- broadcasts the read over the ids (cond_pk with a value_array).
	local s = parseStmt( 'catalog.assets.["a","b"]' )
	assert( s.root == 'assets' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_array' )
	assert( #s.filter.ref.items == 2 )
	assert( s.filter.ref.items[ 1 ].value == 'a' )
	assert( s.filter.ref.items[ 2 ].value == 'b' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testNavChain()
	-- 'catalog.albums.$album.assets.asset' = albums[$album].assets.asset.
	local s = parseStmt( 'catalog.albums.$album.assets.asset' )
	assert( s.root == 'albums' )
	assert( s.filter.ref.index == 'album' )
	assert( #s.navs == 2 )
	assert( s.navs[ 1 ].name == 'assets' )
	assert( s.navs[ 2 ].name == 'asset' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testNavWithDynamicKey()
	-- 'catalog.albums.$album.assets.$r2' - $album and $r2 are named registers
	-- holding the album id and the asset id.
	local s = parseStmt( 'catalog.albums.$album.assets.$r2' )
	assert( #s.navs == 1 )
	assert( s.navs[ 1 ].name == 'assets' )
	assert( s.navs[ 1 ].filter.type == 'cond_pk' )
	assert( s.navs[ 1 ].filter.ref.index == 'r2' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testTailIdentifierBecomesProjection()
	-- 'catalog.albums.$album.assets.asset.id' - 'id' is not a known nav,
	-- so it becomes the projection.
	local s = parseStmt( 'catalog.albums.$album.assets.asset.id' )
	assert( #s.navs == 2 )
	assert( s.projection.type == 'proj_single' )
	assert( s.projection.field == 'id' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMultiSegmentTailProjection()
	-- 'catalog.assets.$asset.payload.captureDate' - the suffix
	-- '.payload.captureDate' is a plain trailing projection off the root
	-- document (no nav join), so Milestone 4.4 relocates it out of the
	-- query_expr and onto a `map` pipe as a second statement
	-- (rank-polymorphic, order-preserving).
	local ast = parse( 'catalog.assets.$asset.payload.captureDate' )
	assert( #ast.statements == 2, 'expected base read + relocated map pipe' )
	local s = ast.statements[ 1 ]
	assert( s.root == 'assets' )
	assert( s.projection == nil )
	local m = ast.statements[ 2 ]
	assert( m.type == 'operator_stmt' )
	assert( m.pipe.name == 'map' )
	assert( m.pipe.args.kind == 'element_path' )
	assert( #m.pipe.args.path == 2 )
	assert( m.pipe.args.path[ 1 ] == 'payload' )
	assert( m.pipe.args.path[ 2 ] == 'captureDate' )
end

--------------------------------------------------------------------------------

-- Milestone 4.2/4.4: a plain trailing '.field' over an UNFILTERED collection
-- is a rank-polymorphic projection over the whole collection (equivalent to
-- 'catalog.assets\nmap @.field'). No id filter is required; the tail-demotion
-- machinery lands the non-nav suffix as a projection over root 'assets', and
-- Milestone 4.4 then relocates that projection off the query_expr onto a
-- trailing `map` pipe statement (the resolver projects per-row; a missing
-- field maps to null).
function WFDslOzPathParserTest.testUnfilteredCollectionProjection()
	local ast = parse( 'catalog.assets.payload.aesthetics.score' )
	assert( #ast.statements == 2, 'expected base read + relocated map pipe' )
	local s = ast.statements[ 1 ]
	assert( s.root == 'assets' )
	assert( #s.navs == 0, 'no id filter -> projection over the whole collection' )
	assert( s.filter == nil )
	assert( s.projection == nil )
	local m = ast.statements[ 2 ]
	assert( m.type == 'operator_stmt' )
	assert( m.pipe.name == 'map' )
	assert( m.pipe.args.kind == 'element_path' )
	assert( #m.pipe.args.path == 3 )
	assert( m.pipe.args.path[ 1 ] == 'payload' )
	assert( m.pipe.args.path[ 3 ] == 'score' )

	-- A single trailing field, likewise.
	local ast2 = parse( 'catalog.assets.subtype' )
	assert( #ast2.statements == 2 )
	local s2 = ast2.statements[ 1 ]
	assert( s2.root == 'assets' )
	assert( #s2.navs == 0 )
	assert( s2.projection == nil )
	local m2 = ast2.statements[ 2 ]
	assert( m2.pipe.name == 'map' )
	assert( m2.pipe.args.kind == 'element_path' )
	assert( m2.pipe.args.path[ 1 ] == 'subtype' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testInlineExpressionFilter()
	-- '($name.field)' inline expression as a path segment.
	local s = parseStmt( 'catalog.albums.($r3.id)' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_reg' )
	assert( s.filter.ref.index == 'r3' )
	assert( s.filter.ref.path[ 1 ] == 'id' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testCatalogRootedNestedSubstitution()
	-- DSL V2 Section 3.1: a `.(expr)` substitution whose inner expression is itself
	-- catalog-rooted (a re-fetch feeding a re-fetch). The inner expression parses
	-- to a value_query carrying its own flat sub-pipeline (statement list); the
	-- evaluator resolves it up front and splices the result as the outer PK. The
	-- inner's trailing `.id` projection relocates to a `map` pipe (Milestone 4.4),
	-- so the sub-pipeline is [ query_expr, map(id) ].
	local s = parseStmt( 'catalog.assets.(catalog.assets.($asset).id)' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.filter.ref.type == 'value_query',
		'inner catalog path should be a value_query, got: '
				.. tostring( s.filter.ref.type ) )
	local stmts = s.filter.ref.statements
	assert( type( stmts ) == 'table' and #stmts >= 1,
		'value_query should carry a statement list' )
	local inner = stmts[ 1 ]
	assert( inner.type == 'query_expr' )
	assert( inner.root == 'assets' )
	-- the inner's own `.($asset)` substitution is a register cond_pk
	assert( inner.filter.type == 'cond_pk' )
	assert( inner.filter.ref.type == 'value_reg' )
	assert( tostring( inner.filter.ref.index ) == 'asset' )
	-- the inner `.id` projection relocated to a trailing map pipe
	assert( stmts[ 2 ] ~= nil and stmts[ 2 ].type == 'operator_stmt'
		and stmts[ 2 ].pipe.name == 'map',
		'inner .id projection should relocate to a map pipe' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testSigilForceFetch()
	local s = parseStmt( '!catalog.albums.$album' )
	assert( s.sigil == '!' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testSigilCacheOnly()
	local s = parseStmt( '?catalog.albums.$album' )
	assert( s.sigil == '?' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testTaggedRootPath()
	-- 'services.share.album.$album' - root='services', navs=[share, album],
	-- last nav has cond_pk filter on $album.
	local s = parseStmt( 'services.share.album.$album' )
	assert( s.root == 'services' )
	assert( #s.navs == 2 )
	assert( s.navs[ 1 ].name == 'share' )
	assert( s.navs[ 2 ].name == 'album' )
	assert( s.navs[ 2 ].filter.type == 'cond_pk' )
end


--============================================================================--
-- catalog redirect (`expr > catalog.path`) -- replaces the old `put` verb
--============================================================================--

-- A catalog write parses as a value statement followed by a `redirect_put`
-- sink, so grab the trailing redirect_put. Body-dependent decisions
-- (relationOp, create-by-subtype, body nesting) are made at EVAL time from the
-- runtime $1, so the parse node only carries the path-derived fields.
local function parseRedirectPut( source )
	local ast = parse( source )
	local s = ast.statements[ #ast.statements ]
	assert( s.type == 'redirect_put',
		'expected a trailing redirect_put, got: ' .. tostring( s.type ) )
	return s
end

function WFDslOzPathParserTest.testPutCreateWithUuid()
	local s = parseRedirectPut(
		'{ subtype: "collection", name: "X" } > catalog.albums.uuid' )
	assert( s.root == 'albums' )
	-- `uuid` in the path is the parse-time create signal.
	assert( s.createModeFromUuid == true )
	assert( s.relationPk == false )
	assert( s.isPayloadWrite == false )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPutUpdateByPk()
	local s = parseRedirectPut(
		'{ name: "renamed" } > catalog.albums.$album' )
	assert( s.root == 'albums' )
	assert( s.createModeFromUuid == false )
	assert( s.relationPk == false )
	assert( s.filter.ref.index == 'album' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPutRelationAddOnEmptyBody()
	-- '{} > catalog.albums.$album.assets.$r2' adds the asset in named register $r2
	-- to the album membership (QL 'put albums[$album].assets += $2'). At parse time
	-- this is a relation-add CANDIDATE (last nav is a cond_pk); the empty-body
	-- check that turns it into an actual '+=' happens at eval time.
	local s = parseRedirectPut(
		'{} > catalog.albums.$album.assets.$r2' )
	assert( s.relationPk == true )
	assert( #s.navs == 1 )
	assert( s.navs[ 1 ].name == 'assets' )
	-- The nav filter is still present at parse time (stripped at eval when the
	-- runtime body is empty).
	assert( s.navs[ 1 ].filter ~= nil )
	assert( s.navs[ 1 ].filter.type == 'cond_pk' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPutKeywordRemoved()
	-- The `put` verb is removed (DSL V2 Section 4.2); catalog writes are `> catalog....`
	-- redirects. A leading `put` is a migration error.
	local err = parseErr( '{ name: "X" } put catalog.albums.$album' )
	assert( string.find( err, 'put', 1, true )
			and ( string.find( err, 'removed', 1, true )
				or string.find( err, 'redirect', 1, true ) ),
		'expected a put migration error, got: ' .. tostring( err ) )
end




--============================================================================--
-- delete (literal `null` redirected into a catalog path)
--============================================================================--

-- A delete is `null > catalog.<path>`: the literal `null` is one statement and
-- the sink parses as an ordinary `redirect_put` (same node as a put). The
-- delete-vs-write decision is made at EVAL time from the literal-null
-- provenance, so the parse node here is identical to a put's -- it only carries
-- the path-derived fields.

function WFDslOzPathParserTest.testDeleteByPk()
	-- 'null > catalog.albums.$album' = QL 'del albums[$album]' (decided at eval).
	local s = parseRedirectPut( 'null > catalog.albums.$album' )
	assert( s.type == 'redirect_put' )
	assert( s.root == 'albums' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.relationPk == false )
	assert( s.isPayloadWrite == false )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testDeleteRelationFromAlbum()
	-- 'null > catalog.albums.$album.assets.$r2' removes the asset in named register
	-- $r2 (QL 'put albums[$album].assets -= $2'). The last nav is a cond_pk, so this
	-- is a relation-remove CANDIDATE; the literal-null + relationPk combination
	-- routes it through the relation-remove handler at eval time.
	local s = parseRedirectPut( 'null > catalog.albums.$album.assets.$r2' )
	assert( s.type == 'redirect_put' )
	assert( s.relationPk == true )
	assert( #s.navs == 1 )
	assert( s.navs[ 1 ].name == 'assets' )
	assert( s.navs[ 1 ].filter ~= nil )
	assert( s.navs[ 1 ].filter.type == 'cond_pk' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testDeleteWithProjectionForwardsNavsAndProjection()
	-- 'null > catalog.albums.$album.payload.assetSortOrder' must forward both the
	-- nav list (empty here) and the projection tail so the evaluator and
	-- resolver can route junction-field deletes (e.g. order) at eval time.
	local s = parseRedirectPut( 'null > catalog.albums.$album.payload.assetSortOrder' )
	assert( s.type == 'redirect_put' )
	assert( s.root == 'albums' )
	assert( s.filter.type == 'cond_pk' )
	assert( s.isPayloadWrite == true )
	assert( s.projection ~= nil, 'projection must be forwarded from path' )
	assert( s.projection.type == 'proj_single' )
	assert( #s.projection.path == 2 )
	assert( s.projection.path[ 1 ] == 'payload' )
	assert( s.projection.path[ 2 ] == 'assetSortOrder' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testDeleteKeywordRemoved()
	-- The `delete` verb is removed (DSL V2 Section 4.3); deletion is redirecting a
	-- literal `null` into a catalog path. A leading `delete` is a migration
	-- error.
	local err = parseErr( 'delete catalog.albums.$album' )
	assert( string.find( err, 'delete', 1, true )
			and ( string.find( err, 'removed', 1, true )
				or string.find( err, 'null', 1, true ) ),
		'expected a delete migration error, got: ' .. tostring( err ) )
end


--============================================================================--
-- Operator statements: the array-level pipe operators (single / count / deal /
-- slice / score) are chained onto a value with `|`; filter / map are now path
-- segments (`?(...)` / `.{ ... }`), not statements.
--============================================================================--


function WFDslOzPathParserTest.testFilterStatement()
	local s = parseFilterPipe( 'catalog.assets?(@.rating ge 4)' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'filter' )
	assert( s.pipe.args.type == 'cond_binop' )
	assert( s.pipe.args.op == '>=' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testBareFilterStatementRejected()
	-- The bare `filter` operator was removed in DSL V2 (Milestone 4.3); the
	-- predicate must be attached to a path or value as a `?(...)` segment.
	local err = parseErr( 'catalog.assets\nfilter @.rating ge 4' )
	assert( string.find( err, 'filter', 1, true )
			or string.find( err, '?(', 1, true ),
		'expected a bare-filter migration error, got: ' .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapStatementWithPath()
	-- A trailing `.field.path` after a pipe projects each element (relocates the
	-- old `map @.field.path` to a `map` pipe with an element_path body).
	local s = parseMapPipe( 'catalog.assets?(@.subtype eq "image").asset.id' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'map' )
	assert( s.pipe.args.kind == 'element_path' )
	assert( s.pipe.args.path[ 1 ] == 'asset' )
	assert( s.pipe.args.path[ 2 ] == 'id' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapMultiFieldProjection()
	-- A multi-segment trailing projection after a pipe.
	local s = parseMapPipe( 'catalog.assets?(@.subtype eq "image").payload.name' )
	assert( s.pipe.name == 'map' )
	assert( s.pipe.args.kind == 'element_path' )
	assert( s.pipe.args.path[ 1 ] == 'payload' )
	assert( s.pipe.args.path[ 2 ] == 'name' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testBareMapStatementRejected()
	-- The bare `map` operator was removed in DSL V2 (Milestone 4.4); build a
	-- record with a `.{ ... }` segment or project with a trailing `.field`.
	for _, src in ipairs( {
		'catalog.assets\nmap @.id',
		'catalog.assets\nmap { id: @.id }',
		'catalog.assets\nmap [.id, .subtype]',
	} ) do
		local err = parseErr( src )
		assert( string.find( err, 'map', 1, true ),
			'expected a bare-map migration error, got: ' .. tostring( err ) )
	end
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapObjectFieldMayHoldAnArrayValue()
	-- A '[ ... ]' NESTED inside a `.{ ... }` object-literal entry's value is an
	-- ordinary array value (e.g. 'ids: [@.id, @.subtype]'), not the removed
	-- top-level tuple map body - it keeps working.
	local s = parseMapPipe( 'catalog.assets.{ ids: [@.id, @.subtype] }' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'map' )
	assert( s.pipe.args.kind == 'object_literal' )
	local entry = s.pipe.args.entries[ 1 ]
	assert( entry.key == 'ids' )
	assert( entry.body.kind == 'tuple' )
	assert( #entry.body.items == 2 )
	assert( entry.body.items[ 1 ].kind == 'element_path' )
	assert( entry.body.items[ 1 ].path[ 1 ] == 'id' )
	assert( entry.body.items[ 2 ].kind == 'element_path' )
	assert( entry.body.items[ 2 ].path[ 1 ] == 'subtype' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterFieldToField()
	-- A filter whose RHS is another field path (field-vs-field comparison).
	-- DSL V2 Section 6 generalizes both sides of a comparison, so this is an ordinary
	-- cond_binop whose value is a value_field (the current-element RHS path) -
	-- there is no dedicated cond_field_binop node any more.
	local s = parseFilterPipe(
		'catalog.assets?(@.payload.width lt @.payload.height)' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'filter' )
	assert( s.pipe.args.type == 'cond_binop' )
	assert( s.pipe.args.op == '<' )
	assert( s.pipe.args.field[ 1 ] == 'payload' )
	assert( s.pipe.args.field[ 2 ] == 'width' )
	assert( s.pipe.args.value.type == 'value_field' )
	assert( s.pipe.args.value.path[ 1 ] == 'payload' )
	assert( s.pipe.args.value.path[ 2 ] == 'height' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapSiblingLookupNoTail()
	-- A no-tail sibling lookup inside a `.{ ... }` value returns the whole
	-- looked-up record (empty tailPath).
	local s = parseMapPipe( 'catalog.assets.{ x: catalog.assets.(@.id) }' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'map' )
	assert( s.pipe.args.kind == 'object_literal' )
	local body = s.pipe.args.entries[ 1 ].body
	assert( body.kind == 'sibling_lookup' )
	assert( body.root == 'assets' )
	assert( body.keyPath[ 1 ] == 'id' )
	assert( #body.tailPath == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testRetiredBracketLookupRejected()
	-- The V1 bracket dynamic-lookup '<root>[.expr]' (and its dot-bracket
	-- sibling '<root>.[.expr]') is retired in DSL V2 -- the substitution form
	-- '<root>.(@.expr)' replaces it. Both bracket spellings must now fail to
	-- parse inside a map body.
	for _, src in ipairs( {
		'catalog.assets.{ x: catalog.assets[.asset.id].score }',
		'catalog.assets.{ x: catalog.assets.[.asset.id].score }',
	} ) do
		local err = parseErr( src )
		assert( err ~= nil,
			'expected a parse error for retired bracket lookup: ' .. src )
	end
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testSingleStatement()
	local s = parseStmt( '| single' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'single' )
	assert( s.pipe.args == nil )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testCountStatement()
	local s = parseStmt( '| count' )
	assert( s.pipe.name == 'count' )
	assert( s.pipe.args == nil )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testDealStatement()
	local s = parseStmt( '| deal 200' )
	assert( s.pipe.name == 'deal' )
	assert( s.pipe.args.type == 'value_number' )
	assert( s.pipe.args.value == 200 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testSliceStatement()
	local s = parseStmt( '| slice { offset: 0, count: 100 }' )
	assert( s.pipe.name == 'slice' )
	assert( s.pipe.args.type == 'value_object' )
end

-- (Extension operators were removed in DSL V2, Milestone 7.1: the array-level
-- operator set is the closed BUILTIN_OPS { single, count, deal, slice, score }
-- and there is no generic user-registered operator any more. The former
-- testExtensionOpWithObjectArg / testExtensionOpWithNumberArg cases, which
-- asserted that arbitrary identifiers like `sort { ... }` / `limit 20` parsed as
-- generic operator statements, no longer apply and were deleted: such an
-- identifier is now an ordinary path root.)


--============================================================================--
-- Multi-statement scripts (LrPath's defining shape)
--============================================================================--


function WFDslOzPathParserTest.testMultiStatementScript()
	local ast = parse( [[
		"alb-1" > $alb
		catalog.albums.$alb.assets?(@.asset.subtype ne "layout_segment")?(@.payload.X-semantics.caption eq null).asset.id
	]] )
	assert( #ast.statements == 6 )
	assert( ast.statements[ 1 ].type == 'literal_stmt' )
	assert( ast.statements[ 2 ].type == 'redirect' )
	assert( ast.statements[ 3 ].type == 'query_expr' )
	assert( ast.statements[ 4 ].type == 'operator_stmt' )
	assert( ast.statements[ 4 ].pipe.name == 'filter' )
	assert( ast.statements[ 5 ].type == 'operator_stmt' )
	assert( ast.statements[ 5 ].pipe.name == 'filter' )
	assert( ast.statements[ 6 ].type == 'operator_stmt' )
	assert( ast.statements[ 6 ].pipe.name == 'map' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testCloneAlbumScript()
	-- Section 16-style clone-album in path syntax. Parameters and intermediate values
	-- are stashed into named registers via `expr > $name` redirects (the removed
	-- 'args' directive and the removed `$name(...)` capture). A redirect is a
	-- SINK, so the source id is stashed into $src before it is consumed.
	local ast = parse( [[
		"src-id" > $src
		"parent-id" > $r2
		catalog.albums.$src > $r3
		catalog.albums.$src.assets.asset.id > $r4
		{
			subtype: $r3.subtype,
			name: $r3.name,
			parentId: $r2
		} > catalog.albums.uuid
	]] )
	-- Four `expr > $name` redirects (each a value stmt + a redirect stmt) + the
	-- create (a value stmt + a redirect_put sink).
	assert( #ast.statements == 10,
		'expected 10 statements, got ' .. tostring( #ast.statements ) )
	assert( ast.statements[ 2 ].type == 'redirect' and ast.statements[ 2 ].regIndex == 'src' )
	assert( ast.statements[ 6 ].type == 'redirect' and ast.statements[ 6 ].regIndex == 'r3' )
	assert( ast.statements[ 10 ].type == 'redirect_put' )
	assert( ast.statements[ 10 ].createModeFromUuid == true )
end


--============================================================================--
-- Dialect boundary errors
--============================================================================--


function WFDslOzPathParserTest.testQLDelKeywordErrors()
	-- 'del' is QL-only - DSLOzPath uses 'delete'.
	local err = parseErr( 'del catalog.albums.$album' )
	assert( string.find( err, "'del'" )
			or string.find( err, 'DSLOzQL' )
			or string.find( err, 'delete' ),
		'expected QL-vs-Path dialect error; got: ' .. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testParseErrorsCarryExportedPrefix()
	-- errAt mints every parse-error message from the exported
	-- WFDslOzPathParser.kParseErrorPrefix constant (a single source of truth,
	-- also matched by WFDslOzWFRuntime.classifyDslError), so a reworded prefix
	-- moves both sites together.
	local prefix = WFDslOzPathParser.kParseErrorPrefix
	assert( type( prefix ) == 'string' and #prefix > 0,
		'expected an exported kParseErrorPrefix string' )

	local err = parseErr( 'catalog.albums |' )
	assert( err:sub( 1, #prefix ) == prefix,
		'expected the parse error to start with the exported prefix, got: '
			.. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testToMaskIsPhase4Error()
	local err = parseErr( 'toMask $album stub' )
	assert( string.find( err, 'phase 4' )
			or string.find( err, "'toMask'" ),
		'expected phase-4 error for toMask, got: ' .. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testBracketPredicateInDeleteRejected()
	-- Bracket predicates are DSLOzQL; DSLOzPath uses dot keys.
	local err = parseErr( 'null > catalog.albums[id eq "a1"]' )
	assert( string.find( err, 'Unexpected token' )
			or string.find( err, 'bracket' ),
		'expected bracket-predicate rejection, got: ' .. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testBracketPredicateInPutRejected()
	local err = parseErr( '{ payload: { name: "X" } } > catalog.albums[id eq "a1"]' )
	assert( string.find( err, 'Unexpected token' )
			or string.find( err, 'bracket' ),
		'expected bracket-predicate rejection, got: ' .. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testParenthesizedPredicateGrouping()
	-- DSL V2 Section 6: `predicate ::= "(" predicate ")"`. A parenthesised
	-- sub-predicate is legal in the filter position and re-associates the
	-- ordinary cond_and/cond_or/cond_not nodes.
	-- A single parenthesised comparison unwraps to that comparison.
	local s = parseFilterPipe( 'catalog.assets?((@.subtype eq "image"))' )
	assert( s.pipe.name == 'filter' )
	assert( s.pipe.args.type == 'cond_binop',
		'a single grouped comparison should unwrap to cond_binop' )
	assert( s.pipe.args.op == '=' )

	-- `A and (B or C)` groups the OR under the right of the top-level AND.
	local g = parseFilterPipe(
		'catalog.assets?(@.subtype eq "image" '
				.. 'and (@.payload.width ge 5000 or @.subtype eq "video"))' )
	assert( g.pipe.args.type == 'cond_and',
		'top level should be AND, got: ' .. tostring( g.pipe.args.type ) )
	assert( g.pipe.args.right.type == 'cond_or',
		'the grouped (B or C) should be the AND right operand' )

	-- Grouping overrides the default `and`-binds-tighter precedence:
	-- `(A or B) and C` puts the OR under the left of the AND.
	local h = parseFilterPipe(
		'catalog.assets?((@.subtype eq "video" or @.subtype eq "image") '
				.. 'and @.rating ge 4)' )
	assert( h.pipe.args.type == 'cond_and' )
	assert( h.pipe.args.left.type == 'cond_or',
		'the grouped (A or B) should be the AND left operand' )

	-- `not (A or B)` negates the whole group.
	local n = parseFilterPipe(
		'catalog.assets?(not (@.subtype eq "image" or @.subtype eq "video"))' )
	assert( n.pipe.args.type == 'cond_not' )
	assert( n.pipe.args.cond.type == 'cond_or' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testODataBooleanPrecedence()
	-- The OData `$filter` subset precedence, tightest -> loosest:
	--   grouping  >  comparison / in  >  not  >  and  >  or
	-- Assert the AST shape rather than just the result, so a precedence
	-- regression in the parser is caught structurally.

	-- `not` binds tighter than `and`: `not A and B` == `(not A) and B`.
	local a = parseFilterPipe(
		'catalog.assets?(not @.subtype eq "video" and @.rating ge 4)' )
	assert( a.pipe.args.type == 'cond_and',
		'top should be AND, got: ' .. tostring( a.pipe.args.type ) )
	assert( a.pipe.args.left.type == 'cond_not', '`not` should bind to A only' )
	assert( a.pipe.args.right.type == 'cond_binop' )

	-- `and` binds tighter than `or`: `A or B and C` == `A or (B and C)`.
	local o = parseFilterPipe(
		'catalog.assets?(@.subtype eq "video" '
				.. 'or @.subtype eq "image" and @.rating ge 4)' )
	assert( o.pipe.args.type == 'cond_or' )
	assert( o.pipe.args.left.type == 'cond_binop' )
	assert( o.pipe.args.right.type == 'cond_and',
		'the `B and C` should nest under the OR right' )

	-- other order: `A and B or C` == `(A and B) or C`.
	local o2 = parseFilterPipe(
		'catalog.assets?(@.subtype eq "image" and @.rating ge 4 '
				.. 'or @.subtype eq "video")' )
	assert( o2.pipe.args.type == 'cond_or' )
	assert( o2.pipe.args.left.type == 'cond_and' )
	assert( o2.pipe.args.right.type == 'cond_binop' )

	-- double negation: `not not A` == not(not(A)).
	local nn = parseFilterPipe( 'catalog.assets?(not not @.subtype eq "image")' )
	assert( nn.pipe.args.type == 'cond_not' )
	assert( nn.pipe.args.cond.type == 'cond_not' )

	-- `not` wraps a whole `in` membership (logical not, not a value not).
	local ni = parseFilterPipe( 'catalog.assets?(not @.subtype in ("image", "video"))' )
	assert( ni.pipe.args.type == 'cond_not' )
	assert( ni.pipe.args.cond.type == 'cond_in' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testSymmetricComparisonOperands()
	-- DSL V2 Section 6: `predicate ::= expression cmp expression` -- BOTH sides are
	-- general operands. Assert the normalized AST for each new operand form.

	-- Regression: field-vs-field is an ordinary cond_binop with a value_field
	-- RHS (unchanged).
	local ff = parseFilterPipe( 'catalog.assets?(@.payload.width lt @.payload.height)' )
	assert( ff.pipe.args.type == 'cond_binop' )
	assert( ff.pipe.args.op == '<' )
	assert( ff.pipe.args.value.type == 'value_field' )

	-- A sibling-lookup (catalog re-fetch) on the RHS -> value_lookup RHS.
	local lr = parseFilterPipe( 'catalog.assets?(@.id eq catalog.assets.(@.id).id)' )
	assert( lr.pipe.args.type == 'cond_binop' )
	assert( lr.pipe.args.field[ 1 ] == 'id' )
	assert( lr.pipe.args.value.type == 'value_lookup',
		'RHS sibling-lookup should be a value_lookup, got: '
				.. tostring( lr.pipe.args.value.type ) )
	assert( lr.pipe.args.value.root == 'assets' )
	assert( lr.pipe.args.value.keyPath[ 1 ] == 'id' )

	-- A sibling-lookup LHS with a current-element field RHS -> cond_lookup_binop
	-- whose value is a value_field.
	local lf = parseFilterPipe(
		'catalog.assets?(catalog.assets.(@.id).subtype eq @.subtype)' )
	assert( lf.pipe.args.type == 'cond_lookup_binop' )
	assert( lf.pipe.args.value.type == 'value_field' )
	assert( lf.pipe.args.value.path[ 1 ] == 'subtype' )

	-- A literal on the LHS normalizes by swapping onto the field, flipping the
	-- operator: '0.5 lt @.score' becomes 'score > 0.5'.
	local ll = parseFilterPipe( 'catalog.assets?(0.5 lt @.payload.aesthetics.score)' )
	assert( ll.pipe.args.type == 'cond_binop' )
	assert( ll.pipe.args.field[ 1 ] == 'payload' )
	assert( ll.pipe.args.op == '>', 'lt with a literal LHS should flip to >' )
	assert( ll.pipe.args.value.type == 'value_number' )
	assert( ll.pipe.args.value.value == 0.5 )

	-- Literal-LHS equality (op unchanged for eq).
	local le = parseFilterPipe( 'catalog.assets?("video" eq @.subtype)' )
	assert( le.pipe.args.type == 'cond_binop' )
	assert( le.pipe.args.field[ 1 ] == 'subtype' )
	assert( le.pipe.args.op == '=' )
	assert( le.pipe.args.value.type == 'value_string' )
	assert( le.pipe.args.value.value == 'video' )

	-- A parenthesised value operand '(expr)' on the RHS unwraps to the value.
	local pv = parseFilterPipe( 'catalog.assets?(@.subtype eq ($album))' )
	assert( pv.pipe.args.type == 'cond_binop' )
	assert( pv.pipe.args.value.type == 'value_reg' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPutExplicitIdWithSubtypeIsCreate()
	-- '{ subtype, payload } > catalog.albums.<hexid>' is a bare record write to
	-- an explicit id. Whether it CREATES (subtype-bearing body against a bare id)
	-- is decided at EVAL time from the runtime body, so at parse time there is no
	-- uuid create signal, no nav, and no payload tail.
	local s = parseRedirectPut(
		'{ subtype: "collection", payload: { name: "Hex" } } '
				.. '> catalog.albums.032cc030aeea4389aee0d4943a2fcac4' )
	assert( s.root == 'albums' )
	assert( s.createModeFromUuid == false )
	assert( s.isPayloadWrite == false )
	assert( #s.navs == 0 )
	assert( s.filter.type == 'cond_pk' )

	-- Contrast: a .payload update parses as a payload write.
	local u = parseRedirectPut(
		'{ name: "X" } '
				.. '> catalog.albums.032cc030aeea4389aee0d4943a2fcac4.payload' )
	assert( u.isPayloadWrite == true )
end


--============================================================================--
-- Sibling-table lookup '.(@.expr)' form (DSLOzQL Section 11.1)
--============================================================================--


function WFDslOzPathParserTest.testFilterSiblingLookupCatalogPrefix()
	-- Colleague's exact script: filter with catalog prefix and a
	-- multi-segment payload tail on the looked-up doc.
	local s = parseFilterPipe(
		'catalog.assets?(catalog.assets.(@.asset.id).payload.aesthetics.score gt 0.80)' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'filter' )
	local cond = s.pipe.args
	assert( cond.type == 'cond_lookup_binop',
		'expected cond_lookup_binop, got ' .. tostring( cond.type ) )
	assert( cond.lookup.root == 'assets',
		"'catalog' prefix should be stripped, got "
				.. tostring( cond.lookup.root ) )
	assert( cond.lookup.keyPath[ 1 ] == 'asset' )
	assert( cond.lookup.keyPath[ 2 ] == 'id' )
	assert( cond.lookup.tailPath[ 1 ] == 'payload' )
	assert( cond.lookup.tailPath[ 2 ] == 'aesthetics' )
	assert( cond.lookup.tailPath[ 3 ] == 'score' )
	assert( cond.op == '>' )
	assert( cond.value.type == 'value_number' )
	assert( cond.value.value == 0.80 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterSiblingLookupNoCatalogPrefix()
	-- Bare '<root>.(@.expr).<tail>' without 'catalog.' - spec form.
	local s = parseFilterPipe( 'catalog.assets?(assets.(@.asset.id).name eq "Vacation")' )
	assert( s.pipe.args.type == 'cond_lookup_binop' )
	assert( s.pipe.args.lookup.root == 'assets' )
	assert( s.pipe.args.lookup.tailPath[ 1 ] == 'name' )
	assert( s.pipe.args.op == '=' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapSiblingLookup()
	local s = parseMapPipe(
		'catalog.assets.{ x: catalog.assets.(@.asset.id).payload.aesthetics.score }' )
	assert( s.pipe.name == 'map' )
	assert( s.pipe.args.kind == 'object_literal' )
	local body = s.pipe.args.entries[ 1 ].body
	assert( body.kind == 'sibling_lookup' )
	assert( body.root == 'assets' )
	assert( body.keyPath[ 2 ] == 'id' )
	assert( body.tailPath[ 3 ] == 'score' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapAndFilterSiblingLookupPipelines()
	local map = parseMapPipe(
		'catalog.albums.{ childCount: catalog.albums.(@.id).albums | count }' )
	local body = map.pipe.args.entries[ 1 ].body
	assert( body.kind == 'sibling_lookup' )
	assert( body.keyPath[ 1 ] == 'id' )
	assert( body.navs[ 1 ] == 'albums' )
	assert( #body.tailPath == 0 )
	assert( body.pipes[ 1 ].name == 'count' )

	local filter = parseFilterPipe(
		'catalog.albums?(catalog.albums.(@.id).albums | count gt 0)' )
	local cond = filter.pipe.args
	assert( cond.type == 'cond_lookup_binop' )
	assert( cond.lookup.navs[ 1 ] == 'albums' )
	assert( #cond.lookup.tailPath == 0 )
	assert( cond.lookup.pipes[ 1 ].name == 'count' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterSiblingLookupNoTailParses()
	-- 'assets.(@.id)' with no tail is a whole-doc lookup; the tail is OPTIONAL
	-- (matches LrPath), so this parses rather than erroring. Comparing a
	-- whole doc to a value is an eval-time concern, not a parse error.
	local s = parseFilterPipe( 'catalog.assets?(assets.(@.id) gt 0)' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'filter' )
	assert( s.pipe.args.type == 'cond_lookup_binop' )
	assert( #s.pipe.args.lookup.tailPath == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterBracketLookupRetired()
	-- The V1 bracket lookup '<root>[.expr]' is retired; a bracket in a
	-- predicate no longer forms a lookup and must fail to parse. Use the
	-- '<root>.(@.expr)' substitution form instead.
	local err = parseErr( 'catalog.assets?(assets[.asset.id].name gt 0)' )
	assert( err ~= nil,
		'expected a parse error for retired bracket lookup, got: '
				.. tostring( err ) )
end

--------------------------------------------------------------------------------

-- Spec's own Section 11.1 example: map { id: .asset.id, score: assets.(@.asset.id).x }
-- Each value is a map-body descriptor; sibling lookups in value position
-- compose with current-element paths.
function WFDslOzPathParserTest.testMapObjectLiteralWithSiblingLookup()
	local s = parseMapPipe(
		'catalog.albums.$album.assets.{ id: @.asset.id, '
				.. 'score: catalog.assets.(@.asset.id)'
				.. '.payload.aesthetics.score }' )
	assert( s.pipe.name == 'map' )
	local body = s.pipe.args
	assert( body.kind == 'object_literal',
		'expected object_literal map body, got '
				.. tostring( body.kind ) )
	assert( #body.entries == 2 )
	assert( body.entries[ 1 ].key == 'id' )
	assert( body.entries[ 1 ].body.kind == 'element_path' )
	assert( body.entries[ 1 ].body.path[ 1 ] == 'asset' )
	assert( body.entries[ 2 ].key == 'score' )
	assert( body.entries[ 2 ].body.kind == 'sibling_lookup' )
	assert( body.entries[ 2 ].body.root == 'assets' )
	assert( body.entries[ 2 ].body.tailPath[ 3 ] == 'score' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapObjectLiteralNested()
	-- Nested object literals compose recursively.
	local s = parseMapPipe(
		'catalog.assets.{ id: @.asset.id, info: { caption: @.caption, name: @.name } }' )
	local body = s.pipe.args
	assert( body.kind == 'object_literal' )
	assert( body.entries[ 2 ].key == 'info' )
	local inner = body.entries[ 2 ].body
	assert( inner.kind == 'object_literal' )
	assert( inner.entries[ 1 ].body.kind == 'element_path' )
	assert( inner.entries[ 1 ].body.path[ 1 ] == 'caption' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMapObjectLiteralFullExpressionValues()
	local s = parseMapPipe( [[catalog.assets.{
		register: $values | count,
		sql: sql`SELECT value FROM scratch`,
		catalog: catalog.assets.($ids) | count,
		perRow: (@.id | slice { count: 1 }) | count,
		projected: ({ outer: { value: @.subtype } }).outer.value,
		nested: (@.children).{ n: @.n }
	}]] )
	local body = s.pipe.args
	assert( body.kind == 'object_literal' )
	assert( #body.entries == 6 )
	assert( body.entries[ 1 ].body.kind == 'value' )
	assert( body.entries[ 1 ].body.value.type == 'value_query' )
	assert( body.entries[ 2 ].key == 'sql',
		'keyword sql must remain legal as a map key' )
	assert( body.entries[ 2 ].body.value.type == 'value_query' )
	assert( body.entries[ 3 ].body.value.type == 'value_query' )
	assert( body.entries[ 4 ].body.kind == 'element_pipe' )
	assert( #body.entries[ 4 ].body.pipes == 2 )
	assert( body.entries[ 5 ].body.kind == 'body_projection' )
	assert( body.entries[ 6 ].body.kind == 'nested_map' )
	assert( body.entries[ 6 ].body.body.kind == 'object_literal' )
end


--============================================================================--
-- AST dump cases for 2026-05-14-DSLOzAST.md
--
-- Each script below corresponds to one of the 16 example scripts in the
-- doc. The test prints the AST so the doc can be regenerated; it also
-- asserts the dump is non-empty so we know the parser still accepts the
-- Path syntax.
--============================================================================--


local function dumpAst( name, script )
	local dump = WFDslOzAstPrinter.dump( script )
	print( '\n========== ' .. name .. ' ==========\n' .. script
			.. '\n----- AST -----\n' .. dump )
	assert( not string.find( dump, '^ERROR:' ),
		name .. ' failed to parse: ' .. dump )
	return dump
end


function WFDslOzPathParserTest.testDocScriptAstDumps()
	dumpAst( 'Script 1', [[
"album-id" > $album
catalog.albums.$album.assets.asset?(@.rating ge 4).id]] )

	dumpAst( 'Script 2', [[
catalog.albums?(subtype eq "collection").id]] )

	dumpAst( 'Script 3', [[
catalog.assets?(captureDate ne null and rating eq 0).id]] )

	dumpAst( 'Script 4', [[
catalog.albums?(subtype eq "collection_set").{ id: @.id, name: @.name, subtype: @.subtype }]] )

	dumpAst( 'Script 5', [[
"album-id" > $album
catalog.albums.$album.assets?(catalog.assets.(@.assetId).rating ge 4).assetId]] )

	dumpAst( 'Script 6', [[
"album-id" > $album
catalog.albums.$album.assets.{ id: @.assetId, rating: catalog.assets.(@.assetId).rating }]] )

	dumpAst( 'Script 7', [[
uuid > $album
{ subtype: "collection", name: "My Collection" } > catalog.albums.$album
catalog.albums.$album.id]] )

	dumpAst( 'Script 8', [[
"album-id" > $w1
{ name: "Renamed Album" } > catalog.albums.$w1]] )

	dumpAst( 'Script 9', [[
"album-id" > $w1
null > catalog.albums.$w1]] )

	dumpAst( 'Script 10', [[
"album-id" > $alb
"a1" > $r2
{} > catalog.albums.$alb.assets.$r2]] )

	dumpAst( 'Script 11', [[
"album-id" > $alb
"a1" > $r2
null > catalog.albums.$alb.assets.$r2]] )

	dumpAst( 'Script 12', [[
["a1","a2","a3"] > $w1
{ rating: 5 } > catalog.assets.$w1]] )

	dumpAst( 'Script 13', [[
"asset-id" > $r2
{ rating: 4 } > catalog.assets.$r2
catalog.assets.$r2
| single]] )

	dumpAst( 'Script 14', [[
"parent-album-id" > $pa
catalog.albums.$pa.id
| single > $r2
{ subtype: "collection_set", name: "Child Set", parentId: $r2 } > catalog.albums.uuid]] )

	dumpAst( 'Script 15', [[
"asset-id" > $r2
0.7 > $thresh
{ rating: 4 } > catalog.assets.$r2
catalog.assets.$r2
| single > $r3
sql`SELECT score FROM ai_scores WHERE assetId = $r2`]] )

	dumpAst( 'Script 16', [[
"album-id" > $alb
"x" > $r2
catalog.albums.$alb
| single > $r3
catalog.albums.$alb.assets.$r3?(@.rating ge 4).id
catalog.albums?(subtype eq "collection" or subtype eq "set" and not name eq null)
{ subtype: "collection", name: $r2 } > catalog.albums.uuid
{} > catalog.albums.$alb.assets.$r3
null > catalog.albums.$alb
sql`SELECT score FROM scores WHERE assetId = $alb ORDER BY score DESC`]] )
end


--============================================================================--
-- bare-dot filter predicates (patch #3) and line-bounded args (patch #6)
--============================================================================--


function WFDslOzPathParserTest.testFilterBareDotBinop()
	-- '?(@ eq "x")' compares each scalar element against "x" (section
	-- 11.2.1). A bare '@' parses to a current_path with an empty path.
	local s = parseFilterPipe( 'catalog.assets?(@ eq "x")' )
	assert( s.type == 'operator_stmt' )
	assert( s.pipe.name == 'filter' )
	assert( s.pipe.args.type == 'cond_binop' )
	assert( s.pipe.args.op == '=' )
	assert( type( s.pipe.args.field ) == 'table' and #s.pipe.args.field == 0,
		'bare-dot field path should be empty' )
	assert( s.pipe.args.value.value == 'x' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterBareDotIn()
	-- '?(@ in (...))' tests membership of each scalar element.
	local s = parseFilterPipe( 'catalog.assets?(@ in ("a", "b"))' )
	assert( s.pipe.args.type == 'cond_in' )
	assert( #s.pipe.args.field == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterBareDotNotUndefined()
	-- '?(@ ne null)' keeps the non-null scalar elements; 'ne'
	-- wraps the IS NULL test in a cond_not. (In V2 there is no `undefined`;
	-- absence is spelled `ne null`, still compiled via cond_undefined.)
	local s = parseFilterPipe( 'catalog.assets?(@ ne null)' )
	assert( s.pipe.args.type == 'cond_not' )
	assert( s.pipe.args.cond.type == 'cond_undefined' )
	assert( #s.pipe.args.cond.field == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testPrepopulationStatementsAreDistinct()
	-- 'args' is gone (DSLEnhancements Section 6): parameters are stashed into named
	-- registers via `expr > $name` redirects, each its own statement. A trailing
	-- register read on its own line is likewise a separate statement.
	local ast = parse( '"b" > $r2\n$r3' )
	assert( #ast.statements == 3,
		'expected 3 statements, got ' .. tostring( #ast.statements ) )
	assert( ast.statements[ 1 ].type == 'literal_stmt' )
	assert( ast.statements[ 2 ].type == 'redirect' )
	assert( ast.statements[ 2 ].regIndex == 'r2' )
	assert( ast.statements[ 3 ].type == 'literal_stmt',
		'trailing $r3 read should be its own statement' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testMultiLineArrayLiteralParsesWhole()
	-- A multi-line array literal is a single bare-literal statement (the
	-- prepopulation form that sets $1), parsed whole across newlines.
	local s = parseStmt( '[\n"a",\n"b"\n]' )
	assert( s.type == 'literal_stmt' )
	assert( s.value.type == 'value_array' )
	assert( #s.value.items == 2 )
end


--============================================================================--
-- clip is gone (DSL V2 migration, Milestone 1 Step 1.2). `clip` is no longer
-- special-cased in parseStatement, and with extension operators removed
-- (Milestone 7.1) it is no longer a generic operator either: unlike `assign`
-- (which now gets a pointed migration error, see
-- testAssignIsUnregisteredOperator above), a bare `clip` still falls through
-- to an ordinary, unregistered path root. Any trailing `{ ... }` is a separate
-- literal statement.
--
-- Lua-specific wrinkle (does NOT apply to the TS interpreter, which has a
-- generic dot-expression case in its JSON-value parser): the object literal is
-- parsed with `parseValue`, which has no branch for a bare `.field` token.
-- Every realistic former clip script used `image: .id` / `image: .asset.id`
-- (a per-element dot-expression) -- so in Lua the trailing object literal is a
-- PARSE ERROR (fails loudly at parse time). A clip-shaped object with no
-- dot-expression inside it parses fine, as a path root followed by a literal.
--============================================================================--


function WFDslOzPathParserTest.testClipWithDotExpressionIsNowAParseError()
	local err = parseErr( 'clip { image: .id, ref: "sunset" }' )
	assert( string.find( err, 'expected value, got dot', 1, true ),
		'expected a dot-value parse error, got: ' .. err )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testClipWithoutDotExpressionIsUnregisteredOperator()
	local s = parseStmt( 'clip' )
	assert( s.type == 'query_expr' )
	assert( s.root == 'clip' )
end


--============================================================================--
-- `(expr)` as a full path ROOT (DSL V2 Section 3.1 / Milestone 7.2).
--
-- A parenthesized expression roots a path: the inner expression (a base
-- path/primitive plus any `|` operator stages) parses into an `expr_root` node
-- carrying its own statement list; trailing `.field` / `?(...)` / `.{...}` segments
-- and `| operator` stages OUTSIDE the parens relocate onto the root value as
-- pipes, exactly as they do after any other statement. This is DISTINCT from
-- the mid-path `.(expr)` substitution segment (which splices a value as a KEY).
--============================================================================--


function WFDslOzPathParserTest.testExprRootPipelineThenProject()
	-- `(catalog.albums | deal 5).id` -> [ expr_root, map(id) ]; the expr_root's
	-- inner statements are the query plus the `deal` pipe.
	local ast = parse( '(catalog.albums | deal 5).id' )
	assert( #ast.statements == 2, 'expected 2 statements' )
	local root = ast.statements[ 1 ]
	assert( root.type == 'expr_root', 'expected expr_root, got ' .. root.type )
	assert( #root.statements == 2 )
	assert( root.statements[ 1 ].type == 'query_expr' )
	assert( root.statements[ 1 ].root == 'albums' )
	assert( root.statements[ 2 ].type == 'operator_stmt'
		and root.statements[ 2 ].pipe.name == 'deal' )
	-- Trailing `.id` projects off the root value as a map pipe.
	assert( ast.statements[ 2 ].type == 'operator_stmt'
		and ast.statements[ 2 ].pipe.name == 'map' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootRegisterValue()
	-- `($a.payload).name` -> expr_root wrapping a single literal_stmt (a
	-- register value $a.payload), then a trailing `.name` map projection.
	local ast = parse( '($a.payload).name' )
	local root = ast.statements[ 1 ]
	assert( root.type == 'expr_root' )
	assert( #root.statements == 1 )
	local inner = root.statements[ 1 ]
	assert( inner.type == 'literal_stmt' )
	assert( inner.value.type == 'value_reg' )
	assert( inner.value.index == 'a' )
	assert( inner.value.path[ 1 ] == 'payload' )
	assert( ast.statements[ 2 ].pipe.name == 'map' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootBarePipelineNoTrailing()
	-- `(catalog.albums | count)` is a single expr_root statement; the `count`
	-- pipe lives INSIDE the parens.
	local ast = parse( '(catalog.albums | count)' )
	assert( #ast.statements == 1 )
	local root = ast.statements[ 1 ]
	assert( root.type == 'expr_root' )
	assert( root.statements[ 2 ].pipe.name == 'count' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootNested()
	-- `((catalog.albums | deal 2)).id` nests an expr_root inside an expr_root.
	local ast = parse( '((catalog.albums | deal 2)).id' )
	local outer = ast.statements[ 1 ]
	assert( outer.type == 'expr_root' )
	assert( outer.statements[ 1 ].type == 'expr_root',
		'expected a nested expr_root' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootPrimitiveAndSql()
	-- Object-literal root, array-literal root (with an outer pipe), sql root.
	local objAst = parse( '({ name: "Oslo" }).name' )
	assert( objAst.statements[ 1 ].type == 'expr_root' )
	assert( objAst.statements[ 1 ].statements[ 1 ].value.type == 'value_object' )

	local arrAst = parse( '([1, 2, 3]) | count' )
	assert( arrAst.statements[ 1 ].type == 'expr_root' )
	assert( arrAst.statements[ 1 ].statements[ 1 ].value.type == 'value_array' )
	assert( arrAst.statements[ 2 ].pipe.name == 'count' )

	local sqlAst = parse( '(sql`SELECT id FROM scratch`).id' )
	assert( sqlAst.statements[ 1 ].statements[ 1 ].type == 'sql_stmt' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testObjectValuesAreFullCatalogAndSqlExpressions()
	local s = parseStmt( [[{
		count: catalog.albums | count,
		rows: sql`SELECT value FROM scratch`,
		sql: (sql`SELECT value FROM scratch`) | slice { count: 2 } | count,
		literal: ([1, 2, 3, 4]) | slice { count: 2 } | count,
		projected: ({ outer: { value: "ok" } }).outer.value,
		rooted: (catalog.assets | slice { count: 3 }).id | count,
		register: $values | slice { count: 2 } | count,
		eq: 8
	}]] )
	assert( s.type == 'literal_stmt' )
	assert( s.value.type == 'value_object' )
	assert( #s.value.entries == 8 )
	assert( s.value.entries[ 1 ].key == 'count' )
	assert( s.value.entries[ 1 ].value.type == 'value_query' )
	assert( s.value.entries[ 1 ].value.statements[ 2 ].pipe.name == 'count' )
	assert( s.value.entries[ 2 ].value.type == 'value_query' )
	assert( s.value.entries[ 2 ].value.statements[ 1 ].type == 'sql_stmt' )
	assert( s.value.entries[ 3 ].key == 'sql',
		'reserved word sql must remain legal as an object key' )
	assert( s.value.entries[ 3 ].value.type == 'value_query' )
	assert( s.value.entries[ 3 ].value.statements[ 3 ].pipe.name == 'count' )
	assert( s.value.entries[ 4 ].value.statements[ 3 ].pipe.name == 'count' )
	assert( s.value.entries[ 5 ].value.statements[ 2 ].pipe.name == 'map' )
	assert( s.value.entries[ 6 ].value.statements[ 3 ].pipe.name == 'count' )
	assert( s.value.entries[ 7 ].value.statements[ 3 ].pipe.name == 'count' )
	assert( s.value.entries[ 8 ].key == 'eq' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testObjectValuesAreRegisterRootedMapAndFilterExpressions()
	local s = parseStmt( [[{
		mapped: $groups.{
			label: @.label,
			actual: catalog.albums.(@.albumId).assets | count
		},
		filtered: $albums?(
			catalog.albums.(@.id).assets | count gt 10
		).id,
		status: "ready"
	}]] )
	assert( s.type == 'literal_stmt' )
	assert( s.value.type == 'value_object' )
	assert( #s.value.entries == 3 )

	local mapped = s.value.entries[ 1 ].value
	assert( mapped.type == 'value_query' )
	assert( mapped.statements[ 1 ].type == 'literal_stmt' )
	assert( mapped.statements[ 1 ].value.type == 'value_reg' )
	assert( mapped.statements[ 2 ].pipe.name == 'map' )
	assert( mapped.statements[ 2 ].pipe.args.entries[ 2 ].body.pipes[ 1 ].name == 'count' )

	local filtered = s.value.entries[ 2 ].value
	assert( filtered.type == 'value_query' )
	assert( filtered.statements[ 1 ].type == 'literal_stmt' )
	assert( filtered.statements[ 1 ].value.type == 'value_reg' )
	assert( filtered.statements[ 2 ].pipe.name == 'filter' )
	assert( filtered.statements[ 3 ].pipe.name == 'map' )
	assert( s.value.entries[ 3 ].key == 'status' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testFilterOperandsAreFullExpressions()
	local direct = parseFilterPipe(
		'([2,3,4])?(@ eq sql`SELECT value FROM scratch` | single)' )
	assert( direct.pipe.args.type == 'cond_binop' )
	assert( direct.pipe.args.value.type == 'value_query' )

	local symmetric = parseFilterPipe(
		'([2,3,4])?((sql`SELECT value FROM scratch`) | single eq @)' )
	assert( symmetric.pipe.args.type == 'cond_binop' )
	assert( symmetric.pipe.args.value.type == 'value_query' )

	local membership = parseFilterPipe(
		'([{values:[1]}])?((@.values | count) in (1, $target))' )
	assert( membership.pipe.args.type == 'cond_expr_in' )
	assert( membership.pipe.args.left.type == 'value_element_pipe' )
	assert( membership.pipe.args.values.items[ 2 ].type == 'value_reg' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootFilterAndMapAfterRoot()
	-- A `?(...)` filter and a `.{...}` map both relocate onto the root value.
	local fAst = parse( '(catalog.assets | deal 3)?(@.subtype eq "image")' )
	assert( fAst.statements[ 1 ].type == 'expr_root' )
	assert( fAst.statements[ 2 ].pipe.name == 'filter' )

	local mAst = parse( '(catalog.albums).{ id: @.id }' )
	assert( mAst.statements[ 1 ].type == 'expr_root' )
	assert( mAst.statements[ 2 ].pipe.name == 'map' )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testEmptyExprRootIsError()
	local err = parseErr( '().id' )
	assert( string.find( err, "empty '()'", 1, true ),
		'expected empty-() error, got: ' .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testRedirectInsideExprRootIsError()
	local err = parseErr( '(catalog.albums > $x).id' )
	assert( string.find( err, 'redirect', 1, true ),
		'expected redirect-inside-() error, got: ' .. tostring( err ) )
end

--------------------------------------------------------------------------------

function WFDslOzPathParserTest.testExprRootAsRedirectSinkIsError()
	-- `5 > (catalog.albums)` - an (expr) cannot be a redirect SINK.
	local err = parseErr( '5 > (catalog.albums)' )
	assert( err ~= nil )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzPathParserTest', WFDslOzPathParserTest )
