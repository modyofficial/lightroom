--[[----------------------------------------------------------------------------

WFCatColorLabels.lua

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

local Rx = require "Rx"
local KSTableUtils = require "KSTableUtils"
local WFTableMerge = require "WFTableMerge"
local WFLogger = require "WFLogger"
local WFZString = require 'WFZString'
local ZSTR = assert( WFZString.fromZString )
--------------------------------------------------------------------------------

local logger = WFLogger 'WFCatColorLabels'
local derefOpt = assert( KSTableUtils.derefOpt )

--------------------------------------------------------------------------------

local defaultColorLabelMapping = { 
	{ color = "red", label = ZSTR "$$$/Organize/ColorLabel/Red=Red" },
	{ color = "yellow", label = ZSTR "$$$/Organize/ColorLabel/Yellow=Yellow" },
	{ color = "green", label = ZSTR "$$$/Organize/ColorLabel/Green=Green" },
	{ color = "blue", label = ZSTR "$$$/Organize/ColorLabel/Blue=Blue" },
	{ color = "purple", label = ZSTR "$$$/Organize/ColorLabel/Purple=Purple" },
}

local WFCatColorLabels = {}

--------------------------------------------------------------------------------
local function distinctTableCompare( _, tbl1, _, tbl2 )

	return KSTableUtils.deepEquals( tbl1, tbl2 )

end

-------------------------------------------------------------------------------

local kMaxLabelBytes = 128
local kMaxCustomColorCount = 5
--------------------------------------------------------------------------------

local function isValidHexColor( color )

	return type( color ) == "string"
		and string.match( color, "^#%x%x%x%x%x%x$" ) ~= nil

end

--------------------------------------------------------------------------------

local function validateColorLabelMapping( colorLabelMapping )

	local standardColors = {}
	local customColorCount = 0

	for _, entry in ipairs( defaultColorLabelMapping ) do
		standardColors[ entry.color ] = { present = false, label = entry.label }
	end

	for _, entry in ipairs( colorLabelMapping ) do

		local color = entry.color
		local label = entry.label

		-- Color must be a non-empty string
		if type( color ) ~= "string" or #color == 0 then
			return false
		end

		-- Color must be a standard name or a valid sRGB hex value
		if standardColors[ color ]  then
			standardColors[ color ].present = true
		else
			if isValidHexColor( color ) then
				customColorCount = customColorCount + 1
			else
				return false
			end
		end

		-- Label must be a non-empty string and not a standard color
		if type( label ) ~= "string" or #label == 0 then
			return false
		end

		-- Label must not exceed 128 UTF-8 bytes
		if #label > kMaxLabelBytes then
			return false
		end

	end

	-- All standard colors must be present (cannot be deleted)
	for _, info in pairs( standardColors ) do

		if not info.present then
			return false
		end

	end

	-- We allow up to 5 custom colors
	if customColorCount > kMaxCustomColorCount then
		return false
	end

	return true

end
--------------------------------------------------------------------------------
--[[!
	\brief Update the color label mapping in OZ catalog document.
	
	Called when user adds, removes, or renames a color label.
	This is also used for the initial "slurp" when user first customizes
	their color labels.
	
	\param catalog (WFCatalog) The catalog instance
	\param colorLabelMapping (table) Array of { color = string, label = string }
	
	\return Observable that completes when update is applied
]]--
--------------------------------------------------------------------------------

function WFCatColorLabels.updateColorLabelMapping( catalog, colorLabelMapping )

	if not validateColorLabelMapping( colorLabelMapping ) then
		return Rx.Observable.throw( "Invalid color label mapping" )
	end

	local catalogId = catalog:ozCatalogId()
	
	logger:infof( "Updating color label mapping: %d entries", #colorLabelMapping )
	
	return catalog:docStore():docValue( catalogId )

		:flatMap( function( currentDoc )
		
			local currentMapping = derefOpt( currentDoc, "colorLabelMapping" ) or {}
			local mappingOverlay = WFTableMerge.createOverlay( currentMapping, colorLabelMapping )
			
			if not next( mappingOverlay ) then
				return Rx.Observable.just( true )
			end
			
			return catalog:docStore():applyOverlay( {
				_id = catalogId,
				colorLabelMapping = mappingOverlay,
			} )
			
		end )
		:tapOnError( function( err )
			logger:errorf( "Updating color label mapping failed. Error:%s", err )
		end )

end

--------------------------------------------------------------------------------
--[[!
	\brief Get an ongoing stream of color label mapping from OZ.
	
	Emits the color label mapping from the catalog document.
	If no mapping exists, emits the default color label mapping.
	
	\param catalog (WFCatalog) The catalog instance
	
	\return Observable that emits color label mapping arrays
]]--
--------------------------------------------------------------------------------

function WFCatColorLabels.colorLabelMappingStream( catalog )

	return catalog:docStore():ongoingDocValue( catalog:ozCatalogId() )
		
		:map( function( docValue )
			
			local colorLabelMapping = derefOpt( docValue, "colorLabelMapping" )
			
			-- Return the mapping only if it exists and has entries
			if colorLabelMapping and #colorLabelMapping > 0 then
				return colorLabelMapping
			end
			
			-- Return default color label mapping if no custom mapping exists
			return defaultColorLabelMapping
		end )
		
		:distinctUntilChanged( nil, distinctTableCompare )

end

--------------------------------------------------------------------------------

return WFCatColorLabels
