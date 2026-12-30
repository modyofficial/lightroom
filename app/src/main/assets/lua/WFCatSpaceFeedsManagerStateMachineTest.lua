--[[----------------------------------------------------------------------------

WFCatSpaceFeedsManagerStateMachineTest.lua

Unit tests for the WFCatSpaceFeedsManagerStateMachine module.

Tests all state transitions and actions defined in the state machine
to ensure correct behavior for space user state management.

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2024 Adobe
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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local WFCapabilities = require 'WFCapabilities'

	-- WF.oz_client.managed_catalog.sync
local WFCatSpaceFeedsManagerStateMachine = require 'WFCatSpaceFeedsManagerStateMachine'

--------------------------------------------------------------------------------

local WFCatSpaceFeedsManagerStateMachineTest = {}

--------------------------------------------------------------------------------

--[[
Comprehensive unit tests for the state machine transition table.
Tests all transitions defined in stateTransitions table to ensure
correct action is returned for each state change pattern.
]]
function WFCatSpaceFeedsManagerStateMachineTest.rxTestStateMachineTransitions_testSerially( rxTest )

	WFCapabilities.setCapability( "enableObserverVisibility", "true" )

	-- Reset the capability.
	rxTest:finally( function()
		WFCapabilities.setCapability( "enableObserverVisibility", nil )
	end )

	-- Import state machine functions
	local createState = WFCatSpaceFeedsManagerStateMachine.createSpaceUserState
	local determineAction = WFCatSpaceFeedsManagerStateMachine.determineAction
	local Action = WFCatSpaceFeedsManagerStateMachine.kValidActions

	-- Helper to test a transition
	-- Parameters represent: FROM currentState TO targetState
	local function expectTransition( currentState, targetState, expectedAction )
		local action = determineAction( currentState, targetState )
		rxTest:expectEqual( expectedAction, action, "Expected action " .. expectedAction .. " but got " .. action )
	end

	--------------------------------------------------------------------------------
	-- Test 1: Abandoned Transition (any role -> abandoned status)
	--------------------------------------------------------------------------------

	-- From editor to abandoned
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	-- From contributor to abandoned
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'trial' },
		createState{ role = 'contributor', status = 'abandoned', entitlement = 'trial' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	-- From observer to abandoned
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	-- From viewer to abandoned
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	-- No previous state to abandoned
	expectTransition(
		nil,
		createState{ role = 'viewer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	--------------------------------------------------------------------------------
	-- Test 2: Editor Downgrade Transition (editor -> lower role)
	--------------------------------------------------------------------------------

	-- Editor to observer
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	-- Editor to viewer
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	-- Editor to contributor
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	-- Downgraded from editor without cache (first observation after downgrade)
	expectTransition(
		nil,
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', downgradedFromEditor = true },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	expectTransition(
		nil,
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription', downgradedFromEditor = true },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	--------------------------------------------------------------------------------
	-- Test 3: Permission Upgrade Transition (lower role -> higher role)
	--------------------------------------------------------------------------------

	-- No previous role to contributor
	expectTransition(
		nil,
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- No previous role to editor
	expectTransition(
		nil,
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- Observer to contributor
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- Observer to editor
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- Viewer to contributor
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- Viewer to editor
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	-- Contributor to editor
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

	--------------------------------------------------------------------------------
	-- Test 4: Entitlement Recovery Transition (bad entitlement -> valid)
	--------------------------------------------------------------------------------

	-- Editor with invalid entitlement to trial
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'trial' },
		Action.CLEAR_PERMISSION_ERRORS,
		'entitlement_recovery'
	)

	-- Editor with invalid entitlement to subscription
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'entitlement_recovery'
	)

	-- Editor with trial_expired to trial
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'trial_expired' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'trial' },
		Action.CLEAR_PERMISSION_ERRORS,
		'entitlement_recovery'
	)

	-- Editor with subscription_expired to subscription
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription_expired' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'entitlement_recovery'
	)

	-- Should NOT trigger for non-editor roles
	local action = determineAction(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'trial' }
	)
	-- TODO: expectation
--	rxTest:expectNotEqual( 'entitlement_recovery', name, "Entitlement recovery should not trigger for contributor" )

	--------------------------------------------------------------------------------
	-- Test 5: Observer Can Upload Transition (observer with upload permission)
	--------------------------------------------------------------------------------

	-- Observer with upload permission
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Editor with upload permission (role enabled)
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Contributor with upload permission (role enabled)
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS
	)

	--------------------------------------------------------------------------------
	-- Test 6: Role Enabled No Upload (observer without upload permission)
	--------------------------------------------------------------------------------

	-- Observer without upload permission
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		Action.NO_ACTION
	)

	-- Editor without upload permission (role enabled)
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		Action.NO_ACTION
	)

	--------------------------------------------------------------------------------
	-- Test 7: Transition Priority (abandoned takes precedence over everything)
	--------------------------------------------------------------------------------

	-- Abandoned should win over editor downgrade
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	-- Abandoned should win over permission upgrade
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	--------------------------------------------------------------------------------
	-- Test 8: Default/No-Op Cases
	--------------------------------------------------------------------------------

	-- Same state (no transition)
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.NO_ACTION
	)

	-- Viewer (disabled role) without changes
	local action = determineAction(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' }
	)
	-- Viewer won't match any transition since role is not enabled
	rxTest:expectEqual( Action.NO_ACTION, action, "Viewer with no changes should result in NO_ACTION" )

	--------------------------------------------------------------------------------
	-- Test 9: Edge Cases
	--------------------------------------------------------------------------------

	-- Lateral move (observer to observer) - no transition
	local action = determineAction(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' }
	)
	-- Observer has role enabled, so it will match observer_can_upload or role_enabled_no_upload
	rxTest:expectTrue( action == Action.CLEAR_PERMISSION_ERRORS or action == Action.NO_ACTION,
		"Observer with no changes should match enabled role transitions" )

	-- Contributor to contributor (no change)
	local action = determineAction(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' }
	)
	-- Contributor has role enabled
	rxTest:expectTrue( action == Action.CLEAR_PERMISSION_ERRORS or action == Action.NO_ACTION,
		"Contributor with no changes should match enabled role transitions" )

	-- First observation (nil previous state) for each role
	expectTransition(
		nil,
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS,
		'observer_can_upload'
	)

	expectTransition(
		nil,
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		Action.NO_ACTION,
		'role_enabled_no_upload'
	)

	--------------------------------------------------------------------------------
	-- Test 10: Complex Transition Scenarios
	--------------------------------------------------------------------------------

	-- Multiple factors changing at once: downgrade AND abandoned
	-- (abandoned should win due to priority)
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA,
		'abandoned'
	)

	-- Downgrade AND entitlement issue
	-- (downgrade should win due to priority)
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'invalid' },
		Action.PURGE_EDIT_FILES,
		'editor_downgrade'
	)

	-- Upgrade AND entitlement recovery
	-- (upgrade should win due to priority)
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS,
		'permission_upgrade'
	)

end

--------------------------------------------------------------------------------

--[[
Unit tests for state machine when observer visibility is disabled.
Tests transitions that should work regardless of observer capability,
and verifies that observer-specific transitions are correctly bypassed.
]]
function WFCatSpaceFeedsManagerStateMachineTest.rxTestStateMachineTransitionsWithObserverDisabled_testSerially( rxTest )

	-- Explicitly disable observer visibility
	WFCapabilities.setCapability( "enableObserverVisibility", nil )

	-- Reset the capability to nil when done
	rxTest:finally( function()
		WFCapabilities.setCapability( "enableObserverVisibility", nil )
	end )

	-- Import state machine functions
	local createState = WFCatSpaceFeedsManagerStateMachine.createSpaceUserState
	local determineAction = WFCatSpaceFeedsManagerStateMachine.determineAction
	local Action = WFCatSpaceFeedsManagerStateMachine.kValidActions

	-- Helper to test a transition
	-- Parameters represent: FROM currentState TO targetState
	local function expectTransition( currentState, targetState, expectedAction )
		local action = determineAction( currentState, targetState )
		rxTest:expectEqual( expectedAction, action, "Expected action " .. expectedAction .. " but got " .. action )                
	end

	--------------------------------------------------------------------------------
	-- Test 1: Abandoned Transition (any role -> abandoned status)
	--------------------------------------------------------------------------------

	-- From editor to abandoned
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	-- From contributor to abandoned
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'trial' },
		createState{ role = 'contributor', status = 'abandoned', entitlement = 'trial' },
		Action.PURGE_ALL_SPACE_DATA
	)

	-- From viewer to abandoned
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	-- Observer to abandoned (even when observer disabled, abandoned should still trigger)
	expectTransition(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	--------------------------------------------------------------------------------
	-- Test 2: Editor Downgrade Transition (editor -> lower role)
	-- Note: Observer downgrade won't match when observer is disabled
	--------------------------------------------------------------------------------

	-- Editor to viewer
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		Action.PURGE_EDIT_FILES
	)

	-- Editor to contributor
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.PURGE_EDIT_FILES
	)

	-- Editor to observer should NOT match editor_downgrade when observer is disabled
	-- Instead, it should match a different transition or default
	local action = determineAction(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' }
	)
	-- TODO: create a functional expectation here
--	rxTest:expectNotEqual( 'editor_downgrade', name,
--		"Editor to observer should not match editor_downgrade when observer disabled" )

	--------------------------------------------------------------------------------
	-- Test 3: Permission Upgrade Transition (lower role -> higher role)
	-- Note: Observer upgrades won't match when observer is disabled
	--------------------------------------------------------------------------------

	-- No previous role to contributor
	expectTransition(
		nil,
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- No previous role to editor
	expectTransition(
		nil,
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Viewer to contributor
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Viewer to editor
	expectTransition(
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Contributor to editor
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Observer to contributor should NOT match permission_upgrade when observer is disabled
	local action = determineAction(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription' }
	)
	-- TODO: create functional expectation
--	rxTest:expectNotEqual( 'permission_upgrade', name,
--		"Observer to contributor should not match permission_upgrade when observer disabled" )

	--------------------------------------------------------------------------------
	-- Test 4: Entitlement Recovery Transition (bad entitlement -> valid)
	--------------------------------------------------------------------------------

	-- Editor with invalid entitlement to trial
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'trial' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Editor with invalid entitlement to subscription
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'invalid' },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		Action.CLEAR_PERMISSION_ERRORS
	)

	--------------------------------------------------------------------------------
	-- Test 5: Observer Role Behavior When Disabled
	--------------------------------------------------------------------------------

	-- Observer with no previous state should not match any specific transition
	local action = determineAction(
		nil,
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription' }
	)

	-- TODO: Expectation
--	rxTest:expectEqual( 'default', name,
--		"Observer with no previous state should match default when observer disabled" )

	-- Observer without upload permission should not match role_enabled_no_upload
	local action = determineAction(
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		createState{ role = 'observer', status = 'accepted', entitlement = 'subscription', canObserverUpload = false }
	)
	-- TODO: Expectation
--	rxTest:expectEqual( 'default', name,
--		"Observer transitions should match default when observer disabled" )

	--------------------------------------------------------------------------------
	-- Test 6: Enabled Roles Still Work
	--------------------------------------------------------------------------------

	-- Editor with upload permission
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Contributor with upload permission
	expectTransition(
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription', canObserverUpload = false },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'subscription', canObserverUpload = true },
		Action.CLEAR_PERMISSION_ERRORS
	)

	-- Viewer (enabled role) matches role_enabled_no_upload
	expectTransition(
		nil,
		createState{ role = 'viewer', status = 'accepted', entitlement = 'subscription' },
		Action.NO_ACTION
	)

	--------------------------------------------------------------------------------
	-- Test 7: Complex Transition Scenarios
	--------------------------------------------------------------------------------

	-- Abandoned still takes precedence
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'viewer', status = 'abandoned', entitlement = 'subscription' },
		Action.PURGE_ALL_SPACE_DATA
	)

	-- Downgrade AND entitlement issue
	expectTransition(
		createState{ role = 'editor', status = 'accepted', entitlement = 'subscription' },
		createState{ role = 'contributor', status = 'accepted', entitlement = 'invalid' },
		Action.PURGE_EDIT_FILES
	)

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSpaceFeedsManagerStateMachineTest', WFCatSpaceFeedsManagerStateMachineTest )
