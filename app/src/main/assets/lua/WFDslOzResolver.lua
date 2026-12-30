--[[----------------------------------------------------------------------------

WFDslOzResolver.lua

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


-- Resolver contract for DslOzQL.
--
-- The evaluator never talks to WF (or any backend) directly. It produces a
-- 'frozen' query spec and hands it to a resolver, which returns an Observable
-- of the result. This lets us plug in:
--
--   * WFDslOzWFResolver - the WF-backed resolver that translates to
--     WFCatSearchQuery + indexStore:query() + docStore:docValue().
--   * MockResolver (below) - a test double that records calls and returns
--     fixture data.
--   * future tagged-root handlers (phase 3) - resolvers that front a
--     different namespace (services.*, ml.*, etc.).
--
-- === Frozen query spec ===
--
-- A frozen query spec is a plain Lua table:
--
--     {
--         sigil = '!' | '?' | nil,      -- cache sigil from the source
--         root = 'albums',              -- the table root identifier
--         filter = <frozen cond ast> | nil,
--         navs = { { name = 'assets', filter = <frozen cond ast> | nil },
--                  ... },
--         projection = <proj ast> | nil,
--         forceQuiesce = bool,           -- query-only: read-your-writes
--                                        -- flag set by the evaluator when
--                                        -- the script has already done a
--                                        -- write. Resolvers OR this with
--                                        -- their configured default.
--         loc = { line = n, col = n },  -- source location for errors
--     }
--
-- 'Frozen' means every value_reg node in the original condition/projection
-- has been replaced with a concrete value node (value_string, value_number,
-- value_array, etc.) by the evaluator. Resolvers therefore do not need the
-- register file.
--
-- === Contract ===
--
-- A resolver is any Lua table satisfying these methods:
--
--     resolver:query( frozenSpec ) -> Observable<resultValue>
--
--         Executes a read. resultValue may be a scalar, an array of records,
--         or nil - depending on the projection. Errors are delivered via
--         the Observable's error channel.
--
--     resolver:put( frozenSpec, body ) -> Observable<resultValue>
--         [Phase 2 - not used in phase 1.]
--
--     resolver:del( frozenSpec ) -> Observable<nil>
--         [Phase 2 - not used in phase 1.]
--
-- Resolvers MUST return an Observable for every call (never a raw value), so
-- that chaining inside the evaluator is uniform. For synchronous in-memory
-- results, wrap in Observable.just.


local Rx = require 'Rx'

local Observable = Rx.Observable


local WFDslOzResolver = {}


--============================================================================--
-- MockResolver
--
-- A minimal resolver for tests. Records every incoming call into
-- self.calls and dispatches to user-supplied handlers. If no handler is
-- registered for a given verb, the mock returns Observable.just(nil).
--
-- Usage:
--
--     local mock = MockResolver.new{
--         onQuery = function( spec ) return someResultValue end
--     }
--
-- The handler may return:
--   * a plain value - wrapped in Observable.just
--   * an Observable - returned as-is
--
-- After a test, inspect mock.calls for the sequence of { verb, spec, body }.
--============================================================================--


local MockResolver = {}
MockResolver.__index = MockResolver

--------------------------------------------------------------------------------

function MockResolver.new( handlers )
	return setmetatable( {
		calls = {},
		_handlers = handlers or {},
	}, MockResolver )
end

--------------------------------------------------------------------------------

local function deliver( result )
	-- If the handler already returned an Observable, pass through. Else
	-- wrap in Observable.just. We detect Observables by presence of the
	-- :subscribe method.
	if type( result ) == 'table' and type( result.subscribe ) == 'function' then
		return result
	end
	return Observable.just( result )
end

--------------------------------------------------------------------------------

function MockResolver:query( spec )
	self.calls[ #self.calls + 1 ] = { verb = 'query', spec = spec }
	local h = self._handlers.onQuery
	if h == nil then return Observable.just( nil ) end
	return deliver( h( spec ) )
end

--------------------------------------------------------------------------------

function MockResolver:put( spec, body )
	self.calls[ #self.calls + 1 ] = { verb = 'put', spec = spec, body = body }
	local h = self._handlers.onPut
	if h == nil then
		return Observable.throw( 'MockResolver: put not supported' )
	end
	return deliver( h( spec, body ) )
end

--------------------------------------------------------------------------------

function MockResolver:del( spec )
	self.calls[ #self.calls + 1 ] = { verb = 'del', spec = spec }
	local h = self._handlers.onDel
	if h == nil then
		return Observable.throw( 'MockResolver: del not supported' )
	end
	return deliver( h( spec ) )
end


WFDslOzResolver.MockResolver = MockResolver


--============================================================================--

return WFDslOzResolver
