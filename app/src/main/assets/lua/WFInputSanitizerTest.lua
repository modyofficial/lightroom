--[[----------------------------------------------------------------------------

WFInputSanitizerTest.lua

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

local WFInputSanitizerTest = {}

--------------------------------------------------------------------------------

local WFInputSanitizer = require 'WFInputSanitizer'
local WFRxTestCase = require 'WFRxTestCase'

--------------------------------------------------------------------------------

local sanitizeSingleLine = assert( WFInputSanitizer.sanitizeSingleLine )
local sanitizeMultiLine  = assert( WFInputSanitizer.sanitizeMultiLine )

--------------------------------------------------------------------------------
-- sanitizeSingleLine
--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_stripsNullByte( rxTest )

	rxTest:expectEqual( sanitizeSingleLine( 'ab\0cd' ), 'abcd' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_stripsControlChars( rxTest )

	-- 0x01-0x08
	rxTest:expectEqual( sanitizeSingleLine( '\1\2\3\4\5\6\7\8' ), '' )

	-- 0x0B (VT) and 0x0C (FF)
	rxTest:expectEqual( sanitizeSingleLine( 'a\11\12b' ), 'ab' )

	-- 0x0E-0x1F
	rxTest:expectEqual( sanitizeSingleLine( '\14\15\16\17\18\19\20\21\22\23\24\25\26\27\28\29\30\31' ), '' )

	-- 0x7F (DEL)
	rxTest:expectEqual( sanitizeSingleLine( 'a\127b' ), 'ab' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_stripsTabAndNewline( rxTest )

	rxTest:expectEqual( sanitizeSingleLine( 'a\tb' ),  'ab' )
	rxTest:expectEqual( sanitizeSingleLine( 'a\nb' ),  'ab' )
	rxTest:expectEqual( sanitizeSingleLine( 'a\r\nb' ), 'ab' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_preservesHtmlAndScript( rxTest )

	-- CRITICAL: WF stores user text; output encoding is the renderer's job.
	local xss1 = "<script>alert('XSS')</script>"
	rxTest:expectEqual( sanitizeSingleLine( xss1 ), xss1 )

	local xss2 = '"><img src=x onerror=alert(1)>'
	rxTest:expectEqual( sanitizeSingleLine( xss2 ), xss2 )

	-- The real exploit found in PECO-3388 (share_author_default field)
	local xss3 = "''><img/src='x'/onerror=alert()>"
	rxTest:expectEqual( sanitizeSingleLine( xss3 ), xss3 )

	local htmlEntities = '& < > " \''
	rxTest:expectEqual( sanitizeSingleLine( htmlEntities ), htmlEntities )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_preservesInternationalText( rxTest )

	-- Fullwidth Japanese (from PECO-3388 spec test strings)
	local japanese = '\239\188\161\239\188\172\239\188\162\239\188\181\239\188\173\227\129\170\227\129\167\227\129\149'
	rxTest:expectEqual( sanitizeSingleLine( japanese ), japanese )

	-- Arabic
	local arabic = '\217\133\216\177\216\173\216\168\216\167'
	rxTest:expectEqual( sanitizeSingleLine( arabic ), arabic )

	-- Emoji (camera + sunrise, 4 bytes each)
	local emoji = '\240\159\147\183\240\159\140\133'
	rxTest:expectEqual( sanitizeSingleLine( emoji ), emoji )

	-- CJK
	local cjk = '\229\133\137\229\155\136'
	rxTest:expectEqual( sanitizeSingleLine( cjk ), cjk )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_nilAndEmpty( rxTest )

	-- nil passes through as nil (not coerced to ''); '' stays ''.
	rxTest:expectEqual( sanitizeSingleLine( nil ), nil )
	rxTest:expectEqual( sanitizeSingleLine( '' ),  '' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestSingleLine_cleanStringUnchanged( rxTest )

	local clean = 'My Album 2026'
	rxTest:expectEqual( sanitizeSingleLine( clean ), clean )

end

--------------------------------------------------------------------------------
-- sanitizeMultiLine
--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_preservesTabAndNewline( rxTest )

	rxTest:expectEqual( sanitizeMultiLine( 'a\tb' ),  'a\tb' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\nb' ),  'a\nb' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_normalizesCRLF( rxTest )

	-- \r\n normalizes to \n; a lone \r is stripped (matching the PECO-3388
	-- spec and the Swift/Kotlin/TS reference implementations).
	rxTest:expectEqual( sanitizeMultiLine( 'a\r\nb' ), 'a\nb' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\rb' ),   'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\r\nb\rc' ), 'a\nbc' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_stripsOtherControlChars( rxTest )

	rxTest:expectEqual( sanitizeMultiLine( 'a\0b' ),    'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\1b' ),    'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\8b' ),    'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\11b' ),   'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\12b' ),   'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\14b' ),   'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\31b' ),   'ab' )
	rxTest:expectEqual( sanitizeMultiLine( 'a\127b' ),  'ab' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_preservesHtmlAndScript( rxTest )

	local xss1 = "<script>alert('XSS')</script>"
	rxTest:expectEqual( sanitizeMultiLine( xss1 ), xss1 )

	local multiline = "Line 1\nLine 2\n<b>bold</b>"
	rxTest:expectEqual( sanitizeMultiLine( multiline ), multiline )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_preservesInternationalText( rxTest )

	local japanese = '\239\188\161\239\188\172\239\188\162\239\188\181\239\188\173\227\129\170\227\129\167\227\129\149'
	rxTest:expectEqual( sanitizeMultiLine( japanese ), japanese )

	local emoji = '\240\159\147\183\240\159\140\133'
	rxTest:expectEqual( sanitizeMultiLine( emoji ), emoji )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestMultiLine_nilAndEmpty( rxTest )

	-- nil passes through as nil (not coerced to ''); '' stays ''.
	rxTest:expectEqual( sanitizeMultiLine( nil ), nil )
	rxTest:expectEqual( sanitizeMultiLine( '' ),  '' )

end

--------------------------------------------------------------------------------

-- Non-string inputs (number, boolean, table) are returned unchanged rather than
-- coerced or stripped, so the sanitizer never fabricates or mangles a value.

function WFInputSanitizerTest.rxTestNonStringPassthrough( rxTest )

	rxTest:expectEqual( sanitizeSingleLine( 42 ),    42 )
	rxTest:expectEqual( sanitizeSingleLine( false ), false )

	rxTest:expectEqual( sanitizeMultiLine( 42 ),    42 )
	rxTest:expectEqual( sanitizeMultiLine( false ), false )

	local tbl = {}
	rxTest:expectEqual( sanitizeSingleLine( tbl ), tbl )
	rxTest:expectEqual( sanitizeMultiLine( tbl ),  tbl )

end

--------------------------------------------------------------------------------
-- Truncation (optMaxCodePoints)
--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_pastCap( rxTest )

	-- A string longer than the cap is truncated to exactly the cap.
	local cap = 5
	rxTest:expectEqual( sanitizeSingleLine( 'abcdefgh', cap ), 'abcde' )
	rxTest:expectEqual( sanitizeMultiLine(  'abcdefgh', cap ), 'abcde' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_atOrUnderCapUnchanged( rxTest )

	-- A string at or under the cap is returned unchanged.
	local cap = 5

	rxTest:expectEqual( sanitizeSingleLine( 'abcde', cap ), 'abcde' )
	rxTest:expectEqual( sanitizeSingleLine( 'abc',   cap ), 'abc' )

	rxTest:expectEqual( sanitizeMultiLine( 'abcde', cap ), 'abcde' )
	rxTest:expectEqual( sanitizeMultiLine( 'abc',   cap ), 'abc' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_countsCodePointsNotBytes( rxTest )

	-- Each emoji (camera + sunrise) is 4 bytes but a single code point. With a
	-- cap of 2 code points, both emoji survive (8 bytes) rather than being cut
	-- mid-sequence by a byte-based truncation.
	local emoji = '\240\159\147\183\240\159\140\133'
	local cap = 2
	rxTest:expectEqual( sanitizeSingleLine( emoji, cap ), emoji )
	rxTest:expectEqual( sanitizeMultiLine(  emoji, cap ), emoji )

	-- With a cap of 1 code point, only the first emoji (4 bytes) survives.
	local firstEmoji = '\240\159\147\183'
	local capOne = 1
	rxTest:expectEqual( sanitizeSingleLine( emoji, capOne ), firstEmoji )
	rxTest:expectEqual( sanitizeMultiLine(  emoji, capOne ), firstEmoji )

	-- CJK characters (3 bytes each) likewise count as one code point each.
	local cjk = '\229\133\137\229\155\136'
	local cjkFirst = '\229\133\137'
	rxTest:expectEqual( sanitizeSingleLine( cjk, capOne ), cjkFirst )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_sanitizeBeforeMeasuring( rxTest )

	-- Control characters are stripped FIRST, so a string that is over the cap
	-- only because of control characters is not over-truncated. Here the raw
	-- string is 8 bytes but only 5 visible code points after stripping, so a
	-- cap of 5 leaves it intact.
	local cap = 5
	rxTest:expectEqual( sanitizeSingleLine( 'a\1b\2c\3de', cap ), 'abcde' )

	-- Multi-line: \r\n collapses to \n before measuring. 'ab\r\ncd' is 4
	-- visible code points after normalization, so a cap of 4 leaves it intact.
	rxTest:expectEqual( sanitizeMultiLine( 'ab\r\ncd', cap ), 'ab\ncd' )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_nilCapUnchanged( rxTest )

	-- Passing no cap (nil) leaves behavior identical to sanitize-only.
	local noCap = nil
	rxTest:expectEqual( sanitizeSingleLine( 'ab\0cd', noCap ), 'abcd' )
	rxTest:expectEqual( sanitizeMultiLine(  'a\1b',   noCap ), 'ab' )

	-- nil input still passes through as nil even with a cap.
	local cap = 5
	rxTest:expectEqual( sanitizeSingleLine( nil, cap ), nil )
	rxTest:expectEqual( sanitizeMultiLine(  nil, cap ), nil )

end

--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestTruncate_malformedUTF8NotRejected( rxTest )

	-- The contract is truncate-only, never reject. A value that is over the cap
	-- (in bytes) AND contains a malformed UTF-8 byte (0xC0 is never valid UTF-8)
	-- must NOT throw: code-point measurement is skipped and the sanitized value
	-- passes through intact rather than aborting the write. 0xC0 is not a
	-- control character, so it survives sanitization.
	local cap = 4
	local malformed = string.rep( 'a', 10 ) .. string.char( 0xC0 ) .. string.rep( 'b', 10 )

	rxTest:expectEqual( malformed, sanitizeSingleLine( malformed, cap ) )
	rxTest:expectEqual( malformed, sanitizeMultiLine(  malformed, cap ) )

end

--------------------------------------------------------------------------------
-- Per-field sanitizers
--------------------------------------------------------------------------------

function WFInputSanitizerTest.rxTestPerFieldSanitizers_applyTheirCaps( rxTest )

	-- Each per-field sanitizer strips control characters then truncates to its
	-- field cap (Unicode code points). An emoji (4 bytes) counts as one code
	-- point, so feeding (cap + N) emoji and asserting the result equals exactly
	-- cap emoji confirms both the cap value and code-point counting. A leading
	-- control character also confirms sanitize-before-truncate.
	local emoji = '\240\159\152\128'

	-- field sanitizer -> expected cap
	local cases = {
		{ WFInputSanitizer.sanitizeSingleLineTitle,            1024 },
		{ WFInputSanitizer.sanitizeMultiLineCaption,           5000 },
		{ WFInputSanitizer.sanitizeSingleLineStoryTitle,        256 },
		{ WFInputSanitizer.sanitizeSingleLineStoryAuthor,       256 },
		{ WFInputSanitizer.sanitizeMultiLineStoryDescription,  5000 },
		{ WFInputSanitizer.sanitizeSingleLinePersonName,        256 },
		{ WFInputSanitizer.sanitizeSingleLineShareAuthorName,   256 },
		{ WFInputSanitizer.sanitizeMultiLineCommentBody,       1024 },
		{ WFInputSanitizer.sanitizeSingleLineSavedSearchQuery, 1000 },
	}

	for _, case in ipairs( cases ) do
		local sanitizeField = case[ 1 ]
		local cap = case[ 2 ]
		local oversized = '\1' .. string.rep( emoji, cap + 5 )
		rxTest:expectEqual( string.rep( emoji, cap ), sanitizeField( oversized ) )
	end

	-- nil passes through unchanged (callers use nil to mean "leave unset").
	rxTest:expectEqual( nil, WFInputSanitizer.sanitizeSingleLineTitle( nil ) )
	rxTest:expectEqual( nil, WFInputSanitizer.sanitizeMultiLineCommentBody( nil ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFInputSanitizerTest', WFInputSanitizerTest )
