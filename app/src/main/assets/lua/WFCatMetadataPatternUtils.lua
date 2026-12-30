--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual
and technical concepts contained herein are proprietary to Adobe
and its suppliers and are protected by all applicable intellectual
property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material
is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]--

local WFCatMetadataPatternUtils = {}

--------------------------------------------------------------------------------

--[[!
	PATTERN VALIDATION IMPLEMENTATION NOTES
	
	This module provides custom validation for XMP metadata fields with pattern
	constraints. While the patterns are defined in xmp_schema.json, we cannot
	use them directly with Lua's string.match() because:
	
	1. Lua patterns are NOT full regular expressions - they lack support for:
	   - Alternation (|) - e.g., "(red|yellow|green)"
	   - POSIX character classes - e.g., "[0-9A-Fa-f]"
	   - Anchors - e.g., "^" and "$" 
	   - Many other regex features
	
	2. The schema patterns use full regex syntax, for example:
	   LabelColor: "^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$"
	
	Therefore, this module implements custom validation logic for each pattern
	type, trading some code duplication for functionality and performance.
	
	MAINTENANCE: When adding new pattern types to xmp_schema.json, corresponding
	validation logic must be added to validatePatternValue() below.
]]--

--------------------------------------------------------------------------------

-- LabelColor validation constants (from xmp_schema.json pattern)
-- Pattern: ^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$

local kLabelColorPattern = '^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$'
local kHexColorPattern = '^#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]$'

local kPredefinedColors = {
	red = true,
	yellow = true,
	green = true,
	blue = true,
	purple = true,
}

--------------------------------------------------------------------------------

-- Pattern-specific validation functions

local function validateLabelColorValue( value )

	-- Check predefined colors using table lookup for performance
	if kPredefinedColors[ value ] then
		return true, nil
	end
	
	-- Check hex color format using Lua pattern
	if value:match( kHexColorPattern ) then
		return true, nil
	end
	
	-- Generate specific error message based on input format
	local errorMessage
	
	if value:match( '^#' ) then
		errorMessage = 'Invalid hex color format. Expected #RRGGBB format.'
	else
		errorMessage = 'Invalid LabelColor value. Expected: red, yellow, green, blue, purple, or #RRGGBB format.'
	end
	
	return false, errorMessage

end

--------------------------------------------------------------------------------

-- Registry of pattern validators
-- Maps schema pattern strings to validation functions

local kPatternValidators = {
	[kLabelColorPattern] = validateLabelColorValue,
	-- Future pattern types can be added here
}

--------------------------------------------------------------------------------

--[[!
	Generic pattern validation function
	
	@param fieldInfo - Field metadata from schema (must contain _pattern)
	@param value - Value to validate
	@return (isValid, errorMessage, sanitizedValue)
		- isValid: boolean indicating if value passes validation
		- errorMessage: string error message (nil if valid)  
		- sanitizedValue: the value to use (same as input for pattern fields)
]]--

function WFCatMetadataPatternUtils.validatePatternValue( fieldInfo, value )

	if type( value ) ~= 'string' then
		return false, 'Pattern field value must be a string', nil
	end
	
	local pattern = fieldInfo._pattern

	if not pattern then
		-- If no pattern specified, treat as valid text
		return true, nil, value
	end
	
	-- Look up the validator function for this pattern
	local validator = kPatternValidators[ pattern ]
	
	if validator then
		local isValid, errorMessage = validator( value )
		return isValid, errorMessage, value
	else
		-- Unknown pattern type - could log a warning here in the future
		-- For now, accept the value (fail-open for forward compatibility)
		return true, nil, value
	end

end

--------------------------------------------------------------------------------

return WFCatMetadataPatternUtils
