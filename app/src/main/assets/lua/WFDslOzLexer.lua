--[[----------------------------------------------------------------------------

WFDslOzLexer.lua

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


-- Lexer for DslOzQL (see DSLOzQL.md section 2 for the grammar and section 14
-- for value-type syntax).
--
-- Produces a flat token list. Whitespace and '#...' line comments are
-- consumed and never appear in the output.
--
-- Each token is a table:
--
--     { type = <tokenType>, value = <lexeme>, line = <n>, col = <n> }
--
-- Identifier hex-id rule: identifiers normally match
-- [a-zA-Z_][a-zA-Z0-9_-]*, but tokens that start with digits and contain at
-- least one letter are also accepted (e.g. the 32-char unquoted hex IDs
-- documented in section 1.3).
--
-- Exports:
--
--     WFDslOzLexer.tokenize( source ) -> tokens, errMsg
--
-- On success returns ( tokens, nil ). On failure returns ( nil, errMsg )
-- where errMsg includes the line/col of the offending character.


local WFDslOzLexer = {}


--============================================================================--
-- Token-type constants
--============================================================================--


-- Using string constants instead of numeric enums so that test-failure
-- messages and debug logs are self-describing.
local T = {
	-- Literals and identifiers.
	identifier = 'identifier',
	string     = 'string',
	number     = 'number',
	register   = 'register',

	-- Reserved words. Each keyword has its own token type so the parser can
	-- match on type instead of value.
	kwIn        = 'kw_in',
	kwAnd       = 'kw_and',
	kwOr        = 'kw_or',
	kwNot       = 'kw_not',
	kwPut       = 'kw_put',
	kwDel       = 'kw_del',
	kwDelete    = 'kw_delete',
	kwSql       = 'kw_sql',
	kwToMask    = 'kw_toMask',
	kwTrue      = 'kw_true',
	kwFalse     = 'kw_false',
	kwNull      = 'kw_null',
	kwUuid      = 'kw_uuid',
	kwSandboxUuid = 'kw_sandboxuuid',

	-- Punctuation.
	lbracket  = 'lbracket',
	rbracket  = 'rbracket',
	lbrace    = 'lbrace',
	rbrace    = 'rbrace',
	lparen    = 'lparen',
	rparen    = 'rparen',
	dot       = 'dot',
	comma     = 'comma',
	semicolon = 'semicolon',
	colon     = 'colon',
	pipe      = 'pipe',
	bang      = 'bang',
	question  = 'question',
	at        = 'at',
	redirect  = 'redirect',

	-- Operators.
	eq       = 'eq',
	neq      = 'neq',
	gt       = 'gt',
	gte      = 'gte',
	lt       = 'lt',
	lte      = 'lte',
	plusEq   = 'plus_eq',
	minusEq  = 'minus_eq',

	eof = 'eof',
}

WFDslOzLexer.T = T


-- Keyword lookup table: identifier lexeme -> token type. If a bare identifier
-- lexeme appears here, emit it as the keyword token instead.
--
-- NOTE: 'args' is intentionally NOT a keyword. The 'args' directive has been
-- removed (DSLEnhancements Section 6); 'args' now lexes as a plain identifier, and the
-- parser rejects it at statement scope with a migration message.
local keywords = {
	['in']    = T.kwIn,
	['and']   = T.kwAnd,
	['or']    = T.kwOr,
	['not']   = T.kwNot,
	-- OData word comparison operators (replace the old = != > >= < <= symbols).
	['eq']    = T.eq,
	['ne']    = T.neq,
	['gt']    = T.gt,
	['ge']    = T.gte,
	['lt']    = T.lt,
	['le']    = T.lte,
	put       = T.kwPut,
	del       = T.kwDel,
	delete    = T.kwDelete,
	sql       = T.kwSql,
	toMask    = T.kwToMask,
	['true']  = T.kwTrue,
	['false'] = T.kwFalse,
	null      = T.kwNull,
	uuid      = T.kwUuid,
	sandboxuuid = T.kwSandboxUuid,
}


--============================================================================--
-- Character predicates
--============================================================================--


local function isDigit( c )
	return c >= '0' and c <= '9'
end

--------------------------------------------------------------------------------

local function isIdentStart( c )
	return ( c >= 'a' and c <= 'z' )
			or ( c >= 'A' and c <= 'Z' )
			or c == '_'
end

--------------------------------------------------------------------------------

local function isIdentPart( c )
	return isIdentStart( c )
			or isDigit( c )
			or c == '-'
end

--------------------------------------------------------------------------------

local function isSpace( c )
	return c == ' ' or c == '\t' or c == '\r' or c == '\n'
end


--============================================================================--
-- Scanner state - a private table the local functions below read/update.
--============================================================================--


local function makeScanner( source )
	return {
		source = source,
		pos = 1,
		line = 1,
		col = 1,
		len = #source,
	}
end

--------------------------------------------------------------------------------

local function peek( s, offset )
	local p = s.pos + ( offset or 0 )
	if p > s.len then return nil end
	return string.sub( s.source, p, p )
end

--------------------------------------------------------------------------------

-- Advance one character, updating line/col.
local function advance( s )
	local c = string.sub( s.source, s.pos, s.pos )
	s.pos = s.pos + 1
	if c == '\n' then
		s.line = s.line + 1
		s.col = 1
	else
		s.col = s.col + 1
	end
	return c
end

--------------------------------------------------------------------------------

local function atEnd( s )
	return s.pos > s.len
end

--------------------------------------------------------------------------------

local function makeErr( s, msg )
	return string.format( '%s at line %d, col %d', msg, s.line, s.col )
end


--============================================================================--
-- Whitespace and comments
--============================================================================--


-- Skip whitespace and '#...' line comments. Comments consume through
-- (but not past) the trailing newline, letting the normal whitespace path
-- consume the newline itself.
local function skipTrivia( s )
	while not atEnd( s ) do
		local c = peek( s )
		if isSpace( c ) then
			advance( s )
		elseif c == '#' then
			while not atEnd( s ) and peek( s ) ~= '\n' do
				advance( s )
			end
		else
			return
		end
	end
end


--============================================================================--
-- String literal scanners
--============================================================================--


local escapeMap = {
	['n'] = '\n',
	['t'] = '\t',
	['r'] = '\r',
	['\\'] = '\\',
	['"'] = '"',
	["'"] = "'",
	['`'] = '`',
	['/'] = '/',
}

--------------------------------------------------------------------------------

-- Scan a string literal terminated by 'quote'. Backtick strings permit
-- embedded newlines; single and double quoted strings may also span lines
-- (we don't forbid it - the spec calls out backticks as the multi-line form
-- but doesn't explicitly forbid newlines elsewhere).
--
-- Inside any string, a backslash escape sequence is recognised per
-- escapeMap. An unknown escape is preserved verbatim (backslash + char).
local function scanString( s, quote )
	local startLine, startCol = s.line, s.col
	advance( s )  -- consume opening quote
	local chars = {}
	while true do
		if atEnd( s ) then
			if quote == '`' then
				return nil, string.format(
					'Unterminated backtick string at line %d, column %d',
					startLine, startCol )
			end
			return nil, string.format(
				'unterminated string starting at line %d, col %d',
				startLine, startCol )
		end
		local c = peek( s )
		if c == quote then
			advance( s )
			return { type = T.string, value = table.concat( chars ),
					line = startLine, col = startCol }
		elseif c == '\\' then
			advance( s )
			if atEnd( s ) then
				return nil, makeErr( s, 'unterminated escape in string' )
			end
			local esc = advance( s )
			local mapped = escapeMap[ esc ]
			if mapped then
				chars[ #chars + 1 ] = mapped
			else
				chars[ #chars + 1 ] = '\\'
				chars[ #chars + 1 ] = esc
			end
		else
			chars[ #chars + 1 ] = advance( s )
		end
	end
end


--============================================================================--
-- Number scanner
--============================================================================--


-- Scan a numeric literal. Supports optional leading '-', integer part,
-- optional '.fraction', optional 'eE[+-]?digits' exponent.
--
-- Precondition: peek(s) is a digit, or is '-' with peek(s,1) a digit.
local function scanNumber( s )
	local startLine, startCol = s.line, s.col
	local chars = {}
	if peek( s ) == '-' then
		chars[ #chars + 1 ] = advance( s )
	end
	while not atEnd( s ) and isDigit( peek( s ) ) do
		chars[ #chars + 1 ] = advance( s )
	end
	if peek( s ) == '.' and isDigit( peek( s, 1 ) ) then
		chars[ #chars + 1 ] = advance( s )  -- '.'
		while not atEnd( s ) and isDigit( peek( s ) ) do
			chars[ #chars + 1 ] = advance( s )
		end
	end
	if peek( s ) == 'e' or peek( s ) == 'E' then
		chars[ #chars + 1 ] = advance( s )
		if peek( s ) == '+' or peek( s ) == '-' then
			chars[ #chars + 1 ] = advance( s )
		end
		if not isDigit( peek( s ) ) then
			return nil, makeErr( s, 'malformed number: expected digit after exponent' )
		end
		while not atEnd( s ) and isDigit( peek( s ) ) do
			chars[ #chars + 1 ] = advance( s )
		end
	end
	local text = table.concat( chars )
	local n = tonumber( text )
	if n == nil then
		return nil, string.format(
			'malformed number %q at line %d, col %d',
			text, startLine, startCol )
	end
	return { type = T.number, value = n, line = startLine, col = startCol }
end


--============================================================================--
-- Identifier / hex-id / keyword scanner
--============================================================================--


-- Scan an identifier-like token. Accepts both:
--   [a-zA-Z_][a-zA-Z0-9_-]*
--   [0-9]+[a-zA-Z][a-zA-Z0-9_-]*    (hex-id rule from section 2)
--
-- Precondition: peek(s) is a digit or identifier-start character.
--
-- Returns a token. If the lexeme matches a keyword, emits the keyword token
-- type. Bare numbers (purely digits, no letter) are NOT handled here - the
-- caller dispatches numeric tokens to scanNumber.
local function scanIdentifier( s )
	local startLine, startCol = s.line, s.col
	local chars = {}
	while not atEnd( s ) and isIdentPart( peek( s ) ) do
		chars[ #chars + 1 ] = advance( s )
	end
	local text = table.concat( chars )
	local kwType = keywords[ text ]
	local tokenType = kwType or T.identifier
	return {
		type = tokenType,
		value = text,
		line = startLine,
		col = startCol,
	}
end

--------------------------------------------------------------------------------

-- A 'digit-started' token is ambiguous between a number (possibly with an
-- 'eE' exponent, like '1e3') and a hex-id (letters after digits, like
-- '032cc030aeea...'). Look ahead through the possible ident-part run.
--
-- Rule:
--   * Encounter a letter other than 'e'/'E' -> hex-id (return true).
--   * Encounter 'e' or 'E' followed by an optional '+'/'-' and then a
--     digit -> number's exponent (return false).
--   * Encounter 'e' or 'E' not followed by a valid exponent tail ->
--     hex-id.
--   * Scan to end of ident-part run without finding any letter -> number.
local function digitStartedIsIdentifier( s )
	local p = s.pos
	while p <= s.len do
		local c = string.sub( s.source, p, p )
		if ( c >= 'a' and c <= 'z' ) or ( c >= 'A' and c <= 'Z' ) then
			if c ~= 'e' and c ~= 'E' then
				return true
			end
			local nc = string.sub( s.source, p + 1, p + 1 )
			local tail = nc
			if nc == '+' or nc == '-' then
				tail = string.sub( s.source, p + 2, p + 2 )
			end
			if tail >= '0' and tail <= '9' then
				-- Looks like a number exponent, but could still be a 32-char
				-- hex UUID (e.g. 5e36c788...). Scan the full ident-part run
				-- from the start position and check.
				local q = s.pos
				local runLen = 0
				while q <= s.len and isIdentPart( string.sub( s.source, q, q ) ) do
					runLen = runLen + 1
					q = q + 1
				end
				if runLen == 32 then
					local run = string.sub( s.source, s.pos, s.pos + 31 )
					if string.match( run, '^[0-9a-f]+$' ) then
						return true  -- 32-char hex UUID, not a number
					end
				end
				return false  -- number exponent
			end
			return true  -- hex-id: 'e' not used as exponent
		end
		if not ( isDigit( c ) or c == '-' or c == '_' ) then
			return false
		end
		p = p + 1
	end
	return false
end


--============================================================================--
-- Register-reference scanner  ($1 or $name)
--============================================================================--


-- Precondition: peek(s) == '$'.
--
-- A register reference is `$` immediately followed by an IDENTIFIER; its
-- token.value is the name STRING. A register name is an identifier, so it can
-- never begin with a digit -- `$1`/`$2`/... are ordinary syntax errors (there are
-- no numeric registers). The pipeline value flows anonymously and crosses
-- statements only via a named register or a `>` sink (DSL V2 Section 2/Section 4).
local function scanRegister( s )
	local startLine, startCol = s.line, s.col
	advance( s )  -- consume '$'
	local c = peek( s )
	if c ~= nil and isIdentStart( c ) then
		local chars = {}
		while not atEnd( s ) and isIdentPart( peek( s ) ) do
			chars[ #chars + 1 ] = advance( s )
		end
		return {
			type = T.register,
			value = table.concat( chars ),
			line = startLine,
			col = startCol,
		}
	end
	return nil, makeErr( s, "expected a register name (identifier) after '$', e.g. $album" )
end


--============================================================================--
-- Main tokenize loop
--============================================================================--


-- Map of single-character punctuation to the token type it emits.
local singleCharPunct = {
	['['] = T.lbracket,
	[']'] = T.rbracket,
	['{'] = T.lbrace,
	['}'] = T.rbrace,
	['('] = T.lparen,
	[')'] = T.rparen,
	['.'] = T.dot,
	[','] = T.comma,
	[';'] = T.semicolon,
	[':'] = T.colon,
	['|'] = T.pipe,
	['?'] = T.question,
	['@'] = T.at,
	['>'] = T.redirect,
}

--------------------------------------------------------------------------------

function WFDslOzLexer.tokenize( source )

	assert( type( source ) == 'string', 'tokenize: source must be a string' )

	local s = makeScanner( source )
	local tokens = {}

	while true do

		skipTrivia( s )
		if atEnd( s ) then break end

		local startLine, startCol = s.line, s.col
		local c = peek( s )

		-- String literals (double, single, backtick).
		if c == '"' or c == "'" or c == '`' then
			local tok, err = scanString( s, c )
			if err then return nil, err end
			tokens[ #tokens + 1 ] = tok

		-- Register reference.
		elseif c == '$' then
			local tok, err = scanRegister( s )
			if err then return nil, err end
			tokens[ #tokens + 1 ] = tok

		-- Identifier, hex-id, or keyword.
		elseif isIdentStart( c ) then
			tokens[ #tokens + 1 ] = scanIdentifier( s )

		-- Digit: number, OR hex-id (if a letter appears inside the run).
		elseif isDigit( c ) then
			if digitStartedIsIdentifier( s ) then
				tokens[ #tokens + 1 ] = scanIdentifier( s )
			else
				local tok, err = scanNumber( s )
				if err then return nil, err end
				tokens[ #tokens + 1 ] = tok
			end

		-- Negative number: '-' followed by a digit. Emitting this as a
		-- number token (rather than '-' plus number) means the parser does
		-- not need prefix-minus logic for literals. However, '-=' must win
		-- over '-digit' for the relation-remove operator - we check that
		-- first.
		elseif c == '-' then
			if peek( s, 1 ) == '=' then
				advance( s ); advance( s )
				tokens[ #tokens + 1 ] = {
					type = T.minusEq, value = '-=',
					line = startLine, col = startCol,
				}
			elseif isDigit( peek( s, 1 ) ) then
				local tok, err = scanNumber( s )
				if err then return nil, err end
				tokens[ #tokens + 1 ] = tok
			else
				return nil, makeErr( s, "unexpected '-'" )
			end

		-- Two-char operators starting with '+'.
		elseif c == '+' then
			if peek( s, 1 ) == '=' then
				advance( s ); advance( s )
				tokens[ #tokens + 1 ] = {
					type = T.plusEq, value = '+=',
					line = startLine, col = startCol,
				}
			else
				return nil, makeErr( s, "unexpected '+'" )
			end

		-- Mask-expression negation. Comparison operators are now OData words
		-- (eq/ne/gt/ge/lt/le), lexed as keywords - the old =, !=, >, >=, <, <=
		-- symbols are no longer recognized in comparison position.
		elseif c == '!' then
			advance( s )
			tokens[ #tokens + 1 ] = {
				type = T.bang, value = '!',
				line = startLine, col = startCol,
			}

		-- Single-character punctuation.
		elseif singleCharPunct[ c ] then
			advance( s )
			tokens[ #tokens + 1 ] = {
				type = singleCharPunct[ c ], value = c,
				line = startLine, col = startCol,
			}

		else
			return nil, string.format(
				"unexpected character %q at line %d, col %d",
				c, startLine, startCol )
		end

	end

	tokens[ #tokens + 1 ] = {
		type = T.eof, value = '',
		line = s.line, col = s.col,
	}
	return tokens, nil

end


--============================================================================--

return WFDslOzLexer
