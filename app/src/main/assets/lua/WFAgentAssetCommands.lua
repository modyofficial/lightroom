--[[----------------------------------------------------------------------------

WFAgentAssetCommands.lua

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

--[[ Asset-related commands for the WF Agent SDK.

Extracted from NmbUserModel -- provides album membership queries and
mutations (list, add, remove) as domain-specific command entries.
]]

local NmbAlbums = require 'NmbAlbums'
local Rx = require 'Rx'
local R = require 'WFAgentResponse'
local WFCatIdUtils = require 'WFCatIdUtils'

--------------------------------------------------------------------------------

local WFAgentAssetCommands = {

	commands = {

		----------------------------------------------------------------
		-- sdk.albumAssets
		----------------------------------------------------------------

		[ 'sdk.albumAssets' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, { 'albumId' } )
				if err then return err end

				local albumId = params.albumId

				local indexStore = client:indexStore()

				return indexStore:queryOnce {
					sql = [[SELECT aa.sortOrder,
							       a.docId AS localId,
							       a.assetId,
							       a.captureDate,
							       a.filename,
							       a.subtype,
							       a.rating
							FROM album_asset_v2 AS aa
							JOIN assets AS a
							  ON a.assetId = aa.assetId
							WHERE aa.albumId = ?
							   OR aa.albumId = (
							        SELECT albumId
							        FROM albums
							        WHERE docId = ? )
							ORDER BY aa.sortOrder]],
					quiesceUntilUpToDate = true,
					albumId,
					albumId,
				}
				:map( function( rows )

					local assets = {}

					for i, row in ipairs( rows or {} ) do
						assets[ i ] = {
							sortOrder   = row[ 1 ],
							localId     = row[ 2 ],
							assetId     = row[ 3 ],
							captureDate = row[ 4 ],
							filename    = row[ 5 ],
							subtype     = row[ 6 ],
							rating      = row[ 7 ],
						}
					end

					return {
						success    = true,
						albumId    = albumId,
						assetCount = #assets,
						assets     = assets,
					}

				end )

			end,

			doc = {
				description = 'Lists all assets (photos/videos) in a '
					.. 'specific album with metadata.',
				params = {
					{
						name = 'albumId',
						type = 'string|number',
						required = true,
						description = 'The albumId (integer) or '
							.. 'docId (32-char hex) of the album '
							.. 'to query. Use values from '
							.. 'sdk.albumList or sdk.createAlbum.',
					},
				},
				notes = 'Returns assets sorted by their order '
					.. 'within the album. Each asset has both '
					.. 'localId (integer) and assetId (32-char '
					.. 'hex uuid). Use assetId values when '
					.. 'calling sdk.addAssetsToAlbum or '
					.. 'sdk.removeAssetsFromAlbum. This only '
					.. 'works on albums (collection), not '
					.. 'folders (collection_set).',
				errors = {
					{
						error = 'no_catalog',
						detail = 'User not logged in or sync '
							.. 'not started.',
					},
					{
						error = 'missing_album_id',
						detail = 'params.albumId is required.',
					},
				},
				example = {
					request = {
						command = 'sdk.albumAssets',
						params = { albumId = 42 },
					},
					response = {
						success = true,
						albumId = 42,
						assetCount = 2,
						assets = {
							{
								sortOrder = 1,
								localId = 100,
								assetId = 'aabb11223344'
									.. 'aabb11223344'
									.. 'aabb1122',
								captureDate = '2026-01-15'
									.. 'T10:30:00',
								filename = 'IMG_0001.jpg',
								subtype = 'image',
								rating = 3,
							},
							{
								sortOrder = 2,
								localId = 101,
								assetId = 'ccdd55667788'
									.. 'ccdd55667788'
									.. 'ccdd5566',
								captureDate = '2026-01-15'
									.. 'T10:31:00',
								filename = 'IMG_0002.jpg',
								subtype = 'image',
								rating = 0,
							},
						},
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.addAssetsToAlbum
		----------------------------------------------------------------

		[ 'sdk.addAssetsToAlbum' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					'albumId',
					{ 'assetIds', array = true,
					  hint = '(array of asset IDs)' },
				} )
				if err then return err end

				local albumId = params.albumId
				local assetIds = params.assetIds

				return R.catchAsFail(
					NmbAlbums.addAssetsToAlbum(
							client:catalog(), albumId, assetIds )
						:defaultIfEmpty( R.ok( {
							albumId    = albumId,
							addedCount = #assetIds,
						} ) ),
					'add_failed' )

			end,

			doc = {
				description = 'Adds one or more assets to an '
					.. 'album.',
				params = {
					{
						name = 'albumId',
						type = 'string|number',
						required = true,
						description = 'The albumId (integer) or '
							.. 'docId (32-char hex) of the '
							.. 'target album.',
					},
					{
						name = 'assetIds',
						type = 'array',
						required = true,
						description = 'Array of asset IDs to '
							.. 'add. Each can be a localId '
							.. '(integer) or assetId (32-char '
							.. 'hex). Get these from '
							.. 'sdk.albumAssets or other '
							.. 'queries.',
					},
				},
				notes = 'Assets already in the album are '
					.. 'silently skipped (no error). The '
					.. 'albumId must refer to an album '
					.. '(collection), not a folder '
					.. '(collection_set). Use sdk.albumAssets '
					.. 'to verify assets were added.',
				errors = {
					{
						error = 'no_catalog',
						detail = 'User not logged in or sync '
							.. 'not started.',
					},
					{
						error = 'missing_album_id',
						detail = 'params.albumId is required.',
					},
					{
						error = 'missing_asset_ids',
						detail = 'params.assetIds is required.',
					},
					{
						error = 'add_failed',
						detail = 'The operation failed (see '
							.. 'detail for reason).',
					},
				},
				example = {
					request = {
						command = 'sdk.addAssetsToAlbum',
						params = {
							albumId = 42,
							assetIds = { 100, 101, 102 },
						},
					},
					response = {
						success = true,
						albumId = 42,
						addedCount = 3,
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.getAsset
		----------------------------------------------------------------

		[ 'sdk.getAsset' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					{ 'assetId',
					  hint = '(docId or local int ID)' },
				} )
				if err then return err end

				-- Use docStore:docValue and run the WF doc through
				-- R.toOzShape so the response matches Oz transit
				-- shape (matches what Oz itself would receive
				-- during sync). Agent DSL navigates Oz-style
				-- paths like .payload.captureDate, .subtype, .id
				-- -- the raw WF on-disk shape is different.
				-- See R.toOzShape in WFAgentResponse.lua.
				return R.catchAsFail(
					WFCatIdUtils.getOzAssetIdsForLocalIds(
							client:catalog(),
							{ params.assetId }, true )
						:flatMap( function( ozAssetIds )
							local ozAssetId = ozAssetIds
								and ozAssetIds[ 1 ]
							if not ozAssetId then
								return Rx.Observable.just( nil )
							end
							return client:catalog()
								:docStore()
								:docValue( ozAssetId )
								:take( 1 )
						end )
						:map( function( docValue )
							if not docValue then
								return R.fail( 'asset_not_found',
									'No asset for id: '
										.. tostring( params.assetId ) )
							end
							return R.ok( R.toOzShape( docValue ) )
						end ),
					'get_asset_failed' )

			end,

			doc = {
				description = 'Fetches the raw asset document by '
					.. 'id via docStore:docValue. The response '
					.. 'is the full asset doc (xmp, ratings, '
					.. 'captureDate, payload, _localOnly, etc.) '
					.. 'plus success = true. No fields are '
					.. 'reshaped or stripped.',
				params = {
					{
						name = 'assetId',
						type = 'string|number',
						required = true,
						description = 'localId (integer) or '
							.. 'docId (32-char hex).',
					},
				},
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_asset_id',
					  detail = 'params.assetId is required.' },
					{ error = 'asset_not_found',
					  detail = 'No asset exists with that id.' },
					{ error = 'get_asset_failed',
					  detail = 'Lookup or docValue read failed.' },
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.removeAssetsFromAlbum
		----------------------------------------------------------------

		[ 'sdk.removeAssetsFromAlbum' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					'albumId',
					{ 'assetIds', array = true,
					  hint = '(array of asset IDs)' },
				} )
				if err then return err end

				local albumId = params.albumId
				local assetIds = params.assetIds

				return R.catchAsFail(
					NmbAlbums.removeAssetsFromAlbum(
							client:catalog(), albumId, assetIds )
						:defaultIfEmpty( R.ok( {
							albumId      = albumId,
							removedCount = #assetIds,
						} ) ),
					'remove_failed' )

			end,

			doc = {
				description = 'Removes one or more assets from '
					.. 'an album.',
				params = {
					{
						name = 'albumId',
						type = 'string|number',
						required = true,
						description = 'The albumId (integer) or '
							.. 'docId (32-char hex) of the '
							.. 'album.',
					},
					{
						name = 'assetIds',
						type = 'array',
						required = true,
						description = 'Array of asset IDs to '
							.. 'remove. Each can be a localId '
							.. '(integer) or assetId (32-char '
							.. 'hex). Get these from '
							.. 'sdk.albumAssets.',
					},
				},
				notes = 'Assets not in the album are silently '
					.. 'skipped (no error). This removes the '
					.. 'album membership only -- assets are NOT '
					.. 'deleted from the catalog. Use '
					.. 'sdk.albumAssets to verify assets were '
					.. 'removed.',
				errors = {
					{
						error = 'no_catalog',
						detail = 'User not logged in or sync '
							.. 'not started.',
					},
					{
						error = 'missing_album_id',
						detail = 'params.albumId is required.',
					},
					{
						error = 'missing_asset_ids',
						detail = 'params.assetIds is required.',
					},
					{
						error = 'remove_failed',
						detail = 'The operation failed (see '
							.. 'detail for reason).',
					},
				},
				example = {
					request = {
						command = 'sdk.removeAssetsFromAlbum',
						params = {
							albumId = 42,
							assetIds = { 100, 101 },
						},
					},
					response = {
						success = true,
						albumId = 42,
						removedCount = 2,
					},
				},
			},

		},

	},

}

--------------------------------------------------------------------------------

return WFAgentAssetCommands
