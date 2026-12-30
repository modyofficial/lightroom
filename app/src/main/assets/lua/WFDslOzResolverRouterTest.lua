--[[----------------------------------------------------------------------------

WFDslOzResolverRouterTest.lua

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


local Rx = require 'Rx'
local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzPath             = require 'WFDslOzPath'
local WFDslOzResolver         = require 'WFDslOzResolver'
local WFDslOzResolverRouter   = require 'WFDslOzResolverRouter'

local Observable = Rx.Observable
local MockResolver = WFDslOzResolver.MockResolver


--============================================================================--

local WFDslOzResolverRouterTest = {}


-- Synchronously subscribe and capture (value, error) so tests can
-- assert on either.
local function pull( obs )
	local got, errMsg, done
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	return got, errMsg, done
end

--------------------------------------------------------------------------------

-- Build a recording handler: every method call lands in 'calls'; query
-- / put / del each return Observable.just(returnValue).
local function makeHandler( returnValue )
	local calls = {}
	return {
		calls = calls,
		query = function( _, spec )
			calls[ #calls + 1 ] = { method = 'query', spec = spec }
			return Observable.just( returnValue )
		end,
		put = function( _, spec, body )
			calls[ #calls + 1 ] = { method = 'put', spec = spec, body = body }
			return Observable.just( returnValue )
		end,
		del = function( _, spec )
			calls[ #calls + 1 ] = { method = 'del', spec = spec }
			return Observable.just( nil )
		end,
	}
end


--============================================================================--
-- Routing
--============================================================================--


function WFDslOzResolverRouterTest.testQueryRoutesByRoot()
	local albumsHandler = makeHandler( { 'a1', 'a2' } )
	local servicesHandler = makeHandler( { 'svc-result' } )

	local router = WFDslOzResolverRouter.new()
	router:register( 'albums', albumsHandler )
	router:register( 'services', servicesHandler )

	-- Synthesise a frozen spec by hand (skip the parser for unit
	-- isolation).
	local albumsSpec = {
		verb = 'query', root = 'albums', filter = nil, navs = {},
		projection = nil, forceQuiesce = false, sigil = nil,
	}
	local servicesSpec = {
		verb = 'query', root = 'services', filter = nil, navs = {},
		projection = nil, forceQuiesce = false, sigil = '!',
	}

	pull( router:query( albumsSpec ) )
	pull( router:query( servicesSpec ) )

	assert( #albumsHandler.calls == 1 )
	assert( albumsHandler.calls[ 1 ].method == 'query' )
	assert( albumsHandler.calls[ 1 ].spec.root == 'albums' )

	assert( #servicesHandler.calls == 1 )
	assert( servicesHandler.calls[ 1 ].spec.sigil == '!',
		'sigil should pass through to the tagged-root handler' )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testPutAndDelRouteByRoot()
	local handler = makeHandler( { ok = true } )
	local router = WFDslOzResolverRouter.new()
	router:register( 'services', handler )

	local spec = { verb = 'put', root = 'services', filter = nil,
				   navs = {}, sigil = nil }

	pull( router:put( spec, { hello = 'world' } ) )
	pull( router:del( { verb = 'del', root = 'services' } ) )

	assert( #handler.calls == 2 )
	assert( handler.calls[ 1 ].method == 'put' )
	assert( handler.calls[ 1 ].body.hello == 'world' )
	assert( handler.calls[ 2 ].method == 'del' )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testUnknownRootErrorsCleanly()
	local router = WFDslOzResolverRouter.new()
	local _, errMsg = pull( router:query{
		verb = 'query', root = 'unknownRoot' } )
	assert( errMsg ~= nil )
	assert( string.find( tostring( errMsg ), 'unknownRoot' ),
		'expected error to mention the unknown root name; got: '
				.. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testReadOnlyHandlerRejectsPut()
	-- A handler that only implements query is read-only; put/del
	-- should error rather than silently no-op.
	local readonly = {
		query = function( _, _ ) return Observable.just( {} ) end,
	}
	local router = WFDslOzResolverRouter.new()
	router:register( 'reports', readonly )
	local _, errMsg = pull( router:put(
		{ verb = 'put', root = 'reports' }, {} ) )
	assert( errMsg ~= nil )
	assert( string.find( tostring( errMsg ), 'read-only', 1, true ),
		'expected read-only error; got: ' .. tostring( errMsg ) )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testRegisterReplacesPriorHandler()
	local first = makeHandler( 'first' )
	local second = makeHandler( 'second' )
	local router = WFDslOzResolverRouter.new()
	router:register( 'x', first )
	router:register( 'x', second )
	pull( router:query{ root = 'x' } )
	assert( #first.calls == 0,
		'registering a new handler should replace the prior one' )
	assert( #second.calls == 1 )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testGetHandlerExposesRegistration()
	local h = makeHandler( nil )
	local router = WFDslOzResolverRouter.new()
	router:register( 'foo', h )
	assert( router:getHandler( 'foo' ) == h )
	assert( router:getHandler( 'absent' ) == nil )
end


--============================================================================--
-- End-to-end through WFDslOzPath.run with a tagged root
--============================================================================--


function WFDslOzResolverRouterTest.rxTestRouterEndToEndDispatch()
	-- The router IS a resolver from the evaluator's POV. A script that
	-- references both 'albums' (handled by the mock) and 'services'
	-- (handled by a tagged-root mock) should fan out cleanly.
	local albumsResolver = MockResolver.new{
		onQuery = function() return { 'a1', 'a2' } end,
	}
	-- A plain trailing '.field' off an id-filtered root (no nav join) is
	-- relocated to a client-side `map` pipe (DSL V2 Milestone 4.4), so the
	-- handler receives a no-projection query and must return whole records
	-- for the map to project '.health' off of.
	local servicesHandler = makeHandler( { { health = 'svc-payload' } } )

	local router = WFDslOzResolverRouter.new()
	router:register( 'albums', albumsResolver )
	router:register( 'services', servicesHandler )

	local got, errMsg, done
	WFDslOzPath.run( [[
		catalog.albums
		services.health > $health
		$health
	]], router ):subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )

	assert( errMsg == nil, 'unexpected error: ' .. tostring( errMsg ) )
	assert( done )
	assert( type( got ) == 'table' )
	assert( got[ 1 ] == 'svc-payload',
		'final $1 should be the captured services result; got: '
				.. tostring( got[ 1 ] ) )
	-- Both handlers got exactly one query call.
	assert( #albumsResolver.calls == 1 )
	assert( #servicesHandler.calls == 1 )
end


--============================================================================--
-- Approval callback (phase 3c)
--============================================================================--


function WFDslOzResolverRouterTest.testApprovalTrueAllowsPut()
	local handler = makeHandler( { ok = true } )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function() return true end,
	}
	router:register( 'services', handler )
	pull( router:put( { verb = 'put', root = 'services' }, { x = 1 } ) )
	assert( #handler.calls == 1 )
	assert( handler.calls[ 1 ].method == 'put' )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testApprovalFalseDeniesPut()
	local handler = makeHandler( { ok = true } )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function() return false end,
	}
	router:register( 'services', handler )
	local _, errMsg = pull(
		router:put( { verb = 'put', root = 'services' }, {} ) )
	assert( errMsg ~= nil )
	assert( string.find( tostring( errMsg ), 'denied' ),
		'expected denial error; got: ' .. tostring( errMsg ) )
	-- Handler must NOT have run.
	assert( #handler.calls == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testApprovalAlsoGatesDel()
	local handler = makeHandler( nil )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function() return false end,
	}
	router:register( 'services', handler )
	local _, errMsg = pull(
		router:del( { verb = 'del', root = 'services' } ) )
	assert( errMsg ~= nil )
	assert( string.find( tostring( errMsg ), 'del' ) )
	assert( #handler.calls == 0 )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testApprovalDoesNotGateQuery()
	-- Reads bypass the approval callback - it's only for side effects.
	local handler = makeHandler( {} )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function() return false end,
	}
	router:register( 'services', handler )
	pull( router:query( { verb = 'query', root = 'services' } ) )
	assert( #handler.calls == 1,
		'query should not be gated by approval callback' )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testApprovalCallbackSeesSpecAndBody()
	local recordedSpec
	local recordedBody
	local handler = makeHandler( nil )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function( spec, body )
			recordedSpec = spec
			recordedBody = body
			return true
		end,
	}
	router:register( 'services', handler )
	local body = { destination = 'instagram' }
	pull( router:put(
		{ verb = 'put', root = 'services',
		  navs = { { name = 'share' }, { name = 'album' } },
		  sigil = '!' },
		body ) )
	assert( recordedSpec.root == 'services' )
	assert( recordedSpec.sigil == '!' )
	assert( recordedSpec.navs[ 1 ].name == 'share' )
	assert( recordedBody.destination == 'instagram' )
end

--------------------------------------------------------------------------------

function WFDslOzResolverRouterTest.testApprovalCallbackMayReturnObservable()
	-- Async approval (e.g. a confirmation dialog) returns
	-- Observable<bool>. The router awaits before forwarding.
	local handler = makeHandler( nil )
	local router = WFDslOzResolverRouter.new{
		approvalCallback = function() return Observable.just( true ) end,
	}
	router:register( 'services', handler )
	pull( router:put( { verb = 'put', root = 'services' }, {} ) )
	assert( #handler.calls == 1 )
end


--============================================================================--
-- Sigil pass-through (phase 3c)
--
-- ! and ? are parsed and carried in spec.sigil. The router doesn't
-- interpret them - tagged-root handlers receive the spec verbatim and
-- decide what they mean (force-fetch / cache-only). The core WF
-- resolver is a no-op for sigils.
--============================================================================--


function WFDslOzResolverRouterTest.testSigilFlowsToTaggedRootHandler()
	local handler = makeHandler( {} )
	local router = WFDslOzResolverRouter.new()
	router:register( 'services', handler )
	pull( router:query{ root = 'services', sigil = '!' } )
	pull( router:query{ root = 'services', sigil = '?' } )
	pull( router:query{ root = 'services' } )
	assert( handler.calls[ 1 ].spec.sigil == '!' )
	assert( handler.calls[ 2 ].spec.sigil == '?' )
	assert( handler.calls[ 3 ].spec.sigil == nil )
end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFDslOzResolverRouterTest', WFDslOzResolverRouterTest )
