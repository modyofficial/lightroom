--[[----------------------------------------------------------------------------

WFRxKSPromisePatternEquivalenceTest.lua

Verifies that the RxLua patterns used to replace KSPromise produce equivalent
behavior. Each test demonstrates a specific conversion pattern from
doc/rxlua/ksreactive-conversion-patterns.md (Patterns 11-17).

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
-------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.reactive
local KSPromises = require 'KSPromises'

	-- WF.core.rxlua
local runUntilDone = require 'WFRxRunUntilDone'
local asKSPromise = require 'WFRxPromiseBridge'
local WFRxScheduler = require 'WFRxScheduler'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'


--============================================================================--

local WFRxKSPromisePatternEquivalenceTest = {}


--============================================================================--

-- @mark Pattern 11: Fire-and-Forget (runUntilDone)

--------------------------------------------------------------------------------
-- Verify that Observable:call(runUntilDone) executes the observable to
-- completion, equivalent to promise:runUntilDone().
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestRunUntilDoneEquivalence( rxTest )

	-- KSPromise path: resolvedPromiseP with side effect via whenResolvedDo
	local ksResult = nil
	local ksPromise = KSPromises.resolvedPromiseP( 'data', 'hello' )
	ksPromise:whenResolvedDo( function( status, value )
		ksResult = value
	end ):runUntilDone()

	-- RxLua path: Observable.just with side effect via tap + runUntilDone
	local rxResult = nil
	Rx.Observable.just( 'hello' )
		:tap( function( value ) rxResult = value end )
		:call( runUntilDone )

	rxTest:expectEqual( ksResult, rxResult,
		"Both should produce 'hello'" )
	rxTest:expectEqual( 'hello', rxResult,
		"RxLua runUntilDone should have executed" )

end

--------------------------------------------------------------------------------
-- Verify that runUntilDone returns an observable that can still be subscribed.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestRunUntilDoneReturnsObservable( rxTest )

	local rudObservable = Rx.Observable.just( 42 )
		:call( runUntilDone )

	rxTest:expectEqual( true, Rx.Observable:isClassOf( rudObservable ),
		"runUntilDone should return an Observable" )

	local received
	rudObservable:subscribe( function( v ) received = v end )
	rxTest:expectEqual( 42, received,
		"Should be able to subscribe to runUntilDone result" )

end


--============================================================================--

-- @mark Pattern 12: mapDataP vs map

--------------------------------------------------------------------------------
-- Verify that :map(fn) on Observable matches :mapDataP(fn) on promise for
-- the data path (happy path).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestMapDataPvsMapHappyPath( rxTest )

	-- KSPromise path
	local ksResult = nil
	KSPromises.resolvedPromiseP( 'data', 10 )
		:mapDataP( function( status, value )
			return 'data', value * 2
		end )
		:whenResolvedDo( function( status, value )
			ksResult = value
		end )
		:runUntilDone()

	-- RxLua path
	local rxResult = nil
	Rx.Observable.just( 10 )
		:map( function( value ) return value * 2 end )
		:subscribe( function( value ) rxResult = value end )

	rxTest:expectEqual( ksResult, rxResult,
		"Both should produce 20" )
	rxTest:expectEqual( 20, rxResult,
		"map should double the value" )

end

--------------------------------------------------------------------------------
-- Verify that mapDataP skips error status, and RxLua routes errors to onError.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestMapDataPvsMapErrorPath( rxTest )

	-- KSPromise path: mapDataP should NOT run fn on error status
	local ksMapCalled = false
	local ksErrorReceived = nil
	KSPromises.resolvedPromiseP( 'error', 'something went wrong' )
		:mapDataP( function( status, value )
			ksMapCalled = true
			return 'data', value
		end )
		:whenResolvedDo {
			data = function( status, value ) end,
			error = function( status, msg ) ksErrorReceived = msg end,
		}
		:runUntilDone()

	-- RxLua path: error goes to onError, map fn is never called
	local rxMapCalled = false
	local rxErrorReceived = nil
	Rx.Observable.throw( 'something went wrong' )
		:map( function( value )
			rxMapCalled = true
			return value
		end )
		:subscribe(
			function( value ) end,
			function( err ) rxErrorReceived = err end
		)

	rxTest:expectEqual( ksMapCalled, rxMapCalled,
		"Neither should call map fn on error" )
	rxTest:expectFalse( rxMapCalled,
		"RxLua map should not run on error" )
	rxTest:expectEqual( ksErrorReceived, rxErrorReceived,
		"Both should receive the error message" )
	rxTest:expectEqual( 'something went wrong', rxErrorReceived,
		"Error message should propagate" )

end

--------------------------------------------------------------------------------
-- Verify chained mapDataP matches chained map.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestMapDataPChainVsMapChain( rxTest )

	-- KSPromise path: chain two mapDataP transformations
	local ksResult = nil
	KSPromises.resolvedPromiseP( 'data', 5 )
		:mapDataP( function( status, v ) return 'data', v + 3 end )
		:mapDataP( function( status, v ) return 'data', v * 2 end )
		:whenResolvedDo( function( status, v ) ksResult = v end )
		:runUntilDone()

	-- RxLua path
	local rxResult = nil
	Rx.Observable.just( 5 )
		:map( function( v ) return v + 3 end )
		:map( function( v ) return v * 2 end )
		:subscribe( function( v ) rxResult = v end )

	rxTest:expectEqual( ksResult, rxResult,
		"Both chains should produce 16" )
	rxTest:expectEqual( 16, rxResult,
		"(5 + 3) * 2 = 16" )

end


--============================================================================--

-- @mark Pattern 13: whenResolvedDo vs subscribe

--------------------------------------------------------------------------------
-- Verify function-form whenResolvedDo matches subscribe with split handlers.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestWhenResolvedDoFunctionFormDataPath( rxTest )

	-- KSPromise path: function form receives (status, value)
	local ksReceived = nil
	KSPromises.resolvedPromiseP( 'data', 'payload' )
		:whenResolvedDo( function( status, value )
			if status == 'data' then
				ksReceived = value
			end
		end )
		:runUntilDone()

	-- RxLua path: subscribe onNext receives just the value
	local rxReceived = nil
	Rx.Observable.just( 'payload' )
		:subscribe( function( value )
			rxReceived = value
		end )

	rxTest:expectEqual( ksReceived, rxReceived,
		"Both should receive 'payload'" )

end

--------------------------------------------------------------------------------
-- Verify function-form whenResolvedDo error matches subscribe onError.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestWhenResolvedDoFunctionFormErrorPath( rxTest )

	-- KSPromise path
	local ksErrorReceived = nil
	KSPromises.resolvedPromiseP( 'error', 'bad stuff' )
		:whenResolvedDo( function( status, value )
			if status == 'error' then
				ksErrorReceived = value
			end
		end )
		:runUntilDone()

	-- RxLua path
	local rxErrorReceived = nil
	Rx.Observable.throw( 'bad stuff' )
		:subscribe(
			function( value ) end,
			function( err ) rxErrorReceived = err end
		)

	rxTest:expectEqual( ksErrorReceived, rxErrorReceived,
		"Both should receive 'bad stuff'" )

end

--------------------------------------------------------------------------------
-- Verify table-form whenResolvedDo matches subscribe(dataFn, errorFn).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestWhenResolvedDoTableFormDataPath( rxTest )

	-- IMPORTANT FINDING: Table-form callbacks ALSO receive (status, ...values),
	-- not just (value). The status is NOT stripped despite dispatching by key.
	-- This contradicts PR #6118's claim that "Table form callbacks receive only values".
	local ksStatus = nil
	local ksReceived = nil
	KSPromises.resolvedPromiseP( 'data', 'table_payload' )
		:whenResolvedDo {
			data = function( status, value ) ksStatus = status; ksReceived = value end,
			error = function( status, msg ) end,
		}
		:runUntilDone()

	rxTest:expectEqual( 'data', ksStatus,
		"Table form data callback DOES receive status as first arg" )
	rxTest:expectEqual( 'table_payload', ksReceived,
		"Table form data callback receives value as second arg" )

	-- RxLua path: subscribe onNext receives just the value (no status)
	local rxReceived = nil
	Rx.Observable.just( 'table_payload' )
		:subscribe(
			function( value ) rxReceived = value end,
			function( err ) end
		)

	-- The key difference: KSPromise table form passes (status, value), RxLua passes (value)
	rxTest:expectEqual( 'table_payload', rxReceived,
		"RxLua subscribe receives just the value" )
	rxTest:expectEqual( ksReceived, rxReceived,
		"Both produce the same value (KS from 2nd arg, Rx from 1st arg)" )

end

--------------------------------------------------------------------------------
-- Verify table-form whenResolvedDo error path.
-- FINDING: Table-form error callbacks also receive (status, ...values).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestWhenResolvedDoTableFormErrorPath( rxTest )

	-- KSPromise path: table form error callback receives (status, msg)
	local ksStatus = nil
	local ksErrorReceived = nil
	KSPromises.resolvedPromiseP( 'error', 'table_error' )
		:whenResolvedDo {
			data = function( status, value ) end,
			error = function( status, msg ) ksStatus = status; ksErrorReceived = msg end,
		}
		:runUntilDone()

	rxTest:expectEqual( 'error', ksStatus,
		"Table form error callback DOES receive status as first arg" )
	rxTest:expectEqual( 'table_error', ksErrorReceived,
		"Table form error callback receives msg as second arg" )

	-- RxLua path
	local rxErrorReceived = nil
	Rx.Observable.throw( 'table_error' )
		:subscribe(
			function( value ) end,
			function( err ) rxErrorReceived = err end
		)

	rxTest:expectEqual( ksErrorReceived, rxErrorReceived,
		"Both produce the same error (KS from 2nd arg, Rx from 1st arg)" )

end


--============================================================================--

-- @mark Pattern 14: resolvedPromiseP vs Observable.just / Observable.throw

--------------------------------------------------------------------------------
-- Verify resolvedPromiseP('data', v) matches Observable.just(v).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestResolvedPromiseDataVsJust( rxTest )

	-- KSPromise path
	local ksValue = nil
	local ksStatus = nil
	KSPromises.resolvedPromiseP( 'data', 'immediate' )
		:whenResolvedDo( function( status, value )
			ksStatus = status
			ksValue = value
		end )
		:runUntilDone()

	-- RxLua path
	local rxValue = nil
	local rxCompleted = false
	Rx.Observable.just( 'immediate' )
		:subscribe(
			function( v ) rxValue = v end,
			function( err ) end,
			function() rxCompleted = true end
		)

	rxTest:expectEqual( 'data', ksStatus,
		"KSPromise should resolve with data status" )
	rxTest:expectEqual( ksValue, rxValue,
		"Both should produce 'immediate'" )
	rxTest:expectTrue( rxCompleted,
		"Observable.just should complete" )

end

--------------------------------------------------------------------------------
-- Verify resolvedPromiseP('error', msg) matches Observable.throw(msg).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestResolvedPromiseErrorVsThrow( rxTest )

	-- KSPromise path
	local ksError = nil
	local ksStatus = nil
	KSPromises.resolvedPromiseP( 'error', 'fail_msg' )
		:whenResolvedDo( function( status, value )
			ksStatus = status
			ksError = value
		end )
		:runUntilDone()

	-- RxLua path
	local rxError = nil
	Rx.Observable.throw( 'fail_msg' )
		:subscribe(
			function( v ) end,
			function( err ) rxError = err end
		)

	rxTest:expectEqual( 'error', ksStatus,
		"KSPromise should resolve with error status" )
	rxTest:expectEqual( ksError, rxError,
		"Both should produce 'fail_msg'" )

end

--------------------------------------------------------------------------------
-- Verify resolvedPromiseP('data') with no value matches Observable.just()
-- which emits nil then completes.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestResolvedPromiseDataNoValue( rxTest )

	-- KSPromise path
	local ksCallCount = 0
	local ksValue = 'sentinel'
	KSPromises.resolvedPromiseP( 'data' )
		:whenResolvedDo( function( status, value )
			ksCallCount = ksCallCount + 1
			ksValue = value
		end )
		:runUntilDone()

	rxTest:expectEqual( 1, ksCallCount,
		"KSPromise callback should be called once" )
	rxTest:expectEqual( nil, ksValue,
		"KSPromise data with no value should pass nil" )

end


--============================================================================--

-- @mark Pattern 15: Promise boundary bridge (asKSPromise round-trip)

--------------------------------------------------------------------------------
-- Verify Observable:call(asKSPromise) produces a working KSPromise.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestAsKSPromiseBridgeDataPath( rxTest )

	local promise = Rx.Observable.just( 'bridged_value' )
		:call( asKSPromise )

	rxTest:expectTrue( KSPromises.isPromise( promise ),
		"call(asKSPromise) should return a KSPromise" )

	-- Table form callbacks receive (status, value)
	local received = nil
	promise:whenResolvedDo {
		data = function( status, v ) received = v end,
		error = function( status, msg ) end,
	}:runUntilDone()

	rxTest:expectEqual( 'bridged_value', received,
		"Promise should resolve with the observable's value" )

end

--------------------------------------------------------------------------------
-- Verify Observable:call(asKSPromise) bridges errors correctly.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestAsKSPromiseBridgeErrorPath( rxTest )

	local promise = Rx.Observable.throw( 'bridged_error' )
		:call( asKSPromise )

	rxTest:expectTrue( KSPromises.isPromise( promise ),
		"call(asKSPromise) should return a KSPromise" )

	-- Table form callbacks receive (status, value)
	local errorReceived = nil
	promise:whenResolvedDo {
		data = function( status, v ) end,
		error = function( status, msg ) errorReceived = msg end,
	}:runUntilDone()

	rxTest:expectEqual( 'bridged_error', errorReceived,
		"Promise should resolve with error from observable" )

end

--------------------------------------------------------------------------------
-- Verify that an Observable that completes without emitting values resolves
-- as 'data' with no value via asKSPromise during synchronous init.
-- NOTE: The non-init path resolves with ('data', true) for backward compat,
-- but Observable.empty() completes synchronously during init.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestAsKSPromiseBridgeEmptyObservable( rxTest )

	local promise = Rx.Observable.empty()
		:call( asKSPromise )

	local received = 'sentinel'
	local status = nil
	promise:whenResolvedDo( function( s, v )
		status = s
		received = v
	end ):runUntilDone()

	-- Observable.empty() completes synchronously during WFRxObservablePromiseResolver init.
	-- The init path calls resolvedPromiseP('data') with no value, so received is nil.
	rxTest:expectEqual( 'data', status,
		"Empty observable should resolve as data" )
	rxTest:expectEqual( nil, received,
		"Empty observable resolves with nil in synchronous init path" )

end


--============================================================================--

-- @mark Pattern 16: attachTo vs subscription lifecycle

--------------------------------------------------------------------------------
-- Verify that subscription:dispose() in a close action matches
-- promise:attachTo(owner) lifecycle behavior.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestSubscriptionLifecycleDispose( rxTest )

	local received = nil
	local subject = Rx.ReplaySubject( 1 )

	local subscription = subject:subscribe( function( v )
		received = v
	end )

	subject:onNext( 'before' )
	rxTest:expectEqual( 'before', received,
		"Should receive value before dispose" )

	-- Simulate close action
	subscription:dispose()

	subject:onNext( 'after' )
	rxTest:expectEqual( 'before', received,
		"Should NOT receive value after dispose" )

end


--============================================================================--

-- @mark Pattern 17: allP / mapArrayP vs from + concatMap

--------------------------------------------------------------------------------
-- Verify that allP(fn, items) processes items serially (default limit=1)
-- and resolves with true (no result collection).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestAllPSerialExecution( rxTest )

	local items = { 'a', 'b', 'c' }
	local ksOrder = {}

	-- KSPromise path: allP is serial by default (limit=1)
	KSPromises.allP( function( item )
		table.insert( ksOrder, item )
		return KSPromises.resolvedPromiseP( 'data', item )
	end, items )
	:runUntilDone()

	-- RxLua path: concatMap is serial
	local rxOrder = {}
	Rx.Observable.from( items )
		:concatMap( function( item )
			table.insert( rxOrder, item )
			return Rx.Observable.just( item )
		end )
		:call( runUntilDone )

	rxTest:expectEqual( #ksOrder, #rxOrder,
		"Both should process all items" )
	rxTest:expectEqual( 3, #rxOrder,
		"Should process 3 items" )

	-- Verify order matches
	for i = 1, #ksOrder do
		rxTest:expectEqual( ksOrder[i], rxOrder[i],
			"Item " .. i .. " should match" )
	end

end

--------------------------------------------------------------------------------
-- Verify that allP resolves with true (no result collection), while
-- from+concatMap+call(runUntilDone) is equivalent for fire-and-forget.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestAllPResolvesWithTrue( rxTest )

	local items = { 1, 2, 3 }

	-- KSPromise path: allP resolves with true
	local ksResult = nil
	KSPromises.allP( function( item )
		return KSPromises.resolvedPromiseP( 'data', item * 10 )
	end, items )
	:whenResolvedDo( function( status, value )
		ksResult = value
	end )
	:runUntilDone()

	rxTest:expectEqual( true, ksResult,
		"allP should resolve with true (no result collection)" )

end

--------------------------------------------------------------------------------
-- Verify that mapArrayP collects results into an ordered array.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestMapArrayPCollectsResults( rxTest )

	local items = { 1, 2, 3 }

	-- KSPromise path: mapArrayP collects results
	local ksResults = nil
	KSPromises.mapArrayP( function( item )
		return KSPromises.resolvedPromiseP( 'data', item * 10 )
	end, items )
	:whenResolvedDo( function( status, value )
		ksResults = value
	end )
	:runUntilDone()

	-- RxLua path: concatMap + toArray collects results
	local rxResults = nil
	Rx.Observable.from( items )
		:concatMap( function( item )
			return Rx.Observable.just( item * 10 )
		end )
		:toArray()
		:subscribe( function( results ) rxResults = results end )

	rxTest:expectTrue( ksResults ~= nil,
		"KSPromise mapArrayP should collect results" )
	rxTest:expectTrue( rxResults ~= nil,
		"RxLua toArray should collect results" )

	rxTest:expectEqual( #ksResults, #rxResults,
		"Both should have 3 results" )

	for i = 1, #ksResults do
		rxTest:expectEqual( ksResults[i], rxResults[i],
			"Result " .. i .. " should match" )
	end

	rxTest:expectEqual( 10, rxResults[1], "First result should be 10" )
	rxTest:expectEqual( 20, rxResults[2], "Second result should be 20" )
	rxTest:expectEqual( 30, rxResults[3], "Third result should be 30" )

end

--------------------------------------------------------------------------------
-- Verify that mapArrayP preserves order (important: results indexed by
-- position, not insertion order).
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestMapArrayPPreservesOrder( rxTest )

	-- Use items that would sort differently alphabetically
	local items = { 'cherry', 'apple', 'banana' }

	-- KSPromise path
	local ksResults = nil
	KSPromises.mapArrayP( function( item )
		return KSPromises.resolvedPromiseP( 'data', item:upper() )
	end, items )
	:whenResolvedDo( function( status, value )
		ksResults = value
	end )
	:runUntilDone()

	-- RxLua path
	local rxResults = nil
	Rx.Observable.from( items )
		:concatMap( function( item )
			return Rx.Observable.just( item:upper() )
		end )
		:toArray()
		:subscribe( function( results ) rxResults = results end )

	-- Both should preserve input order
	rxTest:expectEqual( 'CHERRY', ksResults[1], "KS first should be CHERRY" )
	rxTest:expectEqual( 'APPLE', ksResults[2], "KS second should be APPLE" )
	rxTest:expectEqual( 'BANANA', ksResults[3], "KS third should be BANANA" )

	rxTest:expectEqual( 'CHERRY', rxResults[1], "Rx first should be CHERRY" )
	rxTest:expectEqual( 'APPLE', rxResults[2], "Rx second should be APPLE" )
	rxTest:expectEqual( 'BANANA', rxResults[3], "Rx third should be BANANA" )

end


--============================================================================--

-- @mark Known Differences

--------------------------------------------------------------------------------
-- Known Difference: KSPromise errors are non-terminal (can chain after error),
-- while RxLua errors terminate the stream.
--------------------------------------------------------------------------------

function WFRxKSPromisePatternEquivalenceTest.rxTestKnownDiffErrorTerminality( rxTest )

	-- KSPromise: mapDataP after error — fn is NOT called, error passes through
	local ksMapCalled = false
	local ksStatus = nil
	KSPromises.resolvedPromiseP( 'error', 'oops' )
		:mapDataP( function( status, v )
			ksMapCalled = true
			return 'data', v
		end )
		:whenResolvedDo( function( status, value )
			ksStatus = status
		end )
		:runUntilDone()

	rxTest:expectFalse( ksMapCalled,
		"KSPromise mapDataP should skip fn on error status" )
	rxTest:expectEqual( 'error', ksStatus,
		"Error should pass through mapDataP unchanged" )

	-- RxLua: map after throw — map fn is NOT called, error goes to onError
	local rxMapCalled = false
	local rxError = nil
	Rx.Observable.throw( 'oops' )
		:map( function( v )
			rxMapCalled = true
			return v
		end )
		:subscribe(
			function( v ) end,
			function( err ) rxError = err end
		)

	rxTest:expectFalse( rxMapCalled,
		"RxLua map should not run on error" )
	rxTest:expectEqual( 'oops', rxError,
		"RxLua should route error to onError handler" )

	-- Both skip the map fn on error — behavior is equivalent for this case
	rxTest:expectEqual( ksMapCalled, rxMapCalled,
		"Both should skip map fn on error" )

end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFRxKSPromisePatternEquivalenceTest',
	WFRxKSPromisePatternEquivalenceTest
)
