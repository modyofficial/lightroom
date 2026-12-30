--[[----------------------------------------------------------------------------

WFRxContinuousTaskTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2016 Adobe Systems Incorporated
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

	-- RX
local Rx = require 'Rx'
local Observable = Rx.Observable
local Subject = Rx.Subject

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local WFRxContinuousTask = require 'WFRxContinuousTask'
local WFTimer = require 'WFTimer'
local KSDate = require 'KSDate'

--============================================================================--

local WFRxContinuousTaskTest = {}

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestBasic( rxTest )

	rxTest:setTimeLimit( 3 )

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1
		
		if taskCount < 3 then
			continuousTask:taskDidWork()
		end
		
		return Observable.just( true )

	end

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = .1,
		errorDelay = 10,
		maxDelay = 10,
	}

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, true )

	continuousTask:stopContinuousTask()
	continuousTask:close()

	rxTest:expectEqual( true, taskCount > 1 )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestStopContinousTask( rxTest )

	rxTest:setTimeLimit( 3 )

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = .1,
		errorDelay = 10,
		maxDelay = 10,
	}

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1
		
		if taskCount < 3 then
			continuousTask:taskDidWork()
		end
		
		return Observable.just( true )

	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	rxTest:expectEqual( false, continuousTask:isRunning() )

	continuousTask:startContinuousTask()

	rxTest:expectEqual( true, continuousTask:isRunning() )

	taskDoingWork:expectDataWithinTime( 1, true )

	rxTest:expectEqual( true, taskCount > 1 )

	continuousTask:stopContinuousTask()

	rxTest:expectEqual( false, continuousTask:isRunning() )

	local taskCountAfterStop = taskCount

	rxTest:sleep( 0.2 )

	continuousTask:close()

	rxTest:expectEqual( taskCountAfterStop, taskCount )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestTaskDidWork( rxTest )

	rxTest:setTimeLimit( 3 )

	-- Set delays of unexpected paths to exceed the 3 second time limit so the
	-- test will fail with a timeout.

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = 10,
		errorDelay = 10,
		maxDelay = 10,
	}

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1

		if taskCount <= 5 then
			continuousTask:taskDidWork()
		end

		return Observable.just( true )

	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	taskDoingWork:expectData( false )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, true )

	taskDoingWork:expectDataWithinTime( 3, false )

	continuousTask:stopContinuousTask()
	continuousTask:close()

	rxTest:expectEqual( true, taskCount >= 5 )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestNonCompletingTaskFunc( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Set delays of unexpected paths to exceed the 5 second time limit so the
	-- test will fail with a timeout.

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = 10,
		errorDelay = 10,
		maxDelay = 10,
	}

	local subject = Subject()

	local continuousTask
	local callCount = 0

	local function nonCompletingTaskFunc()

		WFTimer.afterDelayDo( .25, function()

			callCount = callCount + 1

			if callCount == 1 then
				continuousTask:taskDidWork()
			else
				continuousTask:taskDidWork( false )
			end

			subject:onNext( true )

			if continuousTask:isRunning() then
				nonCompletingTaskFunc()
			end

		end )
		
		return subject
			:flatMapLatest( function( value )
				return continuousTask:throwIfNotRunning( value )
			end )
			:catch( function( errorMessage )
				return continuousTask:throwIfNotStopped( errorMessage )
			end )
	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", nonCompletingTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	taskDoingWork:expectData( false )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, true )

	taskDoingWork:expectDataWithinTime( 1, false )

	continuousTask:stopContinuousTask()

	rxTest:expectEqual( false, continuousTask:isRunning() )

	continuousTask:close()

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestTaskError( rxTest )

	rxTest:setTimeLimit( 3 )

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = 10,
		errorDelay = .1,
		maxDelay = .2,
	}

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1

		if taskCount == 2 then
			return Observable.throw( "error!" )
		else
			continuousTask:taskDidWork()
		end
		
		return Observable.just( true )
		
	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, true )
	taskDoingWork:expectDataWithinTime( 1, false )
	taskDoingWork:expectDataWithinTime( 1, true )

	continuousTask:stopContinuousTask()
	continuousTask:close()

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestTaskErrorDelayNotAffectedByNoWork( rxTest )

	rxTest:setTimeLimit( 3 )

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = 10,
		maxNoWorkDelay = .1,
		errorDelay = .1,
		maxDelay = 10,
	}

	local taskCount = 0

	local continuousTask

	local didWork = false
	local hitError = false
	
	local function continuousTaskFunc()

		taskCount = taskCount + 1

		if taskCount == 5 then
		
			didWork = false
				-- This test is trying to show that the error retry count
				-- won't be affected by the noWork retry count
				
			hitError = true
			return Observable.throw( "error!" )
				-- The error should retry in one second if it's unaffected by
				-- no work count.
				
		else
			continuousTask:taskDidWork()
		end

		didWork = true
		
		return Observable.just( true )

	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, true )
	taskDoingWork:expectDataWithinTime( 1, false )
	taskDoingWork:expectDataWithinTime( 1, true )

	continuousTask:stopContinuousTask()
	continuousTask:close()

	rxTest:expectEqual( true, hitError )
	rxTest:expectEqual( true, didWork )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestTriggerTask( rxTest )

	rxTest:setTimeLimit( 3 )

	local continuousTaskDelays = {
		progressiveBackoff = true,
		noWorkDelay = 10,
		errorDelay = 10,
		maxDelay = 100,
	}

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1

		if taskCount == 2 then
			continuousTask:taskDidWork()
		end

		return Observable.just( true )

	end

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	taskDoingWork:expectData( false )

	continuousTask:startContinuousTask()

	taskDoingWork:expectDataWithinTime( 1, false )

	continuousTask:triggerTask()

	taskDoingWork:expectDataWithinTime( 1, true )

	continuousTask:stopContinuousTask()
	continuousTask:close()

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestBackoffStrategies_Linear( rxTest )

	rxTest:setTimeLimit( 5 )

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1
		
		if taskCount == 5 then
			continuousTask:taskDidWork()
		end
		
		return Observable.just( true )

	end

	local continuousTaskDelays = {
		progressiveBackoff = true,
		backoffStrategy = WFRxContinuousTask.BackoffStrategy_Linear,
		noWorkDelay = 0.1,
		errorDelay = 10,
		maxDelay = 10,
		maxNoWorkDelay = 10,
	}

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	continuousTask:startContinuousTask()

	-- Since the backoff is linear with a 0.1s delay, and the task only reports work
	-- the 5th time it's activated, we should expect the task to be triggered 5 times at the
	-- following intervals:
	
	-- 0s
	-- 0.1s (+0.1s)
	-- 0.3s (+0.2s)
	-- 0.6s (+0.3s)
	-- 1.0s (+0.4s)
	
	-- On the 5th time the task is triggered, the following observable will resolve.
	
	local expectedTime = 1.5 -- half second buffer
	
	taskDoingWork:expectDataWithinTime( expectedTime, true )

	continuousTask:stopContinuousTask()
	continuousTask:close()

	rxTest:expectEqual( true, taskCount >= 5 )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestBackoffStrategies_Exponential( rxTest )

	rxTest:setTimeLimit( 20 )

	local taskCount = 0

	local continuousTask

	local function continuousTaskFunc()

		taskCount = taskCount + 1
		
		if taskCount == 5 then
			continuousTask:taskDidWork()
		end
		
		return Observable.just( true )

	end

	local continuousTaskDelays = {
		progressiveBackoff = true,
		backoffStrategy = WFRxContinuousTask.BackoffStrategy_Exponential,
		noWorkDelay = 0.1,
		errorDelay = 10,
		maxNoWorkDelay = 10,
		maxDelay = 10,
	}

	continuousTask = WFRxContinuousTask( "WFRxContinuousTaskTest", continuousTaskFunc, continuousTaskDelays )

	local taskDoingWork = rxTest:observe( continuousTask:isTaskDoingWork() )

	local startTime = KSDate.timeNow()

	continuousTask:startContinuousTask()

	-- Since the backoff is linear with a 0.1s delay, and the task only reports work
	-- the 5th time it's activated, we should expect the task to be triggered 5 times at the
	-- following intervals:
	
	-- 0s
	-- 0.2s (+0.2s)
	-- 0.6s (+0.4s)
	-- 1.4s (+0.8s)
	-- 3.0s (+1.6s)
	
	-- On the 5th time the task is triggered, the following observable will resolve.
	
	local expectedTime = 5 -- +2 second buffer
	
	taskDoingWork:expectDataWithinTime( expectedTime, true )

	local totalTime = KSDate.timeNow() - startTime

	rxTest:expectEqual( true, totalTime >= 3 )

	continuousTask:stopContinuousTask()
	continuousTask:close()

	rxTest:expectEqual( true, taskCount >= 5 )

end

--------------------------------------------------------------------------------

function WFRxContinuousTaskTest.rxTestUpdateTaskDelays( rxTest )

	rxTest:setTimeLimit( 10 )

	local continuousTask

	local function taskFunc()
		-- Always report no work to test the noWorkDelay behavior
		return Observable.just( false )
	end

	local initialDelays = {
		progressiveBackoff = false,
		noWorkDelay = 2,  -- Initial delay is 2 seconds
		errorDelay = 5,
		maxDelay = 30,
		maxNoWorkDelay = 10,
	}

	continuousTask = WFRxContinuousTask( "UpdateTaskDelaysTest", taskFunc, initialDelays )

	rxTest:finally( function()
		continuousTask:stopContinuousTask()
		continuousTask:close()
	end )

	-- Verify initial delay values were set correctly

	rxTest:expectEqual( 2, continuousTask._noWorkDelay, "Initial no work delay should be 2" )
	rxTest:expectEqual( 5, continuousTask._errorDelay, "Initial error delay should be 5" )
	rxTest:expectEqual( 30, continuousTask._maxErrorDelay, "Initial max error delay should be 30" )
	rxTest:expectEqual( 10, continuousTask._maxNoWorkDelay, "Initial max no work delay should be 10" )
	rxTest:expectEqual( false, continuousTask._progressiveBackoff, "Initial progressive backoff should be false" )

	-- Update task delays

	local updatedDelays = {
		progressiveBackoff = true,
		noWorkDelay = 1,  -- Updated to 1 second
		errorDelay = 3,   -- Updated to 3 seconds
		maxDelay = 20,    -- Updated to 20 seconds
		maxNoWorkDelay = 15,  -- Updated to 15 seconds
		backoffStrategy = WFRxContinuousTask.BackoffStrategy_Linear,
	}

	continuousTask:updateTaskDelays( updatedDelays )

	-- Verify the delays were actually updated

	rxTest:expectEqual( 1, continuousTask._noWorkDelay, "No work delay should be updated to 1" )
	rxTest:expectEqual( 3, continuousTask._errorDelay, "Error delay should be updated to 3" )
	rxTest:expectEqual( 20, continuousTask._maxErrorDelay, "Max error delay should be updated to 20" )
	rxTest:expectEqual( 15, continuousTask._maxNoWorkDelay, "Max no work delay should be updated to 15" )
	rxTest:expectEqual( true, continuousTask._progressiveBackoff, "Progressive backoff should be updated to true" )
	rxTest:expectEqual( WFRxContinuousTask.BackoffStrategy_Linear, continuousTask._backoffStrategy, "Backoff strategy should be updated to Linear" )

	-- Verify retry counts were reset

	rxTest:expectEqual( 0, continuousTask._noWorkRetryCount, "No work retry count should be reset to 0" )
	rxTest:expectEqual( 0, continuousTask._errorRetryCount, "Error retry count should be reset to 0" )

	-- Test that partial updates work (only update some fields)

	local partialUpdate = {
		noWorkDelay = 0.5,  -- Only update this field
	}

	continuousTask:updateTaskDelays( partialUpdate )

	-- Verify only the specified field was updated

	rxTest:expectEqual( 0.5, continuousTask._noWorkDelay, "No work delay should be updated to 0.5" )
	rxTest:expectEqual( 3, continuousTask._errorDelay, "Error delay should remain unchanged at 3" )
	rxTest:expectEqual( true, continuousTask._progressiveBackoff, "Progressive backoff should remain true" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFRxContinuousTaskTest', WFRxContinuousTaskTest )
