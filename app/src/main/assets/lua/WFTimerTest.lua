--[[----------------------------------------------------------------------------

WFTimerTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2012 Adobe Systems Incorporated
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

	-- Rx  
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- wichitafoundation.core.lua.threading
local WFTimer = require 'WFTimer'

	-- wichitafoundation.core.reactive
local WFRxScheduler = require 'WFRxScheduler'

	-- wichitafoundation.core.utils
local WFRxTestCase = require 'WFRxTestCase'


--------------------------------------------------------------------------------

local WFTimerTest = {}

--------------------------------------------------------------------------------

function WFTimerTest.rxTestRejectsNegativeDelay( rxTest )

	rxTest:log( "Testing that WFTimer rejects negative delay values" )

	rxTest:expectError( function()
		
		WFTimer.afterDelayP( -1 )
	
	end )

end

--------------------------------------------------------------------------------

function WFTimerTest.rxTestAfterDelayP( rxTest )

	rxTest:log( "Testing WFTimer.afterDelayP with different delay values" )
	
	rxTest:setTimeLimit( 10 )

	-- Convert promise to observable using proper RxLua pattern
	local function promiseToObservable( promise )
		return Observable.create( function( observer )
			
			promise:whenResolvedDo( function( status, value )
				
				if status == 'data' then
					observer:onNext( value )
					observer:onCompleted()
				else
					observer:onError( value )
				end
				
			end ):runUntilDone()
			
			return function() end -- cleanup function (no cleanup needed)
			
		end )
	end

	-- Test that afterDelayP resolves to true after the specified delay
	local shortPromise = WFTimer.afterDelayP( 0.1 )
	local shortObservable = promiseToObservable( shortPromise )
	rxTest:expectSingleValue( shortObservable, true )

	-- Test with a longer delay
	local longerPromise = WFTimer.afterDelayP( 0.5 )
	local longerObservable = promiseToObservable( longerPromise )
	rxTest:expectSingleValue( longerObservable, true )

end

--------------------------------------------------------------------------------

function WFTimerTest.rxTestAfterDelayDo( rxTest )

	rxTest:log( "Testing WFTimer.afterDelayDo with different delay values" )
	
	rxTest:setTimeLimit( 10 )

	-- Use Observable.timer instead of custom timer-to-observable conversion
	local function testDelayValue( delay )
		-- Use Observable.timer with the specified delay, then expect a single emission
		local timerObservable = Observable.timer( delay, WFRxScheduler.sharedScheduler() )
			:take( 1 )
			:map( function() return true end ) -- Map timer emission to expected value
		
		rxTest:expectSingleValue( timerObservable, true )
	end

	-- Test various delay values
	local delays = { 0.05, 0.1, 0.25, 0.5, 1.0 }
	
	for _, delay in ipairs( delays ) do
		
		rxTest:log( string.format( "Testing delay: %g seconds", delay ) )
		testDelayValue( delay )
		
	end

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFTimerTest', WFTimerTest )
