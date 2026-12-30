--[[----------------------------------------------------------------------------

WFDslOzPathFilterTraceTest.lua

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


-- Trace test for the colleague-asked DSLOzPath script
--
--     filter catalog.assets.(@.asset.id).payload.aesthetics.score > 0.80
--
-- The '.(@.expr)' sibling-table-lookup form is documented in DSLOzQL Section 11.1
-- (".(@.expr) is only valid inside map and pipe filter expressions"). This
-- test walks the script through every interpreter stage so a reader can
-- see how the engine handles the form end-to-end:
--
--     1. Lexer  - token stream produced from the source.
--     2. Parser - AST shape, including the new cond_lookup_binop node.
--     3. Eval   - the upstream query, the batched prefetch query for the
--                 sibling lookup, and per-statement trace events showing
--                 how the input array narrows through the filter and is
--                 then projected via map.
--     4. Final  - the produced asset ids whose aesthetics score > 0.80.
--
-- Output is routed through print() and will appear in the test runner
-- console. Assertions guard the trace's load-bearing facts (the script
-- parses, the prefetch fires once for the sibling lookup, the filter
-- keeps the right rows, the map projects to ids).


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzLexer      = require 'WFDslOzLexer'
local WFDslOzPath       = require 'WFDslOzPath'
local WFDslOzResolver   = require 'WFDslOzResolver'


local MockResolver = WFDslOzResolver.MockResolver


--============================================================================--
-- Pretty-printer (small recursive table dumper - mirrors WFDslOzShapeTest's
-- so output is consistent across diagnostic suites)
--============================================================================--


local function scalar( v )
	if v == nil then return 'nil' end
	local t = type( v )
	if t == 'string' then return string.format( '%q', v ) end
	if t == 'number' or t == 'boolean' then return tostring( v ) end
	return '<' .. t .. '>'
end

--------------------------------------------------------------------------------

local function dump( v, indent )
	indent = indent or ''
	if type( v ) ~= 'table' then
		return scalar( v )
	end
	local nextIndent = indent .. '  '
	if v[ 1 ] ~= nil then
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
		-- _ctx is circular and noisy; _depth / _dirty are evaluator
		-- bookkeeping that distract from the AST shape.
		if k ~= '_ctx' and k ~= '_depth' and k ~= '_dirty' then
			lines[ #lines + 1 ] = string.format( '%s%s = %s%s',
				nextIndent, tostring( k ),
				dump( v[ k ], nextIndent ), sep )
		end
	end
	lines[ #lines + 1 ] = indent .. '}'
	return table.concat( lines, '\n' )
end

--------------------------------------------------------------------------------

local function header( title )
	print( '' )
	print( '------------------------------------------------------------' )
	print( '  ' .. title )
	print( '------------------------------------------------------------' )
end

--------------------------------------------------------------------------------

local function printTokens( tokens )
	for i, t in ipairs( tokens ) do
		print( string.format( '  %3d  %-14s  %-8s  at %d:%d',
			i, t.type, scalar( t.value ),
			t.line or 0, t.col or 0 ) )
	end
end


--============================================================================--
-- Sync runner (the MockResolver returns Observable.just synchronously)
--============================================================================--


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


--============================================================================--

local WFDslOzPathFilterTraceTest = {}


function WFDslOzPathFilterTraceTest.rxTestColleagueFilterScriptTrace()

	-- The colleague's exact script: an upstream array of album-asset
	-- rows, then a bare-statement 'filter' whose predicate uses the
	-- DSLOzQL Section 11.1 sibling-table lookup '.(@.expr)' form to compare
	-- each row's looked-up asset's aesthetics score against 0.80,
	-- then 'map .asset.id' to project the surviving ids.
	local script = [[
"alb-1" > $alb
catalog.albums.$alb.assets?(catalog.assets.(@.asset.id).payload.aesthetics.score gt 0.80).asset.id
]]

	print( '' )
	print( '============================================================' )
	print( '  Source' )
	print( '============================================================' )
	print( script )

	-- 1. Tokens. Surfaces every position so the reader can see how the
	-- lexer slices the source and how the bracket-and-leading-dot
	-- sequence at columns 22-23 is what triggers the sibling-lookup
	-- branch in the parser.
	header( '1. TOKENS' )
	local tokens, lexErr = WFDslOzLexer.tokenize( script )
	assert( lexErr == nil,
		'unexpected lex error: ' .. tostring( lexErr ) )
	printTokens( tokens )

	-- 2. AST. The structural payoff of this trace: the filter cond is
	-- a 'cond_lookup_binop' node carrying { root, keyPath, tailPath }
	-- describing the sibling lookup that the evaluator will batch.
	header( '2. AST' )
	local ast, astErr = WFDslOzPath.parse( script )
	assert( astErr == nil,
		'unexpected parse error: ' .. tostring( astErr ) )
	for i, stmt in ipairs( ast.statements ) do
		print( string.format( '  statement %d (%s):', i, stmt.type ) )
		print( dump( stmt, '  ' ) )
		print( '' )
	end
	print( '  -> The filter statement\'s pipe.args is a cond_lookup_binop' )
	print( '     with lookup={root="assets", keyPath=["asset","id"],' )
	print( '     tailPath=["payload","aesthetics","score"]}, op=">",' )
	print( '     value=0.80. The "catalog" prefix on assets is stripped' )
	print( '     by parseFieldExpr (identical to how query_expr roots' )
	print( '     handle "catalog.albums").' )

	-- 3. Resolver fixture. Two queries are expected at runtime:
	--    a) the upstream catalog.albums.$1.assets nav (returns rows
	--       with .asset.id keys),
	--    b) the prefetch issued by the filter pipe to batch-load the
	--       sibling-lookup values for those keys.
	-- The mock distinguishes them by spec shape.
	header( '3. RESOLVER FIXTURE + EXPECTED CALLS' )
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
	print( '  upstream rows (returned for catalog.albums.$1.assets):' )
	print( dump( upstream, '  ' ) )
	print( '' )
	print( '  scoreByAsset (joined-in via the prefetch query the filter' )
	print( '  fires against the assets root):' )
	print( dump( scoreByAsset, '  ' ) )
	print( '' )
	print( '  -> a-keep-1 (0.95) and a-keep-2 (0.85) clear 0.80; the' )
	print( '     other two are dropped.' )

	-- 4. Trace evaluation. We log every frozen spec the resolver
	-- receives and every per-statement trace event so the reader can
	-- watch the input array narrow through the filter and reduce to
	-- a list of ids via map.
	header( '4. EVAL TRACE' )
	local querySpecs = {}
	local mock = MockResolver.new{
		onQuery = function( spec )
			querySpecs[ #querySpecs + 1 ] = spec
			print( '' )
			print( '  [resolver query #'
					.. #querySpecs .. '] frozen spec:' )
			print( dump( spec, '    ' ) )

			if spec.root == 'albums' and spec.navs
					and spec.navs[ #spec.navs ]
					and spec.navs[ #spec.navs ].name == 'assets' then
				print( '  [resolver query #' .. #querySpecs
						.. '] -> upstream nav: returning '
						.. #upstream .. ' album-asset rows' )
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
					out[ #out + 1 ] = {
						id = id, __v = scoreByAsset[ id ] }
				end
				print( '  [resolver query #' .. #querySpecs
						.. '] -> sibling-lookup prefetch: returning '
						.. #out .. ' { id, __v } records' )
				return out
			end

			print( '  [resolver query #' .. #querySpecs
					.. '] -> unknown spec shape; returning {}' )
			return {}
		end,
	}

	local step = 0
	local trace = function( event )
		step = step + 1
		local stmt = event.stmt
		local label = stmt.type
		if stmt.type == 'operator_stmt' and stmt.pipe then
			label = label .. ' (' .. stmt.pipe.name .. ')'
		elseif stmt.type == 'query_expr' then
			label = label .. ' (root=' .. tostring( stmt.root ) .. ')'
		end
		print( '' )
		print( string.format(
			'  [step %d, depth %d] %s', step, event.depth, label ) )

		local r1Before = event.stateBefore
				and event.stateBefore.registers
				and event.stateBefore.registers[ 1 ]
		local r1After = event.stateAfter
				and event.stateAfter.registers
				and event.stateAfter.registers[ 1 ]
		print( '    $1 before:' )
		print( '      ' .. dump( r1Before, '      ' ) )
		print( '    $1 after:' )
		print( '      ' .. dump( r1After, '      ' ) )
	end

	local final = runSync( WFDslOzPath.run( script, mock,
		{ trace = trace } ) )

	-- 5. Final value.
	header( '5. FINAL VALUE' )
	print( dump( final, '' ) )
	print( '' )
	print( '  -> Two ids survive the filter;.asset.id projects each' )
	print( '     surviving row to its asset.id. The colleague\'s script' )
	print( '     runs end-to-end against the resolver contract.' )

	-- =========================================================================
	-- Assertions on the load-bearing facts of the trace
	-- =========================================================================
	assert( type( final ) == 'table',
		'expected an array result from "map .asset.id"' )
	assert( #final == 2,
		'expected 2 ids (score > 0.80), got ' .. tostring( #final ) )
	assert( final[ 1 ] == 'a-keep-1',
		'first surviving id should be a-keep-1, got '
				.. tostring( final[ 1 ] ) )
	assert( final[ 2 ] == 'a-keep-2',
		'second surviving id should be a-keep-2, got '
				.. tostring( final[ 2 ] ) )
	-- Two queries: upstream nav + sibling-lookup prefetch.
	assert( #querySpecs == 2,
		'expected 2 resolver queries (upstream + prefetch), got '
				.. tostring( #querySpecs ) )
	assert( querySpecs[ 1 ].root == 'albums',
		'first query should be the upstream albums nav, got '
				.. tostring( querySpecs[ 1 ].root ) )
	assert( querySpecs[ 2 ].root == 'assets',
		'second query should be the sibling-lookup against assets, got '
				.. tostring( querySpecs[ 2 ].root ) )
	assert( querySpecs[ 2 ].filter.type == 'cond_in',
		'sibling-lookup filter should be cond_in over collected keys' )

end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzPathFilterTraceTest', WFDslOzPathFilterTraceTest )
