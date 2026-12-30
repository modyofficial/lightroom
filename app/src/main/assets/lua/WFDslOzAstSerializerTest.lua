--[[----------------------------------------------------------------------------

WFDslOzAstSerializerTest.lua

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


-- Unit tests for WFDslOzAstSerializer.serialize, the AST-to-DSL-source
-- serializer used by WFDslOzWFRuntime's DSL failure anonymizer. Targets the
-- DSL V2 (DSLOzPath) AST.
--
-- Two styles of coverage:
--
--   * Exact-string assertions on ASTs built directly with WFDslOzAst
--     constructors (or literal map-body descriptors), one per node type. These
--     pin the redaction contract the anonymizer depends on ('str#N' string
--     literals, '<sql redacted>' sql, redacted object keys) and the surface
--     spelling of each V2 node.
--   * Round-trip checks: for real V2 scripts, lex+parse, serialize, then
--     lex+parse the RESULT and assert the two ASTs are structurally equal once
--     source locations are stripped. This is the strongest correctness check --
--     it proves the serializer emits valid, faithful V2 source.


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzAstSerializer = require 'WFDslOzAstSerializer'
local WFDslOzAst           = require 'WFDslOzAst'
local WFDslOzLexer         = require 'WFDslOzLexer'
local WFDslOzPathParser    = require 'WFDslOzPathParser'
local KSTableUtils         = require 'KSTableUtils'


--============================================================================--

local WFDslOzAstSerializerTest = {}


local serialize = WFDslOzAstSerializer.serialize


-- Shorthand aliases for the AST constructors used throughout.
local literalStmt  = WFDslOzAst.literalStmt
local sqlStmt      = WFDslOzAst.sqlStmt
local redirect     = WFDslOzAst.redirect
local queryExpr    = WFDslOzAst.queryExpr
local operatorStmt = WFDslOzAst.operatorStmt
local scoreStmt    = WFDslOzAst.scoreStmt
local condPk       = WFDslOzAst.condPk
local condBinop    = WFDslOzAst.condBinop
local condLookupBinop = WFDslOzAst.condLookupBinop
local condPipeBinop = WFDslOzAst.condPipeBinop
local condExprBinop = WFDslOzAst.condExprBinop
local condIn       = WFDslOzAst.condIn
local condUndefined = WFDslOzAst.condUndefined
local condAnd      = WFDslOzAst.condAnd
local condOr       = WFDslOzAst.condOr
local condNot      = WFDslOzAst.condNot
local nav          = WFDslOzAst.nav
local projSingle   = WFDslOzAst.projSingle
local pipe         = WFDslOzAst.pipe
local valueString  = WFDslOzAst.valueString
local valueNumber  = WFDslOzAst.valueNumber
local valueBool    = WFDslOzAst.valueBool
local valueNull    = WFDslOzAst.valueNull
local valueUuid    = WFDslOzAst.valueUuid
local valueSandboxUuid = WFDslOzAst.valueSandboxUuid
local valueArray   = WFDslOzAst.valueArray
local valueObject  = WFDslOzAst.valueObject
local valueReg     = WFDslOzAst.valueReg
local valueField   = WFDslOzAst.valueField
local valueElementPipe = WFDslOzAst.valueElementPipe


--============================================================================--
-- Redaction contract (what the anonymizer depends on)
--============================================================================--


function WFDslOzAstSerializerTest.rxTestRedactedStringLiteral( rxTest )
	-- The anonymizer replaces string literals with 'str#N'; the serializer emits
	-- them as an ordinary quoted string.
	rxTest:expectEqual(
		'"str#1"', serialize( literalStmt( valueString( 'str#1' ) ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRedactedSqlTemplate( rxTest )
	-- The anonymizer scrubs sqlTemplate to this fixed marker; the serializer
	-- must wrap it back in backticks as a tagged 'sql' template.
	rxTest:expectEqual(
		'sql`<sql redacted>`', serialize( sqlStmt( '<sql redacted>' ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRedactedObjectKeyIsQuoted( rxTest )
	-- A redacted key ('str#N') is not identifier-shaped, so it emits quoted.
	local ast = literalStmt( valueObject{
		{ key = 'str#1', value = valueString( 'str#2' ) },
	} )
	rxTest:expectEqual( '{ "str#1": "str#2" }', serialize( ast ) )
end


--============================================================================--
-- Statements
--============================================================================--


function WFDslOzAstSerializerTest.rxTestSqlRawTemplate( rxTest )
	rxTest:expectEqual( 'sql`SELECT 1`', serialize( sqlStmt( 'SELECT 1' ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestLiteralStatement( rxTest )
	rxTest:expectEqual( '42', serialize( literalStmt( valueNumber( 42 ) ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRedirectRegister( rxTest )
	rxTest:expectEqual( '> $album', serialize( redirect( 'album' ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestScoreStatement( rxTest )
	rxTest:expectEqual( '| score', serialize( scoreStmt() ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestOperatorStmtCountNoArg( rxTest )
	rxTest:expectEqual( '| count', serialize( operatorStmt( pipe( 'count' ) ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestOperatorStmtGenericValueArg( rxTest )
	local ast = operatorStmt( pipe( 'deal', valueNumber( 5 ) ) )
	rxTest:expectEqual( '| deal 5', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestOperatorStmtFilter( rxTest )
	-- A '?( ... )' filter segment, with the comparison operator in WORD form.
	local ast = operatorStmt(
		pipe( 'filter', condBinop( { 'rating' }, '>', valueNumber( 3 ) ) ) )
	rxTest:expectEqual( '?( @.rating gt 3 )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestOperatorStmtMapProjection( rxTest )
	-- A relocated trailing '.field' projection renders as the '.field' segment.
	local ast = operatorStmt(
		pipe( 'map', { kind = 'element_path', path = { 'id' } } ) )
	rxTest:expectEqual( '.id', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestOperatorStmtMapObjectLiteral( rxTest )
	local ast = operatorStmt( pipe( 'map', {
		kind = 'object_literal',
		entries = {
			{ key = 'id', body = { kind = 'element_path', path = { 'id' } } },
			{ key = 'sub', body = { kind = 'element_path', path = { 'subtype' } } },
		},
	} ) )
	rxTest:expectEqual( '.{ id: @.id, sub: @.subtype }', serialize( ast ) )
end


--============================================================================--
-- Conditions (all comparison operators render as WORD forms)
--============================================================================--


function WFDslOzAstSerializerTest.rxTestCondBinop( rxTest )
	local ast = operatorStmt( pipe( 'filter',
		condBinop( { 'payload', 'width' }, '<', valueNumber( 100 ) ) ) )
	rxTest:expectEqual( '?( @.payload.width lt 100 )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondExprBinop( rxTest )
	-- Expr-vs-expr: '@' field compared to another '@' field.
	local ast = operatorStmt( pipe( 'filter', condExprBinop(
		valueField( { 'payload', 'width' } ), '<',
		valueField( { 'payload', 'height' } ) ) ) )
	rxTest:expectEqual(
		'?( @.payload.width lt @.payload.height )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondLookupBinop( rxTest )
	local ast = operatorStmt( pipe( 'filter', condLookupBinop(
		{ root = 'scores', keyPath = { 'asset', 'id' }, navs = {},
			tailPath = { 'score' } },
		'>', valueNumber( 3 ) ) ) )
	rxTest:expectEqual(
		'?( scores.(@.asset.id).score gt 3 )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondPipeBinop( rxTest )
	local ast = operatorStmt( pipe( 'filter', condPipeBinop(
		{ path = { 'tags' }, pipes = { { name = 'count' } }, tail = {} },
		'>=', valueNumber( 2 ) ) ) )
	rxTest:expectEqual( '?( (@.tags | count) ge 2 )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondIn( rxTest )
	local ast = operatorStmt( pipe( 'filter', condIn( { 'subtype' },
		valueArray{ valueString( 'str#1' ), valueString( 'str#2' ) } ) ) )
	rxTest:expectEqual(
		'?( @.subtype in ( "str#1", "str#2" ) )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondUndefined( rxTest )
	local ast = operatorStmt(
		pipe( 'filter', condUndefined( { 'caption' } ) ) )
	rxTest:expectEqual( '?( @.caption eq null )', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestCondAndOrNot( rxTest )
	local ast = operatorStmt( pipe( 'filter', condOr(
		condAnd(
			condBinop( { 'rating' }, '>', valueNumber( 3 ) ),
			condNot( condUndefined( { 'caption' } ) ) ),
		condBinop( { 'flag' }, '=', valueString( 'str#1' ) ) ) ) )
	rxTest:expectEqual(
		'?( @.rating gt 3 and not @.caption eq null or @.flag eq "str#1" )',
		serialize( ast ) )
end


--============================================================================--
-- Values
--============================================================================--


function WFDslOzAstSerializerTest.rxTestScalarValues( rxTest )
	rxTest:expectEqual( 'true', serialize( literalStmt( valueBool( true ) ) ) )
	rxTest:expectEqual( 'false', serialize( literalStmt( valueBool( false ) ) ) )
	rxTest:expectEqual( 'null', serialize( literalStmt( valueNull() ) ) )
	rxTest:expectEqual( 'uuid', serialize( literalStmt( valueUuid() ) ) )
	rxTest:expectEqual(
		'sandboxuuid', serialize( literalStmt( valueSandboxUuid() ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueArray( rxTest )
	local ast = literalStmt( valueArray{
		valueString( 'str#1' ), valueNumber( 2 ), valueBool( true ),
	} )
	rxTest:expectEqual( '[ "str#1", 2, true ]', serialize( ast ) )
	rxTest:expectEqual( '[]', serialize( literalStmt( valueArray{} ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueObject( rxTest )
	local ast = literalStmt( valueObject{
		{ key = 'id', value = valueString( 'str#1' ) },
		{ key = 'n', value = valueNumber( 3 ) },
	} )
	rxTest:expectEqual( '{ id: "str#1", n: 3 }', serialize( ast ) )
	rxTest:expectEqual( '{}', serialize( literalStmt( valueObject{} ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueObjectRegisterKey( rxTest )
	-- A $name register may be used as an object key.
	local ast = literalStmt( valueObject{
		{ key = valueReg( 'k', {} ), value = valueString( 'str#1' ) },
	} )
	rxTest:expectEqual( '{ $k: "str#1" }', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueRegWithPath( rxTest )
	local ast = literalStmt( valueReg( 'r3', { 'payload', 'name' } ) )
	rxTest:expectEqual( '$r3.payload.name', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueField( rxTest )
	rxTest:expectEqual(
		'@.payload.width', serialize( literalStmt( valueField(
			{ 'payload', 'width' } ) ) ) )
	rxTest:expectEqual( '@', serialize( literalStmt( valueField( {} ) ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestValueElementPipe( rxTest )
	local ast = literalStmt( valueElementPipe(
		{ 'tags' }, { { name = 'count' } }, {} ) )
	rxTest:expectEqual( '(@.tags | count)', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestStringEscaping( rxTest )
	-- Embedded double-quote and backslash must be escaped so the emitted string
	-- is a valid quoted literal.
	local raw = 'a' .. '"' .. 'b' .. '\\' .. 'c'
	rxTest:expectEqual(
		'"a\\"b\\\\c"', serialize( literalStmt( valueString( raw ) ) ) )
	rxTest:expectEqual(
		'"a\\nb"', serialize( literalStmt( valueString( 'a\nb' ) ) ) )
end


--============================================================================--
-- Query paths (built directly; primary-key segments and navigation)
--============================================================================--


function WFDslOzAstSerializerTest.rxTestQueryPkAndNav( rxTest )
	local ast = queryExpr{
		root = 'albums',
		filter = condPk( valueReg( 'album', {} ) ),
		navs = { nav( 'assets' ) },
	}
	rxTest:expectEqual( 'albums.$album.assets', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestQuerySigilAndUuid( rxTest )
	local ast = queryExpr{ sigil = '!', root = 'albums',
		filter = condPk( valueUuid() ) }
	rxTest:expectEqual( '!albums.uuid', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestQuerySandboxUuidPk( rxTest )
	local ast = queryExpr{ root = 'albums',
		filter = condPk( valueSandboxUuid() ) }
	rxTest:expectEqual( 'albums.sandboxuuid', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestQueryPkArray( rxTest )
	local ast = queryExpr{ root = 'assets', filter = condPk(
		valueArray{ valueString( 'str#1' ), valueString( 'str#2' ) } ) }
	rxTest:expectEqual( 'assets.[ "str#1", "str#2" ]', serialize( ast ) )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestQueryProjection( rxTest )
	local ast = queryExpr{ root = 'assets',
		projection = projSingle{ 'payload', 'captureDate' } }
	rxTest:expectEqual( 'assets.payload.captureDate', serialize( ast ) )
end


--============================================================================--
-- Round-trip: serialize real V2 scripts and re-parse the result
--============================================================================--


-- Recursively drop { line, col } 'loc' tables so two ASTs can be compared for
-- structural equality regardless of the source positions that produced them.
local function stripLoc( node )
	if type( node ) ~= 'table' then return node end
	local out = {}
	for k, v in pairs( node ) do
		if k ~= 'loc' then
			out[ k ] = stripLoc( v )
		end
	end
	return out
end

--------------------------------------------------------------------------------

local function parseSource( src )
	local tokens, lexErr = WFDslOzLexer.tokenize( src )
	assert( lexErr == nil, tostring( lexErr ) )
	local ast, parseErr = WFDslOzPathParser.parse( tokens )
	assert( parseErr == nil, tostring( parseErr ) )
	return ast
end

--------------------------------------------------------------------------------

-- Parse, serialize, re-parse, and assert the two ASTs are structurally equal.
local function expectRoundTrip( rxTest, src )
	local originalAst = parseSource( src )
	local rendered = serialize( originalAst )
	local reparsedAst = parseSource( rendered )
	rxTest:expectTrue(
		KSTableUtils.deepEquals( stripLoc( originalAst ), stripLoc( reparsedAst ) ),
		'serialized script did not re-parse to an equivalent AST.\nsource:\n'
			.. src .. '\nrendered:\n' .. rendered )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripBasicQuery( rxTest )
	expectRoundTrip( rxTest, 'catalog.albums.$album.assets | count' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripSql( rxTest )
	expectRoundTrip( rxTest, 'sql`SELECT id FROM scratch`' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripRedirect( rxTest )
	expectRoundTrip( rxTest, 'catalog.albums.$album > $best' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripRedirectPutCreate( rxTest )
	expectRoundTrip( rxTest, '{ subtype: "collection", name: "X" } > catalog.albums.uuid' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripFilterAndPipe( rxTest )
	expectRoundTrip( rxTest, 'catalog.assets?(@.rating gt 3) | single' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripProjection( rxTest )
	expectRoundTrip( rxTest, 'catalog.assets.payload.captureDate' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripRecordMap( rxTest )
	expectRoundTrip( rxTest,
		'catalog.assets.{ id: @.id, sub: @.subtype }' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripBooleanPredicate( rxTest )
	expectRoundTrip( rxTest,
		'catalog.assets?(@.rating gt 3 and not @.subtype in ("image", "video"))' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripSiblingLookupFilter( rxTest )
	expectRoundTrip( rxTest,
		'catalog.assets?(catalog.scores.(@.id).score gt 0.8) | count' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripExprRoot( rxTest )
	expectRoundTrip( rxTest, '(catalog.albums | count)' )
end

--------------------------------------------------------------------------------

function WFDslOzAstSerializerTest.rxTestRoundTripMultiStatement( rxTest )
	local src = table.concat( {
		'catalog.albums.$album.assets | count',
		'sql`SELECT 1`',
	}, '\n' )
	expectRoundTrip( rxTest, src )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzAstSerializerTest', WFDslOzAstSerializerTest )
