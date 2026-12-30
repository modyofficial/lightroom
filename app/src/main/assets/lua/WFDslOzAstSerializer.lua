--[[----------------------------------------------------------------------------

WFDslOzAstSerializer.lua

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


-- Source (un-parse) serializer for DSLOzPath (DSL V2) scripts. Renders an AST
-- back to clean, compact DSL SOURCE -- the inverse direction of the parser.
--
-- This is the counterpart to WFDslOzAstPrinter, but with the opposite goal:
-- where WFDslOzAstPrinter.format produces a verbose, human-readable indented
-- tree with English node descriptions (a DEBUG dump, not valid DSL), this
-- serializer produces terse DSL text that reads like the original script. For
-- example the (redacted) tree for 'catalog.albums.$a.assets | count' serializes
-- back to 'catalog.albums.$a.assets\n| count'.
--
-- Used in production by WFDslOzWFRuntime's DSL failure anonymizer
-- (anonymizeDslScript): a failing script is lexed, parsed, redacted in place,
-- and then serialized here so an anonymized-yet-legible view of the script can
-- ship to analytics. The AST handed to serialize() is ALREADY redacted, so
-- serialize() never emits raw private data; it just renders whatever the tree
-- carries (e.g. 'str#N' in place of real string literals, '<sql redacted>' in
-- place of a sql template).
--
-- DSL V2 shape notes that drive the rendering:
--
--   * The parser is newline-insensitive (newlines are whitespace), so a script
--     is serialized by joining its statement renderings with '\n'. A pipeline is
--     split by the parser into a HEAD statement (a path / value / (expr) root /
--     sql) followed by CONTINUATION statements (| single/count/deal/slice, |
--     score, a ?(...) filter, a .{...} / .field map, or a > $reg / > catalog
--     redirect). Each continuation renders WITH its leading '|' / '?' / '.' /
--     '>' token, so newline-joining them re-parses to the same flat list.
--
--   * A query's inline path filters are primary-key filters only (cond_pk); the
--     '?( ... )' predicate form is a separate 'filter' operator_stmt, never an
--     inline bracket. Comparison operators lex as WORDS (eq/ne/gt/ge/lt/le)
--     even though the AST stores the symbol form, so opWord() maps them back.
--
--   * query_expr.pipes is always empty in V2 (operators are sibling statements),
--     so it is never rendered here.
--
-- serialize() is a pure, side-effect-free recursive renderer.
--
-- Public API:
--
--     WFDslOzAstSerializer.serialize( ast )  -> string
--
--         Renders 'ast' (a 'script' node, or any single node) to DSL source.


local WFDslOzAstSerializer = {}


-- Forward declarations for the mutually-recursive renderers.
local render
local renderMapBody


-- Comparison operators are stored in the AST in symbol form ('=', '!=', '>',
-- '>=', '<', '<=') but the DSL V2 lexer only accepts the WORD spellings (a bare
-- '>' lexes as a redirect, not a comparison). Map back to the word form so the
-- emitted source re-parses.
local OP_WORD = {
	[ '=' ]  = 'eq',
	[ '!=' ] = 'ne',
	[ '>' ]  = 'gt',
	[ '>=' ] = 'ge',
	[ '<' ]  = 'lt',
	[ '<=' ] = 'le',
}

local function opWord( op )
	return OP_WORD[ op ] or op
end


--============================================================================--
-- Small helpers
--============================================================================--


-- Join a field-path list (identifier strings) with '.'.
local function fieldPath( parts )
	return table.concat( parts or {}, '.' )
end

--------------------------------------------------------------------------------

-- Render a current-element field reference: '@' for the whole element, or
-- '@.a.b' for a field path off it. Matches the DSL V2 '@' operand syntax.
local function atPath( path )
	if path and #path > 0 then
		return '@.' .. fieldPath( path )
	end
	return '@'
end

--------------------------------------------------------------------------------

-- Escape a raw string for emission inside double quotes: backslash, double-quote,
-- and the whitespace controls (newline, carriage return, tab) that would
-- otherwise change meaning. This is a SUBSET of the lexer's escapeMap (see
-- WFDslOzLexer), which also decodes ', `, and / -- those are intentionally left
-- unescaped here because all three are legal unescaped inside a double-quoted
-- string, so omitting them still emits a valid literal. Backslash is escaped
-- first so the escapes introduced afterward are not doubled.
local function escapeString( s )
	s = s:gsub( '\\', '\\\\' )
	s = s:gsub( '"', '\\"' )
	s = s:gsub( '\n', '\\n' )
	s = s:gsub( '\r', '\\r' )
	s = s:gsub( '\t', '\\t' )
	return s
end

--------------------------------------------------------------------------------

-- Render an object-literal key. Keys are either a value_reg node ($N), a bare
-- identifier (emitted unquoted), or any other string (emitted quoted). Matches
-- the three object-key forms the parser accepts (identifier / string / $N). A
-- redacted key ('str#N') is not identifier-shaped, so it emits quoted.
local function objectKey( key )
	if type( key ) == 'table' then
		return render( key )
	end
	if type( key ) == 'string' and key:match( '^[%a_][%w_]*$' ) then
		return key
	end
	return '"' .. escapeString( tostring( key ) ) .. '"'
end

--------------------------------------------------------------------------------

-- Render the trailing argument of a pipe stage. Returns '' for no argument, or
-- ' ' + the rendered argument. The argument is either a value/condition node
-- (has a '.type') or a map-body descriptor (has a '.kind').
local function pipeArgsSuffix( args )
	if type( args ) ~= 'table' then return '' end
	if args.type ~= nil then
		return ' ' .. render( args )
	end
	if args.kind ~= nil then
		return ' ' .. renderMapBody( args )
	end
	return ''
end

--------------------------------------------------------------------------------

-- Render a run of '| operator' stages (the { name, args } pipe descriptors
-- carried by lookups and per-row pipe expressions), each as ' | <name> [arg]'.
local function renderPipeStages( pipes )
	local out = {}
	for _, pipe in ipairs( pipes or {} ) do
		out[ #out + 1 ] = ' | ' .. pipe.name .. pipeArgsSuffix( pipe.args )
	end
	return table.concat( out )
end

--------------------------------------------------------------------------------

-- Render a per-row pipe expression '(@.path | op ...)[.tail]'. Shared by the
-- value_element_pipe value node, the element_pipe map body, and the
-- cond_pipe_binop left operand -- all carry the same { path, pipes, tail } shape.
local function renderPipeExpr( pe )
	local out = '(' .. atPath( pe.path ) .. renderPipeStages( pe.pipes ) .. ')'
	if pe.tail and #pe.tail > 0 then
		out = out .. '.' .. fieldPath( pe.tail )
	end
	return out
end

--------------------------------------------------------------------------------

-- Render an `in` membership list as '( v1, v2, ... )'. DSL V2 writes the `in`
-- operand in PARENS (unlike a value_array literal, which uses '[ ... ]'), so the
-- value_array carried by cond_in / cond_expr_in renders with parens here.
local function renderInValues( values )
	if type( values ) ~= 'table' or values.type ~= 'value_array' then
		return render( values )
	end
	local parts = {}
	for _, item in ipairs( values.items ) do
		parts[ #parts + 1 ] = render( item )
	end
	return '( ' .. table.concat( parts, ', ' ) .. ' )'
end

--------------------------------------------------------------------------------

-- Render a sibling-table lookup 'root.(@.keyPath)[.navs][.tailPath][ | op...]'.
-- Shared by the value_lookup value node, the sibling_lookup map body, and the
-- cond_lookup_binop left operand. navs is a list of relationship name strings;
-- tailPath is a projection field path.
local function renderLookup( lu )
	local out = lu.root .. '.(' .. atPath( lu.keyPath ) .. ')'
	for _, name in ipairs( lu.navs or {} ) do
		out = out .. '.' .. name
	end
	if lu.tailPath and #lu.tailPath > 0 then
		out = out .. '.' .. fieldPath( lu.tailPath )
	end
	return out .. renderPipeStages( lu.pipes )
end


--============================================================================--
-- Path filters and navigation (primary-key segments)
--============================================================================--


-- Render a single primary-key filter as ONE path-dialect segment (leading '.'),
-- matching how WFDslOzPathParser writes PK filters: '.$N', '.uuid',
-- '.sandboxuuid', '.( $N.a.b )' (inline expression), '.[ a, b ]' (array of PKs),
-- or a bare id segment '.<id>' (a hex id, or a redacted 'str#N'). Returns nil
-- when `cond` is not a cond_pk, so renderPathFilter can fall back.
local function renderPkSegment( cond )
	if type( cond ) ~= 'table' or cond.type ~= 'cond_pk' then return nil end
	local ref = cond.ref
	local rt  = ref.type
	if rt == 'value_reg' then
		if ref.path and #ref.path > 0 then
			return '.( ' .. render( ref ) .. ' )'
		end
		return '.' .. render( ref )
	elseif rt == 'value_uuid' then
		return '.uuid'
	elseif rt == 'value_sandboxuuid' then
		return '.sandboxuuid'
	elseif rt == 'value_array' then
		return '.' .. render( ref )
	elseif rt == 'value_string' then
		-- A literal id PK is a bare path segment ('albums.<hexid>'). For a raw hex
		-- id this re-parses cleanly. After redaction the value is 'str#N', and '#'
		-- is not a legal DSL identifier char, so the redacted segment ('.str#N') is
		-- deliberately NOT round-trippable -- re-parsing the anonymized (shipped)
		-- view is a documented non-goal.
		return '.' .. ref.value
	end
	return nil
end

--------------------------------------------------------------------------------

-- Render a query / redirect filter as written in the path dialect: PK filters
-- become dot segments (see renderPkSegment) that attach to the current target --
-- 'albums.$a', 'albums.$a.$b'. A condAnd of PK filters concatenates their
-- segments. A query's inline filter is always PK-based in DSL V2 (the '?(...)'
-- predicate form is a separate 'filter' operator_stmt), so the bracket fallback
-- below is defensive only.
local function renderPathFilter( cond )
	if cond == nil then return '' end
	local seg = renderPkSegment( cond )
	if seg then return seg end
	if cond.type == 'cond_and' then
		local l = renderPathFilter( cond.left )
		local r = renderPathFilter( cond.right )
		if l:sub( 1, 1 ) == '.' and r:sub( 1, 1 ) == '.' then
			return l .. r
		end
	end
	return '[ ' .. render( cond ) .. ' ]'
end

--------------------------------------------------------------------------------

-- Render a navigation step: '.name', plus its (PK) filter when present.
local function renderNav( nav )
	local out = '.' .. nav.name
	if nav.filter then
		out = out .. renderPathFilter( nav.filter )
	end
	return out
end

--------------------------------------------------------------------------------

-- Render the shared resolver-path prefix of a read (query_expr) or a catalog
-- write sink (redirect_put): 'root' + PK filter + navs + single-field
-- projection. The catalog prefix is stripped at parse and not stored; a bare
-- root re-parses to the same AST, so it is emitted bare.
local function renderResolverPath( node )
	local parts = { node.root }
	if node.filter then
		parts[ #parts + 1 ] = renderPathFilter( node.filter )
	end
	for _, nav in ipairs( node.navs or {} ) do
		parts[ #parts + 1 ] = renderNav( nav )
	end
	if node.projection then
		parts[ #parts + 1 ] = render( node.projection )
	end
	return table.concat( parts )
end


--============================================================================--
-- Map-body descriptors (dispatch on '.kind')
--============================================================================--


-- Render a map-body descriptor, as produced by the 'map' pipe / projection
-- parser. All current-element field refs use the '@' operand form.
function renderMapBody( body )
	if body == nil then return '' end
	local k = body.kind

	if k == 'element_path' then
		return atPath( body.path )

	elseif k == 'element_pipe' then
		return renderPipeExpr( body )

	elseif k == 'sibling_lookup' then
		return renderLookup( body )

	elseif k == 'value' then
		return render( body.value )

	elseif k == 'object_literal' then
		local parts = {}
		for _, entry in ipairs( body.entries ) do
			parts[ #parts + 1 ] =
				objectKey( entry.key ) .. ': ' .. renderMapBody( entry.body )
		end
		if #parts == 0 then return '{}' end
		return '{ ' .. table.concat( parts, ', ' ) .. ' }'

	elseif k == 'tuple' then
		local parts = {}
		for _, item in ipairs( body.items ) do
			parts[ #parts + 1 ] = renderMapBody( item )
		end
		if #parts == 0 then return '[]' end
		return '[ ' .. table.concat( parts, ', ' ) .. ' ]'

	elseif k == 'nested_map' then
		-- Rebind '@' per item of a child value: '(@.child).{ ... }'.
		return '(' .. renderMapBody( body.source ) .. ').'
			.. renderMapBody( body.body )

	elseif k == 'body_projection' then
		-- Project a field off a constructed object: '({ ... }).a.b'.
		return '(' .. renderMapBody( body.body ) .. ').' .. fieldPath( body.path )
	end

	return ''
end


--============================================================================--
-- Statements: the pipe/redirect continuations and the map operator spelling
--============================================================================--


-- Render an 'operator_stmt' as its source spelling. Only single/count/deal/slice
-- are true '| operator' pipe stages; 'filter' is written as a '?( cond )' path
-- segment and 'map' as either a relocated '.field' projection (element_path) or
-- a '.{ ... }' record map -- none of which are valid after a bare '|'.
local function renderOperatorStmt( node )
	local pipe = node.pipe
	local name = pipe.name

	if name == 'filter' then
		return '?( ' .. render( pipe.args ) .. ' )'

	elseif name == 'map' then
		local body = pipe.args
		if body.kind == 'element_path' then
			-- A relocated trailing projection: re-emit as the '.field' segment it
			-- came from (an empty path is the whole element, '.').
			if body.path and #body.path > 0 then
				return '.' .. fieldPath( body.path )
			end
			return '.'
		end
		return '.' .. renderMapBody( body )
	end

	-- single / count / deal / slice.
	return '| ' .. name .. pipeArgsSuffix( pipe.args )
end


--============================================================================--
-- Core recursive renderer (dispatch on '.type')
--============================================================================--


function render( node )
	if type( node ) ~= 'table' then return '' end

	local t = node.type


	-----------------------------------------------------------------------
	-- Script and statements
	-----------------------------------------------------------------------

	if t == 'script' then
		local lines = {}
		for _, stmt in ipairs( node.statements ) do
			lines[ #lines + 1 ] = render( stmt )
		end
		return table.concat( lines, '\n' )

	elseif t == 'literal_stmt' then
		return render( node.value )

	elseif t == 'sql_stmt' then
		-- 'sql' is a tagged template: the backtick must immediately follow it.
		return 'sql`' .. node.sqlTemplate .. '`'

	elseif t == 'expr_root' then
		-- '( inner pipeline )' used as a path root; the inner statements are a
		-- self-contained pipeline whose continuations carry their own leading
		-- '|' / '?' / '.', so a plain space join re-parses.
		local parts = {}
		for _, stmt in ipairs( node.statements ) do
			parts[ #parts + 1 ] = render( stmt )
		end
		return '( ' .. table.concat( parts, ' ' ) .. ' )'

	elseif t == 'query_expr' then
		local out = ''
		if node.sigil then out = node.sigil end
		return out .. renderResolverPath( node )

	elseif t == 'redirect' then
		-- Register sink '> $name': binds the current pipeline value.
		return '> $' .. node.regIndex

	elseif t == 'redirect_put' then
		-- Catalog sink '> catalog.path': the gated write target. The written
		-- value is the preceding statement's pipeline value.
		return '> ' .. renderResolverPath( node )

	elseif t == 'operator_stmt' then
		return renderOperatorStmt( node )

	elseif t == 'score_stmt' then
		return '| score'


	-----------------------------------------------------------------------
	-- Filter conditions
	-----------------------------------------------------------------------

	elseif t == 'cond_pk' then
		return render( node.ref )

	elseif t == 'cond_binop' then
		return atPath( node.field ) .. ' ' .. opWord( node.op )
			.. ' ' .. render( node.value )

	elseif t == 'cond_expr_binop' then
		return render( node.left ) .. ' ' .. opWord( node.op )
			.. ' ' .. render( node.right )

	elseif t == 'cond_lookup_binop' then
		return renderLookup( node.lookup ) .. ' ' .. opWord( node.op )
			.. ' ' .. render( node.value )

	elseif t == 'cond_pipe_binop' then
		return renderPipeExpr( node.pipe ) .. ' ' .. opWord( node.op )
			.. ' ' .. render( node.value )

	elseif t == 'cond_in' then
		return atPath( node.field ) .. ' in ' .. renderInValues( node.values )

	elseif t == 'cond_expr_in' then
		return render( node.left ) .. ' in ' .. renderInValues( node.values )

	elseif t == 'cond_undefined' then
		return atPath( node.field ) .. ' eq null'

	elseif t == 'cond_and' then
		return render( node.left ) .. ' and ' .. render( node.right )

	elseif t == 'cond_or' then
		return render( node.left ) .. ' or ' .. render( node.right )

	elseif t == 'cond_not' then
		return 'not ' .. render( node.cond )


	-----------------------------------------------------------------------
	-- Navigation and projection
	-----------------------------------------------------------------------

	elseif t == 'nav' then
		return renderNav( node )

	elseif t == 'proj_single' then
		return '.' .. fieldPath( node.path )


	-----------------------------------------------------------------------
	-- Values and literals
	-----------------------------------------------------------------------

	elseif t == 'value_string' then
		return '"' .. escapeString( node.value ) .. '"'

	elseif t == 'value_number' then
		return tostring( node.value )

	elseif t == 'value_bool' then
		return tostring( node.value )

	elseif t == 'value_null' then
		return 'null'

	elseif t == 'value_uuid' then
		return 'uuid'

	elseif t == 'value_sandboxuuid' then
		return 'sandboxuuid'

	elseif t == 'value_array' then
		if #node.items == 0 then return '[]' end
		local parts = {}
		for _, item in ipairs( node.items ) do
			parts[ #parts + 1 ] = render( item )
		end
		return '[ ' .. table.concat( parts, ', ' ) .. ' ]'

	elseif t == 'value_object' then
		if #node.entries == 0 then return '{}' end
		local parts = {}
		for _, entry in ipairs( node.entries ) do
			parts[ #parts + 1 ] =
				objectKey( entry.key ) .. ': ' .. render( entry.value )
		end
		return '{ ' .. table.concat( parts, ', ' ) .. ' }'

	elseif t == 'value_reg' then
		local out = '$' .. tostring( node.index )
		if node.path and #node.path > 0 then
			out = out .. '.' .. fieldPath( node.path )
		end
		return out

	elseif t == 'value_field' then
		return atPath( node.path )

	elseif t == 'value_lookup' then
		return renderLookup( node )

	elseif t == 'value_element_pipe' then
		return renderPipeExpr( node )

	elseif t == 'value_query' then
		-- A '.(expr)' substitution / object-valued sub-expression carried as a
		-- flat statement list; render the inner pipeline (continuations carry
		-- their own leading tokens, so a space join re-parses).
		local parts = {}
		for _, stmt in ipairs( node.statements ) do
			parts[ #parts + 1 ] = render( stmt )
		end
		return table.concat( parts, ' ' )
	end

	return ''
end


--============================================================================--
-- Public API
--============================================================================--


function WFDslOzAstSerializer.serialize( ast )
	return render( ast )
end


--============================================================================--

return WFDslOzAstSerializer
