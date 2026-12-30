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

----------------------------------------------------------------------------]]
--

	-- RxLua
local Rx = require 'Rx'

	-- WF.core
local WFRxScheduler = require 'WFRxScheduler'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.managed_catalog.sync
local WFCatSelectiveSyncHelper = require 'WFCatSelectiveSyncHelper'

--------------------------------------------------------------------------------

local kQueryCalm = WFPlatformInfo.isUnitTest() and 0.0001 or 1

--============================================================================--

local LrmSyncStatusUtils = {}

--------------------------------------------------------------------------------

local function pendingUploadAssetIdsQuery( catalog, calm )

	calm = WFPlatformInfo.isUnitTest() and 0.01 or calm

	return catalog
		:indexStore()
		:query( {
			sql = [[SELECT DISTINCT sourceAssetId
					FROM needsBinaryUpload
					WHERE docType == 'asset' ]],
			calm                  = calm,
			quiesceUntilUpToDate  = true,
			singleColumnQuery     = true
		} )
end

--------------------------------------------------------------------------------

local function getUploadProgressForFreemiumSharing( catalog )

	-- freemium sharing are syncing below assets
	-- 1. owner shared album assets
	-- 2. shared with you album assets
	-- 3. already synced assets ( with _serverProvidedMetadata )

	-- otherUploadAssetIdsQuery covers category 2 and 3 

	local otherUploadAssetIdsQuery = catalog
		:indexStore()
		:query( {
			sql = [[SELECT DISTINCT sourceAssetId
					FROM needsBinaryUpload
					LEFT JOIN coreInfo ON needsBinaryUpload.sourceAssetId = coreInfo.docId
					WHERE docType = 'asset'
					AND ( needsBinaryUpload.spaceId IS NOT NULL OR coreInfo.isOnOz = 1 ) ]],
			quiesceUntilUpToDate  = true,
			singleColumnQuery     = true
		} )
	
	return Rx.Observable.combineLatest( pendingUploadAssetIdsQuery( catalog ),
			WFCatSelectiveSyncHelper.getAssetDocsForSelectiveSync( catalog ),
			otherUploadAssetIdsQuery )

		:calm( kQueryCalm, WFRxScheduler.sharedScheduler() )

		:map( function( pendingUploadAssetIds, selectiveSyncAssetIds, otherUploadAssetIds )
		
			-- Gather selective sync assetIds and allowed pending upload assetIds
			local selectiveSyncOrAllowedPendingUploadAssetIds = {}

			for _, selectiveSyncAssetId in ipairs( selectiveSyncAssetIds ) do
				selectiveSyncOrAllowedPendingUploadAssetIds[ selectiveSyncAssetId ] = true
			end

			for _, otherUploadAssetId in ipairs( otherUploadAssetIds ) do
				selectiveSyncOrAllowedPendingUploadAssetIds[ otherUploadAssetId ] = true
			end
			
			-- filter pending upload assetIds 
			local freemiumSharingPendingUploadAssetIds = {}

			for _, pendingUploadAssetId in ipairs( pendingUploadAssetIds ) do
				if selectiveSyncOrAllowedPendingUploadAssetIds[ pendingUploadAssetId ] then
					freemiumSharingPendingUploadAssetIds[ #freemiumSharingPendingUploadAssetIds + 1 ] = pendingUploadAssetId
				end
			end

			return freemiumSharingPendingUploadAssetIds

		end )
		
end

--------------------------------------------------------------------------------

function LrmSyncStatusUtils.getUploadProgress( catalog, isFreemiumSharingEnabledStream )

	local uploadProgressAssetIds = isFreemiumSharingEnabledStream

		:distinctUntilChanged()

		:flatMapLatest( function( isFreemiumSharingEnabled )
		
			if isFreemiumSharingEnabled then
				return getUploadProgressForFreemiumSharing( catalog )
			end

			local calm = 2
			return pendingUploadAssetIdsQuery( catalog, calm )
		end )

		:distinctUntilChanged()

	return uploadProgressAssetIds

end

--------------------------------------------------------------------------------

--[[!
	\brief Get upload progress for assets within a specific album
	
	This function returns an observable that emits
	progress information about binary uploads for assets within the specified album.
	
	\param catalog (WFCatalog) The catalog instance
	\param albumId (string) The album ID to monitor upload progress for
	
	\return Observable<table> An observable that emits progress information:
		{
			pendingUploads = number,        -- Number of Assets still pending upload
			isReady = boolean               -- True when all uploads are complete
		}
--]]

function LrmSyncStatusUtils.getAlbumUploadProgress( wfCatalog, albumId )
	
	-- Query for count of assets in the album that need binary upload
	local albumUploadQuery = wfCatalog:indexStore():query {
		sql = [[
			SELECT COUNT( DISTINCT needsBinaryUpload.sourceAssetId )
			FROM needsBinaryUpload
			INNER JOIN album_asset ON album_asset.assetId == needsBinaryUpload.sourceAssetId
			WHERE album_asset.albumId == ?
				AND needsBinaryUpload.docType == 'asset'
		]],
		singleColumnQuery = true,
		albumId
	}

	-- Extract the count from the result array
	local albumUploadProgressQuery = albumUploadQuery
		:map( function( result )
			return result[ 1 ]
		end )
		:distinctUntilChanged()

	return albumUploadProgressQuery

end

--------------------------------------------------------------------------------

return LrmSyncStatusUtils
