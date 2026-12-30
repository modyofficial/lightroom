--[[----------------------------------------------------------------------------

WFDslOzRuntime.lua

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


-- Independent DSLOz script execution container.
--
-- The runtime is entirely unaffiliated with WF: it has no WF imports and
-- knows nothing about catalogs, index stores, or Oz. Capabilities (resolver,
-- scratch database, extension operators) are injected at construction time
-- by the caller. This makes the runtime usable in any context - WF-backed,
-- mock-backed, or otherwise - without coupling it to the WF module graph.
--
-- Construction:
--
--     local runtime = WFDslOzRuntime.new({
--         resolver  = myResolver,   -- required; satisfies resolver contract
--         dbFixture = myDb,         -- optional; { exec(_, sql, params) -> Obs }
--         operators = { ... },      -- optional; extension operators table
--         onClose   = function() end  -- optional; called by runtime:close()
--     })
--
-- Usage:
--
--     runtime:execute( scriptText )          -> Observable<Value>
--     runtime:execute( scriptText, execOpts) -> Observable<Value>
--     runtime:close()
--
-- execOpts override the runtime's construction-time values for that call
-- only. Keys: dbFixture, operators, trace, initialRegs (see WFDslOzEvaluator).
--
-- close() releases any resources owned by the caller-supplied onClose
-- callback (e.g. the WFSQLiteDatabase created by WFDslOzWFRuntime). It is
-- idempotent: calling it more than once is safe.


local WFDslOzPath = require 'WFDslOzPath'


local WFDslOzRuntime = {}


function WFDslOzRuntime.new( opts )
	assert( type( opts ) == 'table',
		'WFDslOzRuntime.new: opts table required' )
	assert( opts.resolver ~= nil,
		'WFDslOzRuntime.new: opts.resolver required' )

	local closed = false

	local obj = {
		_resolver  = opts.resolver,
		_dbFixture = opts.dbFixture,
		_operators = opts.operators,
		_mlBridge  = opts.mlBridge,
		_scoreBridge = opts.scoreBridge,
		_onClose   = opts.onClose,
		-- Write-sandbox album id for the `sandboxuuid` literal. Either a static
		-- id (opts.sandboxAlbumId) or a provider function() -> Observable<id|nil>
		-- (opts.sandboxAlbumIdProvider), resolved once on first execute and then
		-- memoized. Absent on runtimes with no sandbox (sandboxuuid then errors).
		-- Precedence when BOTH are supplied: the static id wins and the provider
		-- is never called (_sandboxResolved starts true; see
		-- rxTestStaticSandboxAlbumIdSkipsProvider).
		_sandboxAlbumId = opts.sandboxAlbumId,
		_sandboxAlbumIdProvider = opts.sandboxAlbumIdProvider,
		_sandboxResolved = opts.sandboxAlbumId ~= nil,
	}

	function obj:execute( scriptText, execOpts )
		local function runWith( sandboxAlbumId )
			local runOpts = {
				dbFixture = self._dbFixture,
				operators = self._operators,
				mlBridge  = self._mlBridge,
				scoreBridge = self._scoreBridge,
				sandboxAlbumId = sandboxAlbumId,
			}
			if execOpts then
				for k, v in pairs( execOpts ) do runOpts[ k ] = v end
			end
			return WFDslOzPath.run( scriptText, self._resolver, runOpts )
		end

		-- The sandbox lookup is an index-store album query (quiescing), so it
		-- must NOT run for scripts that don't use the `sandboxuuid` literal --
		-- otherwise every read-only script pays for a query it never needs, and
		-- on nb (a fresh runtime per request) the per-runtime memoization below
		-- can't amortise it. `sandboxuuid` is a keyword, so it can't be used
		-- without the word appearing in the source; a false positive (the word
		-- inside a string / sql) just does one harmless extra lookup, a false
		-- negative is impossible. Once resolved it is memoized for the runtime.
		local needsSandbox = not self._sandboxResolved
			and self._sandboxAlbumIdProvider ~= nil
			and string.find( scriptText, 'sandboxuuid', 1, true ) ~= nil

		if not needsSandbox then
			return runWith( self._sandboxAlbumId )
		end
		-- First sandbox-using script: resolve the id via the provider and run.
		-- Only memoize a NON-nil result -- a nil means the sandbox doesn't
		-- exist yet (e.g. a fixture that creates it mid-run), and permanently
		-- caching that would strand the runtime raising "sandboxuuid is
		-- unavailable" for its whole lifetime even after the folder appears.
		return self._sandboxAlbumIdProvider():flatMap( function( id )
			if id ~= nil then
				self._sandboxAlbumId = id
				self._sandboxResolved = true
			end
			return runWith( id )
		end )
	end

	function obj:close()
		if closed then return end
		closed = true
		if self._onClose then self._onClose() end
	end

	return obj
end


--============================================================================--

return WFDslOzRuntime
