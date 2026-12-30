--[[----------------------------------------------------------------------------

WFDslOzRuntimeTest.lua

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


-- Unit tests for WFDslOzRuntime, the WF-free script-execution container.
-- Exercises construction validation, execOpts overrides, close() semantics,
-- and the sandboxAlbumIdProvider gating/memoization (including the
-- non-nil-only memoization fix: a provider that hasn't found the sandbox
-- folder yet must be retried on the next sandboxuuid-using call, not stuck
-- forever raising "sandboxuuid is unavailable").


local WFRxTestCase = require 'WFRxTestCase'

local WFDslOzRuntime  = require 'WFDslOzRuntime'
local WFDslOzResolver = require 'WFDslOzResolver'
local Rx              = require 'Rx'

local MockResolver = WFDslOzResolver.MockResolver
local Observable    = Rx.Observable


--============================================================================--

local WFDslOzRuntimeTest = {}


--------------------------------------------------------------------------------

-- Helper: subscribe synchronously and return { value, errMsg, completed }.
-- The runtime's observables are synchronous when fed from a MockResolver
-- returning Observable.just / plain values, same as WFDslOzEvaluatorTest.
local function runSync( obs )
	local got, errMsg, done
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end,
		function() done = true end )
	return got, errMsg, done
end


--============================================================================--
-- Construction
--============================================================================--


function WFDslOzRuntimeTest.rxTestNewRequiresResolver()
	local ok, err = pcall( WFDslOzRuntime.new, {} )
	assert( not ok )
	assert( string.find( tostring( err ), 'opts.resolver required', 1, true ) )
end

--------------------------------------------------------------------------------

function WFDslOzRuntimeTest.rxTestExecuteReturnsScriptResult()
	local runtime = WFDslOzRuntime.new{ resolver = MockResolver.new() }
	local value, err, done = runSync( runtime:execute( '"hello"' ) )
	assert( err == nil, 'unexpected error: ' .. tostring( err ) )
	assert( done )
	assert( value == 'hello' )
	runtime:close()
end


--============================================================================--
-- execOpts overrides
--============================================================================--


function WFDslOzRuntimeTest.rxTestExecuteOptsOverrideConstructionTimeDbFixture()
	-- A construction-time dbFixture that always errors; a per-call execOpts
	-- dbFixture that succeeds. The override must win for that call.
	local erroringFixture = {
		exec = function() return Observable.throw( 'construction-time fixture used' ) end,
	}
	local overrideFixture = {
		exec = function() return Observable.just( { kind = 'rows', rows = {} } ) end,
	}
	local runtime = WFDslOzRuntime.new{
		resolver  = MockResolver.new(),
		dbFixture = erroringFixture,
	}

	local _, err = runSync( runtime:execute(
		'sql`SELECT 1`', { dbFixture = overrideFixture } ) )
	assert( err == nil,
		'expected the execOpts dbFixture override to win, got: ' .. tostring( err ) )

	runtime:close()
end


--============================================================================--
-- close()
--============================================================================--


function WFDslOzRuntimeTest.rxTestCloseCallsOnCloseOnceAndIsIdempotent()
	local closeCount = 0
	local runtime = WFDslOzRuntime.new{
		resolver = MockResolver.new(),
		onClose  = function() closeCount = closeCount + 1 end,
	}

	runtime:close()
	runtime:close()

	assert( closeCount == 1,
		'expected onClose to run exactly once, ran ' .. tostring( closeCount ) )
end


--============================================================================--
-- Sandbox provider gating: the provider must not run for scripts that never
-- mention `sandboxuuid` (an index-store query every read-only script would
-- otherwise pay for).
--============================================================================--


function WFDslOzRuntimeTest.rxTestSandboxProviderNotInvokedForScriptWithoutSandboxuuid()
	local providerCalls = 0
	local runtime = WFDslOzRuntime.new{
		resolver = MockResolver.new(),
		sandboxAlbumIdProvider = function()
			providerCalls = providerCalls + 1
			return Observable.just( 'album-1' )
		end,
	}

	local value, err = runSync( runtime:execute( '"hello"' ) )
	assert( err == nil, 'unexpected error: ' .. tostring( err ) )
	assert( value == 'hello' )
	assert( providerCalls == 0,
		'sandbox provider must not run for a script without `sandboxuuid`' )

	runtime:close()
end


--============================================================================--
-- Sandbox provider resolution + memoization.
--============================================================================--


function WFDslOzRuntimeTest.rxTestSandboxProviderInvokedOnceAndMemoizedAcrossCalls()
	local providerCalls = 0
	local runtime = WFDslOzRuntime.new{
		resolver = MockResolver.new(),
		sandboxAlbumIdProvider = function()
			providerCalls = providerCalls + 1
			return Observable.just( 'album-1' )
		end,
	}

	local first = runSync( runtime:execute( 'sandboxuuid' ) )
	assert( first == 'album-1', 'expected album-1, got: ' .. tostring( first ) )
	assert( providerCalls == 1 )

	local second = runSync( runtime:execute( 'sandboxuuid' ) )
	assert( second == 'album-1' )
	assert( providerCalls == 1,
		'expected the resolved id to be memoized (no second provider call), '
				.. 'got ' .. tostring( providerCalls ) .. ' calls' )

	runtime:close()
end

--------------------------------------------------------------------------------

function WFDslOzRuntimeTest.rxTestSandboxNilProviderResultNotMemoizedRetriesNextCall()
	-- Regression: a nil provider result (sandbox folder not created yet, e.g.
	-- a fixture whose setup finishes after the runtime's first sandboxuuid
	-- script) must NOT be memoized permanently. The next sandboxuuid-using
	-- call must retry the provider rather than being stuck forever raising
	-- "sandboxuuid is unavailable".
	local providerCalls = 0
	local nextResult = nil
	local runtime = WFDslOzRuntime.new{
		resolver = MockResolver.new(),
		sandboxAlbumIdProvider = function()
			providerCalls = providerCalls + 1
			return Observable.just( nextResult )
		end,
	}

	local _, firstErr = runSync( runtime:execute( 'sandboxuuid' ) )
	assert( firstErr ~= nil, 'expected an error while the sandbox is unresolved' )
	assert( string.find( tostring( firstErr ), 'sandboxuuid is unavailable', 1, true ) )
	assert( providerCalls == 1 )

	-- The sandbox folder now exists.
	nextResult = 'album-1'
	local second, secondErr = runSync( runtime:execute( 'sandboxuuid' ) )
	assert( secondErr == nil, 'unexpected error: ' .. tostring( secondErr ) )
	assert( second == 'album-1' )
	assert( providerCalls == 2,
		'expected the provider to be retried after a nil result, got '
				.. tostring( providerCalls ) .. ' calls' )

	runtime:close()
end

--------------------------------------------------------------------------------

function WFDslOzRuntimeTest.rxTestStaticSandboxAlbumIdSkipsProvider()
	local providerCalls = 0
	local runtime = WFDslOzRuntime.new{
		resolver = MockResolver.new(),
		sandboxAlbumId = 'static-album',
		sandboxAlbumIdProvider = function()
			providerCalls = providerCalls + 1
			return Observable.just( 'from-provider' )
		end,
	}

	local value = runSync( runtime:execute( 'sandboxuuid' ) )
	assert( value == 'static-album', 'expected static-album, got: ' .. tostring( value ) )
	assert( providerCalls == 0,
		'a static opts.sandboxAlbumId must skip the provider entirely' )

	runtime:close()
end


--============================================================================--

return WFRxTestCase.wrapSuite( 'WFDslOzRuntimeTest', WFDslOzRuntimeTest )
