--[[----------------------------------------------------------------------------

WFAgentAlbumCommands.lua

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

--[[ Album domain commands for the WF Agent SDK.

Provides album and folder CRUD operations: list, create, rename,
delete, and move. Extracted from NmbUserModel REPL commands.
]]

local NmbAlbums = require 'NmbAlbums'
local Rx = require 'Rx'
local R = require 'WFAgentResponse'
local WFCatIdUtils = require 'WFCatIdUtils'

--------------------------------------------------------------------------------

local WFAgentAlbumCommands = {}

--------------------------------------------------------------------------------

WFAgentAlbumCommands.commands = {

	----------------------------------------------------------------
	-- sdk.albumList
	----------------------------------------------------------------

	[ 'sdk.albumList' ] = {

		handler = function( client )

			local err = R.ensure( client )
			if err then return err end

			local indexStore = client:indexStore()

			return indexStore:queryOnce {
				sql = [[SELECT albumId, docId, name, subtype, parentId
						FROM albums
						WHERE hidden = 0 OR hidden IS NULL
						ORDER BY name]],
				quiesceUntilUpToDate = true,
			}
			:map( function( rows )
				-- Lift each IndexStore row (positional array)
				-- into Oz transit shape so DSL filters like
				-- `.payload.name` and `.payload.parent.id`
				-- navigate natively. We don't fetch full doc
				-- values here -- N round-trips would be too
				-- expensive for a list -- so the payload only
				-- carries what the IndexStore already has.
				-- Callers that need the full album doc can
				-- follow up with sdk.getAlbum.
				local albums = {}
				for i, row in ipairs( rows or {} ) do
					local rowAlbumId  = row[ 1 ]
					local rowDocId    = row[ 2 ]
					local rowName     = row[ 3 ]
					local rowSubtype  = row[ 4 ]
					local rowParentId = row[ 5 ]
					albums[ i ] = {
						id      = rowDocId,
						type    = 'album',
						subtype = rowSubtype,
						payload = {
							name = rowName,
							parent = rowParentId
								and rowParentId ~= ''
								and { id = rowParentId }
								or nil,
						},
						-- Local rowId kept alongside for callers
						-- that want to talk to the catalog with
						-- the integer form.
						_localId = rowAlbumId,
					}
				end
				return {
					success = true,
					albumCount = #albums,
					albums = albums,
				}
			end )

		end,

		doc = {
			description = 'Lists all albums in the catalog with '
				.. 'their IDs, names, subtypes, and parent '
				.. 'relationships.',
			params = {},
			notes = 'Each album has two ID fields: albumId '
				.. '(integer) and docId (32-char hex string). '
				.. 'Either can be passed as the "albumId" '
				.. 'parameter to sdk.renameAlbum and '
				.. 'sdk.deleteAlbum. The subtype field is '
				.. '"collection" for albums, "collection_set" '
				.. 'for folders.',
			example = {
				request = { command = 'sdk.albumList' },
				response = {
					success = true,
					albumCount = 2,
					albums = {
						{
							albumId = 1,
							docId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
							name = 'Vacation 2026',
							subtype = 'collection',
							parentId = '',
						},
						{
							albumId = 2,
							docId = 'f6e5d4c3b2a1f6e5d4c3b2a1f6e5d4c3',
							name = 'My Folders',
							subtype = 'collection_set',
							parentId = '',
						},
					},
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.getAlbum
	----------------------------------------------------------------

	[ 'sdk.getAlbum' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, {
				{ 'albumId', hint = '(docId or local int ID)' },
			} )
			if err then return err end

			-- Use docStore:docValue and run the WF doc through
			-- R.toOzShape so the response matches what Oz itself
			-- would receive during sync. Agent DSL scripts
			-- navigate Oz-style paths like .payload.name and
			-- .payload.parent.id, so we ship the doc in that shape
			-- (rather than the raw WF-on-disk shape where name /
			-- parent / etc. live at top level). See R.toOzShape
			-- in WFAgentResponse.lua for the transformation.
			return R.catchAsFail(
				WFCatIdUtils.albumUuidForMaybeLocalId(
						client:catalog(), params.albumId )
					:flatMap( function( ozAlbumId )
						return client:catalog()
							:docStore()
							:docValue( ozAlbumId )
							:take( 1 )
					end )
					:map( function( docValue )
						if not docValue then
							return R.fail( 'album_not_found',
								'No album for id: '
									.. tostring( params.albumId ) )
						end
						return R.ok( R.toOzShape( docValue ) )
					end ),
				'get_album_failed' )

		end,

		doc = {
			description = 'Fetches the raw album document by id '
				.. 'via docStore:docValue. The response is the '
				.. 'full album doc (name, parent, payload, '
				.. '_localOnly, etc.) plus success = true. No '
				.. 'fields are reshaped or stripped.',
			params = {
				{
					name = 'albumId',
					type = 'string|number',
					required = true,
					description = 'localId (integer) or docId '
						.. '(32-char hex).',
				},
			},
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync '
					.. 'not started.' },
				{ error = 'missing_album_id',
				  detail = 'params.albumId is required.' },
				{ error = 'album_not_found',
				  detail = 'No album exists with that id.' },
				{ error = 'get_album_failed',
				  detail = 'Lookup or docValue read failed.' },
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.createAlbum
	----------------------------------------------------------------

	[ 'sdk.createAlbum' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'name' } )
			if err then return err end

			return NmbAlbums.createAlbum(
					client:catalog(), params.name, params.parentId )
				:map( function( localId, docId, docValue )

					return {
						success = true,
						localId = localId,
						docId = docId,
						name = docValue and docValue.name,
					}

				end )
				:catch( function( err2 )

					local msg = tostring( err2 )

					if msg:find( 'InvalidParent' ) then
						return Rx.Observable.just( R.fail( 'invalid_parent', 'parentId must refer to a '
								.. 'folder (collection_set), '
								.. 'not a regular album. Use '
								.. 'sdk.createFolder to create '
								.. 'folders, or use sdk.albumList '
								.. 'to find an existing folder '
								.. 'docId.' ) )
					end

					return Rx.Observable.throw( err2 )

				end )

		end,

		doc = {
			description = 'Creates a new album (collection) in '
				.. 'the catalog.',
			params = {
				{ name = 'name', type = 'string',
				  required = true,
				  description = 'Album name. '
					.. 'Max 250 characters.' },
				{ name = 'parentId', type = 'string',
				  required = false,
				  description = 'Parent folder docId (32-char '
					.. 'hex from sdk.albumList). IMPORTANT: '
					.. 'The parent must be a folder (subtype '
					.. '"collection_set"), not a regular '
					.. 'album. Use sdk.createFolder to '
					.. 'create folders.' },
			},
			notes = 'The response returns both localId '
				.. '(integer) and docId (32-char hex string). '
				.. 'Either value can be passed as the albumId '
				.. 'parameter to sdk.renameAlbum and '
				.. 'sdk.deleteAlbum. The parameter name is '
				.. 'always "albumId" in those commands, '
				.. 'regardless of which form you pass. '
				.. 'IMPORTANT: Only folders (collection_set) '
				.. 'can be parents. Regular albums cannot '
				.. 'contain sub-albums.',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_name',
				  detail = 'params.name is required.' },
				{ error = 'invalid_parent',
				  detail = 'parentId refers to a regular '
					.. 'album, not a folder.' },
			},
			example = {
				request = {
					command = 'sdk.createAlbum',
					params = { name = 'My New Album' },
				},
				response = {
					success = true,
					localId = 42,
					docId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
					name = 'My New Album',
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.createFolder
	----------------------------------------------------------------

	[ 'sdk.createFolder' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'name' } )
			if err then return err end

			return NmbAlbums.createFolder(
					client:catalog(), params.name, params.parentId )
				:map( function( localId, docId, docValue )

					return {
						success = true,
						localId = localId,
						docId = docId,
						name = docValue and docValue.name,
						subtype = 'collection_set',
					}

				end )
				:catch( function( err2 )

					local msg = tostring( err2 )

					if msg:find( 'InvalidParent' ) then
						return Rx.Observable.just( R.fail( 'invalid_parent', 'parentId must refer to a '
								.. 'folder (collection_set), '
								.. 'not a regular album.' ) )
					end

					return Rx.Observable.throw( err2 )

				end )

		end,

		doc = {
			description = 'Creates a new folder '
				.. '(collection_set) that can contain albums '
				.. 'or other folders.',
			params = {
				{ name = 'name', type = 'string',
				  required = true,
				  description = 'Folder name. '
					.. 'Max 250 characters.' },
				{ name = 'parentId', type = 'string',
				  required = false,
				  description = 'Parent folder docId (32-char '
					.. 'hex from sdk.albumList). Must be a '
					.. 'folder (collection_set). Omit for '
					.. 'top-level folder.' },
			},
			notes = 'Folders (collection_set) are containers '
				.. 'for albums and other folders. Only folders '
				.. 'can be used as parentId in sdk.createAlbum '
				.. 'and sdk.createFolder. Regular albums '
				.. '(collection) cannot contain children. '
				.. 'The response returns both localId and '
				.. 'docId; either can be used as albumId in '
				.. 'sdk.renameAlbum and sdk.deleteAlbum.',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_name',
				  detail = 'params.name is required.' },
				{ error = 'invalid_parent',
				  detail = 'parentId refers to a regular '
					.. 'album, not a folder.' },
			},
			example = {
				request = {
					command = 'sdk.createFolder',
					params = { name = 'Travel Photos' },
				},
				response = {
					success = true,
					localId = 43,
					docId = 'b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5',
					name = 'Travel Photos',
					subtype = 'collection_set',
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.renameAlbum
	----------------------------------------------------------------

	[ 'sdk.renameAlbum' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, {
				{ 'albumId', hint = '(docId or local int ID)' },
				'name',
			} )
			if err then return err end

			return NmbAlbums.renameAlbumOrFolder(
					client:catalog(), params.albumId, params.name )
				:toArray()
				:map( function()
					return R.ok( {
						albumId = params.albumId,
						name    = params.name,
					} )
				end )

		end,

		doc = {
			description = 'Renames an album or folder. Name '
				.. 'must be unique among siblings.',
			params = {
				{ name = 'albumId', type = 'string|number',
				  required = true,
				  description = 'Accepts either the localId '
					.. '(integer) or docId (32-char hex '
					.. 'string) from sdk.createAlbum or '
					.. 'sdk.albumList. The parameter key is '
					.. 'always "albumId" regardless of which '
					.. 'form you use.' },
				{ name = 'name', type = 'string',
				  required = true,
				  description = 'New album name. '
					.. 'Max 250 characters.' },
			},
			notes = 'IMPORTANT: The parameter key is '
				.. '"albumId", not "docId" or "localId". '
				.. 'Pass the localId integer or the docId '
				.. 'string as the value of "albumId".',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_album_id',
				  detail = 'params.albumId is required.' },
				{ error = 'missing_name',
				  detail = 'params.name is required.' },
			},
			example = {
				request = {
					command = 'sdk.renameAlbum',
					params = {
						albumId = 42,
						name = 'Renamed Album',
					},
				},
				response = {
					success = true,
					albumId = 42,
					name = 'Renamed Album',
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.deleteAlbum
	----------------------------------------------------------------

	[ 'sdk.deleteAlbum' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, {
				{ 'albumId', hint = '(32-char UUID or local int ID)' },
			} )
			if err then return err end

			local albumId = params.albumId

			-- Verify the album exists. hideAlbum would otherwise
			-- create an overlay for a nonexistent doc -- cheaper
			-- to surface a clear error up front.

			local WFCatAlbums = require 'WFCatAlbums'

			return client:indexStore():queryOnce {
				sql = 'SELECT 1 FROM albums'
					.. ' WHERE albumId = ?'
					.. ' OR docId = ?',
				quiesceUntilUpToDate = true,
				albumId,
				albumId,
			}
			:flatMap( function( rows )

				if not ( rows and rows[ 1 ] ) then
					return Rx.Observable.just( R.fail(
						'album_not_found',
						'No album found for id: '
							.. tostring( albumId ) ) )
				end

				-- Soft delete: hide the album (reversible
				-- via WFCatAlbums.unhideAlbum). The album
				-- stays in DocStore.

				return WFCatAlbums.hideAlbum(
						client:catalog(), albumId )
					:map( function()
						return R.ok( { albumId = albumId } )
					end )

			end )

		end,

		doc = {
			description = 'Hides an album or folder from the '
				.. 'catalog view. This is a soft delete -- '
				.. 'the album can be restored via '
				.. 'WFCatAlbums.unhideAlbum.',
			params = {
				{ name = 'albumId', type = 'string|number',
				  required = true,
				  description = 'Accepts either the localId '
					.. '(integer) or docId (32-char hex '
					.. 'string) from sdk.createAlbum or '
					.. 'sdk.albumList. The parameter key is '
					.. 'always "albumId" regardless of which '
					.. 'form you use. If passing a string, '
					.. 'it must be 32+ characters.' },
			},
			notes = 'IMPORTANT: The parameter key is '
				.. '"albumId", not "docId" or "localId". '
				.. 'Pass the localId integer or the docId '
				.. 'string as the value of "albumId". '
				.. 'This soft-deletes the album by hiding '
				.. 'it. Assets are NOT deleted or removed.',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_album_id',
				  detail = 'params.albumId is required.' },
			},
			example = {
				request = {
					command = 'sdk.deleteAlbum',
					params = { albumId = 42 },
				},
				response = {
					success = true,
					albumId = 42,
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.moveAlbum
	----------------------------------------------------------------

	[ 'sdk.moveAlbum' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'albumId' } )
			if err then return err end

			local albumId = params.albumId

			return NmbAlbums.reparentAlbumOrFolder(
					client:catalog(), albumId,
					params.parentId )
				:defaultIfEmpty( R.ok( {
					albumId = albumId,
					newParentId = params.parentId,
				} ) )
			:catch( function( err2 )

					local msg = tostring( err2 )

					if msg:find( 'InvalidParent' ) then
						return Rx.Observable.just( R.fail( 'invalid_parent', 'parentId must refer to a '
								.. 'folder (collection_set), '
								.. 'not a regular album.' ) )
					end

					if msg:find( 'AlbumDoesNotExist' ) then
						return Rx.Observable.just( R.fail( 'album_not_found', 'No album or folder found '
								.. 'with that albumId.' ) )
					end

					if msg:find( 'CycleDetected' ) then
						return Rx.Observable.just( R.fail( 'cycle_detected', 'Cannot move a folder into '
								.. 'itself or one of its '
								.. 'descendants.' ) )
					end

					if msg:find( 'NameExists' ) then
						return Rx.Observable.just( R.fail( 'name_exists', 'The destination folder '
								.. 'already contains an item '
								.. 'with the same name.' ) )
					end

					return Rx.Observable.throw( err2 )

				end )

		end,

		doc = {
			description = 'Moves an album or folder to a new '
				.. 'parent folder (or to the root level).',
			params = {
				{ name = 'albumId', type = 'string|number',
				  required = true,
				  description = 'The albumId (integer) or '
					.. 'docId (32-char hex) of the album or '
					.. 'folder to move.' },
				{ name = 'parentId', type = 'string',
				  required = false,
				  description = 'The docId of the destination '
					.. 'folder (must be a collection_set). '
					.. 'Omit or pass null to move to the '
					.. 'root level.' },
			},
			notes = 'Only folders (collection_set) can be '
				.. 'destinations. Moving a folder into itself '
				.. 'or a descendant is rejected '
				.. '(cycle_detected). If the destination '
				.. 'already has a sibling with the same name, '
				.. 'the move fails (name_exists). The '
				.. 'parameter key is always "albumId", same '
				.. 'as renameAlbum and deleteAlbum.',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_album_id',
				  detail = 'params.albumId is required.' },
				{ error = 'invalid_parent',
				  detail = 'parentId refers to a regular '
					.. 'album, not a folder.' },
				{ error = 'album_not_found',
				  detail = 'No album or folder with that '
					.. 'albumId.' },
				{ error = 'cycle_detected',
				  detail = 'Cannot move a folder into itself '
					.. 'or a descendant.' },
				{ error = 'name_exists',
				  detail = 'Destination already has a sibling '
					.. 'with the same name.' },
			},
			example = {
				request = {
					command = 'sdk.moveAlbum',
					params = {
						albumId = 42,
						parentId = 'b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5',
					},
				},
				response = {
					success = true,
					albumId = 42,
					newParentId = 'b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4e5',
				},
			},
		},

	},

}

--------------------------------------------------------------------------------

return WFAgentAlbumCommands
