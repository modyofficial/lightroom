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

	-- WF.core.utils
local WFArguments = require 'WFArguments'
local KSJsonEncoder = require 'KSJsonEncoder'
local WFConfiguration = require 'WFConfiguration'
local WFLogger = require 'WFLogger'
local WFTableMerge = require 'WFTableMerge'
local WFPlatformInfo = require 'WFPlatformInfo'
local KSPrefs = require 'KSPrefs'

	-- WF.web
local WFURI = require 'WFURI'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )

local logger = WFLogger( 'WFFireflyService' )

--------------------------------------------------------------------------------

local FORCE_STAGE_ENVIRONMENT = WFConfiguration.Tools.ForceStageRedirection or KSPrefs.ForceStageRedirection

-- Adobe Firefly Endpoint

local kFireflyEndpoint_Prod = 'https://firefly.adobe.com'
local kFireflyEndpoint_Stage = 'https://firefly-stage.corp.adobe.com'

local kBoardsEndpoint_Prod = kFireflyEndpoint_Prod .. '/boards'
local kBoardsEndpoint_Stage = kFireflyEndpoint_Stage .. '/boards'

--------------------------------------------------------------------------------

local kFireflyServiceModules = {
	ImageEdit = "ImageEdit",
	VideoGeneration = "VideoGeneration",
	Boards = "Boards"
}

--------------------------------------------------------------------------------

local WFFireflyService = {}

--------------------------------------------------------------------------------

local function getFireflyEndpoint( isStage )

	if isStage or FORCE_STAGE_ENVIRONMENT then
		return kFireflyEndpoint_Stage
	end

	return kFireflyEndpoint_Prod

end

--------------------------------------------------------------------------------

local function getBoardsEndpoint( isStage )

	if isStage or FORCE_STAGE_ENVIRONMENT then
		return kBoardsEndpoint_Stage
	end

	return kBoardsEndpoint_Prod

end

--------------------------------------------------------------------------------

local function getReferrer()

	if WFPlatformInfo.isNimbus() then
		return "LrDesktop"
	elseif WFPlatformInfo.isClassic() then
		return "LrClassic"
	else
		return "Unknown"
	end

end

--------------------------------------------------------------------------------

local function createVideoGenerationPayload( presignedUrl )

	return {
		version = "1.1",
		module = "VideoGeneration",
		config = {
			type = "asset",
			referrer = getReferrer(),
			frames = {
				{
					fileId = presignedUrl,
					t = 0
				}
			},
			action = "videoFrame",
			origin = "presignedUrl"
		}
	}

end

--------------------------------------------------------------------------------

local function createImageEditingPayload( presignedUrl )

	return {
		version = "1.1",
		module = "ImageEdit",
		config = {
			type = "asset",
			referrer = getReferrer(),
			action = "open",
			origin = "presignedUrl",
			assetId = presignedUrl
		}
	}

end

--------------------------------------------------------------------------------

local function getNormalizedPresignedUrls( presignedUrlOrUrls )

	local presignedUrls = {}

	if type( presignedUrlOrUrls ) == 'string' then
		presignedUrls[ 1 ] = presignedUrlOrUrls
	elseif type( presignedUrlOrUrls ) == 'table' then

		if #presignedUrlOrUrls == 0 then
			error( "presignedUrlOrUrls must contain at least one URL" )
		end

		for i, presignedUrl in ipairs( presignedUrlOrUrls ) do

			if type( presignedUrl ) ~= 'string' then
				error( string.format( "presignedUrlOrUrls[%d] must be a string", i ) )
			end

			presignedUrls[ #presignedUrls + 1 ] = presignedUrl

		end

	end

	return presignedUrls

end

--------------------------------------------------------------------------------

function WFFireflyService.generateDeeplinkUrl( presignedUrlOrUrls, fireflyModule, config )
	
	check( 'string|table', 'string', '?table' )

	local presignedUrls = getNormalizedPresignedUrls( presignedUrlOrUrls )
	local firstPresignedUrl = presignedUrls[ 1 ]
	
	if fireflyModule == kFireflyServiceModules.Boards then

		local escapedPresignedUrls = {}

		for _, presignedUrl in ipairs( presignedUrls ) do
			escapedPresignedUrls[ #escapedPresignedUrls + 1 ] = WFURI.escape( presignedUrl, 'http_query_key' )
		end

		local commaSeparatedEscapedUrls = table.concat( escapedPresignedUrls, ',' )
		
		return string.format( "%s/new?import-adobe-storage=%s", getBoardsEndpoint(), commaSeparatedEscapedUrls )
		
	else
		
		local hData

		if fireflyModule == kFireflyServiceModules.VideoGeneration then
			hData = createVideoGenerationPayload( firstPresignedUrl )

		elseif fireflyModule == kFireflyServiceModules.ImageEdit then
			hData = createImageEditingPayload( firstPresignedUrl )

		else
			hData = createImageEditingPayload( firstPresignedUrl )
		end
		
		WFTableMerge.applyOverlay( hData.config, config )
		
		local jsonEncodedHdata = KSJsonEncoder.encodeOzUploadJson( hData )

		local returnUrl = string.format("%s/hub?hData=%s", getFireflyEndpoint(), WFURI.escape( jsonEncodedHdata, 'http_query_key' ) )

		return returnUrl
	
	end

end

--------------------------------------------------------------------------------

WFFireflyService.Modules = kFireflyServiceModules

--------------------------------------------------------------------------------

return WFFireflyService
