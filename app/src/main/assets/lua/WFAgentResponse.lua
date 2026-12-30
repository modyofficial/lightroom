--[[----------------------------------------------------------------------------

WFAgentResponse.lua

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

--[[ Response envelope helpers for WF Agent SDK command handlers.

All dispatched commands return a table with a `success` boolean. On
success the rest of the table is payload; on failure it carries an
`error` code and a human-readable `detail`. These helpers deduplicate
the envelope-shaping boilerplate across the domain command modules.
]]

local Rx = require 'Rx'

--------------------------------------------------------------------------------

local WFAgentResponse = {}

--------------------------------------------------------------------------------

function WFAgentResponse.ok( payload )

	payload = payload or {}
	payload.success = true
	return payload

end

--------------------------------------------------------------------------------

function WFAgentResponse.fail( code, detail )

	return {
		success = false,
		error = code,
		detail = detail,
	}

end

--------------------------------------------------------------------------------
-- camelCase -> snake_case: 'albumId' -> 'album_id'.

local function snakeCase( key )
	return ( key:gsub( '%u', function( c ) return '_' .. c:lower() end ) )
end

--------------------------------------------------------------------------------
-- Combined catalog + required-param gate for command handlers.
--
-- required is a list; each entry is either:
--   * a string key -- nil/empty-string counts as missing
--   * a table { key, array = true, hint = '...' } -- empty array also
--     counts as missing, hint is appended to the detail string
--
-- Returns R.fail on the first failure, nil on success. Error code for
-- a missing key is 'missing_<snake_case_of_key>' (albumId -> album_id).

function WFAgentResponse.ensure( client, params, required )

	local err = client:ensureCatalog()
	if err then return err end

	params = params or {}

	for _, entry in ipairs( required or {} ) do

		local key, hint, isArray

		if type( entry ) == 'table' then
			key     = entry[ 1 ]
			hint    = entry.hint
			isArray = entry.array
		else
			key = entry
		end

		local v = params[ key ]

		local missing = v == nil or v == ''
			or ( isArray and type( v ) == 'table' and #v == 0 )

		if missing then
			local detail = 'params.' .. key .. ' is required'
			if hint then
				detail = detail .. ' ' .. hint
			end
			return WFAgentResponse.fail(
				'missing_' .. snakeCase( key ), detail )
		end

	end

	return nil

end

--------------------------------------------------------------------------------
-- Wraps a WF localDoc into the Oz transit shape:
--   { id, type, subtype, payload = { ...non-underscore-prefixed keys... } }
--
-- Mirrors WFCatMetadataPusher.deltaForCreateDoc (lines 730-749) so the
-- shape SDK reads return matches what Oz itself receives during sync.
-- This is what the DSL expects: agent scripts navigate paths like
-- catalog.albums filter .payload.name and catalog.assets.X.payload.subtype,
-- and those paths only resolve cleanly if the doc is in Oz shape rather
-- than raw WF shape (where name / parent / etc. live at top level).
--
-- NOTE: keep this in sync with WFCatMetadataPusher.deltaForCreateDoc's
-- payload-build logic. The pusher additionally adds revision_id / action
-- and applies type-specific remapFns (album_asset, stack_asset, comment,
-- ...) for relationship docs; those aren't relevant to SDK reads of
-- album / asset documents and are intentionally omitted here. If a
-- future SDK read returns a relationship doc, extend this helper to
-- mirror the relevant remapFn.

function WFAgentResponse.toOzShape( wfDoc )

	if type( wfDoc ) ~= 'table' then return wfDoc end

	local payload = {}

	for k, v in pairs( wfDoc ) do
		if type( k ) == 'string' and not k:match( '^_' ) then
			payload[ k ] = v
		end
	end

	-- type / subtype belong at the top level of the Oz doc, not in
	-- payload. `original` is sync-machinery and not meaningful at rest.
	payload.type = nil
	payload.subtype = nil
	payload.original = nil

	return {
		id = wfDoc._id,
		type = wfDoc.type,
		subtype = wfDoc.subtype,
		payload = payload,
	}

end

--------------------------------------------------------------------------------
-- Wraps an Observable so any error becomes a single R.fail emission.
-- Replaces the boilerplate
--     :catch( function( err ) return Rx.Observable.just(
--         R.fail( 'X_failed', tostring( err ) ) ) end )

function WFAgentResponse.catchAsFail( observable, errorCode )

	return observable:catch( function( err )
		return Rx.Observable.just(
			WFAgentResponse.fail( errorCode, tostring( err ) ) )
	end )

end

--------------------------------------------------------------------------------

return WFAgentResponse
