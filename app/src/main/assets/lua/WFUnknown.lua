--[[----------------------------------------------------------------------------

WFUnknown.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2013 Adobe Systems Incorporated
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

local WFUnknown = { }

--------------------------------------------------------------------------------

local unknown

--------------------------------------------------------------------------------

local function index( t, k )
	if type( k ) == 'string' then
		return unknown
	else
		return nil
	end
end

--------------------------------------------------------------------------------

local function newindex()
	error "Changing the unknown value is disallowed."
end

--------------------------------------------------------------------------------

local function length()
	return 0
end

--------------------------------------------------------------------------------

local mt = {
	__index = index,
	__newindex = newindex,
	__len = length,
	__metatatable = '< the unknown value >',
	__tostring = function()
		return "< Unknown >"
	end,
}

--------------------------------------------------------------------------------

unknown = setmetatable( { }, mt )

--------------------------------------------------------------------------------

function WFUnknown.value()
	return unknown
end

--------------------------------------------------------------------------------

function WFUnknown.isUnknown( x )
	return x == unknown
end

--------------------------------------------------------------------------------

function WFUnknown.isKnown( x )
	return x ~= unknown
end

--------------------------------------------------------------------------------

function WFUnknown.mapUnknownToNil( x )
	if x == unknown then
		return nil
	else
		return x
	end
end

--------------------------------------------------------------------------------

return WFUnknown
