--[[----------------------------------------------------------------------------

WFCatColorLabelsTest.lua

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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatColorLabels = require 'WFCatColorLabels'

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'

--------------------------------------------------------------------------------

local createFakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog
local derefOpt = KSTableUtils.derefOpt

--==============================================================================

local WFCatColorLabelsTest = {}

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestColorLabelMappingStreamReturnsDefaultWhenNoMapping( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	-- Create catalog doc without colorLabelMapping
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
	} )

	-- Stream should return default mapping
	rxTest:observe( WFCatColorLabels.colorLabelMappingStream( fakeWFCatalog ) )
		:expectData {
			{ color = "red", label = "Red" },
			{ color = "yellow", label = "Yellow" },
			{ color = "green", label = "Green" },
			{ color = "blue", label = "Blue" },
			{ color = "purple", label = "Purple" },
		}

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestColorLabelMappingStreamReturnsCustomMapping( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	local customMapping = {
		{ color = "red", label = "Rouge" },
		{ color = "yellow", label = "Jaune" },
		{ color = "green", label = "Vert" },
		{ color = "blue", label = "Bleu" },
		{ color = "purple", label = "Violet" },
	}

	-- Create catalog doc with custom mapping
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
		colorLabelMapping = customMapping,
	} )

	-- Stream should return custom mapping
	rxTest:observe( WFCatColorLabels.colorLabelMappingStream( fakeWFCatalog ) )
		:expectData( customMapping )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestColorLabelMappingStreamEmitsUpdates( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	-- Create catalog doc with initial mapping
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
		colorLabelMapping = {
			{ color = "red", label = "Red" },
			{ color = "yellow", label = "Yellow" },
            { color = "green", label = "Green" },
            { color = "blue", label = "Blue" },
            { color = "purple", label = "Purple" },
            { color = "#964B00", label = "Brown" },
		},
	} )

	local streamObs = rxTest:observe( WFCatColorLabels.colorLabelMappingStream( fakeWFCatalog ) )

	streamObs:expectData {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
        { color = "green", label = "Green" },
        { color = "blue", label = "Blue" },
        { color = "purple", label = "Purple" },
        { color = "#964B00", label = "Brown" },
	}

	local updateMapping = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "#964B00", label = "Brownish" },
	}

	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, updateMapping ) )

	streamObs:expectData( updateMapping )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingValidatesStandardColors( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )

	-- Missing a standard color should fail validation
	local invalidMapping = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		-- Missing green, blue, purple
	}

	rxTest:observe( WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, invalidMapping ) )
		:expectError( "Invalid color label mapping" )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingValidatesHexColors( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )

	-- Invalid hex color should fail
	local invalidMapping = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "invalid", label = "Invalid" }, -- Not a valid hex
	}

	rxTest:observe( WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, invalidMapping ) )
		:expectError( "Invalid color label mapping" )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingValidatesLabelLength( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )

	-- Label exceeding 128 bytes should fail
	local longLabel = string.rep( "a", 129 )
	local invalidMapping = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = longLabel },
	}

	rxTest:observe( WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, invalidMapping ) )
		:expectError( "Invalid color label mapping" )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingValidatesMaxCustomColors( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )

	-- 5 custom colors should be allowed (maximum)
	local validMappingWith5Custom = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "#964B00", label = "Brown" },
		{ color = "#FFA500", label = "Orange" },
		{ color = "#FF0000", label = "Crimson" },
		{ color = "#00FF00", label = "Lime" },
		{ color = "#0000FF", label = "Navy" },
	}

	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, validMappingWith5Custom ) )

	-- 6 custom colors should fail validation (exceeds maximum)
	local invalidMappingWith6Custom = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "#964B00", label = "Brown" },
		{ color = "#FFA500", label = "Orange" },
		{ color = "#FF0000", label = "Crimson" },
		{ color = "#00FF00", label = "Lime" },
		{ color = "#0000FF", label = "Navy" },
		{ color = "#FF00FF", label = "Magenta" }, -- 6th custom color
	}

	rxTest:observe( WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, invalidMappingWith6Custom ) )
		:expectError( "Invalid color label mapping" )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingAddsCustomColor( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	-- Create catalog doc
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
	} )

	local mappingWithCustom = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "#964B00", label = "Brown" },
	}

	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, mappingWithCustom ) )

	-- Verify the mapping was saved
	rxTest:observe( fakeWFCatalog:docStore():ongoingDocValue( catalogId )
		:take( 1 )
		:map( function( doc )
			return derefOpt( doc, "colorLabelMapping" )
		end )
	)
		:expectData( mappingWithCustom )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingDeletesCustomColor( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	-- Create catalog doc with custom colors
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
		colorLabelMapping = {
			{ color = "red", label = "Red" },
			{ color = "yellow", label = "Yellow" },
			{ color = "green", label = "Green" },
			{ color = "blue", label = "Blue" },
			{ color = "purple", label = "Purple" },
			{ color = "#964B00", label = "Brown" },
			{ color = "#FFA500", label = "Orange" },
		},
	} )

	-- Remove one custom color
	local mappingWithoutBrown = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
		{ color = "#FFA500", label = "Orange" },
	}

	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, mappingWithoutBrown ) )

	-- Verify Brown was deleted but Orange remains
	rxTest:observe( fakeWFCatalog:docStore():ongoingDocValue( catalogId )
		:take( 1 )
		:map( function( doc )
			return derefOpt( doc, "colorLabelMapping" )
		end )
	)
		:expectData( mappingWithoutBrown )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingModifiesLabel( rxTest )


	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	-- Create catalog doc with initial mapping
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
		colorLabelMapping = {
			{ color = "red", label = "Red" },
			{ color = "yellow", label = "Yellow" },
			{ color = "green", label = "Green" },
			{ color = "blue", label = "Blue" },
			{ color = "purple", label = "Purple" },
		},
	} )

	-- Modify a label
	local modifiedMapping = {
		{ color = "red", label = "Rouge" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
	}

	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, modifiedMapping ) )

	-- Verify the label was updated
	rxTest:observe( fakeWFCatalog:docStore():ongoingDocValue( catalogId )
		:take( 1 )
		:map( function( doc )
			return derefOpt( doc, "colorLabelMapping" )
		end )
	)
		:expectData( modifiedMapping )

end

--------------------------------------------------------------------------------

function WFCatColorLabelsTest.rxTestUpdateColorLabelMappingNoOpWhenUnchanged( rxTest )

	local fakeWFCatalog = createFakeWFCatalog( rxTest )
	local catalogId = fakeWFCatalog:ozCatalogId()

	local mapping = {
		{ color = "red", label = "Red" },
		{ color = "yellow", label = "Yellow" },
		{ color = "green", label = "Green" },
		{ color = "blue", label = "Blue" },
		{ color = "purple", label = "Purple" },
	}

	-- Create catalog doc with mapping
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue {
		_id = catalogId,
		type = 'catalog',
		colorLabelMapping = mapping,
	} )

	-- Update with same mapping should complete successfully (no-op)
	rxTest:waitFor(
		WFCatColorLabels.updateColorLabelMapping( fakeWFCatalog, mapping ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatColorLabelsTest', WFCatColorLabelsTest )
