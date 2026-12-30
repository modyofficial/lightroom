--[[----------------------------------------------------------------------------

WFDslOzAst.lua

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


-- AST node constructors for DslOzQL.
--
-- Every node is a plain table tagged with a string 'type' field so the
-- evaluator can dispatch on it. Constructors exist so there is one grep-able
-- definition per node shape and to keep parse sites uniform. They are
-- side-effect free and do no validation; the parser is responsible for
-- producing well-formed trees.
--
-- Source locations are carried as { line, col } pairs on the nodes that need
-- them for error reporting (see WFDslOzParser).


local WFDslOzAst = {}


--============================================================================--
-- Script and statements
--============================================================================--


function WFDslOzAst.script( statements )
	return { type = 'script', statements = statements }
end

--------------------------------------------------------------------------------

-- A literal value used as a standalone statement: assigns the literal to $1.
function WFDslOzAst.literalStmt( value, loc )
	return { type = 'literal_stmt', value = value, loc = loc }
end

--------------------------------------------------------------------------------

-- A redirect (sink): `> $name`. Binds the CURRENT pipeline value ($1) into the
-- named register $regIndex and CONSUMES it -- the pipeline value is gone
-- afterward (it is NOT a tee). Cross-statement values are carried by named
-- registers, never by the pipeline value (DSL V2 Section 2, Section 3.4). Because a redirect
-- only reads the current pipeline value, the pipeline it terminates is just the
-- ordinary run of preceding statements and may span as many lines as you like.
function WFDslOzAst.redirect( regIndex, loc )
	return {
		type = 'redirect',
		regIndex = regIndex,
		loc = loc,
	}
end

--------------------------------------------------------------------------------

-- A catalog redirect (sink): `expr > catalog.path` (DSL V2 Section 4.2). Replaces the
-- removed `put PATH VALUE` verb. The value written is the CURRENT pipeline value
-- ($1); the sink path carries the write target. The body-dependent decisions
-- (relation-add when $1 is `{}`, create-by-subtype) are made at eval time from
-- the runtime body, since the body is no longer an inline AST. The path-only
-- bits are precomputed here:
--   root / filter / navs       -- from the parsed path (with 'catalog' stripped)
--   createModeFromUuid         -- filter chain contains a 'uuid' literal
--   isPayloadWrite / payloadKeys -- trailing '.payload[.k...]' projection
--   relationPk                 -- last nav is a cond_pk (candidate relation add)
function WFDslOzAst.redirectPut( params )
	return {
		type = 'redirect_put',
		root = params.root,
		filter = params.filter,
		navs = params.navs or {},
		projection = params.projection,
		-- True when the source had a trailing field projection that the path
		-- parser relocated into a map pipe. Needed to distinguish
		-- `catalog.X.(missing).field` (total projection -> undefined/null) from
		-- `catalog.X.(missing)` (record-not-found).
		totalProjection = params.totalProjection and true or false,
		-- Ordered source-level path segments. The resolver-oriented
		-- filter/nav/projection fields above intentionally lose the distinction
		-- between multiple array-valued dimensions (independent SQL IN clauses
		-- form a Cartesian product). The evaluator uses this lossless list to
		-- validate one shared broadcast axis and lower equal dimensions into
		-- scalar, index-zipped operations before approval or mutation.
		pathSegments = params.pathSegments or {},
		createModeFromUuid = params.createModeFromUuid and true or false,
		isPayloadWrite = params.isPayloadWrite and true or false,
		payloadKeys = params.payloadKeys or {},
		relationPk = params.relationPk and true or false,
		loc = params.loc,
	}
end

--------------------------------------------------------------------------------

-- A query expression:
--   [sigil] root filter? nav* projection? pipe_chain?
--
-- 'sigil' is '!', '?', or nil.
-- 'root' is an identifier string (e.g. 'albums').
-- 'filter' is a filter node or nil.
-- 'navs' is an ordered list of nav nodes (may be empty).
-- 'projection' is a projection node or nil.
-- 'pipes' is an ordered list of pipe nodes (may be empty).
function WFDslOzAst.queryExpr( params )
	return {
		type = 'query_expr',
		sigil = params.sigil,
		root = params.root,
		filter = params.filter,
		navs = params.navs or {},
		projection = params.projection,
		totalProjection = params.totalProjection and true or false,
		-- Lossless ordered path segments for multidimensional broadcasting.
		-- Kept alongside the legacy resolver shape so one-array/scalar paths
		-- retain their existing optimized compilation.
		pathSegments = params.pathSegments or {},
		pipes = params.pipes or {},
		loc = params.loc,
	}
end


--============================================================================--
-- Mutation statements (put / del)
--============================================================================--


-- A 'put' statement.
--
--   relationOp: nil for plain put (create or update), 'add' for '+=',
--               'remove' for '-='.
--   createMode: true iff the filter contains a 'uuid' literal anywhere
--               (signals INSERT vs UPDATE per DSLOzQL.md section 7.1).
--   navs:       empty for plain put; for relation forms it carries the
--               single nav before '+=' / '-=' (e.g. 'assets').
--   body:       the value AST for the body / relation operand.
function WFDslOzAst.putStmt( params )
	return {
		type = 'put_stmt',
		root = params.root,
		filter = params.filter,
		navs = params.navs or {},
		relationOp = params.relationOp,
		createMode = params.createMode and true or false,
		body = params.body,
		loc = params.loc,
	}
end

--------------------------------------------------------------------------------

function WFDslOzAst.delStmt( params )
	return {
		type = 'del_stmt',
		root = params.root,
		filter = params.filter,
		navs = params.navs or {},
		projection = params.projection,
		loc = params.loc,
	}
end

--------------------------------------------------------------------------------

-- A 'sql' statement (LrQPath Section 13): raw SQL against a client-supplied scratch
-- SQLite store. 'sqlTemplate' is the raw SQL string (backtick literal
-- contents). Bare $1/$name references inside the template are resolved against
-- the register file at evaluation time and bound as SQL parameters.
function WFDslOzAst.sqlStmt( sqlTemplate, loc )
	return {
		type = 'sql_stmt',
		sqlTemplate = sqlTemplate,
		loc = loc,
	}
end

--------------------------------------------------------------------------------

-- operator_stmt is produced by the DSLOzPath parser for bare-statement
-- operators (filter / map / single / count / deal / slice / extension
-- ops). The evaluator runs the carried pipe over $1 and replaces $1
-- with the result. This is the path-dialect analogue of QL's pipe
-- chain - both dialects produce the same { type='pipe', name, args }
-- node, just attached differently in the AST.
function WFDslOzAst.operatorStmt( pipe, loc )
	return {
		type = 'operator_stmt',
		pipe = pipe,
		loc = loc,
	}
end

--------------------------------------------------------------------------------

-- expr_root is a parenthesized `(expr)` used as a full path ROOT (DSL V2 Section 3.1,
-- Milestone 7.2). It carries the inner expression's statement list (a base
-- path/primitive plus any `|` operator stages and trailing path segments). The
-- evaluator runs those statements as a self-contained sub-pipeline and sets $1
-- to the result; trailing path segments / `|` operators outside the parens then
-- project off that value. This is DISTINCT from the mid-path `.(expr)`
-- substitution segment (which splices a value in as a KEY): a root IS the value
-- being projected from. V1 has no such form -- it is a genuinely new capability.
function WFDslOzAst.exprRoot( statements, loc )
	return {
		type = 'expr_root',
		statements = statements,
		loc = loc,
	}
end

--------------------------------------------------------------------------------

-- score_stmt is the scalar/ML-scoring operator (DSLScoreExt.md). There is no
-- standalone clip statement anymore (removed, DSL V2 migration Milestone 1;
-- `score` with `model: "clip"` is the sole language-level surface for semantic
-- scoring). score_stmt is BARE (no operand): it broadcasts over $1, where each
-- element is a request record { id, model, params? } (built upstream with
-- `map`), and replaces $1
-- with raw { id, model, score } records. The evaluator calls the injected score
-- bridge (ctx.scoreBridge) to produce the aligned scores. Mirrors the TS
-- ScoreStatement.
function WFDslOzAst.scoreStmt( loc )
	return {
		type = 'score_stmt',
		loc = loc,
	}
end


--============================================================================--
-- Filter conditions
--============================================================================--


-- Primary-key shorthand: [ $N ] with no field path.
function WFDslOzAst.condPk( ref )
	return { type = 'cond_pk', ref = ref }
end

--------------------------------------------------------------------------------

-- A comparison: field op value. 'op' is one of '=','!=','>','>=','<','<='.
function WFDslOzAst.condBinop( field, op, value )
	return {
		type = 'cond_binop',
		field = field,
		op = op,
		value = value,
	}
end

--------------------------------------------------------------------------------

-- Sibling-table lookup comparison (DSLOzQL Section 11.1 '[.expr]' form):
-- '<root>[.<keyPath>].<navs>.<tailPath> <op> <value>' splices the current
-- element's keyPath value into a query against <root>, follows any relationship
-- navs, then compares a tailPath projection of the result to <value>. Valid only
-- inside pipe filter / map / bare-statement filter / map bodies (per
-- spec; the bracket-filter parser on table roots does not produce it).
function WFDslOzAst.condLookupBinop( lookup, op, value )
	return {
		type = 'cond_lookup_binop',
		lookup = lookup,  -- { root, keyPath, navs, tailPath }
		op = op,
		value = value,
	}
end

--------------------------------------------------------------------------------

-- A comparison whose left operand is a per-row `(@.path | op ...)` sub-pipeline
-- (DSL V2 Section 3.1 / Step 7.3a): the pipe descriptor is evaluated once per row
-- (rankDeref the field path, then apply the operators) and compared to `value`.
-- Like cond_binop / cond_lookup_binop, this only originates from a `?(cond)`
-- filter segment (an in-memory filter pipe), never a SQL-pushdown filter.
function WFDslOzAst.condPipeBinop( pipe, op, value )
	return {
		type = 'cond_pipe_binop',
		pipe = pipe,  -- { path = {...}, pipes = { { name, args }, ... }, tail = {...} }
		op = op,
		value = value,
	}
end

--------------------------------------------------------------------------------

-- A fully general expression comparison. Both operands are value AST nodes:
-- value_field, value_lookup, value_element_pipe, or a constant/value_query.
function WFDslOzAst.condExprBinop( left, op, right )
	return { type = 'cond_expr_binop', left = left, op = op, right = right }
end

--------------------------------------------------------------------------------

-- General expression membership: left is a value AST and values is a
-- value_array whose items may themselves be arbitrary expression values.
function WFDslOzAst.condExprIn( left, values )
	return { type = 'cond_expr_in', left = left, values = values }
end

--------------------------------------------------------------------------------

-- field in [ v1, v2, ... ]. 'values' is an array-value node.
function WFDslOzAst.condIn( field, values )
	return { type = 'cond_in', field = field, values = values }
end

--------------------------------------------------------------------------------

-- field = undefined (NULL check).
function WFDslOzAst.condUndefined( field )
	return { type = 'cond_undefined', field = field }
end

--------------------------------------------------------------------------------

function WFDslOzAst.condAnd( left, right )
	return { type = 'cond_and', left = left, right = right }
end

--------------------------------------------------------------------------------

function WFDslOzAst.condOr( left, right )
	return { type = 'cond_or', left = left, right = right }
end

--------------------------------------------------------------------------------

function WFDslOzAst.condNot( cond )
	return { type = 'cond_not', cond = cond }
end


--============================================================================--
-- Navigation
--============================================================================--


-- A single navigation step from the current result set, e.g. '.assets'.
-- The filter, if present, applies to the navigated result set (as in
-- albums[$1].assets[$2] where the second filter is a primary-key shorthand
-- on album_assets).
function WFDslOzAst.nav( name, filter )
	return { type = 'nav', name = name, filter = filter }
end


--============================================================================--
-- Projection
--============================================================================--


-- .field (or .field.deeper.path) - returns scalar list of that column
-- (or scalar value at the nested path). 'pathOrField' can be either:
--   * a string (back-compat shorthand for a one-segment path)
--   * a list of strings (general multi-segment path)
-- Always normalised to .path = { ... } internally. The .field attribute
-- is preserved as a convenience alias for the single-segment case so
-- existing readers that look at .field keep working.
function WFDslOzAst.projSingle( pathOrField )
	local path
	if type( pathOrField ) == 'string' then
		path = { pathOrField }
	else
		path = pathOrField
	end
	return {
		type = 'proj_single',
		path = path,
		field = #path == 1 and path[ 1 ] or nil,
	}
end

--------------------------------------------------------------------------------

-- .( a; b; c ) - returns tuple list. 'fields' is an array of field paths,
-- each a list of identifiers.
function WFDslOzAst.projTuple( fields )
	return { type = 'proj_tuple', fields = fields }
end

--------------------------------------------------------------------------------

-- .{ name: path; ... } - returns named-record list. 'items' is an array of
-- { key = identifier, path = fieldPath }.
function WFDslOzAst.projRecord( items )
	return { type = 'proj_record', items = items }
end


--============================================================================--
-- Pipe operator
--============================================================================--


-- | name args?   - a single pipe stage. 'args' is a value node or nil.
function WFDslOzAst.pipe( name, args )
	return { type = 'pipe', name = name, args = args }
end


--============================================================================--
-- Values and literals
--============================================================================--


function WFDslOzAst.valueString( s )
	return { type = 'value_string', value = s }
end

--------------------------------------------------------------------------------

function WFDslOzAst.valueNumber( n )
	return { type = 'value_number', value = n }
end

--------------------------------------------------------------------------------

function WFDslOzAst.valueBool( b )
	return { type = 'value_bool', value = b }
end

--------------------------------------------------------------------------------

function WFDslOzAst.valueNull()
	return { type = 'value_null' }
end

--------------------------------------------------------------------------------

-- The reserved 'uuid' literal. Each occurrence generates a fresh UUID at
-- evaluation time.
function WFDslOzAst.valueUuid()
	return { type = 'value_uuid' }
end

--------------------------------------------------------------------------------

-- The reserved 'sandboxuuid' literal. Resolves at evaluation time to the id of
-- the runtime's write-sandbox folder (a single stable id per run), unlike
-- 'uuid' which generates a fresh id each occurrence.
function WFDslOzAst.valueSandboxUuid()
	return { type = 'value_sandboxuuid' }
end

--------------------------------------------------------------------------------

function WFDslOzAst.valueArray( items )
	return { type = 'value_array', items = items }
end

--------------------------------------------------------------------------------

-- { key: value, ... }. Each entry's 'key' is either a string or a value_reg
-- node (see section 10 of DSLOzQL.md - $N as object key).
function WFDslOzAst.valueObject( entries )
	return { type = 'value_object', entries = entries }
end

--------------------------------------------------------------------------------

-- $N or $N.path.parts. 'index' is the register number; 'path' is the list of
-- identifiers that follow (possibly empty).
function WFDslOzAst.valueReg( index, path )
	return { type = 'value_reg', index = index, path = path or {} }
end

--------------------------------------------------------------------------------

-- A current-element field reference used as a comparison RHS, e.g. the
-- '@.payload.height' in '@.payload.width lt @.payload.height'. DSL V2 Section 6
-- generalizes both sides of a comparison to any expression, so field-vs-field
-- is not a special condition node: it is an ordinary cond_binop whose value is
-- this field reference, deref'd against the current row at eval time (post-
-- fetch in the filter pipe). 'path' is the list of identifiers after the '@.'.
function WFDslOzAst.valueField( path )
	return { type = 'value_field', path = path }
end

--------------------------------------------------------------------------------

-- A sibling-table lookup used as a comparison OPERAND (either side), e.g. the
-- 'catalog.assets.(@.id).id' in '@.id eq catalog.assets.(@.id).id'. DSL V2 Section 6
-- makes both sides of a comparison a general expression, so a catalog re-fetch
-- may appear on the RHS (or as the RHS of a sibling-lookup LHS). Same shape as
-- the cond_lookup_binop LHS descriptor; it is resolved per-row against the
-- batch-prefetched lookup maps at eval time (never materialized as a literal,
-- never reaches the SQL builder). 'root'/'keyPath'/'navs'/'tailPath' match the
-- sibling_lookup descriptor.
function WFDslOzAst.valueLookup( root, keyPath, tailPath, pipes, navs )
	return {
		type = 'value_lookup',
		root = root,
		keyPath = keyPath,
		navs = navs or {},
		tailPath = tailPath,
		pipes = pipes,
	}
end

--------------------------------------------------------------------------------

-- A per-row `(@.path | op ...)` sub-pipeline used as a comparison operand
-- (DSL V2 Section 3.1 / Step 7.3a). Evaluated once per row (rankDeref the field path,
-- then apply the operators). Only valid inside a `?(cond)` filter body.
function WFDslOzAst.valueElementPipe( path, pipes, tail )
	return {
		type = 'value_element_pipe',
		path = path,
		pipes = pipes,  -- { { name, args }, ... }
		tail = tail,
	}
end

--------------------------------------------------------------------------------

-- A catalog-rooted expression used as a `.(expr)` substitution key (DSL V2
-- Section 3.1's nested substitution, e.g. the inner `catalog.assets.($x).id` of
-- `catalog.assets.(catalog.assets.($x).id).subtype`). Unlike a `$name` splice,
-- this must be RESOLVED (its own query) before its scalar/array result can be
-- spliced as the outer path key. 'stmt' is the parsed inner query_expr; the
-- evaluator resolves it up front (it is register-rooted, never `@`, so it is a
-- constant sub-query) and replaces this node with the frozen result value.
-- A `.(expr)` substitution whose inner expression is not a pure value (a
-- catalog path, a `|` pipeline, an `(expr)` root, a filter/map, or a
-- multi-statement expression). Carries the inner expression as a flat statement
-- list; the evaluator resolves it up front (resolveSubqueries) by running the
-- sub-pipeline and splices the result as the outer key. A pure value inner
-- (literal / register / uuid / array / object) skips this and is carried
-- directly as its value node.
function WFDslOzAst.valueQuery( statements )
	return { type = 'value_query', statements = statements }
end


--============================================================================--
-- Type query helpers
--============================================================================--


-- Returns true iff the node is a value node (any value_* type).
function WFDslOzAst.isValue( node )
	local t = type( node ) == 'table' and node.type or nil
	if t == nil then return false end
	return t == 'value_string'
			or t == 'value_number'
			or t == 'value_bool'
			or t == 'value_null'
			or t == 'value_uuid'				or t == 'value_sandboxuuid'			or t == 'value_array'
			or t == 'value_object'
			or t == 'value_reg'
			or t == 'value_field'
end


--============================================================================--

return WFDslOzAst
