--[[----------------------------------------------------------------------------

WFInputSanitizer.lua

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

local WFInputSanitizer = {}

--------------------------------------------------------------------------------

local KSStringUtils = require 'KSStringUtils'
local WFLogger      = require 'WFLogger'

local logger = WFLogger( 'WFInputSanitizer' )

local string_gsub = assert( string.gsub )

local lengthOfUTF8String = assert( KSStringUtils.lengthOfUTF8String )
local UTF8Substring      = assert( KSStringUtils.UTF8Substring )

--------------------------------------------------------------------------------

-- Per-field maximum lengths in Unicode code points, per the Oz
-- input-sanitization field-reference table (the single source of truth). These
-- live here, not at each write site, so the caps have one home. Each field has
-- a dedicated sanitize function below (e.g. sanitizeMultiLineCaption) so call
-- sites never pass a raw cap around. Truncate-only -- never reject.

local kMaxSingleLineTitleChars       = 1024
local kMaxMultiLineCaptionChars      = 5000
local kMaxSingleLineStoryChars       = 256
local kMaxMultiLineStoryDescChars    = 5000
local kMaxSingleLinePersonNameChars  = 256
local kMaxSingleLineShareAuthorChars = 256
local kMaxMultiLineCommentBodyChars  = 1024
local kMaxSingleLineSavedSearchQueryChars = 1000

--------------------------------------------------------------------------------

-- Truncates an already-sanitized string to at most optMaxCodePoints Unicode
-- code points. Length is measured in code points (so an emoji counts as 1, not
-- the number of UTF-8 bytes it occupies). When optMaxCodePoints is nil, or the
-- string is already within the limit, the string is returned unchanged.
--
-- This must run AFTER control-character stripping so the cap applies to the
-- sanitized text, per the WF-2940 / PECO-3388 spec.
--
-- The contract is truncate-only, NEVER reject. Measuring/truncating parses
-- UTF-8 via KSStringUtils, which raises on malformed bytes, so a value that is
-- both over-cap and malformed is left intact rather than throwing inside the
-- sync write path.

local function maybeTruncateToCodePoints( str, optMaxCodePoints )

	if type( optMaxCodePoints ) ~= 'number' then
		return str
	end

	-- A UTF-8 string never has more code points than bytes, so if the raw byte
	-- length already fits under the cap the code-point length must too. This
	-- short-circuits the O(n) UTF-8 scan in the common under-cap case (and
	-- avoids parsing UTF-8 at all for under-cap values).
	if #str <= optMaxCodePoints then
		return str
	end

	-- Past this point the value is over the cap in bytes, so it must be
	-- measured in code points. Guard the parse: on malformed UTF-8 leave the
	-- sanitized value untruncated rather than aborting the write.
	local ok, actualLen = pcall( lengthOfUTF8String, str )

	if not ok then
		logger:warn( 'WFInputSanitizer: skipping code-point truncation on non-UTF-8 value' )
		return str
	end

	if actualLen > optMaxCodePoints then
		logger:warnf( 'WFInputSanitizer: truncating value from %d to %d code points', actualLen, optMaxCodePoints )
		return UTF8Substring( str, 1, optMaxCodePoints )
	end

	return str

end

--------------------------------------------------------------------------------

-- Strips all ASCII control characters (0x00-0x1F and 0x7F) from a single-line
-- string field (album name, title, preset name, etc.).
--
-- Safe for UTF-8: bytes 0x00-0x7F cannot appear inside multi-byte sequences,
-- so byte-level gsub never corrupts valid UTF-8 text.
--
-- Does NOT strip HTML or script content. Output encoding is the renderer's job.
--
-- When optMaxCodePoints is a number, the sanitized result is then truncated to
-- at most that many Unicode code points (emoji counts as 1). The sanitize step
-- always runs first so the length cap applies to the cleaned text. Passing no
-- cap (nil) leaves behavior identical to sanitize-only.

function WFInputSanitizer.sanitizeSingleLine( str, optMaxCodePoints )

	-- Pass non-string values through unchanged. In particular a nil field
	-- stays nil (rather than becoming an empty string), so callers can use nil
	-- to mean "leave unset" without this utility fabricating a value.
	if type( str ) ~= 'string' then
		return str
	end

	local sanitized = ( string_gsub( str, '[%z\1-\31\127]', '' ) )

	return maybeTruncateToCodePoints( sanitized, optMaxCodePoints )

end

--------------------------------------------------------------------------------

-- Strips invisible ASCII control characters from a multi-line string field
-- (comment body, album description, asset caption), while preserving tab (0x09)
-- and newline (0x0A). Normalizes \r\n to \n, then strips any lone \r. This
-- matches the PECO-3388 spec and the Swift/Kotlin/TS reference implementations.
--
-- When optMaxCodePoints is a number, the sanitized result is then truncated to
-- at most that many Unicode code points (emoji counts as 1). The sanitize step
-- always runs first so the length cap applies to the cleaned text. Passing no
-- cap (nil) leaves behavior identical to sanitize-only.

function WFInputSanitizer.sanitizeMultiLine( str, optMaxCodePoints )

	-- Pass non-string values through unchanged (see sanitizeSingleLine): a nil
	-- field stays nil rather than becoming an empty string.
	if type( str ) ~= 'string' then
		return str
	end

	local s = string_gsub( str, '\r\n', '\n' )
	s = string_gsub( s, '\r', '' )

	local sanitized = ( string_gsub( s, '[%z\1-\8\11-\12\14-\31\127]', '' ) )

	return maybeTruncateToCodePoints( sanitized, optMaxCodePoints )

end

--============================================================================--
-- Per-field sanitizers
--
-- Each user-supplied field that has a length cap gets a dedicated function so
-- write sites read self-documentingly and never pass a raw cap. The name
-- encodes the line type (single- vs multi-line) and the field. All delegate to
-- the two primitives above with the field's cap from the table at the top.
--============================================================================--

-- Asset title (xmp.dc.title).

function WFInputSanitizer.sanitizeSingleLineTitle( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLineTitleChars )
end

--------------------------------------------------------------------------------

-- Asset caption (xmp.dc.description).

function WFInputSanitizer.sanitizeMultiLineCaption( str )
	return WFInputSanitizer.sanitizeMultiLine( str, kMaxMultiLineCaptionChars )
end

--------------------------------------------------------------------------------

-- Shared story title (story.title).

function WFInputSanitizer.sanitizeSingleLineStoryTitle( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLineStoryChars )
end

--------------------------------------------------------------------------------

-- Shared story author (story.author).

function WFInputSanitizer.sanitizeSingleLineStoryAuthor( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLineStoryChars )
end

--------------------------------------------------------------------------------

-- Space/story description (story.description).

function WFInputSanitizer.sanitizeMultiLineStoryDescription( str )
	return WFInputSanitizer.sanitizeMultiLine( str, kMaxMultiLineStoryDescChars )
end

--------------------------------------------------------------------------------

-- Person name.

function WFInputSanitizer.sanitizeSingleLinePersonName( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLinePersonNameChars )
end

--------------------------------------------------------------------------------

-- Default share author name (share_author_default).

function WFInputSanitizer.sanitizeSingleLineShareAuthorName( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLineShareAuthorChars )
end

--------------------------------------------------------------------------------

-- Comment body.

function WFInputSanitizer.sanitizeMultiLineCommentBody( str )
	return WFInputSanitizer.sanitizeMultiLine( str, kMaxMultiLineCommentBodyChars )
end

--------------------------------------------------------------------------------

-- Saved-search (smart album) free-text query value (a predicates text/keyword
-- term). Single-line.

function WFInputSanitizer.sanitizeSingleLineSavedSearchQuery( str )
	return WFInputSanitizer.sanitizeSingleLine( str, kMaxSingleLineSavedSearchQueryChars )
end

--------------------------------------------------------------------------------

return WFInputSanitizer
