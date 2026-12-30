--[[----------------------------------------------------------------------------

WFCatSyncClientStateMachine.lua

Pure functional state machine for managing WFCatSyncClient sync mode transitions.

This module provides pure functions for:
  - Creating sync mode state snapshots
  - Querying state properties
  - Determining actions based on sync mode transitions

All functions are stateless and can be safely used for testing, serialization,
and integration without metatable concerns.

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

----------------------------------------------------------------------------]]--

	-- WF.core.logger
local WFLogger = require 'WFLogger'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFCatSyncClientStateMachine' )
	-- logger:setLevel( 'debug' )

--------------------------------------------------------------------------------

-- Sync mode constants
local kSyncModes = {
	stopped = 'stopped',
	normal = 'normal',
	residual = 'residual',
	freemiumSharing = 'freemiumSharing',
	spaceMetadataFreemium = 'spaceMetadataFreemium',
}

--============================================================================--
-- Sync Mode State Machine
--============================================================================--

--[[
This state machine manages sync mode state transitions and determines
appropriate actions based on changes in sync mode.

Sync modes control which components are active:
  - stopped: Nothing running
  - normal: Full sync (puller + pusher + spaces + notifications)
  - residual: Read-only sync (puller + spaces + notifications, NO pusher)
  - freemiumSharing: Selective sync (puller + selective pusher + spaces + notifications)
  - spaceMetadataFreemium: Space-only sync (spaces + notifications, NO catalog sync)

State transitions are tracked explicitly using SyncModeState snapshots,
making the logic clear, testable, and debuggable.
]]

-- Define explicit actions the state machine can recommend
-- Action names encode the transition context for clarity:
--   - [SOURCE]_TO_[TARGET]_[WHAT] format where helpful
--   - Or [WHAT]_[CONTEXT] for actions used by multiple transitions
local ValidActions = {
	-- Full lifecycle transitions (stopped ↔ active states)
	FULL_SHUTDOWN = 1,
	FULL_STARTUP_NORMAL = 2,
	FULL_STARTUP_RESIDUAL = 3,
	FULL_STARTUP_FREEMIUM_SHARING = 4,
	FULL_STARTUP_SPACE_METADATA_FREEMIUM = 5,

	-- Pusher mode transitions
	-- (residual → normal: turn on stopped pusher)
	RESIDUAL_TO_NORMAL_START_FULL_PUSHER = 6,

	-- (freemiumSharing → normal: switch from selective to full pusher)
	FREEMIUM_TO_NORMAL_SWITCH_TO_FULL_PUSHER = 7,

	-- (residual → freemiumSharing: turn on selective pusher)
	RESIDUAL_TO_FREEMIUM_START_SELECTIVE_PUSHER = 8,

	-- (normal → residual OR freemiumSharing → residual: turn off pusher)
	STOP_PUSHER = 9,

	-- (normal → freemiumSharing: switch from full to selective pusher)
	NORMAL_TO_FREEMIUM_SWITCH_TO_SELECTIVE_PUSHER = 10,

	-- Catalog sync transitions (from spaceMetadataFreemium mode)
	-- (spaceMetadataFreemium → normal: enable puller + full pusher)
	SPACE_TO_NORMAL_START_CATALOG_SYNC_FULL_PUSHER = 11,

	-- (spaceMetadataFreemium → freemiumSharing: enable puller + selective pusher)
	SPACE_TO_FREEMIUM_START_CATALOG_SYNC_SELECTIVE_PUSHER = 12,

	-- (spaceMetadataFreemium → residual: enable puller only, no pusher)
	SPACE_TO_RESIDUAL_START_PULLER_ONLY = 13,

	-- (any → spaceMetadataFreemium: stop puller + pusher, keep spaces)
	STOP_CATALOG_SYNC_KEEP_SPACES = 14,

	-- No change
	NO_ACTION = 0,
}

--------------------------------------------------------------------------------
-- Sync Mode State Structure
--------------------------------------------------------------------------------

--[[
Creates a new SyncModeState snapshot.

@param params - Table containing:
	- mode: string (stopped, normal, residual, freemiumSharing, spaceMetadataFreemium)

@return SyncModeState table
]]
local function createSyncModeState( params )
	local mode = params.mode

	-- Validate mode
	local validMode = false
	for _, validModeValue in pairs( kSyncModes ) do
		if mode == validModeValue then
			validMode = true
			break
		end
	end

	assert( validMode, "Invalid sync mode: " .. tostring( mode ) )

	return {
		mode = mode,
	}
end

--------------------------------------------------------------------------------
-- State Property Helpers
--------------------------------------------------------------------------------

local function isStopped( state )
	return not state or state.mode == kSyncModes.stopped
end

local function isNormal( state )
	return state and state.mode == kSyncModes.normal or false
end

local function isResidual( state )
	return state and state.mode == kSyncModes.residual or false
end

local function isFreemiumSharing( state )
	return state and state.mode == kSyncModes.freemiumSharing or false
end

local function isSpaceMetadataFreemium( state )
	return state and state.mode == kSyncModes.spaceMetadataFreemium or false
end

--------------------------------------------------------------------------------
-- State Transition Table
--------------------------------------------------------------------------------

--[[
This table defines all legal state transitions and their corresponding actions.
Each entry specifies:
  - name: Human-readable transition name
  - matches: Function that returns true if this transition applies
  - action: The action to take when this transition is triggered

Transitions are checked in priority order (top to bottom).
]]

local stateTransitions = {

	-- Transition: Already in target state (no-op)
	{
		name = 'no_change',
		matches = function( currentState, targetState )
			return currentState and targetState and currentState.mode == targetState.mode
		end,
		action = ValidActions.NO_ACTION,
	},

	--------------------------------------------------------------------------------
	-- Transitions TO stopped (from any state)
	--------------------------------------------------------------------------------

	{
		name = 'shutdown',
		matches = function( currentState, targetState )
			return currentState and not isStopped( currentState ) and isStopped( targetState )
		end,
		action = ValidActions.FULL_SHUTDOWN,
	},

	--------------------------------------------------------------------------------
	-- Transitions FROM stopped (to any active state)
	--------------------------------------------------------------------------------

	{
		name = 'startup_normal',
		matches = function( currentState, targetState )
			return isStopped( currentState ) and isNormal( targetState )
		end,
		action = ValidActions.FULL_STARTUP_NORMAL,
	},

	{
		name = 'startup_residual',
		matches = function( currentState, targetState )
			return isStopped( currentState ) and isResidual( targetState )
		end,
		action = ValidActions.FULL_STARTUP_RESIDUAL,
	},

	{
		name = 'startup_freemium_sharing',
		matches = function( currentState, targetState )
			return isStopped( currentState ) and isFreemiumSharing( targetState )
		end,
		action = ValidActions.FULL_STARTUP_FREEMIUM_SHARING,
	},

	{
		name = 'startup_space_metadata_freemium',
		matches = function( currentState, targetState )
			return isStopped( currentState ) and isSpaceMetadataFreemium( targetState )
		end,
		action = ValidActions.FULL_STARTUP_SPACE_METADATA_FREEMIUM,
	},

	--------------------------------------------------------------------------------
	-- Transitions between normal ↔ residual (pusher on/off)
	--------------------------------------------------------------------------------

	{
		name = 'normal_to_residual',
		matches = function( currentState, targetState )
			return isNormal( currentState ) and isResidual( targetState )
		end,
		action = ValidActions.STOP_PUSHER,
	},

	{
		name = 'residual_to_normal',
		matches = function( currentState, targetState )
			return isResidual( currentState ) and isNormal( targetState )
		end,
		action = ValidActions.RESIDUAL_TO_NORMAL_START_FULL_PUSHER,
	},

	--------------------------------------------------------------------------------
	-- Transitions between normal ↔ freemiumSharing (pusher mode switch)
	--------------------------------------------------------------------------------

	{
		name = 'normal_to_freemium_sharing',
		matches = function( currentState, targetState )
			return isNormal( currentState ) and isFreemiumSharing( targetState )
		end,
		action = ValidActions.NORMAL_TO_FREEMIUM_SWITCH_TO_SELECTIVE_PUSHER,
	},

	{
		name = 'freemium_sharing_to_normal',
		matches = function( currentState, targetState )
			return isFreemiumSharing( currentState ) and isNormal( targetState )
		end,
		action = ValidActions.FREEMIUM_TO_NORMAL_SWITCH_TO_FULL_PUSHER,
	},

	--------------------------------------------------------------------------------
	-- Transitions between residual ↔ freemiumSharing (enable/disable selective pusher)
	--------------------------------------------------------------------------------

	{
		name = 'residual_to_freemium_sharing',
		matches = function( currentState, targetState )
			return isResidual( currentState ) and isFreemiumSharing( targetState )
		end,
		action = ValidActions.RESIDUAL_TO_FREEMIUM_START_SELECTIVE_PUSHER,
	},

	{
		name = 'freemium_sharing_to_residual',
		matches = function( currentState, targetState )
			return isFreemiumSharing( currentState ) and isResidual( targetState )
		end,
		action = ValidActions.STOP_PUSHER,
	},

	--------------------------------------------------------------------------------
	-- Transitions TO spaceMetadataFreemium (disable catalog sync, keep spaces)
	--------------------------------------------------------------------------------

	{
		name = 'normal_to_space_metadata_freemium',
		matches = function( currentState, targetState )
			return isNormal( currentState ) and isSpaceMetadataFreemium( targetState )
		end,
		action = ValidActions.STOP_CATALOG_SYNC_KEEP_SPACES,
	},

	{
		name = 'residual_to_space_metadata_freemium',
		matches = function( currentState, targetState )
			return isResidual( currentState ) and isSpaceMetadataFreemium( targetState )
		end,
		action = ValidActions.STOP_CATALOG_SYNC_KEEP_SPACES,
	},

	{
		name = 'freemium_sharing_to_space_metadata_freemium',
		matches = function( currentState, targetState )
			return isFreemiumSharing( currentState ) and isSpaceMetadataFreemium( targetState )
		end,
		action = ValidActions.STOP_CATALOG_SYNC_KEEP_SPACES,
	},

	--------------------------------------------------------------------------------
	-- Transitions FROM spaceMetadataFreemium (enable catalog sync)
	--------------------------------------------------------------------------------

	{
		name = 'space_metadata_freemium_to_normal',
		matches = function( currentState, targetState )
			return isSpaceMetadataFreemium( currentState ) and isNormal( targetState )
		end,
		action = ValidActions.SPACE_TO_NORMAL_START_CATALOG_SYNC_FULL_PUSHER,
	},

	{
		name = 'space_metadata_freemium_to_residual',
		matches = function( currentState, targetState )
			return isSpaceMetadataFreemium( currentState ) and isResidual( targetState )
		end,
		action = ValidActions.SPACE_TO_RESIDUAL_START_PULLER_ONLY,
	},

	{
		name = 'space_metadata_freemium_to_freemium_sharing',
		matches = function( currentState, targetState )
			return isSpaceMetadataFreemium( currentState ) and isFreemiumSharing( targetState )
		end,
		action = ValidActions.SPACE_TO_FREEMIUM_START_CATALOG_SYNC_SELECTIVE_PUSHER,
	},

}

--------------------------------------------------------------------------------

--[[
Determines which action should be taken based on state transition.

Iterates through the stateTransitions table in priority order and returns
the action for the first matching transition.

@param currentState - SyncModeState (current/from state, may be nil for first time)
@param targetState - SyncModeState (target/to state)
@param context - (optional) Context for logging (e.g., "WFCatSyncClient")

@return action: string (one of ValidActions values)
@return transitionName: string (name of matched transition for logging)
]]
local function determineAction( currentState, targetState, context )

	-- Find first matching transition in priority order
	for _, transition in ipairs( stateTransitions ) do
		if transition.matches( currentState, targetState ) then

			-- Log state machine transition
			if context then
				logger:debugf( "[STATE MACHINE] %s: Action=%s, transition=%s (mode: %s → %s)",
					tostring( context ),
					transition.action,
					transition.name,
					currentState and currentState.mode or "nil",
					targetState.mode )
			end

			return transition.action, transition.name
		end
	end

	-- No transition matched - log as default
	if context then
		logger:debugf( "[STATE MACHINE] %s: Action=%s, transition=%s (mode: %s → %s)",
			tostring( context ),
			ValidActions.NO_ACTION,
			'default',
			currentState and currentState.mode or "nil",
			targetState.mode )
	end

	return ValidActions.NO_ACTION, 'default'
end

--------------------------------------------------------------------------------

--[[
Executes a state transition: determines action, executes it, and returns result.

This encapsulates the full transition pattern:
1. Determine which action to take
2. Execute the action via the provided executor
3. Return result with state information

@param currentState - SyncModeState (current/from state, may be nil)
@param targetState - SyncModeState (target/to state)
@param context - Context for logging
@param actionExecutor - Function that takes an action and returns an Observable

@return Observable that emits { success, newState, action, transition }
]]
local function executeTransition( currentState, targetState, context, actionExecutor )

	local action, transitionName = determineAction( currentState, targetState, context )

	return actionExecutor( action )
		:map( function( result )
			-- Transition completed successfully
			return {
				success = true,
				newState = targetState,
				action = action,
				transition = transitionName,
			}
		end )
end

--------------------------------------------------------------------------------

return {
	-- Sync mode constants
	kSyncModes = kSyncModes,

	-- Action constants
	ValidActions = ValidActions,

	-- State creation
	createSyncModeState = createSyncModeState,

	-- State property helpers
	isStopped = isStopped,
	isNormal = isNormal,
	isResidual = isResidual,
	isFreemiumSharing = isFreemiumSharing,
	isSpaceMetadataFreemium = isSpaceMetadataFreemium,

	-- Core state machine
	determineAction = determineAction,
	executeTransition = executeTransition,
	stateTransitions = stateTransitions,
}
