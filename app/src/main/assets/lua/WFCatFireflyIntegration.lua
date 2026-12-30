--[[----------------------------------------------------------------------------

WFCatFireflyIntegration.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains
the property of Adobe and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe and its suppliers
and are protected by all applicable intellectual property laws, including trade
secret and copyright laws. Dissemination of this information or reproduction of
this material is strictly forbidden unless prior written permission is obtained
from Adobe.

------------------------------------------------------------------------------]]

	-- Rx
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'

	-- WF.core.os
local WFFileUtils = require 'WFFileUtils'

	-- WF.oz_client.services
local WFImageStorageService = require 'WFImageStorageService'
local WFFireflyService = require 'WFFireflyService'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )
local derefOpt = assert( KSTableUtils.derefOpt )

--==============================================================================

local WFCatFireflyIntegration = {}

--------------------------------------------------------------------------------

local function getNonNilWFCatalogStream( wfCatalogStream )

	return wfCatalogStream
		:filter( function( wfCatalog )
			return wfCatalog ~= nil
		end )
		:take( 1 )

end

--------------------------------------------------------------------------------

local function validateFilePaths( filePaths )

	if #filePaths == 0 then
		return "filePaths must contain at least one local path"
	end

	for i, filePath in ipairs( filePaths ) do

		if type( filePath ) ~= 'string' then
			return string.format( "filePaths[%d] must be a string", i )
		end

		if not WFFileUtils.exists( filePath ) then
			return string.format( "filePaths[%d] does not exist: %s", i, tostring( filePath ) )
		end

	end

end

--------------------------------------------------------------------------------

local function createStorageInputs( filePaths )

	local inputs = {}
	local orderedInputIds = {}

	for i, filePath in ipairs( filePaths ) do

		local fileSize = derefOpt( WFFileUtils.fileAttributes( filePath ), 'fileSize' )

		if type( fileSize ) ~= 'number' then
			return nil, string.format( "Unable to determine file size for filePaths[%d]: %s", i, filePath )
		end

		local inputId = KSIdGenerator.uuidInLowercaseHex()

		orderedInputIds[ #orderedInputIds + 1 ] = inputId
		inputs[ #inputs + 1 ] = {
			path = filePath,
			length = fileSize,
			id = inputId
		}

	end

	return inputs, orderedInputIds

end

--------------------------------------------------------------------------------

local function getUploadedUrls( uploadOutputs, orderedInputIds )

	local uploadedUrls = {}

	for i, inputId in ipairs( orderedInputIds ) do

		local getUrl = derefOpt( uploadOutputs, inputId, 'get' )

		if type( getUrl ) ~= 'string' then
			return nil, string.format( "Storage upload result missing 'get' URL for input %d", i )
		end

		uploadedUrls[ #uploadedUrls + 1 ] = getUrl

	end

	return uploadedUrls

end

--------------------------------------------------------------------------------

function WFCatFireflyIntegration.generateFireflyDeeplinkUrl( wfCatalogStream, filePaths, fireflyModule, config )

	check( 'table', 'table', 'string', '?table' )

	local validationError = validateFilePaths( filePaths )

	if validationError then
		return Observable.throw( validationError )
	end

	local inputs, orderedInputIds = createStorageInputs( filePaths )

	if not inputs then
		return Observable.throw( orderedInputIds )
	end

	local previousPercentComplete

	local result = getNonNilWFCatalogStream( wfCatalogStream )
		:flatMapLatest( function( wfCatalog )
			return WFImageStorageService.uploadInputs( wfCatalog:ozUser(), inputs )
		end )
		:map( function( uploadOutputs, progress )

			local resultProgress = {
				percentComplete = previousPercentComplete
			}

			if progress ~= nil then
				previousPercentComplete = derefOpt( progress, 'percentComplete' )
				resultProgress.percentComplete = previousPercentComplete
			end

			if progress == nil then

				local uploadedUrls, uploadedUrlsError = getUploadedUrls( uploadOutputs, orderedInputIds )
				local fireflyInput = nil

				if not uploadedUrls then
					error( uploadedUrlsError )
				end

				if fireflyModule == WFFireflyService.Modules.Boards then
					fireflyInput = uploadedUrls
				else
					fireflyInput = uploadedUrls[ 1 ]
				end

				resultProgress.fireflyDeeplinkUrl = WFFireflyService.generateDeeplinkUrl( fireflyInput, fireflyModule, config )

			end

			return resultProgress

		end )

	return result

end

--------------------------------------------------------------------------------

return WFCatFireflyIntegration
