--[[----------------------------------------------------------------------------

WFAgentCatalogCommands.lua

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

--[[ Catalog domain commands for the WF Agent SDK.

Provides catalog-level queries, schema discovery, and read-only
SQL access to the IndexStore.
]]

local Rx = require 'Rx'
local R = require 'WFAgentResponse'

--------------------------------------------------------------------------------

-- Human-readable descriptions for IndexStore tables.
-- Used by sdk.schema to annotate dynamically discovered tables.

local kTableDescriptions = {

	-- Core asset tables
	assets = 'Core asset metadata: dimensions, '
		.. 'capture date, filename, subtype, '
		.. 'rating, flag, and file info.',
	coreInfo = 'Extended asset metadata: dimensions, '
		.. 'capture date, rating, developed status, '
		.. 'location links.',
	trashAssets = 'Deleted assets with purge dates.',
	assetsPendingRestore = 'Assets awaiting restore '
		.. 'from cloud trash.',

	-- Albums
	albums = 'Album/folder metadata: name, subtype '
		.. '(collection or collection_set), parentId, '
		.. 'cover asset, hidden flag, timestamps.',
	album_asset = 'Join table: assets to albums with '
		.. 'sort order.',
	album_asset_v2 = 'Extended album-asset join with '
		.. 'full docId tracking.',

	-- Sync and status
	asset_sync_status_ui = 'Per-asset sync state for UI '
		.. '(sync status, keep-locally config).',
	asset_sync_local_file_type_ui = 'Local file type per '
		.. 'asset (proxy, master, etc).',
	conflicts = 'Documents with sync conflicts.',
	unconfirmedDeletions = 'Deleted assets awaiting '
		.. 'server confirmation.',
	invalid_originals = 'Assets with invalid or missing '
		.. 'original binaries.',

	-- Errors and storage
	errors = 'Error documents by type.',
	blocked_uploads = 'Documents blocked from uploading.',
	quota_exceeded = 'Storage quota exceeded records.',

	-- Binary uploads
	needsBinaryUpload = 'Binary files pending upload '
		.. '(master, proxy, renditions).',

	-- Collaboration / sharing
	space = 'Shared album spaces with settings.',
	space_album = 'Albums within shared spaces.',
	space_invite = 'Space invitations with status.',
	space_user = 'Users in shared spaces with roles.',
	feedback_user = 'User collaboration info.',
	spacefavorite = 'Asset favorites with author info.',

	-- Renditions and files
	renditionRevisions = 'Rendition download tracking '
		.. '(thumbnail, preview, proxy, master).',
	assetProfileLinks = 'Camera/lens profile references '
		.. 'for assets.',
	profileRegistration = 'Profile definitions.',
	assetPathsAndInfo = 'Asset file paths and volume '
		.. 'GUIDs for rendition lookup.',
	staleNegatives = 'Originals marked for cleanup.',
	purgeCandidates = 'Files eligible for local purge.',
	auxReferenceTracker = 'Auxiliary file dependencies.',
	localAuxTracker = 'Locally cached auxiliary files.',

	-- Versions and edits
	versions = 'Edit version metadata with develop '
		.. 'settings and timestamps.',

	-- Stacks
	stacks = 'Photo stacks with cover asset.',
	stack_assets = 'Assets within stacks with order.',

	-- Search and filter
	keywords = 'Extracted keywords from asset XMP.',
	person = 'People/faces detected in assets.',
	faces = 'Face detection regions with coords.',
	smart_albums = 'Smart album query definitions.',
	ratings = 'Asset ratings indexed for filtering.',
	reviews = 'Asset pick/reject flags.',
	cameras = 'Camera models from asset metadata.',
	locations = 'GPS location data from assets.',
	extensions = 'File extension types.',
	mediaTypes = 'Asset media types (image, video).',
	importTime = 'Import timestamps for searching.',
	captureDate = 'Capture timestamps for searching.',
	modifiedTime = 'Modification timestamps.',
	editedDate = 'Edit timestamps.',
	labelColors = 'Color label assignments.',

	-- Import
	importSource = 'Import source metadata (paths, '
		.. 'sizes, hashes).',
}

--------------------------------------------------------------------------------

-- Shared helper: format query results with optional limit.

local function buildQueryResult( rows, limit )

	local resultRows = rows or {}
	local count = #resultRows

	if count > limit then

		local trimmedRows = {}

		for i = 1, limit do
			trimmedRows[ i ] = resultRows[ i ]
		end

		return {
			success = true,
			rowCount = limit,
			totalRows = count,
			truncated = true,
			rows = trimmedRows,
		}

	end

	return {
		success = true,
		rowCount = count,
		rows = resultRows,
	}

end

--------------------------------------------------------------------------------

local WFAgentCatalogCommands = {}

--------------------------------------------------------------------------------

WFAgentCatalogCommands.commands = {

	----------------------------------------------------------------
	-- sdk.catalogInfo
	----------------------------------------------------------------

	[ 'sdk.catalogInfo' ] = {

		handler = function( client )

			local err = R.ensure( client )
			if err then return err end

			local catalog = client:catalog()
			local indexStore = client:indexStore()
			local ozCatalogId = catalog:ozCatalogId()
			local ozUserId = catalog:ozUserId()

			return Rx.Observable.combineLatest(

				function( assetRows, albumRows )
					return {
						success = true,
						ozCatalogId = ozCatalogId,
						ozUserId = ozUserId,
						assetCount = assetRows
							and assetRows[ 1 ]
							and assetRows[ 1 ][ 1 ] or 0,
						albumCount = albumRows
							and albumRows[ 1 ]
							and albumRows[ 1 ][ 1 ] or 0,
					}
				end,

				indexStore:queryOnce {
					sql = 'SELECT COUNT(*) FROM assets',
					quiesceUntilUpToDate = true,
				},

				indexStore:queryOnce {
					sql = 'SELECT COUNT(*) FROM albums',
					quiesceUntilUpToDate = true,
				}

			):take( 1 )

		end,

		doc = {
			description = 'Returns basic catalog counts '
				.. 'and identifiers.',
			params = {},
			example = {
				request = { command = 'sdk.catalogInfo' },
				response = {
					success = true,
					ozCatalogId = 'a1b2c3d4e5f6...',
					ozUserId = 'F1E2D3C4B5A6...',
					assetCount = 1234,
					albumCount = 56,
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.schema
	----------------------------------------------------------------

	[ 'sdk.schema' ] = {

		handler = function( client )

			local err = R.ensure( client )
			if err then return err end

			-- Query sqlite_master for all tables via
			-- the raw database path (bypasses the
			-- IndexStore table-name validator).

			local rows, queryErr = client:rawQuery(
				'SELECT name, sql FROM sqlite_master'
				.. ' WHERE type="table"'
				.. ' ORDER BY name' )

			if not rows then
				return R.fail( 'schema_failed', queryErr or 'unknown error' )
			end

			local tables = {}

			for _, row in ipairs( rows ) do

				local tblName = row[ 1 ]
				local createSql = row[ 2 ]

				tables[ #tables + 1 ] = {
					name = tblName,
					description =
						kTableDescriptions[ tblName ],
					createSql = createSql,
				}

			end

			return {
				success = true,
				tableCount = #tables,
				tables = tables,
			}

		end,

		doc = {
			description = 'Returns the full catalog '
				.. 'database schema: all tables with '
				.. 'their CREATE SQL and human-readable '
				.. 'descriptions.',
			params = {},
			notes = 'Use this to discover what tables '
				.. 'and columns are available before '
				.. 'writing sdk.query statements. '
				.. 'Tables with a description field are '
				.. 'the most useful for agents. The '
				.. 'createSql field contains the '
				.. 'column definitions. READ-ONLY: '
				.. 'this is informational only -- do '
				.. 'not execute the CREATE statements.',
			example = {
				request = { command = 'sdk.schema' },
				response = {
					success = true,
					tableCount = 1,
					tables = {
						{
							name = 'assets',
							description = 'Core asset '
								.. 'metadata...',
							createSql = '(column defs)',
						},
					},
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.columns
	----------------------------------------------------------------

	[ 'sdk.columns' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'table' } )
			if err then return err end

			local tableName = params.table

			-- Defense in depth: PRAGMA can't be
			-- parameterized, so table names are
			-- interpolated. Only allow names that
			-- appear in the known-schema allowlist --
			-- any attempt to inject SQL (quotes,
			-- semicolons, whitespace, unknown
			-- identifiers) is rejected up front.

			if not kTableDescriptions[ tableName ] then
				return R.fail( 'unknown_table', string.format(
					'No known table: %s. Use sdk.schema to '
					.. 'list available tables.',
					tostring( tableName ) ) )
			end

			local rows, queryErr = client:rawQuery(
				string.format(
					'PRAGMA table_info(%s)',
					tableName ) )

			if not rows then
				return R.fail( 'columns_failed', queryErr or 'unknown error' )
			end

			if #rows == 0 then
				return R.fail( 'unknown_table', string.format(
						'No table found: %s',
						tableName ) )
			end

			-- PRAGMA table_info returns:
			-- cid, name, type, notnull, dflt_value, pk

			local columns = {}

			for _, row in ipairs( rows ) do
				columns[ #columns + 1 ] = {
					name = row[ 2 ],
					type = row[ 3 ],
					notNull = row[ 4 ] == 1,
					primaryKey = row[ 6 ] == 1,
				}
			end

			return {
				success = true,
				table = tableName,
				description =
					kTableDescriptions[ tableName ],
				columnCount = #columns,
				columns = columns,
			}

		end,

		doc = {
			description = 'Returns column names and '
				.. 'types for a specific table.',
			params = {
				{
					name = 'table',
					type = 'string',
					required = true,
					description = 'Table name from '
						.. 'sdk.schema.',
				},
			},
			notes = 'Returns full column metadata '
				.. 'including name, type, notNull, and '
				.. 'primaryKey. Use this before writing '
				.. 'sdk.query statements to discover '
				.. 'exact column names.',
			errors = {
				{
					error = 'missing_table',
					detail = 'params.table is required.',
				},
				{
					error = 'unknown_table',
					detail = 'Table not found.',
				},
				{
					error = 'columns_failed',
					detail = 'Could not query columns.',
				},
			},
			example = {
				request = {
					command = 'sdk.columns',
					params = { table = 'assets' },
				},
				response = {
					success = true,
					table = 'assets',
					description = 'Core asset metadata.',
					columnCount = 3,
					columns = {
						{
							name = 'docId',
							type = 'TEXT',
							notNull = false,
							primaryKey = false,
						},
						{
							name = 'rating',
							type = 'INTEGER',
							notNull = false,
							primaryKey = false,
						},
					},
				},
			},
		},

	},

	----------------------------------------------------------------
	-- sdk.query
	----------------------------------------------------------------

	[ 'sdk.query' ] = {

		handler = function( client, params )

			local err = R.ensure( client, params, { 'sql' } )
			if err then return err end

			local sql = params.sql

			-- Validate read-only: reject anything that
			-- is not a SELECT statement.

			local trimmed = sql
				:gsub( '^%s+', '' )
				:upper()

			if not trimmed:find( '^SELECT' ) then
				return R.fail( 'read_only', 'Only SELECT statements '
						.. 'against catalog tables are '
						.. 'allowed. Do not use '
						.. 'sqlite_master or PRAGMA -- '
						.. 'use sdk.schema and '
						.. 'sdk.columns instead.' )
			end

			-- Reject compound statements

			local stripped = sql:gsub( "'[^']*'", '' )
				:gsub( '"[^"]*"', '' )

			if stripped:find( ';%s*%S' ) then
				return R.fail( 'multiple_statements', 'Only a single SQL '
						.. 'statement is allowed.' )
			end

			local limit = params.limit or 1000

			-- Try the IndexStore queryOnce path first
			-- (supports quiesceUntilUpToDate). Fall back
			-- to rawQuery if the validator rejects it
			-- (e.g., unknown table names).

			local indexStore = client:indexStore()
			local ok, observable = pcall( function()

				return indexStore:queryOnce {
					sql = sql,
					quiesceUntilUpToDate = true,
				}

			end )

			if ok then

				return R.catchAsFail(
					observable:map( function( rows )
						return buildQueryResult( rows, limit )
					end ),
					'query_failed' )

			end

			-- Fallback: raw query (no table validation)

			local rows, queryErr = client:rawQuery( sql )

			if not rows then
				return R.fail( 'query_failed', queryErr or 'unknown error' )
			end

			return buildQueryResult( rows, limit )

		end,

		doc = {
			description = 'Executes a read-only SQL '
				.. 'query against the catalog.',
			params = {
				{
					name = 'sql',
					type = 'string',
					required = true,
					description = 'A single SELECT '
						.. 'statement.',
				},
				{
					name = 'limit',
					type = 'number',
					required = false,
					description = 'Max rows to return '
						.. '(default 1000).',
				},
			},
			notes = 'READ-ONLY ACCESS ONLY. Only SELECT '
				.. 'statements are permitted. Use '
				.. 'sdk.schema to discover tables, '
				.. 'sdk.columns for column names. '
				.. 'Do NOT use sqlite_master or PRAGMA '
				.. 'in queries -- use the dedicated '
				.. 'schema commands instead.',
			errors = {
				{
					error = 'no_catalog',
					detail = 'Catalog not available.',
				},
				{
					error = 'missing_sql',
					detail = 'params.sql is required.',
				},
				{
					error = 'read_only',
					detail = 'Only SELECT allowed.',
				},
				{
					error = 'multiple_statements',
					detail = 'One statement only.',
				},
				{
					error = 'query_failed',
					detail = 'SQL execution error.',
				},
			},
			example = {
				request = {
					command = 'sdk.query',
					params = {
						sql = 'SELECT docId, filename, '
							.. 'rating FROM assets '
							.. 'WHERE rating >= 4 '
							.. 'LIMIT 5',
					},
				},
				response = {
					success = true,
					rowCount = 2,
					rows = {
						{
							'aabb1122...',
							'IMG_001.jpg',
							5,
						},
					},
				},
			},
		},

	},

}

--------------------------------------------------------------------------------

return WFAgentCatalogCommands
