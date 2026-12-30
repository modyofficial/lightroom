--[[----------------------------------------------------------------------------

WFCatSpaceFeedsManagerStateMachine.lua

Pure functional state machine for managing space user state transitions.

This module provides pure functions for:
  - Creating space user state snapshots
  - Querying state properties
  - Determining actions based on state transitions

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

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'

	-- WF.oz_client.managed_catalog
local WFCatCollaboration = require 'WFCatCollaboration'
local WFCatCollaborationConstants = require 'WFCatCollaborationConstants'

	-- WF.core.logger
local WFLogger = require 'WFLogger'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFCatSpaceFeedsManagerStateMachine' )

--------------------------------------------------------------------------------

local KSTableUtils_derefOpt = assert( KSTableUtils.derefOpt )

--------------------------------------------------------------------------------

local kAbandoned = 'abandoned'
local kAccepted = 'accepted'
	-- http://apidocs.adbecrsl.com/v2/data-model/space_user/index.html

--============================================================================--
-- Space User State Machine
--============================================================================--

--[[
This state machine manages space user state transitions and determines
appropriate actions based on changes in:
  - User role (viewer, observer, contributor, editor)
  - Space status (accepted, abandoned)
  - Entitlement status (trial, subscription, invalid, expired)
  - Upload permissions (for observers)

State transitions are tracked explicitly using SpaceUserState snapshots,
making the logic clear, testable, and debuggable.
]]

-- Define explicit actions the state machine can recommend
local kValidActions = {
	PURGE_ALL_SPACE_DATA = 1,
	PURGE_EDIT_FILES = 2,
	CLEAR_PERMISSION_ERRORS = 3,
	NO_ACTION = 4,
}

--------------------------------------------------------------------------------
-- Space User State Structure
--------------------------------------------------------------------------------

--[[
Creates a new SpaceUserState snapshot.

@param params - Table containing:
	- role: string (viewer, observer, contributor, editor)
	- status: string (accepted, abandoned)
	- entitlement: string (valid, invalid, trial, subscription, trial_expired, subscription_expired)
	- canObserverUpload: boolean
	- downgradedFromEditor: boolean

@return SpaceUserState table
]]
local function createSpaceUserState( params )
	return {
		role = params.role,
		status = params.status,
		entitlement = params.entitlement or 'invalid',
		canObserverUpload = params.canObserverUpload or false,
		downgradedFromEditor = params.downgradedFromEditor or false,
	}
end

--------------------------------------------------------------------------------
-- State Property Helpers
--------------------------------------------------------------------------------

local function isAbandoned( state )
	return state and state.status == kAbandoned
end

local function isEditor( state )
	return state and state.role == WFCatCollaborationConstants.kRoles.editor
end

local function isContributor( state )
	return state and state.role == WFCatCollaborationConstants.kRoles.contributor
end

local function isObserver( state )
	return state
		and state.role == WFCatCollaborationConstants.kRoles.observer
		and WFCatCollaboration.isRoleEnabled( state.role )
end

local function isViewer( state )
	return state and state.role == WFCatCollaborationConstants.kRoles.viewer
end

local function hasRoleEnabled( state )
	return state and WFCatCollaboration.isRoleEnabled( state.role )
end

local function hasEntitlementIssue( state )
	return state
		and ( state.entitlement == 'invalid'
			or state.entitlement == 'trial_expired'
			or state.entitlement == 'subscription_expired' )
end

local function hasValidEntitlement( state )
	return state
		and ( state.entitlement == 'trial' or state.entitlement == 'subscription' )
end

--------------------------------------------------------------------------------
-- State Transition Table
--------------------------------------------------------------------------------

--[[
This table defines all legal state transitions and their corresponding actions.
Each entry specifies:
  - matches: Function that returns true if this transition applies
  - action: The action to take when this transition is triggered

Transitions are checked in priority order (top to bottom).
]]

local stateTransitions = {

	-- Transition: Space abandoned (any role -> abandoned status)
	{                
		matches = function( _, targetState )
			return isAbandoned( targetState )
		end,
		action = kValidActions.PURGE_ALL_SPACE_DATA,
	},

	-- Transition: Editor downgrade (editor -> observer/viewer/contributor)
	{
		matches = function( currentState, targetState )
			local wasEditor = isEditor( currentState )
			local downgradedWithoutCache = targetState.downgradedFromEditor and not currentState
			local nowLowerRole = isObserver( targetState )
				or isViewer( targetState )
				or isContributor( targetState )
			return ( wasEditor or downgradedWithoutCache ) and nowLowerRole
		end,
		action = kValidActions.PURGE_EDIT_FILES,
	},

	-- Transition: Permission upgrade (lower role -> contributor/editor)
	{
		matches = function( currentState, targetState )
			-- Pattern 1: No role or observer/viewer -> contributor/editor
			local wasLowerRole = not currentState
				or isObserver( currentState )
				or isViewer( currentState )
			local nowHigherRole = isContributor( targetState ) or isEditor( targetState )

			-- Pattern 2: Contributor -> editor
			local wasContributor = isContributor( currentState )
			local nowEditor = isEditor( targetState )

			return ( wasLowerRole and nowHigherRole ) or ( wasContributor and nowEditor )
		end,
		action = kValidActions.CLEAR_PERMISSION_ERRORS,
	},

	-- Transition: Entitlement recovery (editor with bad entitlement -> valid entitlement)
	{
		matches = function( currentState, targetState )
			return isEditor( targetState )
				and hasEntitlementIssue( currentState )
				and hasValidEntitlement( targetState )
		end,
		action = kValidActions.CLEAR_PERMISSION_ERRORS,
	},

	-- Transition: Observer upload permission granted
	{
		matches = function( _, targetState )
			return hasRoleEnabled( targetState ) and targetState.canObserverUpload
		end,
		action = kValidActions.CLEAR_PERMISSION_ERRORS,
	},

	-- Transition: Role enabled but no upload permission
	{
		matches = function( _, targetState )
			return hasRoleEnabled( targetState ) and not targetState.canObserverUpload
		end,
		action = kValidActions.NO_ACTION,
	},

}

--------------------------------------------------------------------------------

--[[
Determines which action should be taken based on state transition.

Iterates through the stateTransitions table in priority order and returns
the action for the first matching transition.

@param currentState - SpaceUserState (current/from state, may be nil for first time)
@param targetState - SpaceUserState (target/to state from doc)
@param spaceId - (optional) Space ID for logging context

@return action: string (one of kValidActions values)
]]
local function determineAction( currentState, targetState, spaceId )

	-- Find first matching transition in priority order
	for _, transition in ipairs( stateTransitions ) do
		if transition.matches( currentState, targetState ) then

			-- Log state machine transition
			if spaceId then
				logger:debugf( "[STATE MACHINE] Space %s: Action=%s, (role: %s→%s, status=%s, entitlement: %s→%s)",
					spaceId,
					transition.action,
					currentState and currentState.role or "nil",
					targetState.role,
					targetState.status,
					currentState and currentState.entitlement or "nil",
					targetState.entitlement )
			end

			return transition.action
		end
	end

	-- No transition matched - log as default
	if spaceId then
		logger:debugf( "[STATE MACHINE] Space %s: Action=%s, (role: %s→%s, status=%s, entitlement: %s→%s)",
			spaceId,
			kValidActions.NO_ACTION,
			currentState and currentState.role or "nil",
			targetState.role,
			targetState.status,
			currentState and currentState.entitlement or "nil",
			targetState.entitlement )
	end

	return kValidActions.NO_ACTION
end

--------------------------------------------------------------------------------

--[[
Creates a state from document fields.

Extracts relevant fields from space user, entitlement, and space documents
and constructs a SpaceUserState snapshot.

@param spaceUserDoc - Space user document (may be nil)
@param entitlement - Entitlement document (may be nil)
@param spaceDoc - Space document (may be nil)

@return SpaceUserState table
]]
local function createStateFromDocument( spaceUserDoc, entitlement, spaceDoc )

	local spaceUserRole = KSTableUtils_derefOpt( spaceUserDoc, 'role' )
	local spaceUserStatus = KSTableUtils_derefOpt( spaceUserDoc, 'status' )
	local entitlementStatus = KSTableUtils_derefOpt( entitlement, 'status' ) or 'invalid'
	local downgradedFromEditorRole = KSTableUtils_derefOpt( spaceUserDoc, '_localOnly', 'universal', 'downgradedFromEditorRole' ) or false
	local openUntilDate = KSTableUtils_derefOpt( spaceDoc, 'open_upload_until' )
	local canObserverUpload = WFCatCollaboration.isSpaceOpenForUploads( openUntilDate )

	return createSpaceUserState( {
		role = spaceUserRole,
		status = spaceUserStatus,
		entitlement = entitlementStatus,
		canObserverUpload = canObserverUpload,
		downgradedFromEditor = downgradedFromEditorRole,
	} )
end

--------------------------------------------------------------------------------

--[[
Executes a state transition: determines action, executes it, and returns result.

This encapsulates the full transition pattern:
1. Determine which action to take
2. Execute the action via the provided executor
3. Return result with state information

@param currentState - SpaceUserState (current/from state, may be nil)
@param targetState - SpaceUserState (target/to state)
@param spaceId - Space ID for logging context
@param actionExecutor - Function that takes an action and returns an Observable

@return Observable that emits { newState, action }
]]
local function executeTransition( currentState, targetState, spaceId, actionExecutor )

	local action = determineAction( currentState, targetState, spaceId )

	return actionExecutor( action )
		:map( function( result )
			-- Transition completed successfully
			return {
				newState = targetState,
				action = action,
			}
		end )
end

--------------------------------------------------------------------------------

return {
	-- Action constants
	kValidActions = kValidActions,

	-- State creation
	createSpaceUserState = createSpaceUserState,
	createStateFromDocument = createStateFromDocument,

	-- State property helpers
	isAbandoned = isAbandoned,
	isEditor = isEditor,
	isContributor = isContributor,
	isObserver = isObserver,
	isViewer = isViewer,
	hasRoleEnabled = hasRoleEnabled,
	hasEntitlementIssue = hasEntitlementIssue,
	hasValidEntitlement = hasValidEntitlement,

	-- Core state machine
	determineAction = determineAction,
	executeTransition = executeTransition,
	stateTransitions = stateTransitions,
}
