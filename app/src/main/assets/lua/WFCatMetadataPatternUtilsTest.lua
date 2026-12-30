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

local WFRxTestCase = require 'WFRxTestCase'
local WFCatMetadataPatternUtils = require 'WFCatMetadataPatternUtils'

--------------------------------------------------------------------------------

local WFCatMetadataPatternUtilsTest = {}

--------------------------------------------------------------------------------

function WFCatMetadataPatternUtilsTest.rxTestValidatePatternValue_ValidLabelColors( rxTest )

	-- Test predefined colors
	local fieldInfo = {
		_pattern = '^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$'
	}
	
	local colors = {'red', 'yellow', 'green', 'blue', 'purple'}
	for _, color in ipairs(colors) do
		local isValid, errorMessage, sanitizedValue = WFCatMetadataPatternUtils.validatePatternValue(fieldInfo, color)
		assert( isValid == true, 'Color ' .. color .. ' should be valid' )
		assert( errorMessage == nil, 'No error message expected for valid color' )
		assert( sanitizedValue == color, 'Sanitized value should match input' )
	end

end

--------------------------------------------------------------------------------

function WFCatMetadataPatternUtilsTest.rxTestValidatePatternValue_ValidHexColors( rxTest )

	local fieldInfo = {
		_pattern = '^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$'
	}
	
	-- Test valid hex colors
	local hexColors = {'#FF0000', '#00FF00', '#0000FF', '#123ABC', '#abcdef', '#ABCDEF'}
	for _, color in ipairs(hexColors) do
		local isValid, errorMessage, sanitizedValue = WFCatMetadataPatternUtils.validatePatternValue(fieldInfo, color)
		assert( isValid == true, 'Hex color ' .. color .. ' should be valid' )
		assert( errorMessage == nil, 'No error message expected for valid hex color' )
		assert( sanitizedValue == color, 'Sanitized value should match input' )
	end

end

--------------------------------------------------------------------------------

function WFCatMetadataPatternUtilsTest.rxTestValidatePatternValue_InvalidLabelColors( rxTest )

	local fieldInfo = {
		_pattern = '^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$'
	}
	
	-- Test invalid colors
	local invalidColors = {'orange', 'black', 'white', '#FF', '#FF00', '#FF00FF00', '#GGGGGG', 'rgb(255,0,0)'}
	for _, color in ipairs(invalidColors) do
		local isValid, errorMessage, sanitizedValue = WFCatMetadataPatternUtils.validatePatternValue(fieldInfo, color)
		assert( isValid == false, 'Invalid color ' .. color .. ' should be rejected' )
		assert( type(errorMessage) == 'string' and errorMessage ~= '', 'Error message should be provided for invalid color' )
		assert( sanitizedValue == color, 'Sanitized value should still be returned' )
	end

end

--------------------------------------------------------------------------------

function WFCatMetadataPatternUtilsTest.rxTestValidatePatternValue_NoPattern( rxTest )

	-- Test field without pattern - should always be valid
	local fieldInfo = {}
	
	local isValid, errorMessage, sanitizedValue = WFCatMetadataPatternUtils.validatePatternValue(fieldInfo, 'any_value')
	assert( isValid == true, 'Field without pattern should always be valid' )
	assert( errorMessage == nil, 'No error message expected for field without pattern' )
	assert( sanitizedValue == 'any_value', 'Sanitized value should match input' )

end

--------------------------------------------------------------------------------

function WFCatMetadataPatternUtilsTest.rxTestValidatePatternValue_NonStringValue( rxTest )

	local fieldInfo = {
		_pattern = '^(red|yellow|green|blue|purple|#[0-9A-Fa-f]{6})$'
	}
	
	-- Test non-string values
	local nonStringValues = {123, true, nil, {}}
	for _, value in ipairs(nonStringValues) do
		local isValid, errorMessage, sanitizedValue = WFCatMetadataPatternUtils.validatePatternValue(fieldInfo, value)
		assert( isValid == false, 'Non-string value should be rejected' )
		assert( type(errorMessage) == 'string' and errorMessage ~= '', 'Error message should be provided for non-string value' )
	end

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatMetadataPatternUtilsTest', WFCatMetadataPatternUtilsTest ) 