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

------------------------------------------------------------------------------]]

local WFRxTestCase = require 'WFRxTestCase'
local WFCatSearchV3FieldMapper = require 'WFCatSearchV3FieldMapper'

--------------------------------------------------------------------------------

local WFCatSearchV3FieldMapperTest = {}

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestMapFieldName( rxTest )

	local result = WFCatSearchV3FieldMapper.mapFieldName( 'lightroom_album_id' )
	rxTest:expectEqual( 'parent.id', result )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestMapSortField( rxTest )

	local result = WFCatSearchV3FieldMapper.mapSortField( 'user_updated_date' )
	rxTest:expectEqual( 'userUpdatedDate', result )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestRequiresFunction( rxTest )

	local functionName = WFCatSearchV3FieldMapper.requiresFunction( 'rating' )
	rxTest:expectEqual( 'ratingFilter', functionName )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestIsFilterField( rxTest )

	-- Fields in _fieldMapping should be recognized as filter fields
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'lightroom_camera' ) )

	-- Fields in _functionFilters should be recognized as filter fields
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'rating' ) )


	-- Control/configuration fields should NOT be recognized as filter fields
	rxTest:expectEqual( false, WFCatSearchV3FieldMapper.isFilterField( 'scope' ) )

	-- Unknown fields should NOT be recognized as filter fields
	rxTest:expectEqual( false, WFCatSearchV3FieldMapper.isFilterField( 'some_random_field' ) )

end

--------------------------------------------------------------------------------
-- Test Reverse Mapping
--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName_Camera( rxTest )

	local v2Name = WFCatSearchV3FieldMapper.reverseMapFieldName( 'cameraAgg:raw' )
	rxTest:expectEqual( 'lightroom_camera', v2Name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName_Location( rxTest )

	local v2Name = WFCatSearchV3FieldMapper.reverseMapFieldName( 'locationAgg:raw' )
	rxTest:expectEqual( 'lightroom_location', v2Name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName_Keywords( rxTest )

	local v2Name = WFCatSearchV3FieldMapper.reverseMapFieldName( 'keywords:lowercase' )
	rxTest:expectEqual( 'lightroom_keyword_lc', v2Name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName_UnknownPassthrough( rxTest )

	-- Unknown v3 names should pass through unchanged
	local v2Name = WFCatSearchV3FieldMapper.reverseMapFieldName( 'unknownField' )
	rxTest:expectEqual( 'unknownField', v2Name )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestMapFieldName_ColorLabel( rxTest )

	local result = WFCatSearchV3FieldMapper.mapFieldName( 'lightroom_color_label' )
	rxTest:expectEqual( 'labelColor:raw', result )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName( rxTest )

	-- v3 -> v2 mappings
	rxTest:expectEqual( 'lightroom_flength',
		WFCatSearchV3FieldMapper.reverseMapFieldName( 'focalLength' ) )
	rxTest:expectEqual( 'lightroom_camera',
		WFCatSearchV3FieldMapper.reverseMapFieldName( 'cameraAgg:raw' ) )
	rxTest:expectEqual( 'lightroom_person',
		WFCatSearchV3FieldMapper.reverseMapFieldName( 'people.personId' ) )

	-- Unknown field passes through unchanged
	rxTest:expectEqual( 'unknown_field',
		WFCatSearchV3FieldMapper.reverseMapFieldName( 'unknown_field' ) )

end

--------------------------------------------------------------------------------
-- Test rating mapping
--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestMapFieldName_Rating( rxTest )

	local result = WFCatSearchV3FieldMapper.mapFieldName( 'rating' )
	rxTest:expectEqual( 'ratings.rating', result )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestReverseMapFieldName_Rating( rxTest )

	local v2Name = WFCatSearchV3FieldMapper.reverseMapFieldName( 'ratings.rating' )
	rxTest:expectEqual( 'rating', v2Name )

end

--------------------------------------------------------------------------------
-- Test Function-Based Facets
--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestGetFunctionFacet_Orientation( rxTest )

	local facet = WFCatSearchV3FieldMapper.getFunctionFacet( 'lightroom_orientation' )
	rxTest:expectNotEqual( nil, facet )
	rxTest:expectNotEqual( nil, facet[ "function:lrFacet" ] )

	local funcParams = facet[ "function:lrFacet" ].funcParams
	rxTest:expectEqual( "orientation:raw", funcParams.field )
	rxTest:expectEqual( 1, #funcParams.excludes )
	rxTest:expectEqual( "panoramic", funcParams.excludes[ 1 ] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestGetFunctionFacet_Depthmap( rxTest )

	local facet = WFCatSearchV3FieldMapper.getFunctionFacet( 'lightroom_depthmap' )
	rxTest:expectNotEqual( nil, facet )
	rxTest:expectNotEqual( nil, facet[ "function:lrFacet" ] )

	local funcParams = facet[ "function:lrFacet" ].funcParams
	rxTest:expectEqual( "hasEmbeddedDepthMap", funcParams.field )
	rxTest:expectEqual( 1, #funcParams.excludes )
	rxTest:expectEqual( false, funcParams.excludes[ 1 ] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestGetFunctionFacet_Imported( rxTest )

	local facet = WFCatSearchV3FieldMapper.getFunctionFacet( 'lightroom_imported' )
	rxTest:expectNotEqual( nil, facet )
	rxTest:expectNotEqual( nil, facet[ "function:lrContributors" ] )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestGetFunctionFacet_SimpleField( rxTest )

	-- Simple facet fields should return nil
	rxTest:expectEqual( nil,
		WFCatSearchV3FieldMapper.getFunctionFacet( 'lightroom_camera' ) )
	rxTest:expectEqual( nil,
		WFCatSearchV3FieldMapper.getFunctionFacet( 'lightroom_lens' ) )

end

--------------------------------------------------------------------------------
-- Test Camera Settings Function Filters
--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestRequiresFunction_CameraSettings( rxTest )

	rxTest:expectEqual( 'lrCameraSettingsFilter',
		WFCatSearchV3FieldMapper.requiresFunction( 'lightroom_iso' ) )
	rxTest:expectEqual( 'lrCameraSettingsFilter',
		WFCatSearchV3FieldMapper.requiresFunction( 'lightroom_ss' ) )
	rxTest:expectEqual( 'lrCameraSettingsFilter',
		WFCatSearchV3FieldMapper.requiresFunction( 'lightroom_fstop' ) )
	rxTest:expectEqual( 'lrCameraSettingsFilter',
		WFCatSearchV3FieldMapper.requiresFunction( 'lightroom_flength' ) )

end

--------------------------------------------------------------------------------

function WFCatSearchV3FieldMapperTest.rxTestIsFilterField_CameraSettings( rxTest )

	-- Camera settings fields should be recognized as filter fields
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'lightroom_iso' ) )
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'lightroom_ss' ) )
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'lightroom_fstop' ) )
	rxTest:expectEqual( true, WFCatSearchV3FieldMapper.isFilterField( 'lightroom_flength' ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSearchV3FieldMapperTest', WFCatSearchV3FieldMapperTest )
