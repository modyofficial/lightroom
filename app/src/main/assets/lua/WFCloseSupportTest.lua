--[[----------------------------------------------------------------------------

WFCloseSupportTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2010 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

------------------------------------------------------------------------------]]

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'


--============================================================================--

local WFCloseSupportTest = {}

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestCloseSupport( rxTest )

	rxTest:log( "Testing WFCloseSupport basic functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	-- FIXME [scouten 2011-12-16]: Used only in KSReactiveBindingTest.
	-- Remove these tests once that dependency is removed.

	assert( WFCloseSupport.closeMethod, "No closeMethod" )
	
	local methodTable = { }
	
	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	assert( methodTable.addCloseTarget, "No method added for adding close targets" )
	assert( methodTable.addCloseAction, "No method added for adding close actionss" )
	assert( methodTable.close, "No close method added" )
	
	local x = setmetatable( { }, { __index = methodTable } )
	
	local closed = 0
	
	local fn1 = function() closed = closed + 1 end
	local fn2 = function() closed = closed + 2 end
	
	x:addCloseAction( fn1 )
	x:addCloseAction( fn2 )
	
	x:close()
	
	assert( closed == 3, "We should have called both close functions" )
	
	-- Now we try it without keeping them in local variables
		
	x = setmetatable( { }, { __index = methodTable } )

	closed = 0
	
	x:addCloseAction( function() closed = closed + 1 end )
	x:addCloseAction( function() closed = closed + 2 end )
	
	collectgarbage()
	collectgarbage()
	collectgarbage()
	
	-- But we might as well test removing nil as a target
	
	x:close()
	
	assert( closed == 3, "Close actions should survive GC" )
		
	x = setmetatable( { }, { __index = methodTable } )

	closed = 0
	
	x:addCloseAction( function() closed = closed + 1 end )
	x:addCloseAction( function() closed = closed + 2 end )
	x:addCloseAction( function() error "Boom!" end )
	
	x:close()
	
	assert( closed == 3, "We should have survived an error while calling close functions" )
	
	methodTable = { close = function( self ) self.closed = true end }
	
	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	local y
	
	x = setmetatable( { }, { __index = methodTable } )
	y = setmetatable( { }, { __index = methodTable } )
	
	x:addCloseTarget( y )
	
	x:close()
	
	assert( x.closed == true, "x should have been marked as closed" )
	assert( y.closed == true, "y should have been marked as closed" )
	
	-- Try again but with a cycle

	x = setmetatable( { }, { __index = methodTable } )
	y = setmetatable( { }, { __index = methodTable } )
	local z = setmetatable( { }, { __index = methodTable } )
	
	x:addCloseTarget( y )
	y:addCloseTarget( x )
	y:addCloseTarget( z )
	
	x:close()
	
	assert( x.closed == true, "x should have been marked as closed" )
	assert( y.closed == true, "y should have been marked as closed" )
	assert( z.closed == true, "z should have been marked as closed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestChainedClose( rxTest )

	rxTest:log( "Testing chained close functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local methodTable = { close = function( self ) self.closed = true end }
	
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local w = setmetatable( { }, { __index = methodTable } )
	local x = setmetatable( { }, { __index = methodTable } )
	local y = setmetatable( { }, { __index = methodTable } )
	local z = setmetatable( { }, { __index = methodTable } )
	
	w:addCloseTarget( x )
	x:addCloseTarget( y )
	y:addCloseTarget( z )
	
	w:close()
	
	assert( w.closed, "Chained closure appears to have failed (w)." )
	assert( x.closed, "Chained closure appears to have failed (x)." )
	assert( y.closed, "Chained closure appears to have failed (y)." )
	assert( z.closed, "Chained closure appears to have failed (z)." )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestCloseRemovesFromSources( rxTest )

	rxTest:log( "Testing that close removes from sources" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local enqueueCount = 0
	
	WFCloseSupport._debug_setEnqueueHook( function() enqueueCount = enqueueCount + 1 end )
	
	local methodTable = { close = function( self ) end }
	
	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	local x = setmetatable( { }, { __index = methodTable } )
	local y = setmetatable( { }, { __index = methodTable } )
	local z = setmetatable( { }, { __index = methodTable } )
	
	x:addCloseTarget( y )
	x:addCloseTarget( z )
	
	y:close()
	
	assert( enqueueCount == 0, "We should not have enqueued any closes yet." )
	
	x:close()
	
	assert( enqueueCount == 1, "We should have done one enqueued close." )

	WFCloseSupport._debug_setEnqueueHook( nil )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestMustClose( rxTest )

	rxTest:log( "Testing mustClose functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local didClose = false

	local methodTable = { close = function( self ) didClose = true end }

	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	local obj = setmetatable( { }, { __index = methodTable } )
	
	WFCloseSupport.mustClose( obj )
	
	obj = nil
	
	collectgarbage()
	collectgarbage()
	collectgarbage()
	
	assert( WFCloseSupport.processGCQueue(), "GC Queue should not have been empty" )

	collectgarbage()
	collectgarbage()
	collectgarbage()
	
	assert( didClose, "Must close should have resulted in the close method getting run on GC." )
	
	local obj2 = setmetatable( { }, { __index = methodTable } )
	
	didClose = false
	
	local closer = WFCloseSupport.mustClose( obj2 )
	
	closer:close()
	
	assert( didClose, "Explicitly closing the closer should have closed the object" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestBounceClosure( rxTest )

	rxTest:log( "Testing bounce closure functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local methodTable = { close = function( self ) self._didClose = true end }
	
	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	local function makeObject()
		return setmetatable( { }, { __index = methodTable } )
	end
	
	local function makeObjects()
		local obj1, obj2 = makeObject(), makeObject()
		obj1:addCloseTarget( obj2 )
		return obj1, obj2
	end
	
	-- Confirm that everything works right without use of bounceClosure
	
	local linkage1, linkage2 = makeObjects()
	
	linkage1:close()
	
	assert( linkage1._didClose, "Linkage test: first object failed to close" )
	assert( linkage2._didClose, "Linkage test: second object failed to close" )

	-- Confirm that everything works right when we bounce closure from the second
	
	local second1, second2 = makeObjects()
	
	second2:bounceClosure()
	
	second1:close()
	
	assert( second1._didClose, "Bounce second test: first object failed to close" )
	assert( not second2._didClose, "Bounce second test: second object closed when it shouldn't have" )

	-- Confirm that everything works right when we bounce closure from the first
	
	local first1, first2 = makeObjects()
	
	first1:bounceClosure()
	
	first1:close()
	
	assert( not first1._didClose, "Bounce first test: first object closed when it shouldn't have" )
	assert( not first2._didClose, "Bounce first test: second object closed when it shouldn't have" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestMemoize( rxTest )

	rxTest:log( "Testing memoize functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )

	local MyClass = Rx.Class 'MyClass' {
		WFCloseSupport.addCloseSupportMethods,
		_value = false,
		
		__init = function( self, value )
			self._value = value
		end,
		
		getValue = function( self )
			return self._value
		end,
	}
	
	local nCalls = 0
	local function makeObj( n )
		nCalls = nCalls + 1
		return MyClass( n )
	end
	makeObj = WFCloseSupport.memoizeFn( makeObj )
	
	local obj = makeObj( 42 )
	assert( nCalls == 1, "Should have been called once" )
	assert( obj:getValue() == 42, "obj value should be 42" )
	local obj2 = makeObj( 42 )
	assert( obj == obj2, "obj and obj2 should be equal" )
	obj:close()
	local obj3 = makeObj( 42 )
	assert( obj ~= obj3, "New obj should be made when closed" )
	assert( obj2:getValue() == 42, "obj value should be 42" )
	assert( obj3:getValue() )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestWillClose( rxTest )

	rxTest:log( "Testing willClose functionality" )

	-- not sure if this is meant to be a public API but this will hit a couple previously unhit code paths

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	-- check on nil item

	assert( not WFCloseSupport.willClose( nil ), "should fail with nil" )
	
	-- check on already closed item

	local methodTable = { close = function( self ) self.closed = true end }

	WFCloseSupport.addCloseSupportMethods( methodTable )

	local x = setmetatable( { }, { __index = methodTable } )
	
	x:close()
	
	assert( x.closed )

	assert( not WFCloseSupport.willClose( x ), "should fail, x already closed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestHasBeenOrWillBeClosed( rxTest )

	rxTest:log( "Testing hasBeenOrWillBeClosed functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )

	-- test with nil

	assert( WFCloseSupport.hasBeenOrWillBeClosed( nil ), "consider closing nil successful" )

	-- test with false. (Rx.Class members often start out as false, not nil.)

	assert( WFCloseSupport.hasBeenOrWillBeClosed( false ), "consider closing false successful" )

	-- test typical cases

	local methodTable = { close = function( self ) self.closed = true end }

	WFCloseSupport.addCloseSupportMethods( methodTable )

	local x = setmetatable( { }, { __index = methodTable } )
	
	assert( not WFCloseSupport.hasBeenOrWillBeClosed( x ), "hasn't been requested to be closed yet, return false" )

	x:close()
	
	assert( x.closed == true, "x should have been marked as closed" )
	
	assert( WFCloseSupport.hasBeenOrWillBeClosed( x ), "return true, x already closed" )


	-- test case where closure is bounced
	
	local methodTable2 = { }
	
	WFCloseSupport.addCloseSupportMethods( methodTable2 )
	local x2 = setmetatable( { }, { __index = methodTable2 } )
	
	assert( not WFCloseSupport.hasBeenOrWillBeClosed( x2 ), "hasn't been requested to be closed yet, return false" )

	WFCloseSupport.enqueueTargetForClose( x2 )

	x2:bounceClosure()

	assert( not WFCloseSupport.hasBeenOrWillBeClosed( x2 ), "return false becaue closure was bounced" )


	-- test case where closure is closed then bounced
		
	local methodTable3 = { }
	
	WFCloseSupport.addCloseSupportMethods( methodTable3 )
	local x3 = setmetatable( { }, { __index = methodTable3 } )
	
	assert( not WFCloseSupport.hasBeenOrWillBeClosed( x3 ), "hasn't been requested to be closed yet, return false" )

	x3:close()
	
	x3:bounceClosure() -- intentionally after close

	-- FIXME [kcarlson 2013-05-28]: Think this is a corner case that probably doesn't matter
	-- however we should be returning true as x3 was already closed before the bounce could prevent it
--	assert( WFCloseSupport.hasBeenOrWillBeClosed( x3 ), "return true as it was closed before bounce could prevent it" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestFetchCached( rxTest )

	rxTest:log( "Testing fetchCached functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local methodTable = { close = function( self ) self.closed = true end }

	WFCloseSupport.addCloseSupportMethods( methodTable )

	local testCache = { }

	local x = setmetatable( { }, { __index = methodTable } )
	
	local xid = 'xID'
	testCache[ xid ] = x
	
	assert( WFCloseSupport.fetchCached( testCache, xid ) == x, "found xid as expected" )
	
	x:close()
	
	assert( x.closed )
	
	assert( WFCloseSupport.fetchCached( testCache, xid ) == nil, "didn't find xid because it was closed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestQueuedCloseFunction( rxTest )

	rxTest:log( "Testing queued close function" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local closed = false
	
	local function closeFn()
			closed = true
		end
	
	WFCloseSupport.enqueueTargetForClose( closeFn )
	
	WFCloseSupport.runCloseQueue( )
	
	assert( closed )
	
end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAddCloseTarget( rxTest )

	rxTest:log( "Testing addCloseTarget functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )
	local x = setmetatable( { }, { __index = methodTable } )
	
	assert( x:addCloseTarget( nil ) == x )

	local x1 = setmetatable( { }, { __index = methodTable } )
	assert( x:addCloseTarget( x1 ) == x, "should return self if successful" )

	assert( not pcall( function() x:addCloseTarget( x1 ) end ), "should fail can only add to close target once" )
	
	x:close()
	
	local x2 = setmetatable( { }, { __index = methodTable } )
	assert( not pcall( function() x:addCloseTarget( x2 ) end ), "it's an error to add to already closed object" )

	local y = setmetatable( { }, { __index = methodTable } )
	assert( y:addCloseTarget( x ) == y, "should return self if target already closed" )

	assert( not pcall( function() y:addCloseTarget( "hi" ) end ), "error if target type support close" )
	
	local uncloseableClass = Rx.Class 'uncloseable' {
		__init = function( self ) end,
	}
	
	local uncloseable = uncloseableClass()
	
	assert( not pcall( function() y:addCloseTarget( uncloseable ) end ),
		"error if target type doesn't have a close method" )
	
end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestSetOwned( rxTest )

	rxTest:log( "Testing setOwned functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	local obj1 = setmetatable( { }, { __index = methodTable } )
	local obj2 = setmetatable( { }, { __index = methodTable } )
	local obj3 = setmetatable( { }, { __index = methodTable } )
	local obj4 = setmetatable( { }, { __index = methodTable } )
	local obj5 = false
	local obj6 = setmetatable( { }, { __index = methodTable } )

	-- works with one closeable sub-object
	compositeObject:setOwned { _obj1 = obj1 }
	assert( compositeObject._obj1:isClosable() )

	-- works with multiple sub-objects
	compositeObject:setOwned { _obj2 = obj2, _obj3 = obj3 }
	assert( compositeObject._obj2:isClosable() )
	assert( compositeObject._obj3:isClosable() )

	-- works with multiple sub-objects where one is already
	-- owned and isClosable
	compositeObject:setOwned { _obj3 = obj3, _obj4 = obj4 }
	assert( compositeObject._obj3:isClosable() )
	assert( compositeObject._obj4:isClosable() )

	-- works with multiple sub-objects where one is disabled by
	-- setting the object to false
	compositeObject:setOwned { _obj5 = obj5, _obj6 = obj6 }
	assert( not compositeObject._obj5 )
	assert( compositeObject._obj6:isClosable() )

	compositeObject:close()

	-- verify sub-objects are closed
	assert( compositeObject._obj1.closed )
	assert( compositeObject._obj2.closed )
	assert( compositeObject._obj3.closed )
	assert( compositeObject._obj4.closed )
	assert( not compositeObject._obj5 )
	assert( compositeObject._obj6.closed )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestSetOwnedWithDisposables( rxTest )

	rxTest:log( "Testing setOwned with RxLua disposables" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Create some test disposables

	local disposed1 = false
	local disposed2 = false
	local disposed3 = false
	local disposed4 = false

	local disposable1 = Rx.Disposable( function() disposed1 = true end )
	local disposable2 = Rx.Disposable( function() disposed2 = true end )
	local disposable3 = Rx.Disposable( function() disposed3 = true end )
	local disposable4 = Rx.Disposable( function() disposed4 = true end )

	-- Test: setOwned works with a single disposable

	compositeObject:setOwned { _disposable1 = disposable1 }
	assert( compositeObject._disposable1 == disposable1 )
	assert( not disposed1, "disposable should not be disposed yet" )

	-- Test: setOwned works with multiple disposables

	compositeObject:setOwned { _disposable2 = disposable2, _disposable3 = disposable3 }
	assert( compositeObject._disposable2 == disposable2 )
	assert( compositeObject._disposable3 == disposable3 )
	assert( not disposed2, "disposable2 should not be disposed yet" )
	assert( not disposed3, "disposable3 should not be disposed yet" )

	-- Test: setOwned works with mixed closeables and disposables

	local closeable = setmetatable( { }, { __index = methodTable } )
	compositeObject:setOwned { _closeable = closeable, _disposable4 = disposable4 }
	assert( compositeObject._closeable == closeable )
	assert( compositeObject._disposable4 == disposable4 )
	assert( not closeable.closed, "closeable should not be closed yet" )
	assert( not disposed4, "disposable4 should not be disposed yet" )

	-- Test: closing the composite object disposes all owned disposables

	compositeObject:close()

	assert( disposed1, "disposable1 should be disposed" )
	assert( disposed2, "disposable2 should be disposed" )
	assert( disposed3, "disposable3 should be disposed" )
	assert( disposed4, "disposable4 should be disposed" )
	assert( closeable.closed, "closeable should be closed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestSetOwnedReplacingDisposables( rxTest )

	rxTest:log( "Testing setOwned replacing disposables" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Create test disposables

	local disposed1 = false
	local disposed2 = false

	local disposable1 = Rx.Disposable( function() disposed1 = true end )
	local disposable2 = Rx.Disposable( function() disposed2 = true end )

	-- Set initial disposable

	compositeObject:setOwned { _subscription = disposable1 }
	assert( compositeObject._subscription == disposable1 )
	assert( not disposed1, "disposable1 should not be disposed yet" )

	-- Replace with a new disposable - old one should be disposed

	compositeObject:setOwned { _subscription = disposable2 }
	assert( compositeObject._subscription == disposable2 )
	assert( disposed1, "disposable1 should be disposed when replaced" )
	assert( not disposed2, "disposable2 should not be disposed yet" )

	-- Close the composite - new disposable should be disposed

	compositeObject:close()
	assert( disposed2, "disposable2 should be disposed on close" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestSetOwnedWithSubscriptions( rxTest )

	rxTest:log( "Testing setOwned with real RxLua subscriptions" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Create an observable and subscribe to it

	local emitted = false
	local completed = false

	local observable = Rx.Observable.create( function( observer )
		observer:onNext( "test" )
		return Rx.Disposable( function()
			completed = true
		end )
	end )

	local subscription = observable:subscribe( function( value )
		emitted = true
	end )

	assert( emitted, "subscription should have received value" )
	assert( not completed, "subscription should not be disposed yet" )

	-- Set the subscription as owned

	compositeObject:setOwned { _subscription = subscription }
	assert( compositeObject._subscription == subscription )
	assert( not completed, "subscription should still not be disposed" )

	-- Close the composite - subscription should be disposed

	compositeObject:close()
	assert( completed, "subscription should be disposed on close" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestSetOwnedClearingDisposables( rxTest )

	rxTest:log( "Testing setOwned clearing disposables with false" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Create a test disposable

	local disposed = false
	local disposable = Rx.Disposable( function() disposed = true end )

	-- Set the disposable

	compositeObject:setOwned { _disposable = disposable }
	assert( compositeObject._disposable == disposable )
	assert( not disposed, "disposable should not be disposed yet" )

	-- Clear it with false - should dispose the old one
	-- Note: nil doesn't work because Lua's pairs() doesn't iterate over nil values

	compositeObject:setOwned { _disposable = false }
	assert( compositeObject._disposable == false, "field should be false after clearing" )
	assert( disposed, "disposable should be disposed when cleared" )

	-- Close should not error

	compositeObject:close()

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAutoDisposeMembersBasic( rxTest )

	rxTest:log( "Testing auto-dispose members basic functionality" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Enable auto-dispose
	
	compositeObject:enableAutoDisposeMembers()

	-- Create test disposables
	
	local disposed1 = false
	local disposed2 = false
	local disposed3 = false
	
	compositeObject._disposable1 = Rx.Disposable( function() disposed1 = true end )
	compositeObject._disposable2 = Rx.Disposable( function() disposed2 = true end )
	compositeObject._disposable3 = Rx.Disposable( function() disposed3 = true end )

	-- Verify not disposed yet
	
	assert( not disposed1, "disposable1 should not be disposed yet" )
	assert( not disposed2, "disposable2 should not be disposed yet" )
	assert( not disposed3, "disposable3 should not be disposed yet" )

	-- Close the object
	
	compositeObject:close()
	
	-- Verify all disposables were automatically disposed
	
	assert( disposed1, "disposable1 should be auto-disposed" )
	assert( disposed2, "disposable2 should be auto-disposed" )
	assert( disposed3, "disposable3 should be auto-disposed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAutoDisposeMembersWithSetOwned( rxTest )

	rxTest:log( "Testing auto-dispose members works alongside setOwned" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Enable auto-dispose
	
	compositeObject:enableAutoDisposeMembers()

	-- Create test disposables
	
	local disposed1 = false
	local disposed2 = false
	local disposed3 = false
	
	local disposable1 = Rx.Disposable( function() disposed1 = true end )
	local disposable2 = Rx.Disposable( function() disposed2 = true end )
	local disposable3 = Rx.Disposable( function() disposed3 = true end )

	-- Mix auto-dispose with setOwned
	
	compositeObject:setOwned { _disposable1 = disposable1 }
	compositeObject._disposable2 = disposable2
	compositeObject._disposable3 = disposable3

	-- Verify not disposed yet
	
	assert( not disposed1, "disposable1 should not be disposed yet" )
	assert( not disposed2, "disposable2 should not be disposed yet" )
	assert( not disposed3, "disposable3 should not be disposed yet" )

	-- Close the object
	
	compositeObject:close()
	
	-- Verify all disposables were disposed (no double-disposal errors)
	
	assert( disposed1, "disposable1 should be disposed" )
	assert( disposed2, "disposable2 should be auto-disposed" )
	assert( disposed3, "disposable3 should be auto-disposed" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAutoDisposeMembersNotEnabled( rxTest )

	rxTest:log( "Testing that without enableAutoDisposeMembers, members aren't auto-disposed" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Do NOT enable auto-dispose
	
	local disposed1 = false
	local disposed2 = false
	
	compositeObject._disposable1 = Rx.Disposable( function() disposed1 = true end )
	compositeObject._disposable2 = Rx.Disposable( function() disposed2 = true end )

	-- Close the object
	
	compositeObject:close()
	
	-- Verify disposables were NOT auto-disposed (existing behavior unchanged)
	
	assert( not disposed1, "disposable1 should NOT be auto-disposed without enableAutoDisposeMembers" )
	assert( not disposed2, "disposable2 should NOT be auto-disposed without enableAutoDisposeMembers" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAutoDisposeMembersWithNonDisposables( rxTest )

	rxTest:log( "Testing auto-dispose skips non-disposable members" )

	local Rx = require 'Rx'
	local WFCloseSupport = assert( require "WFCloseSupport" )

	local methodTable = { close = function( self ) self.closed = true end }
	WFCloseSupport.addCloseSupportMethods( methodTable )

	local compositeObject = setmetatable( { }, { __index = methodTable } )

	-- Enable auto-dispose
	
	compositeObject:enableAutoDisposeMembers()

	-- Create mix of disposables and non-disposables
	
	local disposed = false
	
	compositeObject._disposable = Rx.Disposable( function() disposed = true end )
	compositeObject._string = "test"
	compositeObject._number = 42
	compositeObject._table = { key = "value" }
	compositeObject._function = function() end

	-- Close the object
	
	compositeObject:close()
	
	-- Verify only disposable was disposed, others untouched
	
	assert( disposed, "disposable should be auto-disposed" )
	assert( compositeObject._string == "test", "string should be unchanged" )
	assert( compositeObject._number == 42, "number should be unchanged" )
	assert( compositeObject._table.key == "value", "table should be unchanged" )

end

--------------------------------------------------------------------------------

function WFCloseSupportTest.rxTestAddCloseAction( rxTest )

	rxTest:log( "Testing addCloseAction functionality" )

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	local function closeFn( self ) self.closed = true end
	
	local methodTable = {  }
	WFCloseSupport.addCloseSupportMethods( methodTable )
	local x = setmetatable( { }, { __index = methodTable } )
	
	assert( not pcall(x.addCloseAction, x, nil ), "nil is not allowed" )

	assert( x:addCloseAction( closeFn ) == x, "should succeed and return self"  )
	
	WFCloseSupport.enqueueTargetForClose( closeFn )
	assert( not pcall( x.addCloseAction, x, closeFn ), "should fail because closeFn already queued"  )

	x:close()

	assert( not pcall( x.addCloseAction, x, closeFn ), "should fail because x already closed"  )
	
end

--------------------------------------------------------------------------------

local testObjClosedByCloserDuringGCWasRun = false
local testObjClosedByCloserDuringGCCloseCount = 0

-- FIXME [jandrew 2/4/2015]: This test fails on Android.
local WFPlatformInfo = require 'WFPlatformInfo'
if not WFPlatformInfo.isAndroid then

function WFCloseSupportTest.rxTestObjClosedByCloserDuringGC( rxTest )

	rxTest:log( "Testing object closed by closer during GC" )
	rxTest:setTimeLimit( 10 )

	-- note that code coverage does not track __gc functions

	local WFCloseSupport = assert( require "WFCloseSupport" )
	
	testObjClosedByCloserDuringGCWasRun = true
	testObjClosedByCloserDuringGCCloseCount = 0

	local methodTable = { close = function( self )
			testObjClosedByCloserDuringGCCloseCount = testObjClosedByCloserDuringGCCloseCount + 1
		end }

	WFCloseSupport.addCloseSupportMethods( methodTable )
	
	local obj1 = setmetatable( { }, { __index = methodTable } )
	
	WFCloseSupport.makeCloser( obj1, 'obj1', debug.traceback())
	
	obj1 = nil
	
	collectgarbage()
	collectgarbage()
	collectgarbage()
	
	local obj2 = setmetatable( { }, { __index = methodTable } )
	
	WFCloseSupport.makeCloser( obj2 ) -- run with no label to execute another code path
	
	obj2 = nil
	
	collectgarbage()
	collectgarbage()
	collectgarbage()
	
	-- Convert the old WFAsyncTestCase/KSPromises pattern to WFRxTestCase observables
	local WFIdle = require 'WFIdle'
	local Observable = require 'Rx.Observable'
	
	-- Create an observable that checks GC results after idle cycles
	local gcResultsObservable = Observable.create( function( observer )
		
		WFIdle.onIdleDo( function()
			WFIdle.onIdleDo( function()
				if not testObjClosedByCloserDuringGCWasRun then
					observer:onError( 'Obj was NOT closed by closer!' )
				elseif testObjClosedByCloserDuringGCCloseCount == 2 then
					observer:onNext( 'GCCloseCount is right' )
					observer:onCompleted()
				else
					observer:onError( 'Obj was closed by closer but count is wrong (' .. tostring( testObjClosedByCloserDuringGCCloseCount ) .. ")" )
				end
			end )
		end )
		
		return function() end -- cleanup function
		
	end )
	
	-- Wait for the GC test to complete
	local result = rxTest:getLastValue( gcResultsObservable )
	rxTest:expectEqual( 'GCCloseCount is right', result )
	
end

end

--------------------------------------------------------------------------------

-- FIXME [mhamburg 2011-03-16]: Test explict close network construction.

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCloseSupportTest', WFCloseSupportTest )
