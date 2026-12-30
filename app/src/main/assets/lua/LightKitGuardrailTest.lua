--[[----------------------------------------------------------------------------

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

-- Unit tests for LightKitGuardrail: capability gating, sandbox folder name
-- configuration, categorical write rejections, and per-run callback stability.
--
-- The approval callback is tested in NOOP mode (always approves within the
-- sandbox) using a lightweight mock catalog so no live WFCatalog is needed.

local Rx             = require 'Rx'
local WFRxTestCase   = require 'WFRxTestCase'
local WFCapabilities = require 'WFCapabilities'

local LightKitGuardrail = require 'LightKitGuardrail'

local Observable = Rx.Observable

local kLightKitEnabledCapability       = 'LightKit.enabled'
local kLightKitSandboxFolderCapability = 'LightKit.sandboxFolderName'

-- Synchronously drain an observable. Returns (value, errMsg).
local function pull( obs )
	local got, errMsg
	obs:subscribe(
		function( v ) got = v end,
		function( e ) errMsg = e end )
	return got, errMsg
end

-- Minimal catalog mock whose indexStore:query returns a fixed album rows list.
-- Each entry in albums is { albumId, parentId, name }, mirroring the SQL shape
-- the guardrail reads.
local function makeMockCatalog( albums )
	local indexStore = {
		query = function()
			return Observable.just( albums or {} )
		end,
	}
	return { indexStore = function() return indexStore end }
end


--============================================================================--

local LightKitGuardrailTest = {}


-- Both capabilities are process-global; reset after every test.
function LightKitGuardrailTest.tearDown()
	WFCapabilities.setCapability( kLightKitEnabledCapability, nil )
	WFCapabilities.setCapability( kLightKitSandboxFolderCapability, nil )
end


--============================================================================--
-- isEnabled(): on by default; disabled only when capability is 'false'/'0'
--============================================================================--


function LightKitGuardrailTest.rxTestIsEnabledOnByDefault( rxTest )
	rxTest:setTimeLimit( 10 )
	rxTest:expectTrue( LightKitGuardrail.isEnabled() )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestIsEnabledFalseStringDisables( rxTest )
	rxTest:setTimeLimit( 10 )
	-- "false" is truthy in Lua, so a naive check would leave it enabled.
	WFCapabilities.setCapability( kLightKitEnabledCapability, 'false' )
	rxTest:expectTrue( not LightKitGuardrail.isEnabled() )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestIsEnabledZeroStringDisables( rxTest )
	rxTest:setTimeLimit( 10 )
	WFCapabilities.setCapability( kLightKitEnabledCapability, '0' )
	rxTest:expectTrue( not LightKitGuardrail.isEnabled() )
end


--============================================================================--
-- getSandboxFolderName(): reads 'LightKit.sandboxFolderName', defaults to
-- '00 Lightroom Assistant Scratch Folder'
--============================================================================--


function LightKitGuardrailTest.rxTestGetSandboxFolderNameDefault( rxTest )
	rxTest:setTimeLimit( 10 )
	rxTest:expectEqual( '00 Lightroom Assistant Scratch Folder',
		LightKitGuardrail.getSandboxFolderName() )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestGetSandboxFolderNameOverride( rxTest )
	rxTest:setTimeLimit( 10 )
	WFCapabilities.setCapability( kLightKitSandboxFolderCapability, 'MyWorkspace' )
	rxTest:expectEqual( 'MyWorkspace', LightKitGuardrail.getSandboxFolderName() )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestGetSandboxFolderNameReReadsCapability( rxTest )
	rxTest:setTimeLimit( 10 )
	-- The function is not cached at module load; it reflects the live value.
	rxTest:expectEqual( '00 Lightroom Assistant Scratch Folder',
		LightKitGuardrail.getSandboxFolderName() )
	WFCapabilities.setCapability( kLightKitSandboxFolderCapability, 'Changed' )
	rxTest:expectEqual( 'Changed', LightKitGuardrail.getSandboxFolderName() )
end


--============================================================================--
-- makeApprovalCallback: categorical write rejections
--
-- assets, versions, and albumAssets are denied before any catalog access, so
-- a nil catalog is safe here.
--============================================================================--


function LightKitGuardrailTest.rxTestCallbackRejectsAssetsRoot( rxTest )
	rxTest:setTimeLimit( 10 )
	local cb = LightKitGuardrail.makeApprovalCallback( nil )
	local _, errMsg = pull( cb( { root = 'assets' }, {} ) )
	rxTest:expectTrue( errMsg ~= nil )
	rxTest:expectTrue(
		string.find( tostring( errMsg ), 'metadata', 1, true ) ~= nil )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestCallbackRejectsVersionsRoot( rxTest )
	rxTest:setTimeLimit( 10 )
	local cb = LightKitGuardrail.makeApprovalCallback( nil )
	local _, errMsg = pull( cb( { root = 'versions' }, {} ) )
	rxTest:expectTrue( errMsg ~= nil )
end

--------------------------------------------------------------------------------

function LightKitGuardrailTest.rxTestCallbackRejectsAlbumAssetsRoot( rxTest )
	rxTest:setTimeLimit( 10 )
	local cb = LightKitGuardrail.makeApprovalCallback( nil )
	local _, errMsg = pull( cb( { root = 'albumAssets' }, {} ) )
	rxTest:expectTrue( errMsg ~= nil )
end


--============================================================================--
-- makeApprovalCallback: approval for writes inside the sandbox
--============================================================================--


function LightKitGuardrailTest.rxTestCallbackApprovesPutInSandbox( rxTest )
	rxTest:setTimeLimit( 10 )
	-- Mock catalog with a single root sandbox folder.
	local catalog = makeMockCatalog(
		{ { 'sandbox-root', nil, '00 Lightroom Assistant Scratch Folder' } } )
	local cb = LightKitGuardrail.makeApprovalCallback( catalog )
	-- Create a new album whose parent is the sandbox root.
	local spec = {
		root       = 'albums',
		createMode = true,
		filter     = {
			type = 'cond_pk',
			ref  = { type = 'value_string', value = 'new-album' },
		},
	}
	local body = { parent = { id = 'sandbox-root' } }
	local got, errMsg = pull( cb( spec, body ) )
	rxTest:expectEqual( nil, errMsg )
	rxTest:expectTrue( got )
end


--============================================================================--
-- Per-run stability: folder name is captured once at makeApprovalCallback
-- time and is not affected by subsequent capability changes.
--============================================================================--


function LightKitGuardrailTest.rxTestCallbackCapturesFolderNameAtCreation( rxTest )
	rxTest:setTimeLimit( 10 )
	WFCapabilities.setCapability( kLightKitSandboxFolderCapability, 'RunA' )
	local catalog = makeMockCatalog( { { 'root-a', nil, 'RunA' } } )
	local cb = LightKitGuardrail.makeApprovalCallback( catalog )

	-- Change the capability after the callback was created.
	WFCapabilities.setCapability( kLightKitSandboxFolderCapability, 'RunB' )

	-- A put under root-a must still be approved: the callback is bound to
	-- 'RunA' / 'root-a', not the new 'RunB'.
	local spec = {
		root       = 'albums',
		createMode = true,
		filter     = {
			type = 'cond_pk',
			ref  = { type = 'value_string', value = 'child-album' },
		},
	}
	local body = { parent = { id = 'root-a' } }
	local got, errMsg = pull( cb( spec, body ) )
	rxTest:expectEqual( nil, errMsg )
	rxTest:expectTrue( got )
end


--============================================================================--
-- makeApprovalCallback: createMode upsert guard
--============================================================================--


-- createMode must be denied when the target id already exists in the catalog.
-- Without this check the resolver's upsert path silently becomes an update,
-- letting an agent rename/reparent/hide a real user album.
function LightKitGuardrailTest.rxTestCallbackBlocksCreateOnExistingAlbumId( rxTest )
	rxTest:setTimeLimit( 10 )
	-- Catalog with sandbox root and a pre-existing user album at root level.
	local catalog = makeMockCatalog( {
		{ 'sandbox-root', nil,           '00 Lightroom Assistant Scratch Folder' },
		{ 'user-album',   nil,           'My User Album' },
	} )
	local cb = LightKitGuardrail.makeApprovalCallback( catalog )
	-- Attempt to "create" the user album with parent = sandbox root.
	local spec = {
		root       = 'albums',
		createMode = true,
		filter     = {
			type = 'cond_pk',
			ref  = { type = 'value_string', value = 'user-album' },
		},
	}
	local body = { parent = { id = 'sandbox-root' } }
	local _, errMsg = pull( cb( spec, body ) )
	rxTest:expectTrue( errMsg ~= nil,
		'expected upsert into existing album to be denied' )
end


--============================================================================--

return WFRxTestCase.wrapSuite( 'LightKitGuardrailTest', LightKitGuardrailTest )
