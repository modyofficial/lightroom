--[[----------------------------------------------------------------------------

WFAgentStackCommands.lua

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

--[[ Stack-related commands for the WF Agent SDK.

Provides stack CRUD operations: list, create, delete, add/remove
assets, and set the cover (leader) image. Wraps WFCatStacks, which
already accepts either local rowIds or Oz docIds.
]]

local NmbAlbums = require 'NmbAlbums'
local Rx = require 'Rx'
local R = require 'WFAgentResponse'
local WFCatStacks = require 'WFCatStacks'

--------------------------------------------------------------------------------
-- Translates a maybe-local stackId to its Oz docId.
--
-- Background: WFCatStacks.getOzStackId's number branch has a buggy SQL
-- (selects assets.assetId WHERE assets.docId = <number>, which never
-- matches because assets.docId is a hex string). To avoid hitting that
-- branch, the agent handlers always pre-resolve stackId to a string
-- before calling into WFCatStacks. The else-branch (string passthrough)
-- works correctly.
--
-- The stacks table has reversed column conventions: stacks.stackId is
-- the Oz docId hex string, stacks.docId is the integer rowid (added by
-- useLocalId = true). See WFCatStacks.generateIndexSchema lines 805-849.

local function resolveStackDocId( catalog, maybeLocalStackId )
	if type( maybeLocalStackId ) == 'string' then
		return Rx.Observable.just( maybeLocalStackId )
	end
	return catalog:indexStore():queryOnce {
		sql = [[SELECT stackId FROM stacks WHERE docId = ?]],
		quiesceUntilUpToDate = true,
		singleColumnQuery = true,
		maybeLocalStackId,
	}
	:map( function( rows )
		return rows and rows[ 1 ]
	end )
end

--------------------------------------------------------------------------------

local WFAgentStackCommands = {

	commands = {

		----------------------------------------------------------------
		-- sdk.stackList
		----------------------------------------------------------------

		[ 'sdk.stackList' ] = {

			handler = function( client )

				local err = R.ensure( client )
				if err then return err end

				return R.catchAsFail(
					WFCatStacks.allStacks( client:catalog() )
						:take( 1 )
						:map( function( stacks )
							return R.ok( {
								stackCount = #( stacks or {} ),
								stacks     = stacks or {},
							} )
						end ),
					'stack_list_failed' )

			end,

			doc = {
				description = 'Lists all stacks in the catalog '
					.. 'with their cover image and member assets.',
				params = {},
				notes = 'Each stack carries an id (Oz docId, '
					.. '32-char hex), a leader (cover assetId), '
					.. 'and a contents array (member assetIds). '
					.. 'Use sdk.setStackCover to change the '
					.. 'leader.',
				example = {
					request = { command = 'sdk.stackList' },
					response = {
						success = true,
						stackCount = 1,
						stacks = {
							{
								id = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
								leader = 'aabb1122aabb1122aabb1122aabb1122',
								leaderSubtype = 'image',
								contents = {
									'aabb1122aabb1122aabb1122aabb1122',
									'ccdd5566ccdd5566ccdd5566ccdd5566',
								},
							},
						},
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.createStack
		----------------------------------------------------------------

		[ 'sdk.createStack' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'assetIds', array = true,
					  hint = '(at least 2 asset IDs)' },
				} )
				if err then return err end

				if #params.assetIds < 2 then
					return R.fail( 'too_few_assets',
						'A stack must contain at least 2 '
						.. 'assets.' )
				end

				-- WFCatStacks.createStack's optional albumId is
				-- broken for both ID forms (its check rejects
				-- strings, and its private ozAlbumId helper looks
				-- up by docId so numeric input also fails). Work
				-- around it here: create the stack without an
				-- album, then if albumId was provided do a
				-- follow-up addAssetsToAlbum to associate the new
				-- stack with the album. Stack docs participate in
				-- albums like any other asset.

				local catalog = client:catalog()

				local createStream = WFCatStacks.createStack(
						catalog, params.assetIds, nil )

				local stream = createStream:flatMap(
					function( ozStackId, localStackId )

						if not params.albumId then
							return Rx.Observable.just(
								ozStackId, localStackId )
						end

						return NmbAlbums.addAssetsToAlbum(
								catalog,
								params.albumId,
								{ ozStackId } )
							:defaultIfEmpty( nil )
							:map( function()
								return ozStackId, localStackId
							end )

					end )

				return R.catchAsFail(
					stream:map( function( ozStackId, localStackId )
						return R.ok( {
							stackId      = ozStackId,
							localStackId = localStackId,
							coverAssetId = params.assetIds[ 1 ],
							assetIds     = params.assetIds,
						} )
					end ),
					'create_stack_failed' )

			end,

			doc = {
				description = 'Creates a new stack from a list '
					.. 'of asset IDs. The first asset becomes '
					.. 'the cover; use sdk.setStackCover to '
					.. 'change it.',
				params = {
					{
						name = 'assetIds',
						type = 'array',
						required = true,
						description = 'Array of asset IDs '
							.. '(localId integer or docId hex '
							.. 'string). Minimum 2 entries.',
					},
					{
						name = 'albumId',
						type = 'string|number',
						required = false,
						description = 'Optional album to add '
							.. 'the new stack to.',
					},
				},
				notes = 'Returns both the stackId (Oz docId) '
					.. 'and localStackId (integer rowId). '
					.. 'Either form is accepted by the other '
					.. 'sdk.*Stack commands.',
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_asset_ids',
					  detail = 'params.assetIds is required.' },
					{ error = 'too_few_assets',
					  detail = 'Stack must have at least 2 '
						.. 'assets.' },
					{ error = 'create_stack_failed',
					  detail = 'The operation failed (see '
						.. 'detail for reason).' },
				},
				example = {
					request = {
						command = 'sdk.createStack',
						params = {
							assetIds = {
								'aabb1122aabb1122aabb1122aabb1122',
								'ccdd5566ccdd5566ccdd5566ccdd5566',
							},
						},
					},
					response = {
						success = true,
						stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
						localStackId = 17,
						coverAssetId = 'aabb1122aabb1122aabb1122aabb1122',
						assetIds = {
							'aabb1122aabb1122aabb1122aabb1122',
							'ccdd5566ccdd5566ccdd5566ccdd5566',
						},
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.deleteStack
		----------------------------------------------------------------

		[ 'sdk.deleteStack' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'stackId', hint = '(docId or local int ID)' },
				} )
				if err then return err end

				return R.catchAsFail(
					WFCatStacks.deleteStack(
							client:catalog(), params.stackId )
						:toArray()
						:map( function()
							return R.ok( {
								stackId = params.stackId,
							} )
						end ),
					'delete_stack_failed' )

			end,

			doc = {
				description = 'Deletes a stack and its member '
					.. 'stack_asset documents. Member assets '
					.. 'themselves are NOT deleted.',
				params = {
					{
						name = 'stackId',
						type = 'string|number',
						required = true,
						description = 'The stack docId (32-char '
							.. 'hex) or local rowId (integer).',
					},
				},
				notes = 'This is permanent -- the stack is '
					.. 'removed from DocStore and from any '
					.. 'albums that referenced it. Member '
					.. 'assets remain.',
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_stack_id',
					  detail = 'params.stackId is required.' },
					{ error = 'delete_stack_failed',
					  detail = 'The operation failed (see '
						.. 'detail for reason).' },
				},
				example = {
					request = {
						command = 'sdk.deleteStack',
						params = {
							stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
						},
					},
					response = {
						success = true,
						stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.addAssetsToStack
		----------------------------------------------------------------

		[ 'sdk.addAssetsToStack' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'stackId', hint = '(docId or local int ID)' },
					{ 'assetIds', array = true,
					  hint = '(at least one asset ID)' },
				} )
				if err then return err end

				local catalog = client:catalog()

				return R.catchAsFail(
					resolveStackDocId( catalog, params.stackId )
						:flatMap( function( ozStackId )
							if not ozStackId then
								return Rx.Observable.throw(
									"No stack for id: "
									.. tostring( params.stackId ) )
							end
							return WFCatStacks.addAssetsToStack(
									catalog,
									ozStackId,
									params.assetIds )
								:defaultIfEmpty( {} )
						end )
						:map( function()
							return R.ok( {
								stackId        = params.stackId,
								requestedCount = #params.assetIds,
							} )
						end ),
					'add_to_stack_failed' )

			end,

			doc = {
				description = 'Adds one or more assets to an '
					.. 'existing stack.',
				params = {
					{
						name = 'stackId',
						type = 'string|number',
						required = true,
						description = 'The stack docId or '
							.. 'local rowId.',
					},
					{
						name = 'assetIds',
						type = 'array',
						required = true,
						description = 'Array of asset IDs to '
							.. 'add. Each can be a localId '
							.. '(integer) or assetId (32-char '
							.. 'hex).',
					},
				},
				notes = 'Assets that are already members are '
					.. 'silently skipped. The stack cover is '
					.. 'unchanged. requestedCount reflects the '
					.. 'number of asset IDs the caller passed; '
					.. 'the actual number added may be lower if '
					.. 'duplicates were skipped.',
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_stack_id',
					  detail = 'params.stackId is required.' },
					{ error = 'missing_asset_ids',
					  detail = 'params.assetIds is required.' },
					{ error = 'add_to_stack_failed',
					  detail = 'The operation failed (see '
						.. 'detail for reason).' },
				},
				example = {
					request = {
						command = 'sdk.addAssetsToStack',
						params = {
							stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
							assetIds = {
								'eeff9900eeff9900eeff9900eeff9900',
							},
						},
					},
					response = {
						success = true,
						stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
						requestedCount = 1,
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.removeAssetsFromStack
		----------------------------------------------------------------

		[ 'sdk.removeAssetsFromStack' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'stackId', hint = '(docId or local int ID)' },
					{ 'assetIds', array = true,
					  hint = '(at least one asset ID)' },
				} )
				if err then return err end

				local catalog = client:catalog()

				return R.catchAsFail(
					resolveStackDocId( catalog, params.stackId )
						:flatMap( function( ozStackId )
							if not ozStackId then
								return Rx.Observable.throw(
									"No stack for id: "
									.. tostring( params.stackId ) )
							end
							return WFCatStacks
								.removeAssetsFromStack(
									catalog,
									ozStackId,
									params.assetIds )
								:defaultIfEmpty( {} )
						end )
						:map( function()
							return R.ok( {
								stackId        = params.stackId,
								requestedCount = #params.assetIds,
							} )
						end ),
					'remove_from_stack_failed' )

			end,

			doc = {
				description = 'Removes one or more assets from '
					.. 'a stack. If the cover image is '
					.. 'removed, a new cover is auto-selected '
					.. 'from the remaining members. Removing '
					.. 'all assets deletes the stack. '
					.. 'requestedCount reflects the number of '
					.. 'asset IDs passed; the actual number '
					.. 'removed may be lower if some were not '
					.. 'members.',
				params = {
					{
						name = 'stackId',
						type = 'string|number',
						required = true,
						description = 'The stack docId or '
							.. 'local rowId.',
					},
					{
						name = 'assetIds',
						type = 'array',
						required = true,
						description = 'Array of asset IDs to '
							.. 'remove.',
					},
				},
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_stack_id',
					  detail = 'params.stackId is required.' },
					{ error = 'missing_asset_ids',
					  detail = 'params.assetIds is required.' },
					{ error = 'remove_from_stack_failed',
					  detail = 'The operation failed (see '
						.. 'detail for reason).' },
				},
				example = {
					request = {
						command = 'sdk.removeAssetsFromStack',
						params = {
							stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
							assetIds = {
								'eeff9900eeff9900eeff9900eeff9900',
							},
						},
					},
					response = {
						success = true,
						stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
						requestedCount = 1,
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.setStackCover
		----------------------------------------------------------------

		[ 'sdk.setStackCover' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'stackId', hint = '(docId or local int ID)' },
					{ 'assetId', hint = '(docId or local int ID)' },
				} )
				if err then return err end

				local catalog = client:catalog()

				return R.catchAsFail(
					resolveStackDocId( catalog, params.stackId )
						:flatMap( function( ozStackId )
							if not ozStackId then
								return Rx.Observable.throw(
									"No stack for id: "
									.. tostring( params.stackId ) )
							end
							return WFCatStacks.setCover(
									catalog,
									ozStackId,
									params.assetId )
								:defaultIfEmpty( {} )
						end )
						:map( function()
							return R.ok( {
								stackId      = params.stackId,
								coverAssetId = params.assetId,
							} )
						end ),
					'set_stack_cover_failed' )

			end,

			doc = {
				description = 'Sets the cover image (leader) '
					.. 'for a stack. The asset will be added '
					.. 'to the stack if it is not already a '
					.. 'member.',
				params = {
					{
						name = 'stackId',
						type = 'string|number',
						required = true,
						description = 'The stack docId or '
							.. 'local rowId.',
					},
					{
						name = 'assetId',
						type = 'string|number',
						required = true,
						description = 'The asset to use as '
							.. 'the new cover. localId '
							.. '(integer) or docId (hex).',
					},
				},
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_stack_id',
					  detail = 'params.stackId is required.' },
					{ error = 'missing_asset_id',
					  detail = 'params.assetId is required.' },
					{ error = 'set_stack_cover_failed',
					  detail = 'The operation failed (see '
						.. 'detail for reason).' },
				},
				example = {
					request = {
						command = 'sdk.setStackCover',
						params = {
							stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
							assetId = 'ccdd5566ccdd5566ccdd5566ccdd5566',
						},
					},
					response = {
						success = true,
						stackId = 'a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4',
						coverAssetId = 'ccdd5566ccdd5566ccdd5566ccdd5566',
					},
				},
			},

		},

	},

}

--------------------------------------------------------------------------------

return WFAgentStackCommands
