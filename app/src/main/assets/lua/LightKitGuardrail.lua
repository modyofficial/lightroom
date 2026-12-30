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

--[[----------------------------------------------------------------------------

LightKitGuardrail.lua

LightKit Phase 1 trust guardrail for the agent's DSLOz writes.

A removable validation layer that plugs into WFDslOzResolverRouter's approval
callback. It confines every catalog mutation the agent emits to a workspace
folder (a root-level collection_set) and categorically rejects metadata writes,
develop/edit-history changes, photo deletion, and anything outside that
workspace.

Enabled by default. Set 'LightKit.enabled' to 'false' or '0' to disable. The
sandbox folder name defaults to "00 Lightroom Assistant Scratch Folder" and is
overridable via the 'LightKit.sandboxFolderName' capability.

Removal: delete this file and the two reader lines in WFAgentHttpHandlers.lua
and NmbRootModel.lua that call isEnabled()/makeApprovalCallback().

------------------------------------------------------------------------------]]

local Rx             = require 'Rx'
local WFLogger       = require 'WFLogger'
local WFCapabilities = require 'WFCapabilities'

local Observable = Rx.Observable

--------------------------------------------------------------------------------

local logger = WFLogger( 'LightKitGuardrail' )

local kLightKitEnabledCapability       = 'LightKit.enabled'
local kLightKitSandboxFolderCapability = 'LightKit.sandboxFolderName'
local kDefaultSandboxFolderName        = '00 Lightroom Assistant Scratch Folder'

local function getSandboxFolderName()
	return WFCapabilities.getCapability( kLightKitSandboxFolderCapability )
		or kDefaultSandboxFolderName
end

--------------------------------------------------------------------------------

local LightKitGuardrail = {}

LightKitGuardrail.getSandboxFolderName = getSandboxFolderName

function LightKitGuardrail.isEnabled()
	local v = WFCapabilities.getCapability( kLightKitEnabledCapability )
	return v ~= 'false' and v ~= '0'
end

--------------------------------------------------------------------------------
-- Frozen-spec readers (mirror WFDslOzWFResolver's extractPkValues / body
-- shapes so we key our policy on exactly what the resolver will act on).
--------------------------------------------------------------------------------

-- Pull the target album id(s) out of a frozen put/del filter. Returns a
-- non-empty list of string ids, or nil if the filter is not a primary-key
-- match we recognise.
-- Keep in sync with WFDslOzWFResolver.extractPkValues / pkArrayLength, which
-- own the canonical node-shape definitions.
local function extractAlbumIds( filter )
	if filter == nil then return nil end

	local node
	if filter.type == "cond_pk" then
		node = filter.ref
	elseif filter.type == "cond_binop" and filter.op == "="
			and filter.field and #filter.field == 1
			and ( filter.field[ 1 ] == "id"
				or filter.field[ 1 ] == "albumId" ) then
		node = filter.value
	elseif filter.type == "cond_and" then
		return extractAlbumIds( filter.left )
			or extractAlbumIds( filter.right )
	else
		return nil
	end

	if node == nil then return nil end
	if node.type == "value_string" then return { node.value } end
	if node.type == "value_array" then
		local ids = {}
		for i, item in ipairs( node.items ) do
			if item.type ~= "value_string" then return nil end
			ids[ i ] = item.value
		end
		if #ids == 0 then return nil end
		return ids
	end
	return nil
end

-- The new parent id from a put body (create / reparent). Matches the resolver:
-- payload = body.payload or body; parent id = payload.parent.id.
local function bodyParentId( body )
	if type( body ) ~= "table" then return nil end
	local payload = type( body.payload ) == "table" and body.payload or body
	return payload.parent and payload.parent.id
end

-- The optional album a stack-create is scoped to. Matches writeStacksCreate.
local function stackAlbumId( body )
	if type( body ) ~= "table" then return nil end
	local payload = type( body.payload ) == "table" and body.payload or body
	local rawAlbum = payload.album or payload.albumId or payload.album_id
	return type( rawAlbum ) == "table" and rawAlbum.id or rawAlbum
end

--------------------------------------------------------------------------------

-- Build an approval callback bound to one wfCatalog and one chat run.
--
--   wfCatalog  the catalog the DSLOz runtime executes against.
--   notify     optional function( userMessage ) used to post a user-facing
--              notice when a write is blocked. Called on the execution thread;
--              implementations should marshal to the UI thread themselves.
--
-- Returns function( spec, body ) -> Observable<bool>, the shape
-- WFDslOzResolverRouter's gateApproval expects: emit true to approve; error
-- (Observable.throw) to deny with a custom, model-actionable reason.
function LightKitGuardrail.makeApprovalCallback( wfCatalog, notify )

	-- Resolved once per run so the folder name is stable across all writes.
	local sandboxFolderName = getSandboxFolderName()

	-- Per-run state, resolved lazily on the first write that needs it.
	local loaded = false
	local sandboxRootId = nil
	-- albumId -> parentId (false means a root-level album with no parent;
	-- nil means unknown to us). Seeded from the index, then kept current as
	-- we approve creates/reparents within the run.
	local parentById = {}

	-- Walk an album's parent chain; true iff it reaches (or is) the sandbox
	-- root. Unknown ids and chains that bottom out elsewhere return false.
	local function reachesRoot( id )
		if sandboxRootId == nil then return false end
		local seen = {}
		local cur = id
		while cur ~= nil and cur ~= false and not seen[ cur ] do
			if cur == sandboxRootId then return true end
			seen[ cur ] = true
			cur = parentById[ cur ]
		end
		return false
	end

	-- Load the album tree and locate (creating if absent) the sandbox root.
	-- Returns Observable<nil>; runs at most once per run.
	local function ensureLoaded()
		if loaded then return Observable.just( nil ) end

		local indexStore = wfCatalog:indexStore()
		return indexStore:query( {
				sql = "SELECT albumId, parentId, name FROM albums",
				quiesceUntilUpToDate = true,
			} ):take( 1 ):flatMap( function( rows )

				parentById = {}
				sandboxRootId = nil
				for _, row in ipairs( rows ) do
					local albumId, parentId, name = row[ 1 ], row[ 2 ], row[ 3 ]
					parentById[ albumId ] = parentId or false
					if sandboxRootId == nil and parentId == nil
							and name == sandboxFolderName then
						sandboxRootId = albumId
					end
				end

				if sandboxRootId ~= nil then
					loaded = true
					return Observable.just( nil )
				end

				-- Create the workspace folder directly (not via the guarded
				-- resolver, so it is not self-blocked), exactly as the resolver
				-- creates a collection_set.
				local WFCatAlbums = require 'WFCatAlbums'
				local noParentId = nil -- root-level workspace folder
				logger:info( 'LightKitGuardrail: creating workspace folder' )
				return WFCatAlbums.createFolder(
						wfCatalog, sandboxFolderName, noParentId )
					:take( 1 )
					:map( function( createdId )
						sandboxRootId = createdId
						parentById[ createdId ] = false
						loaded = true
						return nil
					end )
			end )
	end

	-- Reason builders: a short user notice + a detailed, model-actionable
	-- string (which carries the workspace id so the agent can self-correct).
	local function deny( userMessage, modelReason )
		return false, { user = userMessage, model = modelReason }
	end

	local function workspaceRef()
		return string.format( '"%s" workspace (folder id %s)',
			sandboxFolderName, tostring( sandboxRootId ) )
	end

	-- Decide a single write AFTER ensureLoaded. Returns (true) to approve, or
	-- (false, { user, model }) to deny.
	local function decide( spec, body )
		local root = spec.root

		if root == "stacks" then
			if spec.createMode then
				local albumId = stackAlbumId( body )
				if albumId ~= nil and reachesRoot( albumId ) then
					return true
				end
			end
			return deny(
				"The assistant can only group photos inside its workspace.",
				string.format(
					"LightKit guardrail: stacks are limited to a collection"
							.. " inside the %s. Create the stack with an album"
							.. " that lives under that folder.",
					workspaceRef() ) )
		end

		if root == "albums" then
			local ids = extractAlbumIds( spec.filter )
			if ids == nil then
				return deny(
					"The assistant tried an album change that couldn't be"
							.. " validated, so it was blocked.",
					"LightKit guardrail: could not determine the target album"
							.. " id from the request; write denied." )
			end

			local newParent = bodyParentId( body )

			if spec.createMode then
				for _, id in ipairs( ids ) do
					if id == sandboxRootId then
						return deny(
							"The assistant can't recreate its workspace folder.",
							string.format(
								"LightKit guardrail: the %s folder is managed by"
										.. " the app and cannot be re-created.",
								workspaceRef() ) )
					end
					-- The resolver's create is an upsert: if the id is already
					-- known, the write silently becomes an update on an existing
					-- album. Reject any create targeting a known id to prevent
					-- the agent from renaming/reparenting/hiding user albums.
					if parentById[ id ] ~= nil then
						return deny(
							"The assistant tried to overwrite an existing album,"
									.. " which isn't allowed.",
							string.format(
								"LightKit guardrail: createMode target %q is"
										.. " already a known album id; write denied"
										.. " to prevent upsert into existing data.",
								tostring( id ) ) )
					end
				end
				if newParent == nil or not reachesRoot( newParent ) then
					return deny(
						"The assistant can only create albums inside its workspace.",
						string.format(
							"LightKit guardrail: new albums must be created inside"
									.. " the %s. Set payload.parent.id to that"
									.. " folder (or one of its sub-folders).",
							workspaceRef() ) )
				end
				-- Optimistic: parentById is updated before the resolver write
				-- completes. A downstream write failure will abort the DSL run
				-- via the observable error path, so a stale entry here is
				-- unreachable in practice within the same run.
				for _, id in ipairs( ids ) do parentById[ id ] = newParent end
				return true
			end

			-- Update / delete / relation / order.
			for _, id in ipairs( ids ) do
				if id == sandboxRootId then
					return deny(
						"The assistant can't rename, move, or delete its"
								.. " workspace folder.",
						string.format(
							"LightKit guardrail: the %s folder itself cannot be"
									.. " modified or deleted.",
							workspaceRef() ) )
				end
				if not reachesRoot( id ) then
					return deny(
						"The assistant can only change albums inside its workspace.",
						string.format(
							"LightKit guardrail: only albums inside the %s may"
									.. " be modified or deleted.",
							workspaceRef() ) )
				end
			end
			if newParent ~= nil and not reachesRoot( newParent ) then
				return deny(
					"The assistant can't move albums out of its workspace.",
					string.format(
						"LightKit guardrail: albums cannot be moved out of the %s.",
						workspaceRef() ) )
			end
			if newParent ~= nil then
				-- Optimistic: see note above on the createMode path.
				for _, id in ipairs( ids ) do parentById[ id ] = newParent end
			end
			return true
		end

		-- Fail closed on any other (unexpected) root.
		return deny(
			"The assistant attempted a change that isn't allowed and was blocked.",
			string.format(
				"LightKit guardrail: writes to root '%s' are not permitted.",
				tostring( root ) ) )
	end

	-- The callback itself.
	return function( spec, body )

		-- Metadata, develop/edit-history, photo deletion, and the read-only
		-- junction are categorically rejected with no catalog access needed.
		local root = spec.root
		if root == "assets" or root == "versions"
				or root == "albumAssets" then
			local userMessage =
				"The assistant can't change photo metadata, edits, or delete"
						.. " photos - it may only organize albums in its workspace."
			if notify then notify( userMessage ) end
			return Observable.throw(
				"LightKit guardrail: the assistant cannot change photo"
						.. " metadata or develop settings, delete photos, or"
						.. " write the album-asset junction. Only album"
						.. " organization inside the workspace folder is allowed." )
		end

		return ensureLoaded():flatMap( function()
			local ok, reason = decide( spec, body )
			if ok then return Observable.just( true ) end
			if notify then notify( reason.user ) end
			return Observable.throw( reason.model )
		end )
	end
end

--------------------------------------------------------------------------------

return LightKitGuardrail
