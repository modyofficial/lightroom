--[[----------------------------------------------------------------------------

WFDslOzPathParser.lua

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


-- Recursive-descent parser for DSLOzPath, the path-style sibling of
-- DSLOzQL. See packages/libs/dsloz/DSLOzPath.md (oz/lr-playground) for
-- the spec.
--
-- Produces the SAME AST as WFDslOzParser. The evaluator, resolvers,
-- router, and pipe registry are shared. Differences from the QL parser:
--
--   * Reads use path navigation (catalog.albums.$1.assets) rather than
--     bracket filters (albums[$1].assets).
--   * Operators (filter / map / single / count / deal / slice) are
--     bare statements, one per line, instead of '|' pipes.
--   * 'delete' instead of 'del'.
--   * No '+=' / '-=' relation operators - relation writes use the
--     path form 'put catalog.albums.$1.assets.$r2 {}'.
--
-- Exports:
--
--     WFDslOzPathParser.parse( tokens, opts? ) -> scriptAst, errMsg


local WFDslOzAst   = require 'WFDslOzAst'
local WFDslOzLexer = require 'WFDslOzLexer'


local WFDslOzPathParser = {}


local T = WFDslOzLexer.T


-- Prefix every parse-error message carries (minted by errAt below). Exposed on
-- the module as WFDslOzPathParser.kParseErrorPrefix so WFDslOzWFRuntime's
-- classifyDslError can match against ONE source of truth rather than
-- duplicating the 'parse error:' literal -- a future reword then moves both
-- sites together.
local kParseErrorPrefix = 'parse error: '
WFDslOzPathParser.kParseErrorPrefix = kParseErrorPrefix


-- The closed set of array-level pipe operators (DSLOzPath). They are only
-- valid chained onto a value with `|` - never as bare statements.
local BUILTIN_OPS = {
	single = true,
	count = true,
	deal = true,
	slice = true,
	score = true,
}

-- Path roots known to be catalog-shaped (root + dotted segments). The
-- 'catalog' prefix is special - it gets stripped, and the next
-- identifier becomes the effective root. Stripping repeats so that
-- multi-level prefixes like 'wf.catalog' are fully peeled off.
local PATH_ROOTS = {
	catalog = true,    -- stripped; following identifier is the real root
	wf      = true,    -- stripped; 'wf.catalog.X' -> 'catalog.X' -> root='X'
}

-- Known nav names for the four core schema roots (mirrors the QL
-- parser's coreNavNames). Used for tail-segment disambiguation.
local coreNavNames = {
	assets = true,
	asset = true,
	albums = true,
	versions = true,
}


--============================================================================--
-- Parser state + helpers (mirror of QL parser shape)
--============================================================================--


local function newParser( tokens, _ )
	return {
		tokens = tokens,
		i = 1,
	}
end

--------------------------------------------------------------------------------

local function peek( p, offset )
	return p.tokens[ p.i + ( offset or 0 ) ]
end

--------------------------------------------------------------------------------

local function advance( p )
	local t = p.tokens[ p.i ]
	p.i = p.i + 1
	return t
end

--------------------------------------------------------------------------------

local function check( p, tokenType, offset )
	local t = peek( p, offset )
	return t ~= nil and t.type == tokenType
end

--------------------------------------------------------------------------------

local function locOf( tok )
	if tok == nil then return nil end
	return { line = tok.line, col = tok.col }
end

--------------------------------------------------------------------------------

local function errAt( tok, msg )
	if tok == nil then
		return string.format(
			kParseErrorPrefix .. '%s (at end of input)', msg )
	end
	return string.format(
		kParseErrorPrefix .. '%s (at line %d, col %d, near %q)',
		msg, tok.line, tok.col, tostring( tok.value ) )
end

--------------------------------------------------------------------------------

local function expect( p, tokenType, humanName )
	local t = peek( p )
	if t == nil or t.type ~= tokenType then
		return nil, errAt( t,
			string.format( "expected %s", humanName or tokenType ) )
	end
	return advance( p )
end

--------------------------------------------------------------------------------

-- Register reads no longer need numeric-register validation: a register name is
-- an identifier (never a digit), so `$1`/`$2`/... are lexer syntax errors and a
-- `T.register` token's value is always a name STRING.


--============================================================================--
-- Forward declarations
--============================================================================--


local parseStatement
local parseValue
local parsePathExpr
local parsePredicate
local parseMapBody
local parseExprRoot
local parsePipelineExpr
local parsePipelineTail
local parsePipeOperator
local parsePipeChain


local function isObjectKeyToken( tokenType )
	return tokenType == T.identifier
		or string.sub( tokenType, 1, 3 ) == 'kw_'
		or tokenType == T.eq or tokenType == T.neq
		or tokenType == T.gt or tokenType == T.gte
		or tokenType == T.lt or tokenType == T.lte
end


--============================================================================--
-- Value parser (identical to QL's value grammar)
--============================================================================--


function parseValue( p )

	local t = peek( p )
	if t == nil then return nil, errAt( nil, 'expected value' ) end

	if t.type == T.string then
		advance( p )
		return WFDslOzAst.valueString( t.value ), nil
	end
	if t.type == T.number then
		advance( p )
		return WFDslOzAst.valueNumber( t.value ), nil
	end
	if t.type == T.kwTrue then
		advance( p ); return WFDslOzAst.valueBool( true ), nil
	end
	if t.type == T.kwFalse then
		advance( p ); return WFDslOzAst.valueBool( false ), nil
	end
	if t.type == T.kwNull then
		advance( p ); return WFDslOzAst.valueNull(), nil
	end
	if t.type == T.kwUuid then
		advance( p ); return WFDslOzAst.valueUuid(), nil
	end
	if t.type == T.kwSandboxUuid then
		advance( p ); return WFDslOzAst.valueSandboxUuid(), nil
	end

	if t.type == T.lparen then
		-- `(expr)` in value position is a full expression ROOT. Parse it through
		-- the normal statement pipeline so suffixes and outer operators are
		-- consumed too: `(sql`...`) | single`, `([1,2]).x | count`, etc.
		local inner = {}
		local perr = parsePipelineExpr( p, inner )
		if perr then return nil, perr end
		return WFDslOzAst.valueQuery( inner ), nil
	end

	if t.type == T.kwSql then
		-- A direct SQL tagged template is an expression-valued array element or
		-- object entry, just like a catalog path. Preserve its full pipe chain.
		local inner = {}
		local perr = parsePipelineExpr( p, inner )
		if perr then return nil, perr end
		return WFDslOzAst.valueQuery( inner ), nil
	end

	if t.type == T.register then
		advance( p )
		local path = {}
		while check( p, T.dot ) and check( p, T.identifier, 1 ) do
			advance( p )
			path[ #path + 1 ] = advance( p ).value
		end
		local value = WFDslOzAst.valueReg( t.value, path )
		if check( p, T.question )
				or ( check( p, T.dot ) and check( p, T.lbrace, 1 ) )
				or check( p, T.pipe ) then
			local inner = { WFDslOzAst.literalStmt( value, locOf( t ) ) }
			local perr = parsePipelineTail( p, inner, inner[ 1 ] )
			if perr then return nil, perr end
			return WFDslOzAst.valueQuery( inner ), nil
		end
		return value, nil
	end

	if t.type == T.lbracket then
		advance( p )
		local items = {}
		while not check( p, T.rbracket ) do
			if check( p, T.eof ) then
				return nil, errAt( peek( p ),
					'unterminated array literal' )
			end
			local item, err = parseValue( p )
			if err then return nil, err end
			items[ #items + 1 ] = item
			if check( p, T.comma ) then advance( p ) end
		end
		advance( p )
		return WFDslOzAst.valueArray( items ), nil
	end

	if t.type == T.lbrace then
		advance( p )
		local entries = {}
		while not check( p, T.rbrace ) do
			if check( p, T.eof ) then
				return nil, errAt( peek( p ),
					'unterminated object literal' )
			end
			local keyTok = peek( p )
			local keyNode
			if isObjectKeyToken( keyTok.type ) then
				advance( p ); keyNode = keyTok.value
			elseif keyTok.type == T.string then
				advance( p ); keyNode = keyTok.value
			elseif keyTok.type == T.register then
				local regValue, err = parseValue( p )
				if err then return nil, err end
				keyNode = regValue
			else
				return nil, errAt( keyTok,
					'expected object key (identifier/keyword, string, or register)' )
			end
			local _, colonErr = expect( p, T.colon, "':' after object key" )
			if colonErr then return nil, colonErr end
			local valueNode, valErr = parseValue( p )
			if valErr then return nil, valErr end
			entries[ #entries + 1 ] = { key = keyNode, value = valueNode }
			if check( p, T.comma ) then advance( p ) end
		end
		advance( p )
		return WFDslOzAst.valueObject( entries ), nil
	end

	if t.type == T.identifier then
		if t.value == 'catalog' and check( p, T.dot, 1 ) then
			-- `catalog....` path in value position (DSL V2 Section 3.0) -- an expression
			-- element / entry value that reads the catalog. Parse it as a
			-- sub-pipeline; the evaluator resolves it up front (evalLiteralStmt).
			local inner = {}
			local perr = parsePipelineExpr( p, inner )
			if perr then return nil, perr end
			return WFDslOzAst.valueQuery( inner ), nil
		end
		local val = t.value
		local first = string.sub( val, 1, 1 )
		if ( first >= '0' and first <= '9' )
				or ( #val == 32 and string.match( val, '^[0-9a-f]+$' ) ) then
			advance( p )
			return WFDslOzAst.valueString( val ), nil
		end
	end

	return nil, errAt( t, string.format(
		"expected value, got %s", t.type ) )

end


--============================================================================--
-- Predicate parser (for filter / map bodies)
--
-- Same shape as QL's parseFilterCondition - the cond AST is shared.
-- The leading '.' that introduces the current-element path is
-- optional; when present it's consumed before delegating to the
-- recursive cond builder.
--============================================================================--


local parsePredOr, parsePredAnd, parsePredNot, parsePredAtom

--------------------------------------------------------------------------------

local function parseFieldPath( p )
	local parts = {}
	local idTok, err = expect( p, T.identifier, 'field name' )
	if err then return nil, err end
	parts[ 1 ] = idTok.value
	while check( p, T.dot ) and check( p, T.identifier, 1 ) do
		advance( p )
		parts[ #parts + 1 ] = advance( p ).value
	end
	return parts, nil
end

--------------------------------------------------------------------------------

-- Parse a field expression as either:
--   { kind = 'current_path', path = {...} }       -- regular field path
--   { kind = 'sibling_lookup', root, keyPath,
--     navs, tailPath }                              -- DSL V2 Section 3.1
-- The sibling-lookup form is '<root>.(@.<keyPath>).<tailPath>': it splices
-- the current row's keyPath value into a query against <root> (a `.(@.expr)`
-- substitution segment), then compares / projects a tailPath off the
-- looked-up doc. The 'catalog' prefix is stripped if present
-- (catalog.assets -> root=assets). This replaces the V1 '<root>[.expr]'
-- bracket form; the emitted AST node is unchanged so the batch-prefetch
-- machinery downstream keeps working.
local function parseFieldExpr( p )
	local fieldPath, fpErr = parseFieldPath( p )
	if fpErr then return nil, fpErr end

	-- A substitution segment is '.(' following the root. Detect it; anything
	-- else is a plain current-element field path.
	if not ( check( p, T.dot ) and check( p, T.lparen, 1 ) ) then
		return { kind = 'current_path', path = fieldPath }, nil
	end

	-- Sibling-table lookup. The fieldPath up to here must be either
	-- ['<root>'] or ['catalog', '<root>'] - anything else is a malformed
	-- attempt at a deep path before the substitution, which the spec
	-- doesn't support.
	local root
	if #fieldPath == 1 then
		root = fieldPath[ 1 ]
	elseif #fieldPath == 2 and fieldPath[ 1 ] == 'catalog' then
		root = fieldPath[ 2 ]
	else
		return nil, errAt( peek( p ),
			"substitution lookup must be '<root>.(@.expr)' or "
					.. "'catalog.<root>.(@.expr)'; got '"
					.. table.concat( fieldPath, '.' ) .. ".('" )
	end

	advance( p )  -- consume '.'
	advance( p )  -- consume '('
	-- Inside the parens: '@.<keyPath>'. The '@' is the current-element root
	-- (DSL V2, Milestone 4.1), mandatory here.
	local _, atErr = expect( p, T.at,
		"'@' to start the current-element key inside '.(...)'" )
	if atErr then return nil, atErr end
	local _, dotErr = expect( p, T.dot,
		"'.' after '@' inside '.(...)'" )
	if dotErr then return nil, dotErr end
	local keyPath, kpErr = parseFieldPath( p )
	if kpErr then return nil, kpErr end
	local _, rpErr = expect( p, T.rparen,
		"')' after substitution key" )
	if rpErr then return nil, rpErr end

	-- Tail path: an OPTIONAL navigation/projection on the looked-up doc. Apply
	-- the same core-nav disambiguation as parsePathExpr so
	-- 'albums.(@.id).albums' navigates to child albums rather than projecting
	-- a document field named 'albums'. With a field tail
	-- ('assets.(@.id).rating') we project that field; without one
	-- ('map assets.(@.id)') the whole looked-up record is returned (empty
	-- tailPath). A no-tail lookup as a comparison LHS is the author's
	-- responsibility - it compares the whole doc.
	local parsedTail = {}
	if check( p, T.dot ) then
		advance( p )  -- '.'
		local parsed, tailErr = parseFieldPath( p )
		if tailErr then return nil, tailErr end
		parsedTail = parsed
	end
	local navs = {}
	local tailStart = 1
	while tailStart <= #parsedTail and coreNavNames[ parsedTail[ tailStart ] ] do
		navs[ #navs + 1 ] = parsedTail[ tailStart ]
		tailStart = tailStart + 1
	end
	local tailPath = {}
	for i = tailStart, #parsedTail do
		tailPath[ #tailPath + 1 ] = parsedTail[ i ]
	end

	return {
		kind = 'sibling_lookup',
		root = root,
		keyPath = keyPath,
		navs = navs,
		tailPath = tailPath,
	}, nil
end

--------------------------------------------------------------------------------

local function parseSiblingLookupPipes( p, context )
	local pipes = {}
	while check( p, T.pipe ) do
		advance( p )
		local stmt, opErr = parsePipeOperator( p )
		if opErr then return nil, opErr end
		if stmt.type ~= 'operator_stmt' then
			return nil, errAt( peek( p ),
				"'score' is not supported inside a per-row " .. context )
		end
		pipes[ #pipes + 1 ] = stmt.pipe
	end
	return pipes, nil
end

--------------------------------------------------------------------------------

-- DSL V2 Section 6: a comparison operand is a general expression. Classify each side
-- into one of three operand kinds, then normalize (buildComparison) into the
-- EXISTING cond nodes so the evaluator / prefetch / SQL-safety story is
-- unchanged for every case that already worked:
--   { kind = 'field',  path = {...} }              -- '@' or '@.field.path'
--   { kind = 'lookup', root, keyPath, tailPath }    -- 'catalog.<root>.(@.key).tail'
--   { kind = 'value',  value = <value AST> }         -- literal / $reg / (expr)
local function parseCmpOperand( p )
	-- current element: '@' or '@.field.path'
	if check( p, T.at ) then
		advance( p )
		if check( p, T.dot ) then
			advance( p )  -- consume '.'; the field path / lookup follows
		elseif check( p, T.identifier ) or check( p, T.lbracket ) then
			return nil, errAt( peek( p ),
				"expected '.field' or a terminator after '@'" )
		else
			return { kind = 'field', path = {} }, nil  -- bare '@'
		end
		local fe, err = parseFieldExpr( p )
		if err then return nil, err end
		if fe.kind == 'current_path' then
			return { kind = 'field', path = fe.path }, nil
		end
		return { kind = 'lookup', root = fe.root,
				keyPath = fe.keyPath, navs = fe.navs,
				tailPath = fe.tailPath }, nil
	end

	if check( p, T.dot ) then
		return nil, errAt( peek( p ),
			"'.' is only a segment separator; use '@' for the current element" )
	end

	-- Per-row sub-pipeline operand `(@.path | op ...)` (DSL V2 Section 3.1 / Step 7.3a),
	-- or a folded current-element field `(@.path)`. A grouped predicate `(@.a eq
	-- 1)` is peeled off by parsePredAtom's backtracking before we get here, so a
	-- `(@...` reaching this point is a comparison OPERAND.
	if check( p, T.lparen ) and check( p, T.at, 1 ) then
		advance( p )  -- '('
		advance( p )  -- '@'
		local path = {}
		if check( p, T.dot ) then
			advance( p )
			local parts, fErr = parseFieldPath( p )
			if fErr then return nil, fErr end
			path = parts
		end
		local pipes = {}
		while check( p, T.pipe ) do
			advance( p )  -- '|'
			local stmt, opErr = parsePipeOperator( p )
			if opErr then return nil, opErr end
			if stmt.type ~= 'operator_stmt' then
				return nil, errAt( peek( p ),
					"'score' is not supported as a per-row (@... | op) operand" )
			end
			pipes[ #pipes + 1 ] = stmt.pipe
		end
		local _, rpErr = expect( p, T.rparen, "')' to close a (@...) operand" )
		if rpErr then return nil, rpErr end
		local tail = {}
		while check( p, T.dot ) and check( p, T.identifier, 1 ) do
			advance( p )
			tail[ #tail + 1 ] = advance( p ).value
		end
		local operand
		if #pipes == 0 then
			-- No pipe: `(@.a.b).c` folds to a plain current-element field path.
			for _, f in ipairs( tail ) do path[ #path + 1 ] = f end
			operand = { kind = 'field', path = path }
		else
			operand = { kind = 'element_pipe', path = path, pipes = pipes, tail = tail }
		end
		while check( p, T.pipe ) do
			advance( p )
			local stmt, opErr = parsePipeOperator( p )
			if opErr then return nil, opErr end
			if stmt.type ~= 'operator_stmt' then
				return nil, errAt( peek( p ),
					"'score' is not supported as a per-row predicate operand" )
			end
			if operand.kind == 'field' then
				operand = { kind = 'element_pipe', path = operand.path,
					pipes = {}, tail = {} }
			end
			operand.pipes[ #operand.pipes + 1 ] = stmt.pipe
		end
		return operand, nil
	end

	-- Parenthesised value operand '(expr)'. Only reachable as a RIGHT operand:
	-- a leading '(' at the start of a predicate is grouping (parsePredAtom).
	-- parseValue handles the `(expr)` root (a sub-pipeline resolved at eval
	-- time), so pipes / catalog paths / nested `(expr)` all work as operands.
	-- A TRIVIAL inner -- a bare `(expr)` path root (Milestone 7.2's
	-- parseExprRoot) wrapping exactly one literal (`($reg)`, `("literal")`),
	-- with no trailing suffix pipe appended -- unwraps directly to that value
	-- node instead of a value_query, the same rule `.(expr)` substitution uses
	-- (parseInlineSubst): 'catalog.assets?(@.subtype eq ($album))' then
	-- compares against a plain value_reg, not a resolved sub-query.
	if check( p, T.lparen ) then
		local inner, err = parseValue( p )
		if err then return nil, err end
		if inner.type == 'value_query' and #inner.statements == 1
				and inner.statements[ 1 ].type == 'expr_root'
				and #inner.statements[ 1 ].statements == 1
				and inner.statements[ 1 ].statements[ 1 ].type == 'literal_stmt' then
			return { kind = 'value',
				value = inner.statements[ 1 ].statements[ 1 ].value }, nil
		end
		return { kind = 'value', value = inner }, nil
	end

	-- Value-start operands: string / number / bool / null / uuid / $reg /
	-- array / object literals.
	local t = peek( p )
	if t ~= nil and ( t.type == T.string or t.type == T.number
			or t.type == T.kwTrue or t.type == T.kwFalse or t.type == T.kwNull
			or t.type == T.kwUuid or t.type == T.kwSandboxUuid or t.type == T.kwSql
			or t.type == T.register
			or t.type == T.lbracket or t.type == T.lbrace ) then
		local v, err = parseValue( p )
		if err then return nil, err end
		return { kind = 'value', value = v }, nil
	end

	-- Otherwise: a bare-identifier field path or sibling-lookup
	-- ('assets.(@.id).tail' / 'catalog.assets.(@.id).tail').
	local saved = p.i
	local startsCatalog = peek( p ).type == T.identifier
		and peek( p ).value == 'catalog'
	local fe, err = parseFieldExpr( p )
	if err and startsCatalog then
		p.i = saved
		local inner = {}
		local perr = parsePipelineExpr( p, inner )
		if perr then return nil, perr end
		return { kind = 'value', value = WFDslOzAst.valueQuery( inner ) }, nil
	end
	if err then return nil, err end
	if startsCatalog and fe.kind ~= 'sibling_lookup' then
		p.i = saved
		local inner = {}
		local perr = parsePipelineExpr( p, inner )
		if perr then return nil, perr end
		return { kind = 'value', value = WFDslOzAst.valueQuery( inner ) }, nil
	end
	if fe.kind == 'current_path' then
		return { kind = 'field', path = fe.path }, nil
	end
	local pipes, pipeErr = parseSiblingLookupPipes( p,
		'sibling-lookup predicate operand' )
	if pipeErr then return nil, pipeErr end
	return { kind = 'lookup', root = fe.root,
			keyPath = fe.keyPath, navs = fe.navs,
			tailPath = fe.tailPath, pipes = pipes }, nil
end

-- Flip a comparison operator when the operands are swapped (literal-LHS
-- normalization). eq / ne are symmetric.
local function swapOp( op )
	if op == '>' then return '<' end
	if op == '>=' then return '<=' end
	if op == '<' then return '>' end
	if op == '<=' then return '>=' end
	return op
end

-- Convert an operand into a value AST usable as a cond_binop / cond_lookup_binop
-- RHS: a field -> value_field (deref'd per row), a lookup -> value_lookup
-- (prefetched per row), a value -> itself.
local function operandToValueAst( operand )
	if operand.kind == 'value' then return operand.value end
	if operand.kind == 'field' then return WFDslOzAst.valueField( operand.path ) end
	if operand.kind == 'element_pipe' then
		return WFDslOzAst.valueElementPipe(
			operand.path, operand.pipes, operand.tail )
	end
	return WFDslOzAst.valueLookup(
		operand.root, operand.keyPath, operand.tailPath, operand.pipes,
		operand.navs )
end

-- Normalize (left op right) into an existing cond node. A value literal on the
-- left is swapped onto the field/lookup right operand with the operator flipped.
-- A comparison with a row-relative operand on neither side is meaningless in a
-- per-element filter and errors.
local function buildComparison( left, op, right, _ )
	if left.kind == 'field' then
		return WFDslOzAst.condBinop(
			left.path, op, operandToValueAst( right ) ), nil
	end
	if left.kind == 'lookup' then
		return WFDslOzAst.condLookupBinop(
			{ root = left.root, keyPath = left.keyPath,
				navs = left.navs, tailPath = left.tailPath, pipes = left.pipes },
			op, operandToValueAst( right ) ), nil
	end
	if left.kind == 'element_pipe' then
		return WFDslOzAst.condPipeBinop(
			{ path = left.path, pipes = left.pipes, tail = left.tail },
			op, operandToValueAst( right ) ), nil
	end
	if right.kind == 'field' then
		return WFDslOzAst.condBinop(
			right.path, swapOp( op ), left.value ), nil
	end
	if right.kind == 'lookup' then
		return WFDslOzAst.condLookupBinop(
			{ root = right.root, keyPath = right.keyPath,
				navs = right.navs, tailPath = right.tailPath, pipes = right.pipes },
			swapOp( op ), left.value ), nil
	end
	if right.kind == 'element_pipe' then
		return WFDslOzAst.condPipeBinop(
			{ path = right.path, pipes = right.pipes, tail = right.tail },
			swapOp( op ), left.value ), nil
	end
	return WFDslOzAst.condExprBinop(
		operandToValueAst( left ), op, operandToValueAst( right ) ), nil
end

--------------------------------------------------------------------------------

function parsePredAtom( p )
	if check( p, T.lparen ) then
		-- Grouped predicates and parenthesized expression operands share `(`.
		-- Speculatively parse a complete predicate group; otherwise backtrack and
		-- let parseCmpOperand consume the expression root.
		local save = p.i
		advance( p )  -- '('
		local inner, gErr = parsePredicate( p )
		if gErr == nil and check( p, T.rparen ) then
			advance( p )  -- ')'
			if not check( p, T.eq ) and not check( p, T.neq)
					and not check( p, T.gt ) and not check( p, T.gte )
					and not check( p, T.lt ) and not check( p, T.lte )
					and not check( p, T.kwIn ) and not check( p, T.dot )
					and not check( p, T.pipe ) then
				return inner, nil
			end
		end
		p.i = save
	end

	if check( p, T.kwNot ) then
		-- handled by parsePredNot
		return parsePredNot( p )
	end

	-- DSL V2 Section 6: `predicate ::= expression cmp expression`. Both sides are
	-- general operands (parseCmpOperand); membership and `eq null` / `ne null`
	-- keep their existing current-element-field restriction.
	local left, lErr = parseCmpOperand( p )
	if lErr then return nil, lErr end

	if check( p, T.kwIn ) then
		advance( p )
		local _, lpErr = expect( p, T.lparen, "'(' after 'in'" )
		if lpErr then return nil, lpErr end
		local items = {}
		while not check( p, T.rparen ) do
			if check( p, T.eof ) then
				return nil, errAt( peek( p ), "unterminated 'in (...)' list" )
			end
			local item, itemErr = parseValue( p )
			if itemErr then return nil, itemErr end
			items[ #items + 1 ] = item
			if check( p, T.comma ) then advance( p ) end
		end
		advance( p )  -- consume ')'
		if left.kind == 'field' then
			return WFDslOzAst.condIn( left.path, WFDslOzAst.valueArray( items ) ), nil
		end
		return WFDslOzAst.condExprIn(
			operandToValueAst( left ), WFDslOzAst.valueArray( items ) ), nil
	end

	local opTok = peek( p )
	local op
	if opTok.type == T.eq then op = '='
	elseif opTok.type == T.neq then op = '!='
	elseif opTok.type == T.gt then op = '>'
	elseif opTok.type == T.gte then op = '>='
	elseif opTok.type == T.lt then op = '<'
	elseif opTok.type == T.lte then op = '<='
	else
		return nil, errAt( opTok,
			"expected comparison operator or 'in' after field path" )
	end
	advance( p )

	-- Absence check: `eq null` / `ne null`. A missing field, a missing
	-- register, and an explicit null are the same absent value (V2 has no
	-- `undefined`). Compiles to IS NULL / IS NOT NULL via cond_undefined.
	if ( op == '=' or op == '!=' ) and check( p, T.kwNull ) then
		advance( p )
		if left.kind ~= 'field' then
			return nil, errAt( peek( p ),
				"'eq null' / 'ne null' is not yet supported on "
						.. "sibling-lookup expressions" )
		end
		local cond = WFDslOzAst.condUndefined( left.path )
		if op == '!=' then
			cond = WFDslOzAst.condNot( cond )
		end
		return cond, nil
	end

	local right, rErr = parseCmpOperand( p )
	if rErr then return nil, rErr end

	return buildComparison( left, op, right, opTok )
end

--------------------------------------------------------------------------------

function parsePredNot( p )
	if check( p, T.kwNot ) then
		advance( p )
		local inner, err = parsePredNot( p )
		if err then return nil, err end
		return WFDslOzAst.condNot( inner ), nil
	end
	return parsePredAtom( p )
end

--------------------------------------------------------------------------------

function parsePredAnd( p )
	local left, err = parsePredNot( p )
	if err then return nil, err end
	while check( p, T.kwAnd ) do
		advance( p )
		local right, rErr = parsePredNot( p )
		if rErr then return nil, rErr end
		left = WFDslOzAst.condAnd( left, right )
	end
	return left, nil
end

--------------------------------------------------------------------------------

function parsePredOr( p )
	local left, err = parsePredAnd( p )
	if err then return nil, err end
	while check( p, T.kwOr ) do
		advance( p )
		local right, rErr = parsePredAnd( p )
		if rErr then return nil, rErr end
		left = WFDslOzAst.condOr( left, right )
	end
	return left, nil
end

--------------------------------------------------------------------------------

function parsePredicate( p )
	return parsePredOr( p )
end


--============================================================================--
-- Map body parser (mirror of QL's parseMapBody)
--============================================================================--


-- 'isTopLevel' is true only for the map statement's own outermost body
-- ('map <body>', called from parseOperatorStmt), never for a body nested
-- inside an object-literal entry or a nested array's elements. This
-- distinguishes the removed tuple-shaped map BODY ('map [ a, b ]' as the
-- whole per-element output shape) from an ordinary array-shaped VALUE
-- nested inside an object field (e.g. 'map { ref: [.a, .b] }').
function parseMapBody( p, isTopLevel )
	-- '{ key: body, ... }' - per-row object literal. Each body is a
	-- recursive map-body descriptor; values can be '.field.path',
	-- sibling lookups '<root>.(@.expr).<tail>', static literals, or
	-- nested object literals. This is the spec's example shape:
	--   .{ id: @.asset.id, score: assets.(@.asset.id).score }
	if check( p, T.lbrace ) then
		advance( p )  -- '{'
		local entries = {}
		while not check( p, T.rbrace ) do
			if check( p, T.eof ) then
				return nil, errAt( peek( p ),
					'unterminated object-literal map body' )
			end
			local keyTok = peek( p )
			if not isObjectKeyToken( keyTok.type ) and keyTok.type ~= T.string then
				return nil, errAt( keyTok, 'object key in map body' )
			end
			advance( p )
			local _, colonErr = expect( p, T.colon,
				"':' after object key" )
			if colonErr then return nil, colonErr end
			local body, bErr = parseMapBody( p )
			if bErr then return nil, bErr end
			entries[ #entries + 1 ] = { key = keyTok.value, body = body }
			if check( p, T.comma ) or check( p, T.semicolon ) then
				advance( p )
			end
		end
		advance( p )  -- '}'
		return { kind = 'object_literal', entries = entries }, nil
	end
	-- '@' / '@.field' - the current-element root (DSL V2, Milestone 4.1).
	-- '@' alone is the element itself; '@.field.path' projects a field of it.
	if check( p, T.at ) then
		advance( p )
		if check( p, T.dot ) then
			advance( p )
			if not check( p, T.identifier ) then
				return nil, errAt( peek( p ),
					"expected a field name after '@.'" )
			end
			local parts, err = parseFieldPath( p )
			if err then return nil, err end
			return { kind = 'element_path', path = parts }, nil
		end
		return { kind = 'element_path', path = {} }, nil  -- bare '@'
	end
	-- A parenthesised current-element expression, e.g. `(@.asset).id`. `@` may be
	-- wrapped in an `(expr)` root and then projected (DSL V2 Section 3.1: `@` can root a
	-- whole expression in a map/filter body). A root over the current element IS
	-- the element, so `(@.a.b).c.d` folds back to the plain element path
	-- `@.a.b.c.d` (element_path). (A non-`@` `(expr)` -- a constant sub-pipeline --
	-- falls through to parseValue below and is resolved as a value_query.)
	if check( p, T.lparen ) and check( p, T.at, 1 ) then
		advance( p )  -- '('
		advance( p )  -- '@'
		local path = {}
		if check( p, T.dot ) then
			advance( p )
			local parts, err = parseFieldPath( p )
			if err then return nil, err end
			path = parts
		end
		-- Optional `| op` chain: a genuine PER-ROW sub-pipeline `(@.path | op ...)`
		-- (DSL V2 Section 3.1 / Step 7.3a). Unlike the foldable `(@.path).tail` case
		-- (which is only an element path), a pipe makes the value row-dependent,
		-- so it is carried as an `element_pipe` the map evaluator runs once per
		-- element (rankDeref the field path, then apply the operators).
		local pipes = {}
		while check( p, T.pipe ) do
			advance( p )  -- '|'
			local stmt, opErr = parsePipeOperator( p )
			if opErr then return nil, opErr end
			if stmt.type ~= 'operator_stmt' then
				return nil, errAt( peek( p ),
					"'score' is not supported inside a per-row (@... | op) body" )
			end
			pipes[ #pipes + 1 ] = stmt.pipe
		end
		local _, rpErr = expect( p, T.rparen, "')' to close a (@...) expression" )
		if rpErr then return nil, rpErr end
		-- Trailing `.field` projection off the element (or piped) value.
		local tail = {}
		while check( p, T.dot ) and check( p, T.identifier, 1 ) do
			advance( p )
			tail[ #tail + 1 ] = advance( p ).value
		end
		local source
		if #pipes == 0 then
			-- No pipe: a root over `@` IS the element, so `(@.a.b).c.d` folds to
			-- the plain element path `@.a.b.c.d` (element_path).
			for _, f in ipairs( tail ) do path[ #path + 1 ] = f end
			source = { kind = 'element_path', path = path }
		else
			source = { kind = 'element_pipe', path = path, pipes = pipes, tail = tail }
		end
		-- A map suffix rebinds @ to each item of this per-row source.
		if check( p, T.dot ) and check( p, T.lbrace, 1 ) then
			advance( p )
			local nested, nErr = parseMapBody( p, true )
			if nErr then return nil, nErr end
			return { kind = 'nested_map', source = source, body = nested }, nil
		end
		-- Operators after the closing ')' continue the same per-row pipeline.
		while check( p, T.pipe ) do
			advance( p )
			local stmt, opErr = parsePipeOperator( p )
			if opErr then return nil, opErr end
			if stmt.type ~= 'operator_stmt' then
				return nil, errAt( peek( p ),
					"'score' is not supported inside a per-row (@... | op) body" )
			end
			if source.kind == 'element_path' then
				source = { kind = 'element_pipe', path = source.path,
					pipes = {}, tail = {} }
			end
			source.pipes[ #source.pipes + 1 ] = stmt.pipe
		end
		return source, nil
	end
	-- A constructed per-row object can root a projection:
	-- `({ outer: { value: @.x } }).outer.value`.
	if check( p, T.lparen ) and check( p, T.lbrace, 1 ) then
		advance( p )
		local inner, iErr = parseMapBody( p )
		if iErr then return nil, iErr end
		local _, rpErr = expect( p, T.rparen,
			"')' to close a constructed map value" )
		if rpErr then return nil, rpErr end
		local tail = {}
		while check( p, T.dot ) and check( p, T.identifier, 1 ) do
			advance( p )
			tail[ #tail + 1 ] = advance( p ).value
		end
		return { kind = 'body_projection', body = inner, path = tail }, nil
	end
	-- '<root>.(@.expr).<tail>' - sibling-table lookup projection. Detected
	-- by an identifier in body-start position (current-element paths
	-- start with '@', value literals don't start with bare identifiers).
	-- The '.(@.expr)' substitution is only valid inside map and filter
	-- bodies (DSL V2 Section 3.1).
	if check( p, T.identifier ) then
		local saved = p.i
		local startsCatalog = peek( p ).value == 'catalog'
		local fieldExpr, err = parseFieldExpr( p )
		if err then
			if not startsCatalog then return nil, err end
			p.i = saved
			local inner = {}
			local perr = parsePipelineExpr( p, inner )
			if perr then return nil, perr end
			return { kind = 'value', value = WFDslOzAst.valueQuery( inner ) }, nil
		end
		if fieldExpr.kind == 'sibling_lookup' then
			local pipes = {}
			if not isTopLevel then
				local pipeErr
				pipes, pipeErr = parseSiblingLookupPipes( p,
					'sibling-lookup map value' )
				if pipeErr then return nil, pipeErr end
			end
			return {
				kind = 'sibling_lookup',
				root = fieldExpr.root,
				keyPath = fieldExpr.keyPath,
				navs = fieldExpr.navs,
				tailPath = fieldExpr.tailPath,
				pipes = pipes,
			}, nil
		end
		if startsCatalog then
			p.i = saved
			local inner = {}
			local perr = parsePipelineExpr( p, inner )
			if perr then return nil, perr end
			return { kind = 'value', value = WFDslOzAst.valueQuery( inner ) }, nil
		end
		-- A bare identifier path (no substitution) is a current-element
		-- field projection: 'map id' is equivalent to 'map .id' (LrPath lets
		-- the leading dot be omitted). Same element_path shape as the '.'
		-- form below.
		return { kind = 'element_path', path = fieldExpr.path }, nil
	end
	-- A body-leading '.' was V1's current-element spelling; in V2 '.' is only
	-- a segment separator and the current element is spelled '@' (above).
	if check( p, T.dot ) then
		return nil, errAt( peek( p ),
			"'.' is only a segment separator; use '@' for the current element" )
	end
	-- '[ body, body, ... ]' as the WHOLE map body (e.g. bare 'map [.id,
	-- .subtype]') was removed in DSL V2 - there is no positional/array-shaped
	-- per-element map output anymore (design decision 1,
	-- DSL_V2_MIGRATION_PLAN.md Milestone 1 Step 1.3). Reject it explicitly at
	-- the top level. Nested inside an object-literal entry's value (e.g.
	-- 'map { ref: [.a, .b] }') a leading '[' is still an ordinary array VALUE,
	-- not a per-element tuple body - that construct was never what design
	-- decision 1 targeted, so it keeps working via the same recursive
	-- map-body items (field paths, sibling lookups, or literals).
	if check( p, T.lbracket ) then
		if isTopLevel then
			return nil, errAt( peek( p ),
				"tuple-shaped map ('map [ ... ]') was removed - use an object shape instead: map { name: body, ... }" )
		end
		advance( p )  -- '['
		local items = {}
		while not check( p, T.rbracket ) do
			if check( p, T.eof ) then
				return nil, errAt( peek( p ), 'unterminated array map-body value' )
			end
			local item, iErr = parseMapBody( p )
			if iErr then return nil, iErr end
			items[ #items + 1 ] = item
			if check( p, T.comma ) or check( p, T.semicolon ) then
				advance( p )
			end
		end
		advance( p )  -- ']'
		return { kind = 'tuple', items = items }, nil
	end
	-- Otherwise a json value (scalar). Object literals are handled above as
	-- the per-row record form; arrays are handled above as tuples.
	local v, err = parseValue( p )
	if err then return nil, err end
	return { kind = 'value', value = v }, nil
end


--============================================================================--
-- Path expression parser
--
-- Walks the path's segments, producing a query_expr AST with:
--   * root          (the table name, with 'catalog' prefix stripped)
--   * filter        (top-level filter from $N / uuid / (expr) segments
--                    that come BEFORE any nav)
--   * navs          (list of { name, filter? })
--   * projection    (only if the tail is a non-nav identifier sequence)
--   * pipes         (always empty in DSLOzPath; operators are separate
--                    statements)
--
-- A 'segment' classifies into one of:
--   * identifier         -> nav (or projection if it's the tail and
--                                 not in coreNavNames)
--   * $N                 -> filter on the current target via cond_pk
--   * uuid               -> filter on current target with value_uuid
--                            (signals create when used in put)
--   * (expr)             -> filter on current target with the
--                            evaluated value_reg (inline expression)
--============================================================================--


-- Parse the body of a top-level `.(expr)` substitution segment, returning a
-- `value` node to splice as the next path key (via cond_pk). The inner
-- expression is rooted at `$name` (a register, optionally with a `.field`
-- projection) or a nested `(expr)`; `@` is ILLEGAL at top level -- only a map
-- (`.{ ... }`) or filter (`?(...)`) body binds the current element.
local parseInlineSubst
function parseInlineSubst( p )
	-- The inner of a `.(expr)` substitution is ANY expression (DSL V2 Section 3.1/Section 6):
	-- a primitive (`.("id")`, `.([a, b])`), a register (`.($name.field)`), a
	-- catalog path, an `(expr)` root, threaded through any `|` operator stages
	-- (`.($ids | deal 5)`), and any trailing `?(...)`/`.{...}`/`.field` segments.
	-- Parse it as a full expression (a flat sub-pipeline), exactly like a
	-- top-level statement.
	local inner = {}
	local perr = parsePipelineExpr( p, inner )
	if perr then return nil, perr end
	-- A pure single VALUE (literal / register / uuid / array / object) needs no
	-- sub-query: hand its value node straight to the cond_pk (freezeValue
	-- resolves any register ref at eval time). Anything else -- a catalog query, a
	-- `|` pipeline, an `(expr)` root, a filter/map, or a multi-statement
	-- expression -- becomes a value_query the evaluator resolves up front by
	-- running the sub-pipeline (resolveSubqueries).
	if #inner == 1 and inner[ 1 ].type == 'literal_stmt' then
		return inner[ 1 ].value, nil
	end
	return WFDslOzAst.valueQuery( inner ), nil
end

--------------------------------------------------------------------------------

-- Helper: where do filter segments attach? Either to the top-level
-- spec (before any nav has been added) or to the most-recent nav.
local function attachFilter( spec, cond )
	if #spec.navs == 0 then
		spec.filter = spec.filter
				and WFDslOzAst.condAnd( spec.filter, cond )
				or cond
	else
		local last = spec.navs[ #spec.navs ]
		last.filter = last.filter
				and WFDslOzAst.condAnd( last.filter, cond )
				or cond
	end
end

--------------------------------------------------------------------------------

function parsePathExpr( p )

	local sigilTok = nil
	if check( p, T.bang ) or check( p, T.question ) then
		sigilTok = advance( p )
	end

	local rootTok = peek( p )
	if rootTok == nil or rootTok.type ~= T.identifier then
		return nil, errAt( rootTok,
			'expected path root identifier' )
	end
	advance( p )
	local rootName = rootTok.value

	-- Strip known catalog prefixes (catalog, wf, etc.) repeatedly so
	-- that multi-level paths like 'wf.catalog.albums' resolve to
	-- root='albums'. Other tagged-root prefixes (services, ml, etc.)
	-- become the root themselves and are not stripped.
	while PATH_ROOTS[ rootName ]
			and check( p, T.dot )
			and check( p, T.identifier, 1 ) do
		advance( p )  -- dot
		rootName = advance( p ).value
	end

	local spec = {
		sigil = sigilTok and sigilTok.value or nil,
		root = rootName,
		filter = nil,
		navs = {},
		projection = nil,
		-- Preserve every segment in source order. The legacy filter/nav/
		-- projection lowering below remains the fast path for scalar and
		-- single-array paths; the evaluator consumes this lossless form when
		-- two or more dimensions resolve to arrays and must zip by index.
		pathSegments = {},
		pipes = {},
		loc = locOf( rootTok ),
	}

	-- Walk segments. Stop at a `.{` map segment (DSL V2, Milestone 4.4): the
	-- `.{ ... }` record-map is handled after the path, as a pipe, so leave the
	-- dot for the trailing-segment loop in `parse`.
	while check( p, T.dot ) and not check( p, T.lbrace, 1 ) do
		advance( p )  -- consume dot
		local seg = peek( p )
		if seg == nil then
			return nil, errAt( nil, 'unexpected end of path' )
		end

		if seg.type == T.identifier then
			advance( p )
			local val = seg.value
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'identifier', value = val,
			}
			if #val == 32 and string.match( val, '^[0-9a-f]+$' ) then
				-- 32-char lowercase hex string is unambiguously a UUID
				-- used as a literal PK -- treat it as a cond_pk filter
				-- rather than a nav name.
				attachFilter( spec, WFDslOzAst.condPk(
					WFDslOzAst.valueString( val ) ) )
			else
				-- Treat as nav (we'll demote the tail to projection at
				-- the end if appropriate).
				spec.navs[ #spec.navs + 1 ] = WFDslOzAst.nav( val, nil )
			end
		elseif seg.type == T.register then
			advance( p )
			-- Bare $N as a path segment is a dynamic key. If a tail
			-- '.identifier' chain follows, this is more naturally a
			-- register-rooted projection, but at segment scope we
			-- treat it as a filter on the current target.
			local ref = WFDslOzAst.valueReg( seg.value, {} )
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'value', value = ref,
			}
			attachFilter( spec, WFDslOzAst.condPk( ref ) )
		elseif seg.type == T.kwUuid then
			advance( p )
			local ref = WFDslOzAst.valueUuid()
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'value', value = ref,
			}
			attachFilter( spec, WFDslOzAst.condPk( ref ) )
		elseif seg.type == T.kwSandboxUuid then
			advance( p )
			local ref = WFDslOzAst.valueSandboxUuid()
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'value', value = ref,
			}
			attachFilter( spec, WFDslOzAst.condPk( ref ) )
		elseif seg.type == T.lparen then
			-- `.(expr)` substitution segment: ( $N ), ( $N.field.path ), or a
			-- nested ( (expr) ). `@` is illegal here (top level). The evaluated
			-- value splices in as the next path key (a cond_pk filter).
			advance( p )  -- '('
			local ref, refErr = parseInlineSubst( p )
			if refErr then return nil, refErr end
			local _, rpErr = expect( p, T.rparen,
				"')' to close .(expr) substitution" )
			if rpErr then return nil, rpErr end
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'value', value = ref,
			}
			attachFilter( spec, WFDslOzAst.condPk( ref ) )
		elseif seg.type == T.lbracket then
			-- '.[ v, v, ... ]' - an array literal of primary keys; the read
			-- broadcasts over each id (cond_pk with a value_array), e.g.
			-- catalog.assets.["a","b"]. This is LrPath's dot + array-literal
			-- segment; the bare-bracket QL forms (albums[$1] / [id="x"]) are
			-- not LrPath and are rejected elsewhere. parseValue consumes the
			-- whole array.
			local arr, arrErr = parseValue( p )
			if arrErr then return nil, arrErr end
			spec.pathSegments[ #spec.pathSegments + 1 ] = {
				kind = 'value', value = arr,
			}
			attachFilter( spec, WFDslOzAst.condPk( arr ) )
		else
			return nil, errAt( seg, string.format(
				'unexpected path segment %s', seg.type ) )
		end
	end

	-- Tail-segment: if the last nav has no filter and isn't in the
	-- core nav-name set, demote it to a single-segment projection.
	-- Multi-segment tails (e.g. .payload.captureDate) collapse the
	-- whole non-nav suffix into a single multi-segment projection.
	if #spec.navs > 0 then
		local tailStart = #spec.navs + 1
		for i = #spec.navs, 1, -1 do
			local nav = spec.navs[ i ]
			if nav.filter ~= nil or coreNavNames[ nav.name ] then
				tailStart = i + 1
				break
			end
			tailStart = i
		end
		if tailStart <= #spec.navs then
			-- Collect everything from tailStart onward as a projection
			-- path; remove from navs.
			local projPath = {}
			for i = tailStart, #spec.navs do
				projPath[ #projPath + 1 ] = spec.navs[ i ].name
			end
			for _ = tailStart, #spec.navs do
				spec.navs[ #spec.navs ] = nil
			end
			spec.projection = WFDslOzAst.projSingle( projPath )
		end
	end

	return WFDslOzAst.queryExpr( spec ), nil

end


--============================================================================--
-- Top-level statement parsers
--============================================================================--


local function parseRedirect( p )
	advance( p )    -- consume '>'
	-- The sink must be a NAMED register. A register name is an identifier, so
	-- `$1`/`$2`/... are lexer syntax errors -- there are no numeric registers.
	local regTok = peek( p )
	if regTok == nil or regTok.type ~= T.register then
		return nil, errAt( regTok,
			"Expected a sink after '>': a named register, e.g. > $album" )
	end
	advance( p )    -- consume the register token
	return WFDslOzAst.redirect( regTok.value, locOf( regTok ) ), nil
end

--------------------------------------------------------------------------------

-- Parse 'put PATH BODY'. The PATH is a parsed path_expr; the BODY is a
-- json value following. Detect createMode from any uuid in the path's
-- filters; detect relation-add when the LAST segment chain looks like
-- '.assets.$N' (a nav with a cond_pk filter) AND the body is '{}'
-- (empty) - matches DSLOzQL's 'put albums[$1].assets += $2'. Anything
-- else is a plain put on the resolved target.
local valueContainsUuid

valueContainsUuid = function( v )
	if v == nil then return false end
	if v.type == 'value_uuid' then return true end
	if v.type == 'value_array' then
		for _, item in ipairs( v.items ) do
			if valueContainsUuid( item ) then return true end
		end
	end
	if v.type == 'value_object' then
		for _, e in ipairs( v.entries ) do
			if valueContainsUuid( e.value ) then return true end
		end
	end
	return false
end

local function condContainsUuid( cond )
	if cond == nil then return false end
	if cond.type == 'cond_pk' then return valueContainsUuid( cond.ref ) end
	if cond.type == 'cond_binop' then return valueContainsUuid( cond.value ) end
	if cond.type == 'cond_in' then return valueContainsUuid( cond.values ) end
	if cond.type == 'cond_undefined' then return false end
	if cond.type == 'cond_and' or cond.type == 'cond_or' then
		return condContainsUuid( cond.left )
				or condContainsUuid( cond.right )
	end
	if cond.type == 'cond_not' then return condContainsUuid( cond.cond ) end
	return false
end

local function parseRedirectCatalog( p )

	local redTok = advance( p )  -- consume '>'

	local pathAst, pathErr = parsePathExpr( p )
	if pathErr then return nil, pathErr end

	-- A bracket predicate in the target (e.g. albums[id="x"]) is DSLOzQL
	-- syntax; DSLOzPath addresses records by dot key. Reject at parse time.
	if check( p, T.lbracket ) and check( p, T.identifier, 1 ) then
		return nil, errAt( peek( p ),
			"Unexpected token '[': bracket predicates are not supported;"
						.. " address records by dot key (e.g. catalog.albums.$album)" )
	end

	-- createMode: any uuid literal anywhere in the filter chain. This is
	-- path-only, so it is decided here; the body-dependent create signal
	-- (create-by-subtype) is added at eval time from the runtime body.
	local createMode = condContainsUuid( pathAst.filter )
	if not createMode then
		for _, nav in ipairs( pathAst.navs ) do
			if condContainsUuid( nav.filter ) then
				createMode = true
				break
			end
		end
	end

	-- Payload path-form: a trailing '.payload[.field...]' projection means
	-- $1 is the payload value. The object form 'X.payload' has an empty tail
	-- (body used as-is); the scalar-tail form 'X.payload.order' nests $1 into
	-- the field path ({ order: $1 }) at eval time. payloadKeys carries the
	-- keys after 'payload'.
	local proj = pathAst.projection
	local isPayloadWrite = proj ~= nil and proj.path ~= nil
			and proj.path[ 1 ] == 'payload'
	local payloadKeys = {}
	if isPayloadWrite then
		for i = 2, #proj.path do
			payloadKeys[ #payloadKeys + 1 ] = proj.path[ i ]
		end
	end

	-- Relation-add candidate: the last nav has a cond_pk filter. Whether it
	-- is actually a relation add (vs an albumAsset payload write) depends on
	-- the runtime body being `{}`, so that decision is deferred to eval time.
	local relationPk = false
	if #pathAst.navs > 0 then
		local lastNav = pathAst.navs[ #pathAst.navs ]
		if lastNav.filter ~= nil and lastNav.filter.type == 'cond_pk' then
			relationPk = true
		end
	end

	return WFDslOzAst.redirectPut{
		root = pathAst.root,
		filter = pathAst.filter,
		navs = pathAst.navs,
		projection = pathAst.projection,
		pathSegments = pathAst.pathSegments,
		createModeFromUuid = createMode,
		isPayloadWrite = isPayloadWrite,
		payloadKeys = payloadKeys,
		relationPk = relationPk,
		loc = locOf( redTok ),
	}, nil

end

--------------------------------------------------------------------------------

-- 'sql' statement: raw SQL against a client-supplied scratch store (LrQPath Section 13).
local function parseSqlStmt( p )
	local kwTok = advance( p )  -- kwSql
	local strTok, strErr = expect( p, T.string,
		'backtick SQL string after sql' )
	if strErr then return nil, strErr end
	-- `sql` is a JS-style tagged template: the backtick must immediately follow
	-- `sql` with no intervening whitespace (DSL V2, DSLOzPathV2Sketch Section 5.1).
	-- `sql `...`` (V1-style, with a space) is a syntax error.
	if strTok.line ~= kwTok.line
			or strTok.col ~= kwTok.col + #kwTok.value then
		return nil, errAt( strTok,
			"'sql' is a tagged template: the backtick must immediately follow "
				.. "'sql' with no space - write `sql`...`` (contiguous), "
				.. "not `sql `...``" )
	end
	return WFDslOzAst.sqlStmt( strTok.value, locOf( kwTok ) ), nil
end

--------------------------------------------------------------------------------

-- Operator statement: 'name args?'. Built-ins (filter / map / single /
-- count / deal / slice) have specialised arg-AST shapes; everything
-- else is a generic extension op with a json_value arg or no arg.
local function parseOperatorStmt( p )

	local nameTok = advance( p )  -- identifier
	local name = nameTok.value

	-- Bare for single / count; deal / slice take a json value arg.
	local pipeNode
	if name == 'single' or name == 'count' then
		pipeNode = WFDslOzAst.pipe( name, nil )
	else
		-- Generic op: optional json value arg. If the next token can
		-- start a value AND isn't the start of a new statement, parse
		-- it. Otherwise the op takes no arg (e.g. 'count').
		local t = peek( p )
		local takesArg = t ~= nil
				and ( t.type == T.lbrace
					or t.type == T.lbracket
					or t.type == T.string
					or t.type == T.number
					or t.type == T.register
					or t.type == T.kwTrue
					or t.type == T.kwFalse
					or t.type == T.kwNull
					or t.type == T.kwUuid
					or t.type == T.kwSandboxUuid )
		if takesArg then
			local arg, err = parseValue( p )
			if err then return nil, err end
			pipeNode = WFDslOzAst.pipe( name, arg )
		else
			pipeNode = WFDslOzAst.pipe( name, nil )
		end
	end

	return WFDslOzAst.operatorStmt( pipeNode, locOf( nameTok ) ), nil

end

--------------------------------------------------------------------------------

-- score statement: bare `score` (DSLScoreExt.md). No operand: it broadcasts
-- over $1, where each element is a request record { id, model, params? } built
-- upstream with `map`. Like clip it is a first-class statement recognized before
-- the generic-operator fallback, so a bare `score` is never mistaken for an
-- unknown extension op. Mirrors the TS parseScoreStatement.
local function parseScoreStatement( p )
	local scoreTok = advance( p )    -- 'score' identifier
	return WFDslOzAst.scoreStmt( locOf( scoreTok ) ), nil
end

--------------------------------------------------------------------------------

-- Parse a single operator following a `|`. The only array-level operators are
-- single / count / deal / slice / score (DSL V2 Section 6); there are no user
-- extension operators. `score` builds its own score_stmt node; the rest build
-- operator_stmt pipe nodes. Returns (stmt, err) like the other parsers.
function parsePipeOperator( p )
	local t = peek( p )
	if t == nil or t.type ~= T.identifier then
		return nil, errAt( t,
			"expected a pipe operator after '|' (single, count, deal, slice, "
				.. "or score)" )
	end
	local name = t.value
	if name == 'score' then
		return parseScoreStatement( p )
	end
	if name == 'filter' or name == 'map' then
		return nil, errAt( t, string.format(
			"'%s' is a path segment, not a pipe operator - attach it to a path",
			name ) )
	end
	if name == 'single' or name == 'count' or name == 'deal'
			or name == 'slice' then
		return parseOperatorStmt( p )
	end
	return nil, errAt( t, string.format(
		"expected a pipe operator after '|' (single, count, deal, slice, or "
			.. "score), got '%s'", name ) )
end

-- Consume a run of `| operator` stages, appending each as its own statement
-- node (the evaluator threads $1 across them). The current token must be a
-- pipe. Returns an error string (or nil).
function parsePipeChain( p, statements )
	while check( p, T.pipe ) do
		advance( p )  -- consume '|'
		local stmt, err = parsePipeOperator( p )
		if err then return err end
		statements[ #statements + 1 ] = stmt
	end
	return nil
end


-- Parse trailing `?(...)` / `.{...}` / `.field` path segments and a pipe chain
-- onto an already-parsed statement. Shared by top-level pipeline expressions
-- and register-rooted values nested inside object/array literals.
function parsePipelineTail( p, statements, stmt )
	-- Trailing path segments relocate onto the value produced above, each as a
	-- pipe (the evaluator / WF resolver run them exactly as the old operators
	-- did):
	--   * `?( cond )`   -> filter pipe        (Milestone 4.3)
	--   * `.{ ... }`      -> map pipe (record)   (Milestone 4.4)
	--   * `.field.path` -> map pipe projection (Milestone 4.2/4.4)
	-- Chains compose: `catalog.assets?(pred).{ ... }.field` is filter, then map,
	-- then project.
	while true do
		if check( p, T.question ) then
			local qTok = advance( p )  -- '?'
			local _, lpErr = expect( p, T.lparen,
				"'(' to open a ?(...) filter segment" )
			if lpErr then return lpErr end
			local cond, cErr = parsePredicate( p )
			if cErr then return cErr end
			local _, rpErr = expect( p, T.rparen,
				"')' to close a ?(...) filter segment" )
			if rpErr then return rpErr end
			statements[ #statements + 1 ] = WFDslOzAst.operatorStmt(
				WFDslOzAst.pipe( 'filter', cond ), locOf( qTok ) )
		elseif check( p, T.dot ) and check( p, T.lbrace, 1 ) then
			local dotTok = advance( p )  -- '.'
			local body, bErr = parseMapBody( p, true )
			if bErr then return bErr end
			statements[ #statements + 1 ] = WFDslOzAst.operatorStmt(
				WFDslOzAst.pipe( 'map', body ), locOf( dotTok ) )
		elseif check( p, T.dot ) and check( p, T.identifier, 1 ) then
			-- `.field.path` projection following a pipe -> a `map` pipe with an
			-- element_path body (equivalent to the old `map @.field.path`).
			local dotTok = peek( p )
			local parts = {}
			while check( p, T.dot ) and check( p, T.identifier, 1 ) do
				advance( p )  -- '.'
				parts[ #parts + 1 ] = advance( p ).value
			end
			statements[ #statements + 1 ] = WFDslOzAst.operatorStmt(
				WFDslOzAst.pipe( 'map',
					{ kind = 'element_path', path = parts } ), locOf( dotTok ) )
		else
			break
		end
	end

	-- Consume any `| operator` chain onto the value just produced. A redirect is
	-- a sink that yields nothing, so it cannot be piped from.
	if check( p, T.pipe ) then
		if stmt.type == 'redirect' or stmt.type == 'redirect_put' then
			return errAt( peek( p ),
				"cannot pipe from a redirect '>' - a redirect is a sink "
					.. "that yields nothing" )
		end
		local perr = parsePipeChain( p, statements )
		if perr then return perr end
	end

	return nil
end

--------------------------------------------------------------------------------

-- Parse ONE pipeline expression - a statement plus any trailing `?(...)` / `.{...}`
-- / `.field` path segments and `| operator` chain - appending the resulting
-- statement(s) to `statements`. This is the per-statement body of the top-level
-- parse loop, factored out so an `(expr)` path root (Milestone 7.2) can parse
-- its inner expression with exactly the same machinery. Returns an error string,
-- or nil on success.
function parsePipelineExpr( p, statements )
	local stmt, err = parseStatement( p )
	if err then return err end
	statements[ #statements + 1 ] = stmt

	-- (Milestone 4.4) a plain trailing `.field` projection off the ROOT document
	-- of a read relocates to a post-fetch `map` pipe (rank-polymorphic,
	-- order-preserving); join-column projections keep `spec.projection`.
	if stmt.type == 'query_expr'
			and stmt.projection ~= nil
			and stmt.projection.type == 'proj_single'
			and #stmt.navs == 0 then
		local projPath = stmt.projection.path
		stmt.totalProjection = true
		stmt.projection = nil
		statements[ #statements + 1 ] = WFDslOzAst.operatorStmt(
			WFDslOzAst.pipe( 'map',
				{ kind = 'element_path', path = projPath } ), stmt.loc )
	end

	return parsePipelineTail( p, statements, stmt )
end

--------------------------------------------------------------------------------

-- DSL V2 Section 3.1 / Milestone 7.2: `(expr)` as a full path ROOT. A parenthesized
-- expression roots a path: the whole inner expression (a base path/primitive
-- plus any `|` operator stages and trailing path segments) is evaluated as a
-- self-contained sub-pipeline, and the trailing segments OUTSIDE the parens
-- project off its value. This is DISTINCT from the mid-path `.(expr)`
-- substitution segment (which splices a value in as a KEY). Rejects: an empty
-- `()`, and a redirect `>` inside the parens (a root is a value, not a sink).
function parseExprRoot( p )
	local lpTok = advance( p )  -- consume '('
	if check( p, T.rparen ) then
		return nil, errAt( peek( p ),
			"empty '()' is not a valid path root - put an expression inside "
				.. "the parens" )
	end
	local inner = {}
	local perr = parsePipelineExpr( p, inner )
	if perr then return nil, perr end
	-- A trailing `> ...` redirect/write inside the parens is illegal.
	if check( p, T.redirect ) then
		return nil, errAt( peek( p ),
			"a redirect '>' is not allowed inside an (expr) path root - a root "
				.. "is a value, not a sink" )
	end
	local _, rpErr = expect( p, T.rparen,
		"')' to close an (expr) path root" )
	if rpErr then return nil, rpErr end
	return WFDslOzAst.exprRoot( inner, locOf( lpTok ) ), nil
end


--============================================================================--

function parseStatement( p )

	local t = peek( p )
	if t == nil then
		return nil, errAt( nil, 'expected statement' )
	end

	-- Redirect (sink): `> $name` or `> catalog.path`. A register sink binds the
	-- current pipeline value into a register; a catalog sink is the gated
	-- merge-patch write that replaces the removed `put` verb (DSL V2 Section 4.1/Section 4.2).
	-- The sink kind is decided by the token after `>`: a register vs a path.
	if t.type == T.redirect then
		if check( p, T.register, 1 ) then
			return parseRedirect( p )
		end
		return parseRedirectCatalog( p )
	end

	if t.type == T.kwPut then
		return nil, errAt( t,
			'`put` is removed - write with a `> catalog....` redirect instead, '
				.. 'e.g. { payload: { rating: 5 } } > catalog.assets.$asset.payload' )
	end
	if t.type == T.kwDelete then
		return nil, errAt( t,
			'`delete` is removed - delete by redirecting a literal `null` into the '
				.. 'path, e.g. null > catalog.albums.$album (only a literal `null` deletes)' )
	end
	if t.type == T.identifier and t.value == 'assign' then
		return nil, errAt( t,
			"`assign` is removed - a catalog write already deep-merges onto the "
				.. "record's existing payload, so build the whole value as one object "
				.. "literal and redirect it, e.g. { payload: { rating: 5 } } > catalog.assets.$asset.payload" )
	end
	if t.type == T.kwSql then return parseSqlStmt( p ) end
	if t.type == T.kwDel then
		return nil, errAt( t,
			"'del' is DSLOzQL syntax; use 'delete' in DSLOzPath" )
	end
	if t.type == T.kwToMask then
		return nil, errAt( t,
			"'toMask' is reserved but not supported until phase 4 (ACR)" )
	end

	-- The removed `$name( ... )` capture form (DSL V2 Section 4.1): captures are now
	-- trailing `> $name` redirects.
	if t.type == T.register and check( p, T.lparen, 1 ) then
		return nil, errAt( t,
			'`$name( ... )` capture is removed - redirect a value into the register '
				.. 'instead, e.g. "abc123" > $album  (or  catalog.albums.$album > $other)' )
	end

	-- `(expr)` as a full path ROOT (DSL V2 Section 3.1 / Milestone 7.2): a parenthesized
	-- expression roots a path, so trailing segments project off its value.
	if t.type == T.lparen then
		return parseExprRoot( p )
	end

	-- Sigil prefix => path expression.
	if t.type == T.bang or t.type == T.question then
		return parsePathExpr( p )
	end

	-- Identifier dispatch: built-in op vs path vs extension op.
	if t.type == T.identifier then
		-- The 'args' directive has been removed (DSLEnhancements Section 6). It now
		-- lexes as a plain identifier; reject it at statement scope with a
		-- migration message before the generic-operator fallback would treat
		-- 'args "x"' as an unknown extension operator.
		if t.value == 'args' then
			return nil, errAt( t,
				"'args' has been removed - bind parameters via `expr > $name` redirects "
					.. 'instead, e.g. "abc123" > $album  ["a", "b"] > $assets' )
		end
		-- The array-level operators single/count/deal/slice/score are no
		-- longer bare statements - they must be chained onto a value with `|`
		-- (DSL V2 Section 3.2/Section 6, Milestone 7.1).
		if BUILTIN_OPS[ t.value ] then
			return nil, errAt( t, string.format(
				"'%s' is a pipe operator, not a statement - chain it with '|' "
					.. "(e.g. catalog.assets | %s)", t.value, t.value ) )
		end
		if t.value == 'filter' then
			return nil, errAt( t,
				"`filter` is no longer a statement - attach the predicate to a "
					.. "path or value as a `?(...)` segment, e.g. "
					.. "catalog.assets?(@.subtype eq \"image\")" )
		end
		if t.value == 'map' then
			return nil, errAt( t,
				"`map` is no longer a statement - build a record with a `.{ ... }` map "
					.. "segment (e.g. catalog.albums.{ id: @.id, name: @.payload.name }), "
					.. "or project a single field with a trailing `.field`" )
		end
		-- Any other identifier is a path root (extension operators removed);
		-- `foo.bar` and a bare `foo` alike resolve as a path (unknown roots
		-- fail at resolution, as before).
		return parsePathExpr( p )
	end

	-- Value-shaped starters at statement scope -> literal_stmt.
	local starters = {
		[ T.register ] = true,
		[ T.string ] = true,
		[ T.number ] = true,
		[ T.kwTrue ] = true,
		[ T.kwFalse ] = true,
		[ T.kwNull ] = true,
		[ T.kwUuid ] = true,
		[ T.kwSandboxUuid ] = true,
		[ T.lbracket ] = true,
		[ T.lbrace ] = true,
	}
	if starters[ t.type ] then
		local v, err = parseValue( p )
		if err then return nil, err end
		return WFDslOzAst.literalStmt( v, locOf( t ) ), nil
	end

	return nil, errAt( t, string.format(
		'unexpected token %s', t.type ) )

end


--============================================================================--
-- Public entry point
--============================================================================--


function WFDslOzPathParser.parse( tokens, opts )

	assert( type( tokens ) == 'table',
		'parse: tokens must be a list produced by WFDslOzLexer.tokenize' )

	local p = newParser( tokens, opts )
	local statements = {}

	while not check( p, T.eof ) do
		-- Leading `|` continues the pipeline from the current $1 (REPL
		-- continuation) with no new source, e.g. append('| single').
		if check( p, T.pipe ) then
			local perr = parsePipeChain( p, statements )
			if perr then return nil, perr end
		else
			-- One full pipeline expression: a statement plus any trailing path
			-- segments and `| operator` chain (Milestone 4.x/7.1). Factored into
			-- parsePipelineExpr so an `(expr)` path root reuses it (Milestone 7.2).
			local perr = parsePipelineExpr( p, statements )
			if perr then return nil, perr end
		end
	end

	return WFDslOzAst.script( statements ), nil

end


--============================================================================--

return WFDslOzPathParser
