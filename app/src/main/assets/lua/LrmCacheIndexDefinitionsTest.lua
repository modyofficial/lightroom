--[[----------------------------------------------------------------------------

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

	-- WF.core.rxlua
local WFRxTestCase = require 'WFRxTestCase'

local LrmCacheIndexDefinitions = require 'LrmCacheIndexDefinitions'

--------------------------------------------------------------------------------

local LrmCacheIndexDefinitionsTest = {}

--------------------------------------------------------------------------------

--[[!
	WF-3047 regression guard for the cacheReferences index emit.

	The cacheReferences index update bound rendition 'epoch' (and 'size') values
	directly with `epoch or 1`. On BYOCR / device-gallery assets these can be an
	empty table {} rather than a number. An empty table is truthy in Lua, so the
	`or 1` fallback never fired, and binding a table to the scalar 'epoch' column
	threw "WFSQLiteStatement:bind() - can't determine carray type", failing the
	entire index update for that document (and the cacheSize / purge models that
	read the table).

	toIndexableNumber must coerce any non-number to the supplied default so the
	bind always receives a scalar.
--]]
function LrmCacheIndexDefinitionsTest.rxTestToIndexableNumber_coercesNonNumbersToDefault( rxTest )

	local toIndexableNumber = LrmCacheIndexDefinitions.toIndexableNumber

	-- Numbers pass through unchanged (including zero).

	rxTest:expectEqual( 2769, toIndexableNumber( 2769, 1 ) )
	rxTest:expectEqual( 0, toIndexableNumber( 0, 1 ) )
	rxTest:expectEqual( 150000, toIndexableNumber( 150000, 1 ) )

	-- The WF-3047 bug case: an empty table must fall back to the default rather
	-- than pass through (which previously crashed the carray bind).

	rxTest:expectEqual( 1, toIndexableNumber( {}, 1 ) )
	rxTest:expectEqual( 150000, toIndexableNumber( {}, 150000 ) )

	-- A non-empty table is still not a valid scalar and must fall back too.

	rxTest:expectEqual( 1, toIndexableNumber( { epoch = 5 }, 1 ) )

	-- Other non-number types fall back to the default.

	rxTest:expectEqual( 1, toIndexableNumber( nil, 1 ) )
	rxTest:expectEqual( 1, toIndexableNumber( false, 1 ) )
	rxTest:expectEqual( 1, toIndexableNumber( 'notanumber', 1 ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmCacheIndexDefinitionsTest', LrmCacheIndexDefinitionsTest )
