--[[----------------------------------------------------------------------------

WFAgentRenditionCommands.lua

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

--[[ Rendition domain commands for the WF Agent SDK.

Provides access to local proxy rendition file paths for assets.
Extracted from NmbUserModel REPL commands.
]]

local WFFileUtils = require 'WFFileUtils'
local R = require 'WFAgentResponse'

--------------------------------------------------------------------------------

local WFAgentRenditionCommands = {}

--------------------------------------------------------------------------------

WFAgentRenditionCommands.commands = {

	----------------------------------------------------------------
	-- sdk.assetRendition
	----------------------------------------------------------------

	[ 'sdk.assetRendition' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'assetId' } )
			if err then return err end

			local assetId = params.assetId

			local indexStore = client:indexStore()

			return indexStore:queryOnce {
				sql = [[SELECT proxyVolumeGuid,
						       proxyRelativePath,
						       proxyType,
						       fileName,
						       docId
						FROM assetPathsAndInfo
						WHERE docId = ?
						   OR localId = ?]],
				quiesceUntilUpToDate = true,
				assetId,
				assetId,
			}
			:map( function( rows )

				if not rows or #rows == 0 then
					return R.fail( 'asset_not_found', 'No asset found with that '
							.. 'assetId.' )
				end

				local row = rows[ 1 ]
				local volumeGuid = row[ 1 ]
				local relativePath = row[ 2 ]
				local proxyType = row[ 3 ]
				local fileName = row[ 4 ]
				local resolvedAssetId = row[ 5 ]

				if not volumeGuid or not relativePath then
					return R.fail( 'no_local_rendition', 'No local proxy rendition is '
							.. 'available for this asset. '
							.. 'The rendition may not have '
							.. 'been downloaded yet.' )
				end

				local ok, fullPath = pcall(
					WFFileUtils
						.createFullPathFromRelativePathAndGuid,
					relativePath, volumeGuid )

				if not ok or not fullPath then
					return R.fail( 'path_resolve_failed', 'Could not resolve full path '
							.. 'from volumeGuid and '
							.. 'relativePath.' )
				end

				-- TODO: Add downloadUrl once the agent HTTP
				-- server port is accessible from the client.

				return {
					success = true,
					assetId = resolvedAssetId,
					proxyType = proxyType,
					fileName = fileName,
					filePath = fullPath,
				}

			end )

		end,

		doc = {
			description = 'Returns the local proxy rendition '
				.. 'file path for an asset.',
			params = {
				{ name = 'assetId', type = 'string|number',
				  required = true,
				  description = 'The localId (integer) or '
					.. 'assetId/docId (32-char hex) of the '
					.. 'asset. Get these from '
					.. 'sdk.albumAssets.' },
			},
			notes = 'Returns the file path to the local '
				.. 'proxy rendition (typically a 2560px '
				.. 'JPEG). The rendition must already be '
				.. 'downloaded locally -- this command does '
				.. 'not trigger an Oz download. If the asset '
				.. 'is visible in the Lightroom grid, a '
				.. 'local rendition should be available.',
			errors = {
				{ error = 'no_catalog',
				  detail = 'User not logged in or sync not '
					.. 'started.' },
				{ error = 'missing_asset_id',
				  detail = 'params.assetId is required.' },
				{ error = 'asset_not_found',
				  detail = 'No asset with that ID in the '
					.. 'catalog.' },
				{ error = 'no_local_rendition',
				  detail = 'No local proxy rendition '
					.. 'available.' },
				{ error = 'path_resolve_failed',
				  detail = 'Could not resolve volume GUID '
					.. 'to filesystem path.' },
			},
			example = {
				request = {
					command = 'sdk.assetRendition',
					params = { assetId = 100 },
				},
				response = {
					success = true,
					assetId = 'aabb11223344aabb11223344aabb1122',
					proxyType = '2560',
					fileName = 'IMG_0001.jpg',
					filePath = '/Users/you/Pictures/'
						.. 'Lightroom/.lrdata/proxy/'
						.. 'abc123.jpg',
				},
			},
		},

	},

}

--------------------------------------------------------------------------------

return WFAgentRenditionCommands
