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

local function resolveDuplicateFilenames( assetFileNameList )
	local nameIndexMap = {}
	local uniqueFileNameMap = {}
	
	for _, value in pairs( assetFileNameList ) do
		local assetId = value.assetId
		local fileName = value.fileName
		
		local baseName, extension = fileName:match("^(.*)%.([^.]+)$")
		
		if not baseName then
			baseName = fileName
			extension = ""
		end

		local nextIndex = ( nameIndexMap[ baseName ] or 0 ) + 1
		nameIndexMap[ baseName ] = nextIndex

		if nextIndex ~= 1 then
			-- Build new name
			local newName = string.format( "%s-%d", baseName, nextIndex )
			if extension and #extension > 0 then
				newName = newName .. "." .. extension
			end
			uniqueFileNameMap[ assetId ] = newName
		else
			uniqueFileNameMap[ assetId ] = fileName
		end
	end
	return uniqueFileNameMap		
end

return {
	resolveDuplicateFilenames = resolveDuplicateFilenames	
}
