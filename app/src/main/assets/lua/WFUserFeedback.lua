--[[----------------------------------------------------------------------------

WFUserFeedback.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
___________________

Copyright 2022 Adobe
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
local WFArguments = require 'WFArguments'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFLocalizationUtils = require 'WFLocalizationUtils'

	-- WF.core.logger
local WFLogger = require 'WFLogger'

local KSJsonEncoder = require 'KSJsonEncoder'
local KSDate = require "KSDate"
local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils = require "KSTableUtils"
local WFRxHttpClient = require 'WFRxHttpClient'
local WFFileUtils = require 'WFFileUtils'
local KSJsonDecoder = require 'KSJsonDecoder'
local logger = WFLogger 'WFUserFeedback'

--------------------------------------------------------------------------------

-- @mark WFUserFeedback namespace

--------------------------------------------------------------------------------

local derefOpt = KSTableUtils.derefOpt

local WFUserFeedback = {}

--------------------------------------------------------------------------------

local function sendFeedbackToOz( wfUser, feedbackTable, targets )

	local eventsUrl = "/v2/events/feedback"

	local httpArgs = {

		requestMethod = 'POST',

		requestHeaders = {
			{ 
				header = 'Content-Type', 
				value = 'application/json'
			},
		}

	}
	
	local jsonData = KSJsonEncoder.encodeOzUploadJson( feedbackTable )

	return wfUser:put( eventsUrl, jsonData, httpArgs )

		:flatMap( function( responseJson, headers )

			local maybeStatusCode = KSTableUtils.derefOpt( headers, 'status_code' )

			if maybeStatusCode == '202' then

				local ozJson = KSJsonDecoder.decodeWebSafeJson( responseJson )
				local uploadObservables = {}

				for _, target in ipairs( targets ) do
					local targetId = derefOpt( target, 'id' )
					local renditionCreateUrl = derefOpt( ozJson, 'links', targetId, '/rels/rendition_create/640', 'href' )
					local filePath = derefOpt( target, 'files', 'renditions', '640', 'path' )

					if renditionCreateUrl and filePath and WFFileUtils.exists( filePath ) then

						local requestOptions = {
							requestMethod = 'PUT',
							requestCost = WFRxHttpClient.requestCostLow,
							requestPriority = WFRxHttpClient.requestPriorityHigh,
							dataFormat = 'filePath',
							withoutAdobeAuthorization = true
						}

						table.insert( uploadObservables,
							wfUser:putBinary( renditionCreateUrl, filePath, requestOptions )
								:map( function()

									return true

								end ) )
					end
				end

				if #uploadObservables > 0 then
					return Rx.Observable.concat( unpack( uploadObservables ) )
						:takeLast( 1 )
						:catch( function( responseData, errorHeaders )

							logger:warnf( "Failed to upload rendition files for feedback. Response: %s, Status: %s",
								tostring( responseData ),
								errorHeaders and errorHeaders.status_code or "unknown" )
							return Rx.Observable.just( false )

						end )
				end

				return Rx.Observable.just( true )

			elseif not headers or ( headers.status_code ~= '202' and headers.status_code ~= '404' ) then
			
				if maybeStatusCode == '403' then

					-- Oz will be sending back 403 for Edu and Enterprise K-12 user accounts which are not allowed to submit feedback.
					-- We want to silently handle this case for now until client side APIs and UI is set up to suppress
					-- K12 submission.
					-- https://jira.corp.adobe.com/browse/OZ-12108
					-- https://jira.corp.adobe.com/browse/NMB-25873
					
					logger:errorf( "Feedback cannot be posted for Edu and Enterprise K-12 accounts" )
					return Rx.Observable.just( false )

				end

				error( "Fail to Post User feedback to event with HTTP status code %s", headers.status_code )

			end

			return Rx.Observable.just( true )

		end )
end

--------------------------------------------------------------------------------

local function getAppId()

	if WFPlatformInfo.getOS() == "iOS" then
		return "LriOS"
	elseif WFPlatformInfo.getOS() == "Android" then
		return "LrA"
	elseif WFPlatformInfo.isNimbus() then
		return "LrD"
	elseif WFPlatformInfo.isClassic() then
		return "LrC"
	end

	return "Unknown"

end	

--------------------------------------------------------------------------------

local function createBaseFeedbackPayload( wfUser, feedbackInfo )

	local categories = derefOpt( feedbackInfo, 'categories' )

	-- https://wiki.corp.adobe.com/pages/viewpage.action?spaceKey=lightroom&title=Bonanza+Message+Protocol+and+API
	local feedbackTable = {

		protocol_version = "1",
		id = KSIdGenerator.uuidInLowercaseHex(),
		ts = KSDate.timeInIso8601Format( nil, false ),
		created_by = wfUser:userId(),
		feature = derefOpt( feedbackInfo, 'feature' ),
		feature_version = "1",
		permissions = { "all" },
		type = "simple",
		description = derefOpt( feedbackInfo, 'description' ),

		-- new fields for LrD 5.5
		rating = derefOpt( feedbackInfo, 'rating' ),
		app_id = getAppId(),
		locale = WFLocalizationUtils.getLocaleId(),
		feedback_id = derefOpt( feedbackInfo, 'feedbackId' ),
		device = derefOpt( feedbackInfo, 'device' ),
		models = derefOpt( feedbackInfo, 'models' ),
		request_id = derefOpt( feedbackInfo, 'requestId' ),
	}

	if categories and next( categories ) then

		feedbackTable.categories = categories

	end

	return feedbackTable

end

--------------------------------------------------------------------------------

local function buildTargetEntry( target )

	if not target.id then
		target.id = KSIdGenerator.uuidInLowercaseHex()
	end

	local catalogId = derefOpt( target, 'catalogId' )
	local hasFiles = derefOpt( target, 'files' )

	-- Skip minimal assets with no meaningful targeting information
	if target.type == 'asset' and not catalogId and not hasFiles then
		return nil, nil
	end

	local targetURL = nil

	if target.type == 'version' then

		targetURL = string.format( "/v2/catalogs/%s/assets/%s/versions/%s",
			catalogId, target.assetId, target.id )

	elseif target.type == 'asset' then
	
		if catalogId and not hasFiles then
			targetURL = string.format( "/v2/catalogs/%s/assets/%s",
				catalogId, target.id )
		end

	end

	return target.id, { href = targetURL, type = target.type }

end

--------------------------------------------------------------------------------

local function createFeedbackPayload( wfUser, target, feedbackInfo )

	local feedbackTable = createBaseFeedbackPayload( wfUser, feedbackInfo )

	local targetId, targetEntry = buildTargetEntry( target )

	if targetId then
		feedbackTable.targets = { [ targetId ] = targetEntry }
	end
	-- else: don't create targets table for minimal assets

	return feedbackTable

end

--------------------------------------------------------------------------------

local function createFeedbackPayloadMultiTarget( wfUser, targets, feedbackInfo )

	local feedbackTable = createBaseFeedbackPayload( wfUser, feedbackInfo )

	feedbackTable.targets = {}

	for _, target in ipairs( targets ) do

		local targetId, targetEntry = buildTargetEntry( target )

		if targetId then
			feedbackTable.targets[ targetId ] = targetEntry
		end

	end

	return feedbackTable

end

--------------------------------------------------------------------------------
--[[!
	\brief Post user feedback with multiple targets.
	\param wfUser (WFUser) the current logged in user
	\param targets array of target tables, each containing:
		- type: 'asset' or 'version' (required)
		- id: target ID (optional, will be generated if not provided)
		- assetId: asset ID (required for version type)
		- files: optional file information for rendition upload
		- catalogId: catalog ID (required)
	\param feedbackInfo table containing feedback information with fields:
		- rating: -1, 0, +1 (negative, neutral, positive)
		- feature: which feature feedback is for (required)
		- categories: optional table of feedback categories
		- description: optional user comments on the feature
		- feedbackId: optional feedback ID used for tracking
		- device: optional device information
		- models: optional model information for ML features
		- requestId: optional search request ID
	\return Observable<boolean> Returns true if the post to Oz was successful

--]]

function WFUserFeedback.postUserFeedbackMultiTarget( wfUser, targets, feedbackInfo )

	local feedbackTable = createFeedbackPayloadMultiTarget( wfUser, targets, feedbackInfo )

	return sendFeedbackToOz( wfUser, feedbackTable, targets )

end

--------------------------------------------------------------------------------
--[[!
	\brief Post user feedback for a specific target (asset or version)
	\param wfUser the current logged in user
	\param target table containing target information with fields:
		- type: 'asset' or 'version' (required)
		- id: target ID (optional, will be generated if not provided)
		- assetId: asset ID (required for version type)
		- files: optional file information for rendition upload
	\param feedbackInfo table containing feedback information with fields:
		- rating: -1, 0, +1 (negative, neutral, positive)
		- feature: which feature feedback is for (required)
		- categories: optional table of feedback categories
		- description: optional user comments on the feature
		- feedbackId: optional feedback ID used for tracking
		- device: optional device information
		- models: optional model information for ML features
	\return Observable<boolean> Returns true if the post to Oz was successful, false otherwise
	
--]]

function WFUserFeedback.postUserFeedback_v2( wfUser, target, feedbackInfo )

	local feedbackTable = createFeedbackPayload( wfUser, target, feedbackInfo )

	return sendFeedbackToOz( wfUser, feedbackTable, { target } )
	
end

--[[!
	\brief Post user feedback for a specific image to Oz
	\param wfCatalog the catalog
	\param optAssetId the asset ID (Must be set if optAutoSavedVersionId is provided)
	\param optAutoSavedVersionId the ID of version to use
	\param rating -1, 0, +1 (negative, neutral, positive)
	\param feature which feature feedback is for
	\param categories which category was chosen for feedback
	\param optDescription user comments on the feature
	\param optFeedbackId feedbackId used for LrW post
	\param optDeviceInfo json device info based on webpage description
	\param optModelInfo the versions or unique ids for ML models used by this feature.
	\return (boolean) Return true if the post to Oz was successful
	
--]]

function WFUserFeedback.postUserFeedback( wfCatalog, optAssetId, optAutoSavedVersionId, rating, feature, categories, optDescription, optFeedbackId, optDeviceInfo, optModelInfo, opt640PreviewPath )

	WFArguments.check( 'WFCatalog', '?string|number', '?string', 'number', 'string', '?table', '?string', '?string', '?table', '?table', '?string' )

	if optAutoSavedVersionId then
		assert( optAssetId, "Asset ID must be provided when an auto-saved version ID is provided." )
	end
	
	if opt640PreviewPath then
		assert( not optAssetId, "Previews need to be uploaded only for assets that Oz doesn't know about" )
	end

	local maybeDocValueStream = Observable.just( false )

	if optAssetId then
		maybeDocValueStream = wfCatalog:docStore():docValue( optAssetId )
	end

	return maybeDocValueStream

		:flatMap( function( maybeDocValue )
		
			local target

			-- https://wiki.corp.adobe.com/pages/viewpage.action?spaceKey=lightroom&title=Bonanza+Message+Protocol+and+API
			local feedbackTable = {

				protocol_version = "1",
				id = KSIdGenerator.uuidInLowercaseHex(),
				ts = KSDate.timeInIso8601Format( nil, false ),
				created_by = wfCatalog:ozUserId(),
				feature = feature,
				feature_version = "1",
				permissions = { "all" },
				type = "simple",
				description = optDescription,

				-- new fields for LrD 5.5
				rating = rating,
				app_id = getAppId(),
				locale = WFLocalizationUtils.getLocaleId(),

			}

			if optFeedbackId then

				feedbackTable.feedback_id = optFeedbackId

			end   

			if categories and next( categories ) then

				feedbackTable.categories = categories

			end

			if optDeviceInfo then

				feedbackTable.device = optDeviceInfo

			end

			if optModelInfo then

				feedbackTable.models = optModelInfo

			end

			if optAutoSavedVersionId and maybeDocValue then

				local catalogId = wfCatalog:ozCatalogId()

				local targetURL = string.format( "/v2/catalogs/%s/assets/%s/versions/%s",
						catalogId, maybeDocValue._id, optAutoSavedVersionId )

				feedbackTable.targets = { 

					[ optAutoSavedVersionId ] = { 

						href = targetURL,
						type = 'version'

					}

				}

			elseif opt640PreviewPath then
			
				local targetId = KSIdGenerator.uuidInLowercaseHex()
				
				target = {
					id = targetId,
					files = {
						renditions = {
							[ '640' ] = {
								path = opt640PreviewPath
							}
						}
					}
				}
			
				feedbackTable.targets = {
				
					[ targetId ] = {
						type = 'asset'
					}
				
				}
			
			end

			local targets = target and { target } or {}

			return sendFeedbackToOz( wfCatalog:ozUser(), feedbackTable, targets )

		end )

end

--==============================================================================

WFUserFeedback.createFeedbackPayload = createFeedbackPayload
WFUserFeedback.createFeedbackPayloadMultiTarget = createFeedbackPayloadMultiTarget

--------------------------------------------------------------------------------

return WFUserFeedback
