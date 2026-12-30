--[[----------------------------------------------------------------------------

WFAgentCommandsTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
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

local WFRxTestCase = require 'WFRxTestCase'

local WFAgentClient = require 'WFAgentClient'
local WFAgentCommands = require 'WFAgentCommands'

--------------------------------------------------------------------------------

local WFAgentCommandsTest = {}

--------------------------------------------------------------------------------

local function createTestClient()

	-- Client with no catalog -- commands that need
	-- a catalog will return no_catalog errors.

	return WFAgentClient.create( function()
		return nil
	end )

end

--------------------------------------------------------------------------------

function WFAgentCommandsTest.rxTestCreate( rxTest )

	local client = createTestClient()

	rxTest:finally( function()
		client:close()
	end )

	local commands = WFAgentCommands.create( client )

	-- Fresh registry has no commands.
	rxTest:expectEqual( 0, #commands:commandNames() )

end

--------------------------------------------------------------------------------

function WFAgentCommandsTest.rxTestRegisterDomain( rxTest )

	local client = createTestClient()

	rxTest:finally( function()
		client:close()
	end )

	local commands = WFAgentCommands.create( client )

	local testDomain = {
		commands = {
			[ 'sdk.testCommand' ] = {
				handler = function()
					return { success = true, test = true }
				end,
				doc = { description = 'Test command' },
			},
		},
	}

	commands:registerDomain( testDomain )

	local result = commands:dispatch(
		'sdk.testCommand', {} )

	rxTest:expectTrue( result.success )
	rxTest:expectTrue( result.test )

end

--------------------------------------------------------------------------------

function WFAgentCommandsTest.rxTestDispatchUnknown( rxTest )

	local client = createTestClient()

	rxTest:finally( function()
		client:close()
	end )

	local commands = WFAgentCommands.create( client )

	local result = commands:dispatch(
		'sdk.nonexistent', {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'unknown_command', result.error )

end

--------------------------------------------------------------------------------
-- Documents the one-shot contract applied by WFAgentHttpHandlers:
-- after a handler's Observable emits its first value, :take(1)
-- disposes the subscription so no downstream consumer sees later
-- emissions (and the source is released). Uses a Subject to drive
-- a second emission that must NOT reach the consumer.

function WFAgentCommandsTest.rxTestHandlerSubscriptionIsOneShot( rxTest )

	local Rx = require 'Rx'

	local client = createTestClient()

	rxTest:finally( function()
		client:close()
	end )

	local commands = WFAgentCommands.create( client )

	local subject = Rx.Subject()

	local testDomain = {
		commands = {
			[ 'sdk.testSubject' ] = {
				handler = function() return subject end,
				doc = { description = 'Test' },
			},
		},
	}

	commands:registerDomain( testDomain )

	-- Simulates the wrap applied by WFAgentHttpHandlers at the
	-- /sdk/command and /sdk/rendition/* routes.

	local received = {}

	commands:dispatch( 'sdk.testSubject', {} )
		:take( 1 )
		:map( function( v )
			return { contentType = 'application/json', data = v }
		end )
		:subscribe( function( r )
			received[ #received + 1 ] = r
		end )

	subject:onNext( 'first' )

	-- Second emission arrives after :take(1) has already unsubscribed,
	-- so the downstream consumer must not observe it.
	subject:onNext( 'second' )

	rxTest:expectEqual( 1, #received )
	rxTest:expectEqual( 'first', received[ 1 ].data )

end

--------------------------------------------------------------------------------

function WFAgentCommandsTest.rxTestNoCatalog( rxTest )

	local client = createTestClient()

	rxTest:finally( function()
		client:close()
	end )

	local commands = WFAgentCommands.create( client )

	-- Register a command that requires a catalog

	local testDomain = {
		commands = {
			[ 'sdk.testCatalog' ] = {
				handler = function( c )
					local err = c:ensureCatalog()
					if err then return err end
					return { success = true }
				end,
				doc = { description = 'Test' },
			},
		},
	}

	commands:registerDomain( testDomain )

	local result = commands:dispatch(
		'sdk.testCatalog', {} )

	rxTest:expectFalse( result.success )
	rxTest:expectEqual( 'no_catalog', result.error )

end

--------------------------------------------------------------------------------
-- Stub WFAgentServer swapped into package.loaded so bootstrap() can
-- be exercised without binding a real localhost port. Records which
-- start path was called so we can verify the force flag's routing.

local function installWFAgentServerStub( fakeServer )

	local saved = package.loaded[ 'WFAgentServer' ]

	local startCalled = false
	local startIfEnabledCalled = false

	package.loaded[ 'WFAgentServer' ] = {

		start = function()
			startCalled = true
			return fakeServer
		end,

		startIfEnabled = function()
			startIfEnabledCalled = true
			return fakeServer
		end,

	}

	local function restore()
		package.loaded[ 'WFAgentServer' ] = saved
	end

	local function wasStartCalled()
		return startCalled
	end

	local function wasStartIfEnabledCalled()
		return startIfEnabledCalled
	end

	return restore, wasStartCalled, wasStartIfEnabledCalled

end

--------------------------------------------------------------------------------

local function makeFakeServer()

	return {
		close = function() end,
		registerCommand = function() end,
	}

end

--------------------------------------------------------------------------------
-- bootstrap { force = true } bypasses the capability and goes through
-- WFAgentServer.start. This is the path used by setAgentServerEnabled
-- (the LrD developer-menu toggle) where the user action IS the enable
-- signal, so there is no capability flag to consult.

function WFAgentCommandsTest.rxTestBootstrapForced( rxTest )

	local fakeServer = makeFakeServer()

	local restore, wasStart, wasStartIfEnabled =
		installWFAgentServerStub( fakeServer )

	rxTest:finally( restore )

	local handle = WFAgentCommands.bootstrap( {
		catalog    = function() return nil end,
		syncStatus = function() return {} end,
		force      = true,
	} )

	rxTest:finally( function()
		if handle then handle:close() end
	end )

	rxTest:expectTrue( wasStart() )
	rxTest:expectFalse( wasStartIfEnabled() )
	rxTest:expectTrue( handle ~= nil )

	-- Registered the built-ins plus the five domains.
	rxTest:expectTrue( #handle:commandNames() > 0 )

end

--------------------------------------------------------------------------------
-- bootstrap without force goes through the capability-gated
-- startIfEnabled path -- the default entry point used by
-- NmbUserModel.__init in non-developer builds.

function WFAgentCommandsTest.rxTestBootstrapCapabilityGated( rxTest )

	local fakeServer = makeFakeServer()

	local restore, wasStart, wasStartIfEnabled =
		installWFAgentServerStub( fakeServer )

	rxTest:finally( restore )

	local handle = WFAgentCommands.bootstrap( {
		catalog    = function() return nil end,
		syncStatus = function() return {} end,
	} )

	rxTest:finally( function()
		if handle then handle:close() end
	end )

	rxTest:expectFalse( wasStart() )
	rxTest:expectTrue( wasStartIfEnabled() )
	rxTest:expectTrue( handle ~= nil )

end

--------------------------------------------------------------------------------
-- When the underlying server returns nil (capability off, no force),
-- bootstrap yields nil rather than a half-constructed handle.

function WFAgentCommandsTest.rxTestBootstrapReturnsNilWhenServerUnavailable(
		rxTest )

	local restore = installWFAgentServerStub( nil )

	rxTest:finally( restore )

	local handle = WFAgentCommands.bootstrap( {
		catalog    = function() return nil end,
		syncStatus = function() return {} end,
	} )

	rxTest:expectEqual( nil, handle )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite(
	'WFAgentCommandsTest', WFAgentCommandsTest )
