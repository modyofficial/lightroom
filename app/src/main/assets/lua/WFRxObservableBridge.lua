--[[----------------------------------------------------------------------------

WFRxObservableBridge.lua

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

local Rx = require 'Rx'
local WFCloseSupport = require 'WFCloseSupport'

local isClosed = assert( WFCloseSupport.hasBeenOrWillBeClosed )

--------------------------------------------------------------------------------

-- Convert a KSReactive behavior into an RxLua Observable.
--
-- Subscribes to the behavior via :onDataB() and forwards values to the
-- Observable. Completes when the behavior is closed/done.
--
-- Usage:
--   local fromBehavior = require 'WFRxObservableBridge'
--   local observable = fromBehavior(someKSReactiveBehavior)
local function fromBehavior( behaviorB )

	return Rx.Observable.create( function( observer )

		if isClosed( behaviorB ) then
			observer:onCompleted()
			return
		end

		local dataAction = behaviorB:onDataB( function( ... )
			observer:onNext( ... )
		end )

		behaviorB:weakOnDoneE( function()
			observer:onCompleted()
		end )

		return Rx.Disposable.create( function()
			if dataAction and not isClosed( dataAction ) then
				dataAction:close()
			end
		end )

	end )

end

--------------------------------------------------------------------------------

return fromBehavior
