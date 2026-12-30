--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright YYYY Adobe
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

-- WF Lua linting globals

globals = {
	------------------------------------------------------------
	-- Lua 5.1 standard globals
	------------------------------------------------------------
	_G = true,
	assert = true,
	collectgarbage = true,
	coroutine = true,
	debug = true,
	dofile = true,
	error = true,
	getfenv = true,
	getmetatable = true,
	io = true,
	ipairs = true,
	load = true,
	loadfile = true,
	loadstring = true,
	math = true,
	module = true,
	next = true,
	os = true,
	package = true,
	pairs = true,
	pcall = true,
	print = true,
	rawequal = true,
	rawget = true,
	rawset = true,
	require = true,
	select = true,
	setfenv = true,
	setmetatable = true,
	string = true,
	table = true,
	tonumber = true,
	tostring = true,
	type = true,
	unpack = true,
	xpcall = true,

	------------------------------------------------------------
	-- WF-specific additions (if any are discovered)
	------------------------------------------------------------

    DEBUG = true,
	NDEBUG = true,
	RELEASE_BUILD = true,
	MAC_ENV = true,
	WIN_ENV = true,
	WIN_APP_STORE = true,
	MAC_APP_STORE = true,
	ARM64 = true,
	X64 = true,
	ZSTR = true

} 