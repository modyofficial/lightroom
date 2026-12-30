--[[----------------------------------------------------------------------------

WFRxKSReactivePatternEquivalenceTest.lua

Verifies that the RxLua patterns used to replace KSReactive produce equivalent
behavior. Each test demonstrates a specific conversion pattern from
doc/rxlua/ksreactive-conversion-patterns.md.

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
local KSReactive = require 'KSReactive'

	-- WF.core.utils
local WFCloseSupport = require 'WFCloseSupport'

	-- WF.core.rxlua
local fromBehavior = require 'WFRxObservableBridge'
local asKSBehavior = require 'WFRxBehaviorBridge'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'


--============================================================================--

local WFRxKSReactivePatternEquivalenceTest = {}


--============================================================================--

-- @mark Pattern 1: variableB vs ReplaySubject

--------------------------------------------------------------------------------
-- Verify that ReplaySubject(1) + onNext matches variableB + set for basic usage.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestVariableBvsReplaySubject( rxTest )

	local varB = KSReactive.variableB( 'initial' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local subject = Rx.ReplaySubject(1)
	subject:onNext( 'initial' )

	-- Both should have the same current value
	rxTest:expectEqual( 'initial', varB:valueNow(),
		"variableB should have initial value" )

	local subjectValue
	subject:subscribe( function( v ) subjectValue = v end )
	rxTest:expectEqual( 'initial', subjectValue,
		"ReplaySubject should replay initial value" )

	-- Update both
	varB:set( 'updated' )
	subject:onNext( 'updated' )

	rxTest:expectEqual( 'updated', varB:valueNow(),
		"variableB should have updated value" )

	local subjectValue2
	subject:subscribe( function( v ) subjectValue2 = v end )
	rxTest:expectEqual( 'updated', subjectValue2,
		"ReplaySubject should replay updated value to late subscriber" )

end

--------------------------------------------------------------------------------
-- Verify that BehaviorSubject provides getValue() equivalent to valueNow().
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestVariableBvsBehaviorSubject( rxTest )

	local varB = KSReactive.variableB( 42 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local bs = Rx.BehaviorSubject( 42 )

	rxTest:expectEqual( bs:getValue(), varB:valueNow(),
		"variableB:valueNow() should equal BehaviorSubject:getValue()" )

	varB:set( 100 )
	bs:onNext( 100 )

	rxTest:expectEqual( 100, varB:valueNow(),
		"variableB should return 100 after update" )
	rxTest:expectEqual( 100, bs:getValue(),
		"BehaviorSubject should return 100 after update" )

end


--============================================================================--

-- @mark Pattern 2: Adapter pattern

--------------------------------------------------------------------------------
-- Verify that a set-adapter bridges correctly to a ReplaySubject.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestSetAdapter( rxTest )

	local subject = Rx.ReplaySubject(1)
	local adapter = { set = function( _, value ) subject:onNext( value ) end }

	-- Simulate code that calls :set() on the adapter
	adapter:set( 'hello' )

	local received
	subject:subscribe( function( v ) received = v end )

	rxTest:expectEqual( 'hello', received,
		"Adapter :set() should forward to subject:onNext()" )

	-- Update again
	adapter:set( 'world' )
	rxTest:expectEqual( 'world', received,
		"Subsequent :set() calls should also forward" )

end


--============================================================================--

-- @mark Pattern 3: fromBehavior bridge

--------------------------------------------------------------------------------
-- Verify that fromBehavior converts a KSReactive behavior to an Observable
-- that emits the behavior's values.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestFromBehaviorEmitsCurrentValue( rxTest )

	local varB = KSReactive.variableB( 'initial' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local observable = fromBehavior( varB )

	local received
	observable:subscribe( function( v ) received = v end )

	rxTest:expectEqual( 'initial', received,
		"fromBehavior should emit current value on subscribe" )

	varB:set( 'updated' )

	rxTest:expectEqual( 'updated', received,
		"fromBehavior should forward subsequent values" )

end

--------------------------------------------------------------------------------
-- Verify that fromBehavior completes when the behavior is closed.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestFromBehaviorCompletesOnClose( rxTest )

	local varB = KSReactive.variableB( 'test' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local observable = fromBehavior( varB )

	local completed = false
	observable:subscribe(
		function() end,
		function() end,
		function() completed = true end
	)

	rxTest:expectFalse( completed,
		"Should not complete before close" )

	varB:close()

	rxTest:expectTrue( completed,
		"Should complete when behavior is closed" )

end


--============================================================================--

-- @mark Pattern 4: constantB vs Observable.just

--------------------------------------------------------------------------------
-- Verify that Observable.just produces the same value as constantB.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestConstantBvsObservableJust( rxTest )

	local constB = KSReactive.constantB( 'myValue' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( constB ) then constB:close() end
	end )

	local justObs = Rx.Observable.just( 'myValue' )

	local ksValue = constB:valueNow()

	local rxValue
	justObs:subscribe( function( v ) rxValue = v end )

	rxTest:expectEqual( 'myValue', ksValue,
		"constantB should produce 'myValue'" )
	rxTest:expectEqual( ksValue, rxValue,
		"constantB and Observable.just should produce the same value" )

end


--============================================================================--

-- @mark Pattern 5: closingMapB vs map

--------------------------------------------------------------------------------
-- Verify that map produces the same transformed values as closingMapB.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestClosingMapBvsMap( rxTest )

	local varB = KSReactive.variableB( 5 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	-- KSReactive pattern
	local mappedB = varB:closingMapB( function( v ) return v * 2 end )

	-- RxLua pattern
	local rxValue
	fromBehavior( varB ):map( function( v ) return v * 2 end )
		:subscribe( function( v ) rxValue = v end )

	rxTest:expectEqual( 10, mappedB:valueNow(),
		"closingMapB should produce 10" )
	rxTest:expectEqual( 10, rxValue,
		"map should produce 10" )

	-- Update source
	varB:set( 7 )

	rxTest:expectEqual( 14, mappedB:valueNow(),
		"closingMapB should produce 14 after update" )
	rxTest:expectEqual( 14, rxValue,
		"map should produce 14 after update" )

end


--============================================================================--

-- @mark Pattern 7: Duck-type detection

--------------------------------------------------------------------------------
-- Verify that duck-typing correctly identifies KSReactive behaviors and
-- RxLua BehaviorSubjects.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestDuckTypeDetection( rxTest )

	local varB = KSReactive.variableB( 1 )
	local sourceE = KSReactive.sourceE()
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
		sourceE:postDone()
	end )

	local bs = Rx.BehaviorSubject( 2 )
	local subject = Rx.Subject()
	local plainTable = { foo = 'bar' }

	-- Duck-type check for behavior-like
	local function isBehaviorLike( v )
		return type( v ) == 'table'
			and ( type( v.valueNow ) == 'function' or type( v.getValue ) == 'function' )
	end

	-- Duck-type check for event-node-like
	local function isEventNodeLike( v )
		return type( v ) == 'table'
			and not isBehaviorLike( v )
			and type( v.onDataE ) == 'function'
	end

	rxTest:expectTrue( isBehaviorLike( varB ),
		"variableB should be detected as behavior-like" )
	rxTest:expectTrue( isBehaviorLike( bs ),
		"BehaviorSubject should be detected as behavior-like" )
	rxTest:expectTrue( isEventNodeLike( sourceE ),
		"sourceE should be detected as event-node-like" )
	rxTest:expectFalse( isBehaviorLike( subject ),
		"Subject should NOT be detected as behavior-like" )
	rxTest:expectFalse( isBehaviorLike( plainTable ),
		"Plain table should NOT be detected as behavior-like" )
	rxTest:expectFalse( isEventNodeLike( plainTable ),
		"Plain table should NOT be detected as event-node-like" )

end


--============================================================================--

-- @mark Pattern 8: tableB vs combineLatest

--------------------------------------------------------------------------------
-- Verify that combineLatest + fromBehavior produces the same table shape as tableB.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestTableBvsCombineLatest( rxTest )

	local aB = KSReactive.variableB( 'hello' )
	local bB = KSReactive.variableB( 42 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( aB ) then aB:close() end
		if not WFCloseSupport.hasBeenOrWillBeClosed( bB ) then bB:close() end
	end )

	-- KSReactive tableB
	local tableResult = KSReactive.tableB { a = aB, b = bB }
	local ksValue = tableResult:valueNow()

	-- RxLua combineLatest (function first, then observables)
	local rxValue
	Rx.Observable.combineLatest(
		function( a, b )
			return { a = a, b = b }
		end,
		fromBehavior( aB ),
		fromBehavior( bB )
	):subscribe( function( v ) rxValue = v end )

	rxTest:expectEqual( { a = 'hello', b = 42 }, ksValue,
		"tableB should produce { a = 'hello', b = 42 }" )
	rxTest:expectEqual( { a = 'hello', b = 42 }, rxValue,
		"combineLatest should produce { a = 'hello', b = 42 }" )

	-- Update one source
	aB:set( 'world' )

	rxTest:expectEqual( 'world', tableResult:valueNow().a,
		"tableB should reflect update" )
	rxTest:expectEqual( 'world', rxValue.a,
		"combineLatest should reflect update" )

end


--============================================================================--

-- @mark asKSBehavior round-trip

--------------------------------------------------------------------------------
-- Verify that asKSBehavior creates a KSReactive behavior with the initial
-- value. Note: the WFRxEventBridge defers subscription, so the bridged
-- observable values arrive asynchronously. We verify the initial value
-- (provided as the second argument to asKSBehavior) is available immediately.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestAsKSBehaviorInitialValue( rxTest )

	local subject = Rx.ReplaySubject(1)
	subject:onNext( 'start' )

	-- Observable -> KSReactive behavior with initial value 'init'
	local behaviorB = subject:call( asKSBehavior, 'init' )

	-- The initial value should be available synchronously
	rxTest:expectEqual( 'init', behaviorB:valueNow(),
		"asKSBehavior should expose initial value via valueNow()" )

	-- The behavior should be a valid KSReactive node
	rxTest:expectTrue( type( behaviorB.valueNow ) == 'function',
		"asKSBehavior result should have valueNow method" )
	rxTest:expectTrue( type( behaviorB.onDataB ) == 'function',
		"asKSBehavior result should have onDataB method" )

end


--============================================================================--

-- @mark Pattern: closingDataCallB vs combineLatest + map

--------------------------------------------------------------------------------
-- closingDataCallB(fn, b1, b2) combines behavior values and applies fn.
-- When fn does NOT return a behavior, it acts like combineLatest + map.
-- Verify the RxLua equivalent produces the same results.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestClosingDataCallBvsCombineLatestMap( rxTest )

	local aB = KSReactive.variableB( 10 )
	local bB = KSReactive.variableB( 3 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( aB ) then aB:close() end
		if not WFCloseSupport.hasBeenOrWillBeClosed( bB ) then bB:close() end
	end )

	-- KSReactive closingDataCallB: fn receives the current values of both behaviors
	local ksResult = KSReactive.closingDataCallB(
		function( a, b )
			return a + b
		end,
		aB,
		bB )

	-- RxLua equivalent: combineLatest with fn first, then fromBehavior wrappers
	local rxValue
	Rx.Observable.combineLatest(
		function( a, b )
			return a + b
		end,
		fromBehavior( aB ),
		fromBehavior( bB )
	):subscribe( function( v ) rxValue = v end )

	rxTest:expectEqual( 13, ksResult:valueNow(),
		"closingDataCallB should produce 13" )
	rxTest:expectEqual( 13, rxValue,
		"combineLatest+map should produce 13" )

	-- Update one source
	aB:set( 20 )

	rxTest:expectEqual( 23, ksResult:valueNow(),
		"closingDataCallB should produce 23 after update" )
	rxTest:expectEqual( 23, rxValue,
		"combineLatest+map should produce 23 after update" )

	-- Update the other source
	bB:set( 7 )

	rxTest:expectEqual( 27, ksResult:valueNow(),
		"closingDataCallB should produce 27 after second update" )
	rxTest:expectEqual( 27, rxValue,
		"combineLatest+map should produce 27 after second update" )

end


--============================================================================--

-- @mark Pattern: sourceE vs Subject

--------------------------------------------------------------------------------
-- Verify that Rx.Subject produces the same event stream as KSReactive.sourceE.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestSourceEvsSubject( rxTest )

	local eventE = KSReactive.sourceE()
	rxTest:finally( function() eventE:postDone() end )

	local ksValues = {}
	eventE:onDataE( function( v ) ksValues[ #ksValues + 1 ] = v end )

	-- RxLua Subject
	local subject = Rx.Subject()
	local rxValues = {}
	subject:subscribe( function( v ) rxValues[ #rxValues + 1 ] = v end )

	-- Post/emit values
	eventE:post( 'a' )
	subject:onNext( 'a' )

	eventE:post( 'b' )
	subject:onNext( 'b' )

	rxTest:expectEqual( { 'a', 'b' }, ksValues,
		"sourceE should capture both events" )
	rxTest:expectEqual( { 'a', 'b' }, rxValues,
		"Subject should capture both events" )

	subject:onCompleted()

end


--============================================================================--

-- @mark Pattern: mapB + valueNow vs Observable map

--------------------------------------------------------------------------------
-- Verify that fromBehavior:map produces the same derived values as mapB,
-- and that the values update reactively when the source changes.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestMapBWithValueNow( rxTest )

	local varB = KSReactive.variableB( 'hello' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	-- KSReactive: mapB + valueNow
	local mappedB = varB:mapB( function( v ) return v:upper() end )

	-- RxLua: fromBehavior + map + subscribe
	local rxValue
	fromBehavior( varB ):map( function( v ) return v:upper() end )
		:subscribe( function( v ) rxValue = v end )

	rxTest:expectEqual( 'HELLO', mappedB:valueNow(),
		"mapB should produce 'HELLO'" )
	rxTest:expectEqual( 'HELLO', rxValue,
		"Observable map should produce 'HELLO'" )

	-- Update source
	varB:set( 'world' )

	rxTest:expectEqual( 'WORLD', mappedB:valueNow(),
		"mapB should update to 'WORLD'" )
	rxTest:expectEqual( 'WORLD', rxValue,
		"Observable map should update to 'WORLD'" )

end


--============================================================================--

-- @mark Pattern: variableB counter + closingDataCallB filter

--------------------------------------------------------------------------------
-- This test verifies the exact pattern used in WFQueryDrivenWorkQueueScheduler:
-- A variableB counter is bumped to re-evaluate a filter over a query behavior.
-- The RxLua equivalent uses BehaviorSubject + combineLatest.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestCounterBumpFilterPattern( rxTest )

	local queryB = KSReactive.variableB( { 'a', 'b', 'c' } )
	local counterB = KSReactive.variableB( 0 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( queryB ) then queryB:close() end
		if not WFCloseSupport.hasBeenOrWillBeClosed( counterB ) then counterB:close() end
	end )

	local blacklist = { b = true }
	local counter = 0

	local bumpCounter = function()
		counter = counter + 1
		counterB:set( counter )
	end

	local ksFilteredB = KSReactive.closingDataCallB(
		function( items, _ )
			local result = {}
			for i = 1, #items do
				if not blacklist[ items[i] ] then
					result[ #result + 1 ] = items[i]
				end
			end
			return result
		end,
		queryB,
		counterB )

	-- RxLua pattern: BehaviorSubject + combineLatest
	local rxCounter = Rx.BehaviorSubject( 0 )
	local rxBumpCounter = function()
		rxCounter:onNext( rxCounter:getValue() + 1 )
	end

	local rxFiltered
	Rx.Observable.combineLatest(
		function( items, _ )
			local result = {}
			for i = 1, #items do
				if not blacklist[ items[i] ] then
					result[ #result + 1 ] = items[i]
				end
			end
			return result
		end,
		fromBehavior( queryB ),
		rxCounter
	):subscribe( function( v ) rxFiltered = v end )

	rxTest:expectEqual( { 'a', 'c' }, ksFilteredB:valueNow(),
		"KS: should filter out 'b'" )
	rxTest:expectEqual( { 'a', 'c' }, rxFiltered,
		"Rx: should filter out 'b'" )

	-- Now add 'c' to the blacklist and bump the counter
	blacklist.c = true
	bumpCounter()
	rxBumpCounter()

	rxTest:expectEqual( { 'a' }, ksFilteredB:valueNow(),
		"KS: after bump, should filter out 'b' and 'c'" )
	rxTest:expectEqual( { 'a' }, rxFiltered,
		"Rx: after bump, should filter out 'b' and 'c'" )

end


--============================================================================--

-- @mark Pattern: addReactiveSupportMethods equivalent

--------------------------------------------------------------------------------
-- Verify that a simple BehaviorSubject-based mixin can replace
-- createReactiveVariable + setOwned for creating reactive variables on objects.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestReactiveSupportMixin( rxTest )

	-- KSReactive pattern: addReactiveSupportMethods provides createReactiveVariable
	local ksMethods = {
		_myVar = false,  -- pre-declare field (Rx.Class strict __index requires it)
	}
	WFCloseSupport.addCloseSupportMethods( ksMethods )
	KSReactive.addReactiveSupportMethods( ksMethods )
	local KSClass = Rx.Class 'TestKSObj'( ksMethods )

	local ksObj = KSClass()
	rxTest:finally( function() ksObj:close() end )

	ksObj:createReactiveVariable( '_myVar', 'initial' )

	rxTest:expectEqual( 'initial', ksObj._myVar:valueNow(),
		"KS: reactive variable should have initial value" )

	ksObj._myVar:set( 'updated' )
	rxTest:expectEqual( 'updated', ksObj._myVar:valueNow(),
		"KS: reactive variable should update via :set()" )

	-- RxLua equivalent: create BehaviorSubject directly on the object
	local rxObj = {}
	rxObj._myVar = Rx.BehaviorSubject( 'initial' )

	rxTest:expectEqual( 'initial', rxObj._myVar:getValue(),
		"Rx: BehaviorSubject should have initial value" )

	rxObj._myVar:onNext( 'updated' )
	rxTest:expectEqual( 'updated', rxObj._myVar:getValue(),
		"Rx: BehaviorSubject should update via :onNext()" )

end


--============================================================================--

-- @mark Known Behavioral Difference: Value Deduplication

--------------------------------------------------------------------------------
-- KSReactive skips updates when the new value equals the current value.
-- BehaviorSubject always notifies on every onNext. Use distinctUntilChanged()
-- as the RxLua workaround when conversion depends on dedup behavior.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestValueDeduplicationDifference( rxTest )

	local varB = KSReactive.variableB( 10 )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local bs = Rx.BehaviorSubject( 10 )

	-- Count notifications from KSReactive (onDataB fires immediately with current value)
	local ksCount = 0
	varB:onDataB( function() ksCount = ksCount + 1 end )

	-- Count notifications from BehaviorSubject
	local rxCount = 0
	bs:subscribe( function() rxCount = rxCount + 1 end )

	-- Both start at 1 (initial notification on subscribe)
	rxTest:expectEqual( 1, ksCount, "KS: onDataB fires once on subscribe" )
	rxTest:expectEqual( 1, rxCount, "Rx: subscribe fires once with current value" )

	-- Set the SAME value 3 times
	varB:set( 10 )
	varB:set( 10 )
	varB:set( 10 )

	bs:onNext( 10 )
	bs:onNext( 10 )
	bs:onNext( 10 )

	-- KSReactive skips duplicates; BehaviorSubject does not
	rxTest:expectEqual( 1, ksCount,
		"KS: duplicate set() calls should NOT trigger additional notifications" )
	rxTest:expectEqual( 4, rxCount,
		"Rx: duplicate onNext() calls DO trigger additional notifications" )

	-- Workaround: distinctUntilChanged filters duplicates
	local dedupCount = 0
	bs:distinctUntilChanged():subscribe( function() dedupCount = dedupCount + 1 end )

	bs:onNext( 10 )
	bs:onNext( 10 )

	rxTest:expectEqual( 1, dedupCount,
		"Rx: distinctUntilChanged should filter duplicate values" )

	-- A genuinely new value should notify both
	varB:set( 20 )
	bs:onNext( 20 )

	rxTest:expectEqual( 2, ksCount,
		"KS: new value should trigger notification" )
	rxTest:expectEqual( 2, dedupCount,
		"Rx: new value should pass through distinctUntilChanged" )

end


--============================================================================--

-- @mark Known Behavioral Difference: asKSBehavior Deferred Subscription

--------------------------------------------------------------------------------
-- asKSBehavior provides the initial value synchronously, but the observable's
-- actual value arrives asynchronously after the scheduler fires a timer(-1)
-- deferred subscription in WFRxEventBridge.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestAsKSBehaviorDeferredSubscription( rxTest )

	rxTest:setTimeLimit( 5 )

	local subject = Rx.ReplaySubject(1)
	subject:onNext( 'observable_value' )

	local behaviorB = subject:call( asKSBehavior, 'sync_initial' )

	-- The initial value should be available synchronously
	rxTest:expectEqual( 'sync_initial', behaviorB:valueNow(),
		"asKSBehavior should expose initial value synchronously" )

	-- Wait for the scheduler to fire the deferred subscription
	rxTest:sleep( 0.1 )

	-- After the deferred subscription fires, the observable's value arrives
	rxTest:expectEqual( 'observable_value', behaviorB:valueNow(),
		"After scheduler fires, observable's value should propagate to behavior" )

	-- Further updates should also propagate
	subject:onNext( 'second_value' )

	rxTest:expectEqual( 'second_value', behaviorB:valueNow(),
		"Subsequent observable values should propagate to behavior" )

end


--============================================================================--

-- @mark Known Behavioral Difference: Error Propagation

--------------------------------------------------------------------------------
-- KSReactive errors are non-terminal: the stream continues after setError.
-- RxLua errors terminate the stream. The workaround is to wrap errors as data
-- values: { _error = true, message = msg }.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestErrorPropagationDifference( rxTest )

	-- Part A: KSReactive error is non-terminal
	local varB = KSReactive.variableB( 'start' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local ksDataValues = {}
	varB:onDataB( function( v ) ksDataValues[ #ksDataValues + 1 ] = v end )

	local ksErrors = {}
	varB:onErrorE( function( msg ) ksErrors[ #ksErrors + 1 ] = msg end )

	varB:setError( 'oops' )

	rxTest:expectEqual( { 'start' }, ksDataValues,
		"KS: onDataB should not receive error values" )
	rxTest:expectEqual( { 'oops' }, ksErrors,
		"KS: onErrorE should receive the error" )

	-- Stream continues after error
	varB:set( 'recovered' )

	rxTest:expectEqual( { 'start', 'recovered' }, ksDataValues,
		"KS: stream should continue after error — onDataB receives recovery" )

	-- Part B: RxLua error is terminal
	local bs = Rx.BehaviorSubject( 'start' )

	local rxDataValues = {}
	local rxErrors = {}
	bs:subscribe(
		function( v ) rxDataValues[ #rxDataValues + 1 ] = v end,
		function( e ) rxErrors[ #rxErrors + 1 ] = e end
	)

	rxTest:expectEqual( { 'start' }, rxDataValues,
		"Rx: subscriber receives initial value" )

	bs:onError( 'oops' )

	rxTest:expectEqual( { 'oops' }, rxErrors,
		"Rx: error callback should fire" )

	-- Stream is terminated — further values are silently ignored
	bs:onNext( 'recovered' )

	rxTest:expectEqual( { 'start' }, rxDataValues,
		"Rx: onNext after onError should be silently ignored" )

	-- Part C: Workaround — wrap errors as data values
	local bs2 = Rx.BehaviorSubject( 'start' )

	local workaroundValues = {}
	bs2:subscribe( function( v ) workaroundValues[ #workaroundValues + 1 ] = v end )

	bs2:onNext( { _error = true, message = 'oops' } )
	bs2:onNext( 'recovered' )

	rxTest:expectEqual( 3, #workaroundValues,
		"Rx workaround: subscriber should receive initial + error-as-data + recovery" )
	rxTest:expectEqual( 'start', workaroundValues[1],
		"Rx workaround: first value is initial" )
	rxTest:expectTrue( workaroundValues[2]._error == true,
		"Rx workaround: second value is error-as-data wrapper" )
	rxTest:expectEqual( 'oops', workaroundValues[2].message,
		"Rx workaround: error-as-data wrapper has message" )
	rxTest:expectEqual( 'recovered', workaroundValues[3],
		"Rx workaround: third value is recovery" )

end


--============================================================================--

-- @mark Bridge Edge Case: fromBehavior on already-closed behavior

--------------------------------------------------------------------------------
-- fromBehavior on a closed behavior should immediately complete with no data.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestFromBehaviorAlreadyClosed( rxTest )

	local varB = KSReactive.variableB( 'value' )
	varB:close()

	local observable = fromBehavior( varB )

	local dataReceived = false
	local errorReceived = false
	local completedReceived = false

	observable:subscribe(
		function() dataReceived = true end,
		function() errorReceived = true end,
		function() completedReceived = true end
	)

	rxTest:expectFalse( dataReceived,
		"fromBehavior on closed behavior should not emit onNext" )
	rxTest:expectFalse( errorReceived,
		"fromBehavior on closed behavior should not emit onError" )
	rxTest:expectTrue( completedReceived,
		"fromBehavior on closed behavior should emit onCompleted immediately" )

end


--============================================================================--

-- @mark Bridge Edge Case: fromBehavior with multiple subscribers

--------------------------------------------------------------------------------
-- Multiple observers on the same fromBehavior Observable should each
-- independently receive all updates. Disposing one should not affect others.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestFromBehaviorMultipleSubscribers( rxTest )

	local varB = KSReactive.variableB( 'initial' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local obs = fromBehavior( varB )

	local received1
	local received2
	local sub1 = obs:subscribe( function( v ) received1 = v end )
	obs:subscribe( function( v ) received2 = v end )

	rxTest:expectEqual( 'initial', received1,
		"Subscriber 1 should receive initial value" )
	rxTest:expectEqual( 'initial', received2,
		"Subscriber 2 should receive initial value" )

	-- Update the behavior
	varB:set( 'updated' )

	rxTest:expectEqual( 'updated', received1,
		"Subscriber 1 should receive update" )
	rxTest:expectEqual( 'updated', received2,
		"Subscriber 2 should receive update" )

	-- Dispose subscriber 1
	sub1:dispose()

	varB:set( 'final' )

	rxTest:expectEqual( 'updated', received1,
		"Disposed subscriber 1 should NOT receive further updates" )
	rxTest:expectEqual( 'final', received2,
		"Active subscriber 2 should still receive updates" )

end


--============================================================================--

-- @mark Bridge Edge Case: fromBehavior disposal does not affect source

--------------------------------------------------------------------------------
-- Disposing a fromBehavior subscriber should not close the source behavior.
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestFromBehaviorDisposalDoesNotAffectSource( rxTest )

	local varB = KSReactive.variableB( 'initial' )
	rxTest:finally( function()
		if not WFCloseSupport.hasBeenOrWillBeClosed( varB ) then varB:close() end
	end )

	local received
	local sub = fromBehavior( varB ):subscribe( function( v ) received = v end )

	rxTest:expectEqual( 'initial', received,
		"Subscriber should receive initial value" )

	-- Dispose the subscription
	sub:dispose()

	-- Source behavior should still be alive and usable
	rxTest:expectFalse( WFCloseSupport.hasBeenOrWillBeClosed( varB ),
		"Source behavior should still be alive after disposing subscriber" )

	varB:set( 'after_dispose' )
	rxTest:expectEqual( 'after_dispose', varB:valueNow(),
		"Source behavior should still be settable after disposing subscriber" )

	-- A new subscriber should work fine
	local newReceived
	fromBehavior( varB ):subscribe( function( v ) newReceived = v end )
	rxTest:expectEqual( 'after_dispose', newReceived,
		"New subscriber should receive current value from still-alive behavior" )

end


--============================================================================--

-- @mark Bridge Edge Case: getValue/valueNow after completion

--------------------------------------------------------------------------------
-- Documents value access behavior after stream completion for both systems.
-- BehaviorSubject:getValue() works after onCompleted() but throws after dispose().
-- variableB:valueNow() still returns the last value after close().
--------------------------------------------------------------------------------

function WFRxKSReactivePatternEquivalenceTest.rxTestGetValueAfterCompletion( rxTest )

	-- BehaviorSubject: getValue() still works after onCompleted
	local bs = Rx.BehaviorSubject( 'rx_val' )
	bs:onCompleted()

	rxTest:expectEqual( 'rx_val', bs:getValue(),
		"Rx: getValue() should still return last value after onCompleted" )

	-- BehaviorSubject: getValue() throws after dispose
	bs:dispose()

	rxTest:expectError( function() bs:getValue() end,
		"Rx: getValue() should throw after dispose" )

	-- variableB: valueNow() still returns last value after close
	local varB = KSReactive.variableB( 'ks_val' )
	varB:close()

	rxTest:expectEqual( 'ks_val', varB:valueNow(),
		"KS: valueNow() should still return last value after close" )

end


--============================================================================--

return WFRxTestCase.wrapSuite(
	'WFRxKSReactivePatternEquivalenceTest',
	WFRxKSReactivePatternEquivalenceTest
)
