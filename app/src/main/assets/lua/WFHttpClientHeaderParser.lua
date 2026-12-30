--[[----------------------------------------------------------------------------

WFHttpClientHeaderParser.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2012 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

local function parseHeaderString( headerString )

	local parsed = {}
	local curKey = nil
	local curValue = {}
	
	local function enterCurrentKey()
		if curKey and curValue[ 1 ] then
			local parsedValue = table.concat( curValue )

			if ( curKey == 'Set-Cookie' ) then
				-- add cookie to the array if there's one there, else create a new array of cookies
				local existingCookies = parsed[ curKey ]
				if existingCookies then
					table.insert( existingCookies, parsedValue )
					parsedValue = existingCookies
				else
					parsedValue = { parsedValue }
				end
			end
			
			parsed[ curKey ] = parsedValue
			curValue = {}
			curKey = nil
		end
	end
	
	for row in string.gfind( headerString, "[^\r\n]+" ) do
		-- check for multi-line headers
		if string.find( row, "^ " ) then
			if curKey then
				curValue[ #curValue + 1 ] = row
			end
		else
			enterCurrentKey()
			local _, _, k, v = string.find( row, "([^:]+):[ \t]*(.+)$" )
			curKey = k
			curValue[ 1 ] = v
		end
	end
	enterCurrentKey()
	
	return parsed

end

--------------------------------------------------------------------------------

 -- Apple concatenates the headers together with a comma and we want to split them
 -- apart.

local function FixLameAppleCookieHeader( header )

	local parsedCookies = {}

	-- Here is what we're up against:
	-- MY_COOKIE=BEIE%3Dchtechip; path=/; expires=Fri, 05-Oct-2007 07:41:09 GMT, M_BOKIE=%2C%29_-%3Dsas; path=/through/the/woods; expires=Fri, 05-Oct-2007 07:41:09 GMT

	-- Notice the catch here: The expires field has a comma in it, too!

	local munged = header

	-- Take note of all the expires fields.

	local allExpires = {}
	local index = 0
	for insanity = 1, 200 do
			-- bail if we encounter more than 200 cookies
		index = string.find( munged, "expires=", index+1 )
		if index == nil then
			break
		end
		table.insert( allExpires, index )
	end

	-- Now split on commas, but not if they're too close to the expires field.

	index = 0
	local last = 1
	for insanity = 1, 200 do
			-- bail if we encounter more than 200 fields in this cookie

		local index2
		index, index2 = string.find( munged, ",[ \t]*", index+1 )

		if index == nil then
			local headerValue = string.sub( munged, last )
			table.insert( parsedCookies, headerValue )
			break
		end

		local tooClose = false

		for _, x in ipairs( allExpires ) do

			if index > x and index - x < 13 then

					-- 13 > the length of 'expires=Mdy'
					-- the RFC says the field is MUCH longer, so this
					-- should be fine.	The only thing I wonder is if
					-- some server out there uses an illegal day of the
					-- week token that's more than 3 chars.

				tooClose = true

			end

		end

		if not tooClose then

			local headerValue = string.sub( munged, last, index-1 )
			last = index2+1
			table.insert( parsedCookies, headerValue )

		end

	end

	return parsedCookies

end

--------------------------------------------------------------------------------

local kRawHeaderKey = "< raw : headers >"
local kCookieHeaderKey = "Set-Cookie"

local function standardizeHeaders( headers )

	-- Parse headers on windows which are returned as a single string.

	local rawHeaders = headers and headers[ kRawHeaderKey ]
	if rawHeaders and type( rawHeaders ) == 'string' then

		for k, v in pairs( parseHeaderString( rawHeaders ) ) do
			headers[ k ] = v
		end

		headers[ kRawHeaderKey ] = nil
	end

	-- Parsing for Apple headers which are a table like we want, but have multiple Set-Cookie
	-- headers sent as a single comma-separated string.

	local cookieHeader = headers and headers[ kCookieHeaderKey ]
	if cookieHeader and type( cookieHeader ) == 'string' then

		headers[ kCookieHeaderKey ] = FixLameAppleCookieHeader( cookieHeader )

	end

	-- HTTP/2 proofing: Normalize all HTTP header keys to lowercase for consistent access.
	--
	-- HTTP/2 spec (RFC 7540 Section 8.1.2) requires header field names to be lowercase,
	-- so we normalize to lowercase internally. Use getHeader() function for case-insensitive
	-- lookup to maintain backward compatibility with mixed-case header names.

	if not headers then
		return headers
	end

	-- WF-specific fields that should not be normalized (not HTTP headers)
	local kWFSpecificFields = {
		status_code = true,
		wf_time = true,
		retryCount = true,
	}

	-- Sort keys lexicographically to ensure stable iteration order.
	-- This ensures that if there are cased headers that collide when normalized
	-- (e.g., "Content-Type" vs "content-type"), we always iterate over them in the
	-- same order and return a consistent value.
	local sortedKeys = {}
	for k in pairs( headers ) do
		sortedKeys[ #sortedKeys + 1 ] = k
	end

	-- Explicit lexicographic sort.
	table.sort( sortedKeys, function( a, b ) return a < b end )

	-- Normalize in-place to preserve native/userdata table references.
	-- First pass: collect the normalized key-value pairs
	local normalized = {}
	for _, k in ipairs( sortedKeys ) do
		local v = headers[ k ]
		if not kWFSpecificFields[ k ] then
			local lowerKey = string.lower( k )
			normalized[ lowerKey ] = v
		else
			-- Preserve WF-specific fields as-is
			normalized[ k ] = v
		end
	end

	-- Second pass: clear original table and repopulate with normalized keys
	for k in pairs( headers ) do
		headers[ k ] = nil
	end
	for k, v in pairs( normalized ) do
		headers[ k ] = v
	end

	return headers

end

--------------------------------------------------------------------------------
--[[!
	\brief Case-insensitive header lookup function.
	
	Provides backward compatibility for code that expects case-insensitive
	header access (e.g., headers['Content-Type'] or headers['content-type']).
	
	\param headers (table) The headers table (ideally normalized via standardizeHeaders)
	\param key (string) The header name to look up (case-insensitive)
	
	\return The header value, or nil if not found
]]--

local function getHeader( headers, key )

	if not headers or type( headers ) ~= 'table' or type( key ) ~= 'string' then
		return nil
	end

	-- Try exact match first (fast path - handles normalized lowercase keys)
	-- Use rawget to avoid triggering __index metamethod on tables with metatables
	local value = rawget( headers, key )
	if value ~= nil then
		return value
	end

	-- Try case-insensitive lookup (slower path for backward compatibility)
	local lowerKey = string.lower( key )
	for k, v in pairs( headers ) do
		if type( k ) == 'string' and string.lower( k ) == lowerKey then
			return v
		end
	end

	return nil

end

--==============================================================================

return {
	parseHeaderString = parseHeaderString,
	standardizeHeaders = standardizeHeaders,
	getHeader = getHeader,
}
