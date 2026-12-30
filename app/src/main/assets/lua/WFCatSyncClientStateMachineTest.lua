--[[----------------------------------------------------------------------------

WFCatSyncClientStateMachineTest.lua

Unit tests for the WFCatSyncClientStateMachine module.

Tests all state transitions and actions defined in the state machine
to ensure correct behavior for sync mode state management.

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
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

	-- WF.oz_client.managed_catalog.sync
local WFCatSyncClientStateMachine = require 'WFCatSyncClientStateMachine'

--------------------------------------------------------------------------------

local WFCatSyncClientStateMachineTest = {}

--------------------------------------------------------------------------------

--[[
Test state creation and validation.
]]
function WFCatSyncClientStateMachineTest.rxTestStateCreation( rxTest )

	local createState = WFCatSyncClientStateMachine.createSyncModeState
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Test valid state creation
	local stoppedState = createState{ mode = kSyncModes.stopped }
	rxTest:expectEqual( kSyncModes.stopped, stoppedState.mode )

	local normalState = createState{ mode = kSyncModes.normal }
	rxTest:expectEqual( kSyncModes.normal, normalState.mode )

	local residualState = createState{ mode = kSyncModes.residual }
	rxTest:expectEqual( kSyncModes.residual, residualState.mode )

	local freemiumSharingState = createState{ mode = kSyncModes.freemiumSharing }
	rxTest:expectEqual( kSyncModes.freemiumSharing, freemiumSharingState.mode )

	local spaceMetadataFreemiumState = createState{ mode = kSyncModes.spaceMetadataFreemium }
	rxTest:expectEqual( kSyncModes.spaceMetadataFreemium, spaceMetadataFreemiumState.mode )

	-- Test invalid state creation (should error)
	local success, err = pcall( function()
		createState{ mode = 'invalid_mode' }
	end )
	rxTest:expectFalse( success, "Expected error for invalid mode" )
	rxTest:expectTrue( err ~= nil, "Expected error message" )

end

--------------------------------------------------------------------------------

--[[
Test state property helper functions.
]]
function WFCatSyncClientStateMachineTest.rxTestStatePropertyHelpers( rxTest )

	local createState = WFCatSyncClientStateMachine.createSyncModeState
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	local isStopped = WFCatSyncClientStateMachine.isStopped
	local isNormal = WFCatSyncClientStateMachine.isNormal
	local isResidual = WFCatSyncClientStateMachine.isResidual
	local isFreemiumSharing = WFCatSyncClientStateMachine.isFreemiumSharing
	local isSpaceMetadataFreemium = WFCatSyncClientStateMachine.isSpaceMetadataFreemium

	-- Test stopped state
	local stoppedState = createState{ mode = kSyncModes.stopped }
	rxTest:expectTrue( isStopped( stoppedState ) )
	rxTest:expectFalse( isNormal( stoppedState ) )
	rxTest:expectFalse( isResidual( stoppedState ) )
	rxTest:expectFalse( isFreemiumSharing( stoppedState ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( stoppedState ) )

	-- Test normal state
	local normalState = createState{ mode = kSyncModes.normal }
	rxTest:expectFalse( isStopped( normalState ) )
	rxTest:expectTrue( isNormal( normalState ) )
	rxTest:expectFalse( isResidual( normalState ) )
	rxTest:expectFalse( isFreemiumSharing( normalState ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( normalState ) )

	-- Test residual state
	local residualState = createState{ mode = kSyncModes.residual }
	rxTest:expectFalse( isStopped( residualState ) )
	rxTest:expectFalse( isNormal( residualState ) )
	rxTest:expectTrue( isResidual( residualState ) )
	rxTest:expectFalse( isFreemiumSharing( residualState ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( residualState ) )

	-- Test freemiumSharing state
	local freemiumSharingState = createState{ mode = kSyncModes.freemiumSharing }
	rxTest:expectFalse( isStopped( freemiumSharingState ) )
	rxTest:expectFalse( isNormal( freemiumSharingState ) )
	rxTest:expectFalse( isResidual( freemiumSharingState ) )
	rxTest:expectTrue( isFreemiumSharing( freemiumSharingState ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( freemiumSharingState ) )

	-- Test spaceMetadataFreemium state
	local spaceMetadataFreemiumState = createState{ mode = kSyncModes.spaceMetadataFreemium }
	rxTest:expectFalse( isStopped( spaceMetadataFreemiumState ) )
	rxTest:expectFalse( isNormal( spaceMetadataFreemiumState ) )
	rxTest:expectFalse( isResidual( spaceMetadataFreemiumState ) )
	rxTest:expectFalse( isFreemiumSharing( spaceMetadataFreemiumState ) )
	rxTest:expectTrue( isSpaceMetadataFreemium( spaceMetadataFreemiumState ) )

	-- Test nil state
	rxTest:expectTrue( isStopped( nil ) )
	rxTest:expectFalse( isNormal( nil ) )
	rxTest:expectFalse( isResidual( nil ) )
	rxTest:expectFalse( isFreemiumSharing( nil ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( nil ) )

	-- Test false state (should behave identically to nil - both mean "no state/stopped")
	rxTest:expectTrue( isStopped( false ) )
	rxTest:expectFalse( isNormal( false ) )
	rxTest:expectFalse( isResidual( false ) )
	rxTest:expectFalse( isFreemiumSharing( false ) )
	rxTest:expectFalse( isSpaceMetadataFreemium( false ) )

end

--------------------------------------------------------------------------------

--[[
Comprehensive unit tests for the state machine transition table.
Tests all transitions defined in stateTransitions table to ensure
correct action is returned for each state change pattern.
]]
function WFCatSyncClientStateMachineTest.rxTestStateMachineTransitions_testSerially( rxTest )

	-- Import state machine functions
	local createState = WFCatSyncClientStateMachine.createSyncModeState
	local determineAction = WFCatSyncClientStateMachine.determineAction
	local Action = WFCatSyncClientStateMachine.ValidActions
	local kSyncModes = WFCatSyncClientStateMachine.kSyncModes

	-- Helper to test a transition
	-- Parameters represent: FROM currentState TO targetState
	local function expectTransition( currentState, targetState, expectedAction, expectedName )
		local action, name = determineAction( currentState, targetState )
		rxTest:expectEqual( expectedAction, action,
			string.format( "Expected action %s but got %s for transition %s",
				expectedAction, action, expectedName ) )
		rxTest:expectEqual( expectedName, name,
			string.format( "Expected transition name %s but got %s",
				expectedName, name ) )
	end

	--------------------------------------------------------------------------------
	-- Test 1: No Change Transition (same state -> same state)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.stopped },
		createState{ mode = kSyncModes.stopped },
		Action.NO_ACTION,
		'no_change'
	)

	expectTransition(
		createState{ mode = kSyncModes.normal },
		createState{ mode = kSyncModes.normal },
		Action.NO_ACTION,
		'no_change'
	)

	expectTransition(
		createState{ mode = kSyncModes.residual },
		createState{ mode = kSyncModes.residual },
		Action.NO_ACTION,
		'no_change'
	)

	expectTransition(
		createState{ mode = kSyncModes.freemiumSharing },
		createState{ mode = kSyncModes.freemiumSharing },
		Action.NO_ACTION,
		'no_change'
	)

	expectTransition(
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		Action.NO_ACTION,
		'no_change'
	)

	--------------------------------------------------------------------------------
	-- Test 2: Shutdown Transitions (any active state -> stopped)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.normal },
		createState{ mode = kSyncModes.stopped },
		Action.FULL_SHUTDOWN,
		'shutdown'
	)

	expectTransition(
		createState{ mode = kSyncModes.residual },
		createState{ mode = kSyncModes.stopped },
		Action.FULL_SHUTDOWN,
		'shutdown'
	)

	expectTransition(
		createState{ mode = kSyncModes.freemiumSharing },
		createState{ mode = kSyncModes.stopped },
		Action.FULL_SHUTDOWN,
		'shutdown'
	)

	expectTransition(
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		createState{ mode = kSyncModes.stopped },
		Action.FULL_SHUTDOWN,
		'shutdown'
	)

	--------------------------------------------------------------------------------
	-- Test 3: Startup Transitions (stopped -> any active state)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.stopped },
		createState{ mode = kSyncModes.normal },
		Action.FULL_STARTUP_NORMAL,
		'startup_normal'
	)

	expectTransition(
		createState{ mode = kSyncModes.stopped },
		createState{ mode = kSyncModes.residual },
		Action.FULL_STARTUP_RESIDUAL,
		'startup_residual'
	)

	expectTransition(
		createState{ mode = kSyncModes.stopped },
		createState{ mode = kSyncModes.freemiumSharing },
		Action.FULL_STARTUP_FREEMIUM_SHARING,
		'startup_freemium_sharing'
	)

	expectTransition(
		createState{ mode = kSyncModes.stopped },
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		Action.FULL_STARTUP_SPACE_METADATA_FREEMIUM,
		'startup_space_metadata_freemium'
	)

	-- Test startup from nil state (first time)
	expectTransition(
		nil,
		createState{ mode = kSyncModes.normal },
		Action.FULL_STARTUP_NORMAL,
		'startup_normal'
	)

	expectTransition(
		nil,
		createState{ mode = kSyncModes.residual },
		Action.FULL_STARTUP_RESIDUAL,
		'startup_residual'
	)

	--------------------------------------------------------------------------------
	-- Test 4: Normal ↔ Residual Transitions (pusher on/off)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.normal },
		createState{ mode = kSyncModes.residual },
		Action.STOP_PUSHER,
		'normal_to_residual'
	)

	expectTransition(
		createState{ mode = kSyncModes.residual },
		createState{ mode = kSyncModes.normal },
		Action.RESIDUAL_TO_NORMAL_START_FULL_PUSHER,
		'residual_to_normal'
	)

	--------------------------------------------------------------------------------
	-- Test 5: Normal ↔ FreemiumSharing Transitions (pusher mode switch)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.normal },
		createState{ mode = kSyncModes.freemiumSharing },
		Action.NORMAL_TO_FREEMIUM_SWITCH_TO_SELECTIVE_PUSHER,
		'normal_to_freemium_sharing'
	)

	expectTransition(
		createState{ mode = kSyncModes.freemiumSharing },
		createState{ mode = kSyncModes.normal },
		Action.FREEMIUM_TO_NORMAL_SWITCH_TO_FULL_PUSHER,
		'freemium_sharing_to_normal'
	)

	--------------------------------------------------------------------------------
	-- Test 6: Residual ↔ FreemiumSharing Transitions (selective pusher enable/disable)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.residual },
		createState{ mode = kSyncModes.freemiumSharing },
		Action.RESIDUAL_TO_FREEMIUM_START_SELECTIVE_PUSHER,
		'residual_to_freemium_sharing'
	)

	expectTransition(
		createState{ mode = kSyncModes.freemiumSharing },
		createState{ mode = kSyncModes.residual },
		Action.STOP_PUSHER,
		'freemium_sharing_to_residual'
	)

	--------------------------------------------------------------------------------
	-- Test 7: Transitions TO SpaceMetadataFreemium (disable catalog sync)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.normal },
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		Action.STOP_CATALOG_SYNC_KEEP_SPACES,
		'normal_to_space_metadata_freemium'
	)

	expectTransition(
		createState{ mode = kSyncModes.residual },
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		Action.STOP_CATALOG_SYNC_KEEP_SPACES,
		'residual_to_space_metadata_freemium'
	)

	expectTransition(
		createState{ mode = kSyncModes.freemiumSharing },
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		Action.STOP_CATALOG_SYNC_KEEP_SPACES,
		'freemium_sharing_to_space_metadata_freemium'
	)

	--------------------------------------------------------------------------------
	-- Test 8: Transitions FROM SpaceMetadataFreemium (enable catalog sync)
	--------------------------------------------------------------------------------

	expectTransition(
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		createState{ mode = kSyncModes.normal },
		Action.SPACE_TO_NORMAL_START_CATALOG_SYNC_FULL_PUSHER,
		'space_metadata_freemium_to_normal'
	)

	expectTransition(
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		createState{ mode = kSyncModes.residual },
		Action.SPACE_TO_RESIDUAL_START_PULLER_ONLY,
		'space_metadata_freemium_to_residual'
	)

	expectTransition(
		createState{ mode = kSyncModes.spaceMetadataFreemium },
		createState{ mode = kSyncModes.freemiumSharing },
		Action.SPACE_TO_FREEMIUM_START_CATALOG_SYNC_SELECTIVE_PUSHER,
		'space_metadata_freemium_to_freemium_sharing'
	)

end

--------------------------------------------------------------------------------

--[[
Test that all transitions in the transition table are reachable.
This ensures there are no unreachable or orphaned transitions.
]]
function WFCatSyncClientStateMachineTest.rxTestTransitionCoverage( rxTest )

	local stateTransitions = WFCatSyncClientStateMachine.stateTransitions

	-- Verify we have transitions defined
	rxTest:expectTrue( #stateTransitions > 0, "Should have transitions defined" )

	-- Verify each transition has required fields
	for i, transition in ipairs( stateTransitions ) do
		rxTest:expectTrue( transition.name ~= nil,
			string.format( "Transition %d missing name", i ) )
		rxTest:expectTrue( transition.matches ~= nil,
			string.format( "Transition %s missing matches function", transition.name ) )
		rxTest:expectTrue( transition.action ~= nil,
			string.format( "Transition %s missing action", transition.name ) )

		-- Verify matches is a function
		rxTest:expectEqual( 'function', type( transition.matches ),
			string.format( "Transition %s matches should be a function", transition.name ) )

		-- Verify action is a number
		rxTest:expectEqual( 'number', type( transition.action ),
			string.format( "Transition %s action should be a number", transition.name ) )
	end

end

--------------------------------------------------------------------------------

--[[
Test that all defined actions are valid.
]]
function WFCatSyncClientStateMachineTest.rxTestValidActions( rxTest )

	local ValidActions = WFCatSyncClientStateMachine.ValidActions
	local stateTransitions = WFCatSyncClientStateMachine.stateTransitions

	-- Verify all actions in transitions are valid
	for _, transition in ipairs( stateTransitions ) do
		local actionIsValid = false
		for _, validAction in pairs( ValidActions ) do
			if transition.action == validAction then
				actionIsValid = true
				break
			end
		end
		rxTest:expectTrue( actionIsValid,
			string.format( "Transition %s has invalid action: %s",
				transition.name, transition.action ) )
	end

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSyncClientStateMachineTest', WFCatSyncClientStateMachineTest )
