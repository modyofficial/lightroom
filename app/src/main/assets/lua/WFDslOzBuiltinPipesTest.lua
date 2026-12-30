--[[----------------------------------------------------------------------------

WFDslOzBuiltinPipesTest.lua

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


-- Unit tests for the array/element built-in pipe operators (single, count,
-- deal, slice). Each operator is fetched from a default registry and its
-- execute function is called directly with a Lua value and, where needed, a
-- hand-built value-AST argument node (the shape the evaluator hands a pipe
-- after freezing). Covers scalar pass-through, single/empty/many errors, and
-- the negative-bound guards on slice and deal.


local WFRxTestCase        = require 'WFRxTestCase'
local WFDslOzBuiltinPipes = require 'WFDslOzBuiltinPipes'
local rapidjson           = require 'rapidjson'


--============================================================================--

local WFDslOzBuiltinPipesTest = {}


local function op( name )
	return WFDslOzBuiltinPipes.newDefaultRegistry():get( name )
end

local function num( v )
	return { type = 'value_number', value = v }
end

local function sliceArgs( offset, count )
	local entries = {}
	if offset ~= nil then
		entries[ #entries + 1 ] = { key = 'offset', value = num( offset ) }
	end
	if count ~= nil then
		entries[ #entries + 1 ] = { key = 'count', value = num( count ) }
	end
	return { type = 'value_object', entries = entries }
end


--============================================================================--
-- single
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestSinglePassesScalarThrough( rxTest )
	rxTest:expectEqual( 'x', op( 'single' ).execute( 'x' ) )
	rxTest:expectEqual( 7, op( 'single' ).execute( 7 ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSingleUnwrapsOneElement( rxTest )
	rxTest:expectEqual( 'only', op( 'single' ).execute( { 'only' } ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSingleErrorsOnEmpty( rxTest )
	rxTest:expectTrue( not pcall( op( 'single' ).execute, {} ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSingleErrorsOnMany( rxTest )
	rxTest:expectTrue( not pcall( op( 'single' ).execute, { 1, 2 } ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSingleErrorsOnNull( rxTest )
	rxTest:expectTrue( not pcall( op( 'single' ).execute, nil ) )
end


--============================================================================--
-- count
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestCountNullIsZero( rxTest )
	rxTest:expectEqual( 0, op( 'count' ).execute( nil ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestCountScalarIsOne( rxTest )
	rxTest:expectEqual( 1, op( 'count' ).execute( 'x' ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestCountArray( rxTest )
	rxTest:expectEqual( 3, op( 'count' ).execute( { 'a', 'b', 'c' } ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestCountEmptyIsZero( rxTest )
	rxTest:expectEqual( 0, op( 'count' ).execute( {} ) )
end


--============================================================================--
-- deal
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestDealZeroReturnsEmpty( rxTest )
	rxTest:expectEqual( 0, #op( 'deal' ).execute( { 'a', 'b', 'c' }, num( 0 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestDealNegativeErrors( rxTest )
	rxTest:expectTrue(
		not pcall( op( 'deal' ).execute, { 'a', 'b' }, num( -1 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestDealMoreThanLengthReturnsAll( rxTest )
	rxTest:expectEqual( 2, #op( 'deal' ).execute( { 'a', 'b' }, num( 5 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestDealWithinRange( rxTest )
	rxTest:expectEqual( 2,
		#op( 'deal' ).execute( { 'a', 'b', 'c', 'd' }, num( 2 ) ) )
end


--============================================================================--
-- slice
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestSliceBasic( rxTest )
	local out = op( 'slice' ).execute(
		{ 'a', 'b', 'c', 'd' }, sliceArgs( 1, 2 ) )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 'b', out[ 1 ] )
	rxTest:expectEqual( 'c', out[ 2 ] )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSliceClampsOverflow( rxTest )
	local out = op( 'slice' ).execute( { 'a', 'b' }, sliceArgs( 1, 10 ) )
	rxTest:expectEqual( 1, #out )
	rxTest:expectEqual( 'b', out[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSliceNegativeOffsetErrors( rxTest )
	rxTest:expectTrue(
		not pcall( op( 'slice' ).execute, { 'a' }, sliceArgs( -1, 1 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSliceNegativeCountErrors( rxTest )
	rxTest:expectTrue(
		not pcall( op( 'slice' ).execute, { 'a' }, sliceArgs( 0, -1 ) ) )
end


--============================================================================--
-- single / filter / deal / slice over a single record (object-scalar) and
-- null inputs (patch #7).
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestSinglePassesObjectScalarThrough( rxTest )
	-- A single record (a dict with no positional [1]) is a scalar for array
	-- ops: 'single { a: 1 }' returns the record unchanged, not "got 0".
	local out = op( 'single' ).execute( { a = 1 } )
	rxTest:expectEqual( 1, out.a )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterWrapsObjectScalarMatch( rxTest )
	-- 'filter <cond>' over a single record yields [record] when the predicate
	-- holds, not [].
	local cond = { type = 'cond_binop', field = { 'rating' }, op = '=',
		value = { type = 'value_number', value = 5 } }
	local out = op( 'filter' ).execute( { rating = 5 }, cond )
	rxTest:expectEqual( 1, #out )
	rxTest:expectEqual( 5, out[ 1 ].rating )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterWrapsObjectScalarNoMatch( rxTest )
	local cond = { type = 'cond_binop', field = { 'rating' }, op = '=',
		value = { type = 'value_number', value = 5 } }
	local out = op( 'filter' ).execute( { rating = 3 }, cond )
	rxTest:expectEqual( 0, #out )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterGenericExpressionComparison( rxTest )
	local cond = {
		type = 'cond_expr_binop',
		left = { type = 'value_element_pipe', path = { 'values' },
			pipes = { { name = 'count' } }, tail = {} },
		op = '=',
		right = { type = 'value_field', path = { 'n' } },
	}
	local out = op( 'filter' ).execute( {
		{ n = 2, values = { 1, 2 } },
		{ n = 3, values = { 1 } },
	}, cond )
	rxTest:expectEqual( 1, #out )
	rxTest:expectEqual( 2, out[ 1 ].n )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterGenericExpressionMembership( rxTest )
	local cond = {
		type = 'cond_expr_in',
		left = { type = 'value_element_pipe', path = { 'values' },
			pipes = { { name = 'count' } }, tail = {} },
		values = { type = 'value_array', items = {
			{ type = 'value_number', value = 1 },
			{ type = 'value_number', value = 3 },
		} },
	}
	local out = op( 'filter' ).execute( {
		{ values = { 1 } },
		{ values = { 1, 2 } },
		{ values = { 1, 2, 3 } },
	}, cond )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 1, #out[ 1 ].values )
	rxTest:expectEqual( 3, #out[ 2 ].values )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterGenericNullEquivalenceAndBoolean( rxTest )
	local absent = {
		type = 'cond_expr_binop',
		left = { type = 'value_field', path = { 'missing' } },
		op = '=',
		right = { type = 'value_null' },
	}
	local cond = {
		type = 'cond_or',
		left = absent,
		right = {
			type = 'cond_not',
			cond = { type = 'cond_expr_binop',
				left = { type = 'value_field', path = { 'n' } },
				op = '<', right = { type = 'value_number', value = 3 } },
		},
	}
	local out = op( 'filter' ).execute( {
		{ n = 1 },
		{ n = 2, missing = 'present' },
		{ n = 3, missing = 'present' },
	}, cond )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 1, out[ 1 ].n )
	rxTest:expectEqual( 3, out[ 2 ].n )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestFilterFieldEqualsExpressionNull( rxTest )
	-- A SQL/value expression resolving to JSON null must compare equal to both
	-- an absent field (Lua nil) and an explicit JSON-null field.
	local cond = { type = 'cond_binop', field = { 'meta', 'n' }, op = '=',
		value = { type = 'value_null' } }
	local out = op( 'filter' ).execute( {
		{ id = 'missing' },
		{ id = 'null', meta = { n = rapidjson.null } },
		{ id = 'value', meta = { n = 2 } },
	}, cond )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 'missing', out[ 1 ].id )
	rxTest:expectEqual( 'null', out[ 2 ].id )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestDealWrapsObjectScalar( rxTest )
	rxTest:expectEqual( 1, #op( 'deal' ).execute( { a = 1 }, num( 1 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestDealErrorsOnNull( rxTest )
	rxTest:expectTrue( not pcall( op( 'deal' ).execute, nil, num( 1 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSliceWrapsObjectScalar( rxTest )
	rxTest:expectEqual( 1,
		#op( 'slice' ).execute( { a = 1 }, sliceArgs( 0, 1 ) ) )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestSliceErrorsOnNull( rxTest )
	rxTest:expectTrue(
		not pcall( op( 'slice' ).execute, nil, sliceArgs( 0, 1 ) ) )
end


--============================================================================--
-- map projection: rank-polymorphic shape + missing-leaf slot (patch #2).
--============================================================================--


function WFDslOzBuiltinPipesTest.rxTestMapProjectionPreservesNestedShape( rxTest )
	-- 'map .x' over an array of arrays preserves the nesting (section 4.4).
	local body = { kind = 'element_path', path = { 'x' } }
	local input = { { { x = 1 }, { x = 2 } }, { { x = 3 } } }
	local out = op( 'map' ).execute( input, body )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 2, #out[ 1 ] )
	rxTest:expectEqual( 1, out[ 1 ][ 1 ] )
	rxTest:expectEqual( 2, out[ 1 ][ 2 ] )
	rxTest:expectEqual( 1, #out[ 2 ] )
	rxTest:expectEqual( 3, out[ 2 ][ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestMapProjectionKeepsMissingLeafSlot( rxTest )
	-- A missing leaf keeps its array slot as a json null sentinel (section
	-- 11.3), so the projected array length matches the input length.
	local body = { kind = 'element_path', path = { 'x' } }
	local out = op( 'map' ).execute( { { x = 1 }, { y = 2 } }, body )
	rxTest:expectEqual( 2, #out )
	rxTest:expectEqual( 1, out[ 1 ] )
	rxTest:expectEqual( rapidjson.null, out[ 2 ] )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestNestedMapRebindsCurrentElement( rxTest )
	local body = {
		kind = 'nested_map',
		source = { kind = 'element_path', path = { 'children' } },
		body = {
			kind = 'object_literal',
			entries = {
				{ key = 'n', body = { kind = 'element_path', path = { 'n' } } },
			},
		},
	}
	local out = op( 'map' ).execute( {
		{ children = { { n = 1 }, { n = 2 } } },
	}, body )
	rxTest:expectEqual( 1, #out )
	rxTest:expectEqual( 2, #out[ 1 ] )
	rxTest:expectEqual( 1, out[ 1 ][ 1 ].n )
	rxTest:expectEqual( 2, out[ 1 ][ 2 ].n )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestMapProjectsConstructedObject( rxTest )
	local body = {
		kind = 'body_projection',
		body = {
			kind = 'object_literal',
			entries = {
				{ key = 'outer', body = {
					kind = 'object_literal',
					entries = {
						{ key = 'value', body = {
							kind = 'element_path', path = { 'subtype' },
						} },
					},
				} },
			},
		},
		path = { 'outer', 'value' },
	}
	local out = op( 'map' ).execute( { { subtype = 'image' } }, body )
	rxTest:expectEqual( 1, #out )
	rxTest:expectEqual( 'image', out[ 1 ] )
end

--------------------------------------------------------------------------------

function WFDslOzBuiltinPipesTest.rxTestMaterializeValueArrayPreservesEmbeddedNull( rxTest )
	-- A null array element must survive as the rapidjson.null sentinel, not
	-- a bare Lua nil hole -- a hole makes ipairs/# over the result undefined,
	-- silently dropping every element after it (the same hazard
	-- rankDeref/rxTestMapProjectionKeepsMissingLeafSlot above already guards
	-- against for map projections).
	local node = {
		type = 'value_array',
		items = {
			{ type = 'value_string', value = 'a' },
			{ type = 'value_null' },
			{ type = 'value_string', value = 'b' },
		},
	}
	local out = WFDslOzBuiltinPipes.materializeValue( node )
	rxTest:expectEqual( 3, #out )
	rxTest:expectEqual( 'a', out[ 1 ] )
	rxTest:expectEqual( rapidjson.null, out[ 2 ] )
	rxTest:expectEqual( 'b', out[ 3 ] )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzBuiltinPipesTest', WFDslOzBuiltinPipesTest )
