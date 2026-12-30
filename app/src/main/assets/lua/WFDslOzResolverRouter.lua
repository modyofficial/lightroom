--[[----------------------------------------------------------------------------

WFDslOzResolverRouter.lua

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


-- Resolver router: dispatches DSL specs to per-root handlers by
-- spec.root. The router itself satisfies the resolver contract (query /
-- put / del), so the evaluator doesn't know whether it's talking to a
-- single resolver or a router fan-out.
--
-- Use:
--
--     local router = WFDslOzResolverRouter.newWithCore( wfCatalog, opts )
--     -- ^ pre-registers the WF-backed core resolver for albums, assets,
--     --   albumAssets, and versions
--
--     router:register( 'services', myServicesHandler )
--     router:register( 'ml',       myMlHandler )
--
--     WFDslOz.run( script, router, opts )
--
-- A handler is anything that conforms to the resolver contract:
--
--     handler:query( spec )          -> Observable<value>
--     handler:put  ( spec, body )    -> Observable<value>
--     handler:del  ( spec )          -> Observable<value>
--
-- Tagged-root handlers are NOT required to ground in WF's catalog; they
-- can hit external services, ML pipelines, in-memory caches, anything.
-- spec.sigil ('!' or '?') is delivered as-is so handlers can implement
-- force-fetch / cache-only semantics on their own terms. spec.navs and
-- spec.filter still apply, but their interpretation is the handler's
-- responsibility.


local Rx = require 'Rx'

local WFDslOzWFResolver = require 'WFDslOzWFResolver'

local Observable = Rx.Observable


local WFDslOzResolverRouter = {}


--============================================================================--

local Router = {}
Router.__index = Router

--------------------------------------------------------------------------------

-- Construct an empty router.
--
--   opts.approvalCallback - optional function(spec, body) called before
--                           every put/del across ALL handlers. Should
--                           return either:
--                             * a Lua boolean (true = approve, false =
--                               deny - the operation throws); or
--                             * an Observable<bool> for async approvals
--                               (e.g. a confirmation dialog).
--                           If not set, all writes are auto-approved.
--                           The callback fires AFTER spec freezing but
--                           BEFORE the handler runs, so it sees the same
--                           shape the handler will. body is nil for del.
--
-- Use newWithCore() for the typical "WF core + tagged roots" wiring.
function WFDslOzResolverRouter.new( opts )
	opts = opts or {}
	return setmetatable( {
		_handlers = {},
		_approvalCallback = opts.approvalCallback,
	}, Router )
end

--------------------------------------------------------------------------------

-- Construct a router with the WF-backed core resolver pre-registered
-- for albums, assets, albumAssets, and versions. Returns ( router,
-- coreResolver ) so the caller can both register tagged roots AND
-- access the core resolver directly (e.g. for tests).
--
-- Opts are forwarded to WFDslOzWFResolver.new (quiesceForReads,
-- allowDocScan, trashApi/trashOpts, the API seams, etc. - see
-- WFDslOzWFResolver for the full list). approvalCallback is consumed
-- by the router itself.
function WFDslOzResolverRouter.newWithCore( wfCatalog, opts )
	local core = WFDslOzWFResolver.new( wfCatalog, opts )
	local router = WFDslOzResolverRouter.new( opts )
	router:register( 'albums', core )
	router:register( 'assets', core )
	router:register( 'albumAssets', core )
	router:register( 'versions', core )
	router:register( 'stacks', core )
	return router, core
end

--------------------------------------------------------------------------------

-- Register a handler for a root namespace. Replaces any existing
-- handler for that name.
function Router:register( name, handler )
	assert( type( name ) == 'string',
		'Router:register: name must be a string' )
	assert( type( handler ) == 'table',
		'Router:register: handler must be a table' )
	-- A handler must implement the resolver contract; we don't strictly
	-- check 'put' / 'del' at registration time (some handlers are
	-- read-only and will throw on those if invoked) but query MUST
	-- exist - the evaluator always calls it for query_expr.
	assert( type( handler.query ) == 'function',
		'Router:register: handler must implement :query' )
	self._handlers[ name ] = handler
end

--------------------------------------------------------------------------------

-- Returns the registered handler for a root, or nil if unregistered.
-- Exposed primarily for tests that want to assert on registration.
function Router:getHandler( name )
	return self._handlers[ name ]
end


--============================================================================--
-- Resolver contract (query / put / del). Each method looks up the
-- handler for spec.root and forwards. Unknown roots produce a clear
-- error through the Observable channel - so a typo in 'services' (or a
-- forgotten registration) surfaces as a clean script error rather than
-- silent missing data.
--============================================================================--


local function unknownRoot( verb, root )
	return Observable.throw( string.format(
		"WFDslOzResolverRouter: no %s handler registered for root '%s'."
				.. " Use router:register('%s', handler).",
		verb, tostring( root ), tostring( root ) ) )
end

--------------------------------------------------------------------------------

function Router:query( spec )
	local h = self._handlers[ spec.root ]
	if h == nil then return unknownRoot( 'query', spec.root ) end
	return h:query( spec )
end

--------------------------------------------------------------------------------

-- Run the approval callback (if any) and gate the inner work behind
-- its boolean return. The callback may return either a Lua bool or an
-- Observable<bool>; both are normalised here. Denial throws with a
-- clear message that includes the verb + root for diagnostic value.
local function gateApproval( router, verb, spec, body, doInner )
	local cb = router._approvalCallback
	if cb == nil then return doInner() end
	local raw = cb( spec, body )
	local approved
	if type( raw ) == 'table' and type( raw.subscribe ) == 'function' then
		approved = raw  -- already an Observable
	else
		approved = Observable.just( raw )
	end
	return approved:flatMap( function( ok )
		if ok then return doInner() end
		return Observable.throw( string.format(
			"WFDslOzResolverRouter: %s on root '%s' was denied by the"
					.. " approval callback.", verb, tostring( spec.root ) ) )
	end )
end

--------------------------------------------------------------------------------

function Router:put( spec, body )
	local h = self._handlers[ spec.root ]
	if h == nil then return unknownRoot( 'put', spec.root ) end
	if type( h.put ) ~= 'function' then
		return Observable.throw( string.format(
			"WFDslOzResolverRouter: handler for root '%s' is read-only"
					.. " (no :put method).", spec.root ) )
	end
	return gateApproval( self, 'put', spec, body, function()
		return h:put( spec, body )
	end )
end

--------------------------------------------------------------------------------

function Router:del( spec )
	local h = self._handlers[ spec.root ]
	if h == nil then return unknownRoot( 'del', spec.root ) end
	if type( h.del ) ~= 'function' then
		return Observable.throw( string.format(
			"WFDslOzResolverRouter: handler for root '%s' is read-only"
					.. " (no :del method).", spec.root ) )
	end
	return gateApproval( self, 'del', spec, nil, function()
		return h:del( spec )
	end )
end


--============================================================================--

return WFDslOzResolverRouter
