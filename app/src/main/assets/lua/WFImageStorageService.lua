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

	-- Rx
local Rx = require 'Rx'
local Observable = Rx.Observable

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local WFArguments = require 'WFArguments'
local WFLogger = require 'WFLogger'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFConfiguration = require 'WFConfiguration'
local KSIdGenerator = require 'KSIdGenerator'
local KSPrefs = require 'KSPrefs'

	-- WF.core.lua
local KSData = require 'KSData'

	-- WF.core.os
local WFFileUtils = require 'WFFileUtils'

	-- WF.web
local KSJsonDecoder = require 'KSJsonDecoder'
local WFRxHttpClient = require 'WFRxHttpClient'

--------------------------------------------------------------------------------

local logger = WFLogger( 'WFImageStorageService' )

local check = assert( WFArguments.check )

local KSTableUtils_derefOpt = KSTableUtils.derefOpt

--------------------------------------------------------------------------------

local FORCE_STAGE_ENVIRONMENT = WFConfiguration.Tools.ForceStageRedirection or KSPrefs.ForceStageRedirection

-- Adobe S3 Storage Utils Endpoint

local kS3StorageEndpoint_Prod = 'https://image.adobe.io/utils/storage'
local kS3StorageEndpoint_Stage = 'https://image-stage.adobe.io/utils/storage'


--============================================================================--

local WFImageStorageService = {}

--------------------------------------------------------------------------------

local function getEndpoint( isStage )

	if isStage or FORCE_STAGE_ENVIRONMENT then
		return kS3StorageEndpoint_Stage
	end

	return kS3StorageEndpoint_Prod

end

--------------------------------------------------------------------------------

local function groupInputs( inputs, maxInputsPerGroup )

	local groups = {}
	local numGroups = math.ceil( #inputs / maxInputsPerGroup )

	for i = 1, numGroups do
		local startIdx = ( i - 1 ) * maxInputsPerGroup + 1
		local endIdx = math.min( i * maxInputsPerGroup, #inputs )

		local group = {}
		for j = startIdx, endIdx do
			group[ #group + 1 ] = inputs[ j ]
		end

		groups[ #groups + 1 ] = group
	end

	return groups

end

--------------------------------------------------------------------------------

local function clampToZeroOne( value )

	if type( value ) ~= 'number' then
		return 0
	end

	if value < 0 then
		return 0
	end

	if value > 1 then
		return 1
	end

	return value

end

--------------------------------------------------------------------------------

local function performUploadInputsToStorageService( wfCatUser, inputs )

	local requestHeaders = {
		{
			header = 'X-Api-Key',
			value = "LightroomAndroid2022" -- FIXME: Required for now.
		},
		{
			header = 'Content-Type',
			value = "application/json"
		}
	}

	local requestOptions = {
		requestMethod = 'GET',
		returnHttpErrorsAsData = true,
		requestHeaders = requestHeaders,
		requestCost = WFRxHttpClient.requestCostLow,
		requestPriority = WFRxHttpClient.requestPriorityHigh,
	}

	-- Issue the Request


	local numInputs = #inputs

	local endpointWithNum = string.format( "%s?num=%d", getEndpoint(), numInputs )

	return wfCatUser:get( endpointWithNum, requestOptions )

		:flatMap( function( response, headers )

			local statusCode = KSTableUtils_derefOpt( headers, 'status_code' )

			if statusCode == '200' then

				local luaResponse = KSJsonDecoder.decodeWebSafeJson( response )

				local urls = KSTableUtils_derefOpt( luaResponse, "outputs", "urls" )

				for i, urlPair in ipairs( urls ) do
					urlPair.path = KSTableUtils.derefOpt( inputs[ i ], 'path' )
					urlPair.data =  KSTableUtils.derefOpt( inputs[ i ], 'data' )
					urlPair.length = inputs[ i ].length
					urlPair.id = inputs[ i ].id
				end	

				return Observable.from( urls )

			end

			return Observable.throw( "The request to get the storage service URLs failed." )

		end )

		:map( function( urlPair )

			local inputUploadURL = KSTableUtils_derefOpt( urlPair, "put" )
			local inputFilePath = KSTableUtils_derefOpt( urlPair, "path" )
			local inputData = KSTableUtils_derefOpt( urlPair, "data" )
			local inputFileLength = KSTableUtils_derefOpt( urlPair, "length" )

			-- Upload the image to the storage service.

			local requestHeaders = {
				{
					header = 'Content-Type',
					value = 'image/jpeg'
				},
				{
					header = 'Content-Length',
					value = inputFileLength
				}
			}

			local requestOptions = {
				requestMethod = 'PUT',
				requestHeaders = requestHeaders,
				requestCost = WFRxHttpClient.requestCostLow,
				requestPriority = WFRxHttpClient.requestPriorityHigh,
				withoutAdobeAuthorization = true,
				includeProgress = true,
			}
			
			if inputFilePath then
				requestOptions[ 'dataFormat' ] = 'filePath'
			end

			local inputBody = inputData or inputFilePath
			
			return wfCatUser:putBinary( inputUploadURL, inputBody, requestOptions )

				:map( function( data, headers, progress )
					return urlPair, progress
				end )

		end )

		:flatMerge( 3 )

end

--------------------------------------------------------------------------------

--[[!

	\brief Uploads a list of inputs to the storage service in groups.

	\param wfCatUser (WFCatUser) The signed in user.
	\param inputs (table) A list of inputs to upload, where each input is a table containing:
		{
			path (string): The file path of the input,
			length (number): The length of the input in bytes,
			id (string): A unique identifier for the input
		}

	\return (Observable) An Observable that emits a single value containing a list of URLs
		for the uploaded inputs. The inputs are processed in groups of 5 to comply with
		the storage service's limitations.

--]]

function WFImageStorageService.uploadInputs( wfCatUser, inputs )

	check( "WFCatUser", "table" )

	-- Split the inputs into groups of 5, as the storage service can only handle
	-- 5 inputs at a time.

	local maxInputsPerRequest = 5
	local inputGroups = groupInputs( inputs, maxInputsPerRequest )
	local bytesById = {}
	local latestPercentById = {}
	local totalBytes = 0
	local lastOverallPercent = 0

	for _, input in ipairs( inputs ) do

		local inputId = input.id
		local inputLength = input.length

		if type( inputLength ) ~= 'number' or inputLength < 0 then
			inputLength = 0
		end

		bytesById[ inputId ] = inputLength
		totalBytes = totalBytes + inputLength
		latestPercentById[ inputId ] = 0

	end

	local resultObs = Observable.from( inputGroups )

		:map( function( inputGroup )
			return performUploadInputsToStorageService( wfCatUser, inputGroup )
		end )

		:flatMerge( 1 ) -- Limit the number of concurrent requests to 1.
		:map( function( urlPair, progress )

			if progress == nil then
				return urlPair, progress
			end

			local inputId = KSTableUtils_derefOpt( urlPair, 'id' )
			local latestPercent = latestPercentById[ inputId ]
			local incomingPercent = clampToZeroOne( KSTableUtils_derefOpt( progress, 'percentComplete' ) )

			if type( latestPercent ) == 'number' then
				latestPercentById[ inputId ] = math.max( latestPercent, incomingPercent )
			end

			local uploadedBytes = 0

			if totalBytes > 0 then

				for id, inputBytes in pairs( bytesById ) do
					uploadedBytes = uploadedBytes + inputBytes * ( latestPercentById[ id ] or 0 )
				end

			end

			local overallPercent = totalBytes > 0 and ( uploadedBytes / totalBytes ) or 0
			overallPercent = math.max( lastOverallPercent, clampToZeroOne( overallPercent ) )
			lastOverallPercent = overallPercent

			local aggregateProgress = {}

			if type( progress ) == 'table' then

				for key, value in pairs( progress ) do
					aggregateProgress[ key ] = value
				end

			end

			aggregateProgress.percentComplete = overallPercent

			return urlPair, aggregateProgress

		end )
		:share()
		
	local finalResultObs = resultObs:scan( function( allUrls, url )

			allUrls[ url.id ] = url
			return allUrls

		end, {} )

		:takeLast( 1 )
		
		
	return resultObs:merge( finalResultObs )

end

--------------------------------------------------------------------------------

function WFImageStorageService.uploadFromData( wfCatUser, data )

	check( 'WFCatUser', 'KSData' )

	return WFImageStorageService.uploadFromDataList( wfCatUser, { data } )
		:map( function( uploadOutputs, progress )

			if progress == nil then
				return uploadOutputs[ 1 ]
			end

			return uploadOutputs, progress

		end )

end

--------------------------------------------------------------------------------

function WFImageStorageService.uploadFromDataList( wfCatUser, dataList )

	check( 'WFCatUser', 'table' )

	if #dataList == 0 then
		error( 'dataList must contain at least one KSData value' )
	end

	local inputs = {}
	local orderedInputIds = {}

	for i, data in ipairs( dataList ) do

		if not KSData.isData( data ) then
			error( string.format( 'dataList[%d] must be KSData', i ) )
		end

		local inputId = KSIdGenerator.uuidInLowercaseHex()

		orderedInputIds[ #orderedInputIds + 1 ] = inputId
		inputs[ #inputs + 1 ] = {
			data = data,
			length = KSData.length( data ),
			id = inputId
		}

	end

	return WFImageStorageService.uploadInputs( wfCatUser, inputs )
		:map( function( uploadOutputs, progress )

			if progress ~= nil then
				return uploadOutputs, progress
			end

			local orderedUploadOutputs = {}

			for i, inputId in ipairs( orderedInputIds ) do

				local uploadOutput = KSTableUtils_derefOpt( uploadOutputs, inputId )

				if uploadOutput == nil then
					error( string.format( 'Storage upload result missing output for input %d', i ) )
				end

				orderedUploadOutputs[ #orderedUploadOutputs + 1 ] = uploadOutput

			end

			return orderedUploadOutputs

		end )

end

--------------------------------------------------------------------------------

function WFImageStorageService.uploadFromFilePath( wfCatUser, filePath )

	check( "WFCatUser", 'string' )
	
	local inputId = KSIdGenerator.uuidInLowercaseHex()
	
	local inputs = {
		{
			path = filePath,
			length = WFFileUtils.fileAttributes( filePath ).fileSize,
			id = inputId
		}
	}
	
	return WFImageStorageService.uploadInputs( wfCatUser, inputs )
		:map( function( uploadOutputs, progress )
		
			if progress == nil then
			
				return uploadOutputs[ inputId ]
				
			end
			
			return uploadOutputs, progress
			
		end )
	
end


return WFImageStorageService
