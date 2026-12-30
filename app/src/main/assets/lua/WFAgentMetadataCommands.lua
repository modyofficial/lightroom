--[[----------------------------------------------------------------------------

WFAgentMetadataCommands.lua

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

--[[ Metadata-related commands for the WF Agent SDK.

Extracted from NmbUserModel -- provides formatted metadata write
operations as domain-specific command entries.
]]

local R = require 'WFAgentResponse'
local WFInputSanitizer = require 'WFInputSanitizer'

--------------------------------------------------------------------------------

local WFAgentMetadataCommands = {

	commands = {

		----------------------------------------------------------------
		-- sdk.setMetadata
		----------------------------------------------------------------

		[ 'sdk.setMetadata' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					'assetId',
					{ 'formatterId',
					  hint = '(e.g. "com.adobe.caption")' },
				} )
				if err then return err end

				local assetId = params.assetId
				local formatterId = params.formatterId

				-- value is arbitrary user-supplied metadata text destined for
				-- a synced overlay. Strip control characters defensively here;
				-- use the multi-line sanitizer so intended tabs/newlines in
				-- multi-line fields (e.g. caption) are preserved. The target
				-- formatter applies its own field-appropriate sanitize (e.g.
				-- single-line for title) downstream. Non-string values
				-- (including nil to clear the field) pass through unchanged.
				local value = WFInputSanitizer.sanitizeMultiLine( params.value )

				local assetIds =
					type( assetId ) == 'table'
						and assetId
						or { assetId }

				local WFCatFormattedMetadata =
					require 'WFCatFormattedMetadata'

				return R.catchAsFail(
					WFCatFormattedMetadata.setMetadata(
							client:catalog(), assetIds,
							formatterId, value )
						:map( function()
							return R.ok( {
								assetIds    = assetIds,
								formatterId = formatterId,
								value       = value,
							} )
						end ),
					'set_metadata_failed' )

			end,

			doc = {
				description = 'Sets a metadata field on one or '
					.. 'more assets using the WF formatted '
					.. 'metadata system.',
				params = {
					{
						name = 'assetId',
						type = 'string|number|array',
						required = true,
						description = 'A single asset ID '
							.. '(localId integer or docId hex '
							.. 'string) or an array of asset '
							.. 'IDs.',
					},
					{
						name = 'formatterId',
						type = 'string',
						required = true,
						description = 'The metadata formatter '
							.. 'ID (e.g. "com.adobe.caption", '
							.. '"com.adobe.copyright").',
					},
					{
						name = 'value',
						type = 'string',
						required = false,
						description = 'The new value. Omit or '
							.. 'pass null to clear the field.',
					},
				},
				notes = 'Uses WFCatFormattedMetadata.setMetadata'
					.. ' to apply a metadata overlay. Only '
					.. 'formatters that define an asset_overlay '
					.. 'are writable. Common writable '
					.. 'formatters: com.adobe.caption, '
					.. 'com.adobe.copyright. The value will be '
					.. 'synced to Oz on the next sync cycle.',
				errors = {
					{
						error = 'no_catalog',
						detail = 'User not logged in or sync '
							.. 'not started.',
					},
					{
						error = 'missing_asset_id',
						detail = 'params.assetId is required.',
					},
					{
						error = 'missing_formatter_id',
						detail = 'params.formatterId is '
							.. 'required.',
					},
					{
						error = 'set_metadata_failed',
						detail = 'The formatter rejected the '
							.. 'value (see detail).',
					},
				},
				example = {
					request = {
						command = 'sdk.setMetadata',
						params = {
							assetId = 100,
							formatterId = 'com.adobe.caption',
							value = 'A beautiful sunset '
								.. 'over the ocean',
						},
					},
					response = {
						success = true,
						assetIds = { 100 },
						formatterId = 'com.adobe.caption',
						value = 'A beautiful sunset '
							.. 'over the ocean',
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.setRating
		----------------------------------------------------------------

		[ 'sdk.setRating' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					'assetId',
					'rating',
				} )
				if err then return err end

				local rating = tonumber( params.rating )

				if rating == nil
					or rating < 0 or rating > 5
					or rating ~= math.floor( rating ) then
					return R.fail( 'invalid_rating',
						'rating must be an integer 0..5 '
						.. '(0 clears the rating).' )
				end

				local assetIds =
					type( params.assetId ) == 'table'
						and params.assetId
						or { params.assetId }

				if #assetIds == 0 then
					return R.fail( 'missing_asset_id',
						'params.assetId array is empty.' )
				end

				local WFCatFormattedMetadata =
					require 'WFCatFormattedMetadata'

				return R.catchAsFail(
					WFCatFormattedMetadata.setMetadata(
							client:catalog(), assetIds,
							'com.adobe.rating', rating )
						:map( function()
							return R.ok( {
								assetIds = assetIds,
								rating   = rating,
							} )
						end ),
					'set_rating_failed' )

			end,

			doc = {
				description = 'Sets the star rating on one or '
					.. 'more assets. Convenience wrapper '
					.. 'around sdk.setMetadata with the '
					.. '"com.adobe.rating" formatter.',
				params = {
					{
						name = 'assetId',
						type = 'string|number|array',
						required = true,
						description = 'A single asset ID or an '
							.. 'array. Each can be a localId '
							.. '(integer) or assetId (32-char '
							.. 'hex).',
					},
					{
						name = 'rating',
						type = 'number',
						required = true,
						description = 'Integer 0..5. Pass 0 '
							.. 'to clear the rating.',
					},
				},
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_asset_id',
					  detail = 'params.assetId is required.' },
					{ error = 'missing_rating',
					  detail = 'params.rating is required.' },
					{ error = 'invalid_rating',
					  detail = 'rating must be an integer '
						.. '0..5.' },
					{ error = 'set_rating_failed',
					  detail = 'The formatter rejected the '
						.. 'value.' },
				},
				example = {
					request = {
						command = 'sdk.setRating',
						params = { assetId = 100, rating = 4 },
					},
					response = {
						success = true,
						assetIds = { 100 },
						rating = 4,
					},
				},
			},

		},

		----------------------------------------------------------------
		-- sdk.setFlag
		----------------------------------------------------------------

		[ 'sdk.setFlag' ] = {

			handler = function( client, params )

				local err = R.ensure( client, params, {
					'assetId',
					'flag',
				} )
				if err then return err end

				local flag = params.flag

				if flag ~= 'pick' and flag ~= 'reject'
					and flag ~= 'unflagged' then
					return R.fail( 'invalid_flag',
						'flag must be "pick", "reject", or '
						.. '"unflagged".' )
				end

				local assetIds =
					type( params.assetId ) == 'table'
						and params.assetId
						or { params.assetId }

				if #assetIds == 0 then
					return R.fail( 'missing_asset_id',
						'params.assetId array is empty.' )
				end

				-- The formatter clears the field when value is
				-- nil; "unflagged" maps to nil here.
				local value = flag == 'unflagged' and nil or flag

				local WFCatFormattedMetadata =
					require 'WFCatFormattedMetadata'

				return R.catchAsFail(
					WFCatFormattedMetadata.setMetadata(
							client:catalog(), assetIds,
							'com.adobe.pick', value )
						:map( function()
							return R.ok( {
								assetIds = assetIds,
								flag     = flag,
							} )
						end ),
					'set_flag_failed' )

			end,

			doc = {
				description = 'Sets the pick flag on one or '
					.. 'more assets. Convenience wrapper '
					.. 'around sdk.setMetadata with the '
					.. '"com.adobe.pick" formatter.',
				params = {
					{
						name = 'assetId',
						type = 'string|number|array',
						required = true,
						description = 'A single asset ID or an '
							.. 'array.',
					},
					{
						name = 'flag',
						type = 'string',
						required = true,
						description = '"pick", "reject", or '
							.. '"unflagged".',
					},
				},
				errors = {
					{ error = 'no_catalog',
					  detail = 'User not logged in or sync '
						.. 'not started.' },
					{ error = 'missing_asset_id',
					  detail = 'params.assetId is required.' },
					{ error = 'missing_flag',
					  detail = 'params.flag is required.' },
					{ error = 'invalid_flag',
					  detail = 'flag must be one of pick, '
						.. 'reject, unflagged.' },
					{ error = 'set_flag_failed',
					  detail = 'The formatter rejected the '
						.. 'value.' },
				},
				example = {
					request = {
						command = 'sdk.setFlag',
						params = { assetId = 100, flag = 'pick' },
					},
					response = {
						success = true,
						assetIds = { 100 },
						flag = 'pick',
					},
				},
			},

		},

	},

}

--------------------------------------------------------------------------------

return WFAgentMetadataCommands
