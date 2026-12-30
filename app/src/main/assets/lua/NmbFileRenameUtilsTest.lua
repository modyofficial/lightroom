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

local NmbFileRenameUtils = require 'NmbFileRenameUtils'
local WFRxTestCase = require 'WFRxTestCase'

local  NmbFileRenameUtilsTest = {}

function NmbFileRenameUtilsTest.testResolveDuplicateFilenames()

	local assetFileNameList = 
	{ 	
		{ assetId = 1, fileName = "filea.jpg" }, 
		{ assetId = 2, fileName = "fileb.jpg" },
		{ assetId = 3, fileName = "filea.jpg" },
		{ assetId = 4, fileName = "filea.jpg" },
		{ assetId = 5, fileName = "fileb.jpg" },
		{ assetId = 6, fileName = "filea.jpg" },
		{ assetId = 7, fileName = "filea.png" },
		{ assetId = 8, fileName = "filea.jpeg" },
		{ assetId = 9, fileName = "fileb.png" },
		
	}
	local expectedResult = 
	{ 	
		[ 1 ] = "filea.jpg",
		[ 2 ] = "fileb.jpg",
		[ 3 ] = "filea-2.jpg",
		[ 4 ] = "filea-3.jpg",
		[ 5 ] = "fileb-2.jpg",
		[ 6 ] = "filea-4.jpg",
		[ 7 ] = "filea-5.png",
		[ 8 ] = "filea-6.jpeg",
		[ 9 ] = "fileb-3.png",
	}
	
	local uniqueFileNameMap = NmbFileRenameUtils.resolveDuplicateFilenames( assetFileNameList )
	
	for assetId, fileName in pairs( uniqueFileNameMap ) do
		assert( fileName, expectedResult[ assetId ] )
	end
	
end

return WFRxTestCase.wrapSuite( 'NmbFileRenameUtilsTest', NmbFileRenameUtilsTest )