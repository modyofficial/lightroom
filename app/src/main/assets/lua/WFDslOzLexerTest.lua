--[[----------------------------------------------------------------------------

WFDslOzLexerTest.lua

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

local WFDslOzLexer = require 'WFDslOzLexer'


local T = WFDslOzLexer.T


--============================================================================--

local WFDslOzLexerTest = {}


-- Helper: tokenize and drop the trailing EOF and all location fields, so
-- tests can compare against a compact { type, value } expectation list.
local function lex( source )
	local tokens, err = WFDslOzLexer.tokenize( source )
	assert( err == nil, err )
	local out = {}
	for _, t in ipairs( tokens ) do
		if t.type ~= T.eof then
			out[ #out + 1 ] = { type = t.type, value = t.value }
		end
	end
	return out
end

--------------------------------------------------------------------------------

local function lexErr( source )
	local _, err = WFDslOzLexer.tokenize( source )
	assert( err ~= nil, 'expected error tokenizing ' .. source )
	return err
end

--------------------------------------------------------------------------------

local function equalTokens( got, want )
	assert( #got == #want, string.format(
		'token count mismatch: got %d, want %d', #got, #want ) )
	for i = 1, #want do
		assert( got[ i ].type == want[ i ].type, string.format(
			'token %d type mismatch: got %s, want %s',
			i, got[ i ].type, want[ i ].type ) )
		assert( got[ i ].value == want[ i ].value, string.format(
			'token %d value mismatch: got %s, want %s',
			i, tostring( got[ i ].value ), tostring( want[ i ].value ) ) )
	end
end


--============================================================================--
-- Whitespace and comments
--============================================================================--


function WFDslOzLexerTest.testEmptyInput()
	equalTokens( lex( '' ), {} )
	equalTokens( lex( '   \n\t\r ' ), {} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testLineComment()
	-- '#' starts a comment through end of line.
	equalTokens( lex( '# this is a comment\nalbums' ), {
		{ type = T.identifier, value = 'albums' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testCommentOnlyIsEmpty()
	equalTokens( lex( '# just a comment' ), {} )
	equalTokens( lex( '# one\n# two\n' ), {} )
end


--============================================================================--
-- Identifiers, keywords, hex-id rule
--============================================================================--


function WFDslOzLexerTest.testIdentifiers()
	equalTokens( lex( 'albums assets albumAssets versions' ), {
		{ type = T.identifier, value = 'albums' },
		{ type = T.identifier, value = 'assets' },
		{ type = T.identifier, value = 'albumAssets' },
		{ type = T.identifier, value = 'versions' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testKeywords()
	-- 'args' is intentionally NOT a keyword any more (DSLEnhancements Section 6): it
	-- lexes as a plain identifier. The parser rejects it at statement scope.
	-- 'assign' is likewise no longer a keyword (DSL V2 migration, Milestone 1
	-- Step 1.1): the 'assign' operator was removed with no replacement, so it
	-- now lexes as a plain identifier too (the parser treats 'assign { ... }'
	-- as an unregistered extension operator, erroring at execution time).
	equalTokens( lex( 'args assign in and or not put del toMask' ), {
		{ type = T.identifier, value = 'args' },
		{ type = T.identifier, value = 'assign' },
		{ type = T.kwIn, value = 'in' },
		{ type = T.kwAnd, value = 'and' },
		{ type = T.kwOr, value = 'or' },
		{ type = T.kwNot, value = 'not' },
		{ type = T.kwPut, value = 'put' },
		{ type = T.kwDel, value = 'del' },
		{ type = T.kwToMask, value = 'toMask' },
	} )
	equalTokens( lex( 'true false null undefined uuid' ), {
		{ type = T.kwTrue, value = 'true' },
		{ type = T.kwFalse, value = 'false' },
		{ type = T.kwNull, value = 'null' },
		-- 'undefined' is no longer a keyword (DSL V2 migration, Milestone 3
		-- Step 3.3): it lexes as an ordinary identifier now.
		{ type = T.identifier, value = 'undefined' },
		{ type = T.kwUuid, value = 'uuid' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testSandboxUuidKeyword()
	-- `sandboxuuid` is a reserved value primitive keyword (DSL V2 Section 3.0),
	-- alongside `uuid`.
	equalTokens( lex( 'uuid sandboxuuid' ), {
		{ type = T.kwUuid, value = 'uuid' },
		{ type = T.kwSandboxUuid, value = 'sandboxuuid' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testHexIdAsIdentifier()
	-- Digit-started tokens that contain a letter become identifiers.
	equalTokens( lex( '032cc030aeea4389aee0d4943a2fcac4' ), {
		{
			type = T.identifier,
			value = '032cc030aeea4389aee0d4943a2fcac4',
		},
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testIdentifierWithHyphens()
	-- Identifiers may contain hyphens (DSLOzQL grammar section 2).
	equalTokens( lex( 'ai-sky ai-people' ), {
		{ type = T.identifier, value = 'ai-sky' },
		{ type = T.identifier, value = 'ai-people' },
	} )
end


--============================================================================--
-- Numbers
--============================================================================--


function WFDslOzLexerTest.testIntegers()
	equalTokens( lex( '0 42 1234' ), {
		{ type = T.number, value = 0 },
		{ type = T.number, value = 42 },
		{ type = T.number, value = 1234 },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testFloats()
	equalTokens( lex( '0.5 1.25 3.14159' ), {
		{ type = T.number, value = 0.5 },
		{ type = T.number, value = 1.25 },
		{ type = T.number, value = 3.14159 },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testNegativeNumbers()
	-- '-' before a digit is part of the number token.
	equalTokens( lex( '-1 -0.5' ), {
		{ type = T.number, value = -1 },
		{ type = T.number, value = -0.5 },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testExponents()
	equalTokens( lex( '1e3 2.5E-2' ), {
		{ type = T.number, value = 1000 },
		{ type = T.number, value = 0.025 },
	} )
end


--============================================================================--
-- Strings (three syntaxes)
--============================================================================--


function WFDslOzLexerTest.testDoubleQuotedString()
	equalTokens( lex( '"hello"' ), {
		{ type = T.string, value = 'hello' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testSingleQuotedString()
	equalTokens( lex( "'hello'" ), {
		{ type = T.string, value = 'hello' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testBacktickString()
	equalTokens( lex( '`multi\nline`' ), {
		{ type = T.string, value = 'multi\nline' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testStringEscapes()
	equalTokens( lex( [["a\nb\tc\\d"]] ), {
		{ type = T.string, value = 'a\nb\tc\\d' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testUnterminatedString()
	local err = lexErr( '"never ends' )
	assert( string.find( err, 'unterminated' ),
		'expected unterminated-string error, got: ' .. err )
end


--============================================================================--
-- Register references
--============================================================================--


function WFDslOzLexerTest.testRegisters()
	-- A register reference is `$` + an IDENTIFIER; its value is the name STRING.
	-- A register name can never begin with a digit, so `$1`/`$2`/... are lexer
	-- syntax errors (there are no numeric registers).
	equalTokens( lex( '$album $asset_1 $r2' ), {
		{ type = T.register, value = 'album' },
		{ type = T.register, value = 'asset_1' },
		{ type = T.register, value = 'r2' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testNumericRegisterIsError()
	-- `$` followed by a digit is a lex error -- there are no numeric registers,
	-- so `$1`/`$2`/$10 do not tokenize.
	for _, src in ipairs( { '$1', '$2', '$10' } ) do
		local err = lexErr( src )
		assert( string.find( err, "'%$'" ) or string.find( err, 'register name' ),
			'expected register-name-after-$ error for ' .. src .. ', got: ' .. tostring( err ) )
	end
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testBareDollarIsError()
	-- '$' must be followed by an IDENTIFIER. A '$' followed by something else
	-- (here, '=') is a lex error.
	local err = lexErr( '$=' )
	assert( string.find( err, "'%$'" ) or string.find( err, 'register name' ),
		'expected register-name-after-$ error, got: ' .. err )
end


--============================================================================--
-- Comparison operators and punctuation
--============================================================================--


function WFDslOzLexerTest.testComparisonOperators()
	-- Comparison operators are OData words (DSL V2 migration, Milestone 3
	-- Step 3.1); each lexes to the same token type the old symbol produced.
	equalTokens( lex( 'eq ne gt ge lt le' ), {
		{ type = T.eq,  value = 'eq' },
		{ type = T.neq, value = 'ne' },
		{ type = T.gt,  value = 'gt' },
		{ type = T.gte, value = 'ge' },
		{ type = T.lt,  value = 'lt' },
		{ type = T.lte, value = 'le' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testSymbolicComparisonOperatorsRejected()
	-- The old =, !=, >=, <, <= symbols are no longer recognized in
	-- comparison position and are now lex errors. '>' is excluded here: DSL V2
	-- repurposes it as the redirect operator (`expression > $register` /
	-- `expression > catalog.path`), so it now lexes successfully on its own
	-- (see testPunctuation).
	for _, sym in ipairs( { '=', '!=', '>=', '<', '<=' } ) do
		local err = lexErr( sym )
		assert( err ~= nil,
			"expected lex error for removed symbolic operator '" .. sym .. "'" )
	end
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testRelationOperators()
	equalTokens( lex( '+= -=' ), {
		{ type = T.plusEq,  value = '+=' },
		{ type = T.minusEq, value = '-=' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testPunctuation()
	equalTokens( lex( '[ ] { } ( ) . , ; : | ! ? @ >' ), {
		{ type = T.lbracket,  value = '[' },
		{ type = T.rbracket,  value = ']' },
		{ type = T.lbrace,    value = '{' },
		{ type = T.rbrace,    value = '}' },
		{ type = T.lparen,    value = '(' },
		{ type = T.rparen,    value = ')' },
		{ type = T.dot,       value = '.' },
		{ type = T.comma,     value = ',' },
		{ type = T.semicolon, value = ';' },
		{ type = T.colon,     value = ':' },
		{ type = T.pipe,      value = '|' },
		{ type = T.bang,      value = '!' },
		{ type = T.question,  value = '?' },
		{ type = T.at,        value = '@' },
		{ type = T.redirect,  value = '>' },
	} )
end


--============================================================================--
-- Multi-token snippets
--============================================================================--


function WFDslOzLexerTest.testQueryWithFilter()
	-- Mirrors a section-4 example: albums[subtype eq "collection"]
	equalTokens( lex( 'albums[subtype eq "collection"]' ), {
		{ type = T.identifier, value = 'albums' },
		{ type = T.lbracket,   value = '[' },
		{ type = T.identifier, value = 'subtype' },
		{ type = T.eq,         value = 'eq' },
		{ type = T.string,     value = 'collection' },
		{ type = T.rbracket,   value = ']' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testPipeChain()
	equalTokens( lex( 'albums | single' ), {
		{ type = T.identifier, value = 'albums' },
		{ type = T.pipe,       value = '|' },
		{ type = T.identifier, value = 'single' },
	} )
end

--------------------------------------------------------------------------------

function WFDslOzLexerTest.testLineNumbersAndColumns()
	local tokens = WFDslOzLexer.tokenize( 'albums\n  assets' )
	assert( tokens[ 1 ].line == 1 and tokens[ 1 ].col == 1 )
	assert( tokens[ 2 ].line == 2 and tokens[ 2 ].col == 3 )
end


--============================================================================--

return WFRxTestCase.wrapSuite( 'WFDslOzLexerTest', WFDslOzLexerTest )
