--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2013 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]
--

-- RxLua
local Rx = require 'Rx'

-- WF.core.utils
local KSTableUtils = require( 'KSTableUtils' )

-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

--WF.config
local LrmConfig = require( 'LrmConfig' )

-- WF.oz_client.lrmobile
local LrmCatSyncStatus = require( 'LrmCatSyncStatus' )

-- WF.lrmobile.models.source
local LrmSyncStatusUtils = require( 'LrmSyncStatusUtils' )

--------------------------------------------------------------------------------

local derefOpt = KSTableUtils.derefOpt

--============================================================================--

local LrmSyncStatusModel = {}
local Model = {}

--------------------------------------------------------------------------------

local function androidOnlyVariable( ... )
	if WFPlatformInfo.isAndroid then
		return ...
	end
	return nil
end

--------------------------------------------------------------------------------

local function getSharedUploadProgressAssetIds( catalog, isFreemiumSharingEnabledStream )

	return LrmSyncStatusUtils.getUploadProgress( catalog, isFreemiumSharingEnabledStream )
		:shareReplay( 1 )

end

--------------------------------------------------------------------------------

-- Android only
local function getDetailedPhotoUploadProgress( catalog )

	local numNeedingUploadQuery = catalog
		:indexStore()
		:query( {
			sql   = [[SELECT c.isVideo, count( DISTINCT nd.sourceAssetId )
					FROM needsBinaryUpload nd JOIN coreInfo c ON c.docId = nd.sourceAssetId
					WHERE nd.docType == 'asset' GROUP BY c.isVideo ORDER BY c.isVideo ]],
			calm  = 2
		} )
		:map( function( rows )

			local rowOneForVideos = derefOpt( rows, 1, 1 ) == 1

			if rowOneForVideos then

				-- there's no image in query result

				return {
					images  = 0,
					videos  = derefOpt( rows, 1, 2 ) or 0
				}

			end

			return {
				images  = derefOpt( rows, 1, 2 ) or 0,
				videos  = derefOpt( rows, 2, 2 ) or 0
			}

		end )

	return numNeedingUploadQuery

end

--------------------------------------------------------------------------------

local function getDetailedUploadProgress( catalog )

	local detailedUploadProgress = catalog:getSyncClientStream()

		:flatMapLatest( function( syncClient )
			
			local uploadProgress = Rx.Observable.just( {
				totalFileSize = 0,
				bytesUploaded = 0,
			} )
			
			if syncClient then

				uploadProgress = syncClient
					:getDetailedUploadProgress()
					:map( function( progressReport )

						return {
							totalFileSize  = progressReport.totalBytesNeedToUpload,
							bytesUploaded  = progressReport.totalBytesUploadedSoFar
						}

					end )

			end

			return uploadProgress

		end )
	
	return detailedUploadProgress

end

--------------------------------------------------------------------------------

-- @mark Sub models

--------------------------------------------------------------------------------

function Model:makeBinaryDownloadProgressAndAlbumModel( binaryDownloadStrategy )

	binaryDownloadStrategy = binaryDownloadStrategy or LrmConfig.StrategyPreferProxy

	-- From https://sqlite.org/nulls.html:
	-- I have about decided that SQL's treatment of NULLs is capricious and cannot be
	-- deduced by logic.  It must be discovered by experiment.

	local masterRenditionNames, proxyRenditionNames = LrmCatSyncStatus
		.getDownloadRenditionNames()

	local masterSql = [[SELECT albums.docId, albums.name, count( DISTINCT r.docId )
				FROM renditionRevisions as r
					INNER JOIN album_asset ON album_asset.assetId = r.assetId
					INNER JOIN albums ON albums.docId = album_asset.albumId AND albums.useOffline = 1
					LEFT JOIN space s ON s.docId = albums.spaceId
					LEFT JOIN space_user su ON s.spaceUserId = su.fullDocId
				WHERE
					( albums.spaceId IS NULL OR su.role == 'editor' ) AND renditionName IN CARRAY(?,?,'char*')
					OR ( albums.spaceId IS NOT NULL AND ( su.role IS NULL OR su.role != 'editor' ) AND renditionName IN CARRAY(?,?,'char*') )
				]]

	local proxySql = [[SELECT albums.docId, albums.name, count( DISTINCT r.docId )
				FROM renditionRevisions as r
					INNER JOIN album_asset ON album_asset.assetId = r.assetId
					INNER JOIN albums ON albums.docId = album_asset.albumId and albums.useOffline = 1
				WHERE
					renditionName IN CARRAY(?,?,'char*')
				]]

	local queryArgs

	if binaryDownloadStrategy == LrmConfig.StrategyPreferMaster then

		queryArgs = {
			sql   = masterSql,
			calm  = 0.25,
			masterRenditionNames,
			#masterRenditionNames,
			proxyRenditionNames,
			#proxyRenditionNames
		}

	else
		queryArgs = {
			sql   = proxySql,
			calm  = 0.25,
			proxyRenditionNames,
			#proxyRenditionNames
		}

	end

	local progress = self._catalog
		:indexStore()
		:query( queryArgs )
		:map( function( rows )

			local downloadingAlbums = {}

			for _, row in ipairs( rows ) do

				local albumDocId = row[ 1 ]

				if albumDocId then

					-- map from album id to album name and count
					downloadingAlbums[ albumDocId ] = {
						albumName  = row[ 2 ],
						count      = row[ 3 ]
					}

				end

			end

			return downloadingAlbums

		end )

	return {
		value = progress
	}

end

--------------------------------------------------------------------------------

function LrmSyncStatusModel.makeModel( catalog, isFreemiumSharingEnabledStream )

	assert( catalog )

	local sharedUploadProgressAssetIds = getSharedUploadProgressAssetIds( catalog, isFreemiumSharingEnabledStream )

	local uploadingToOzProgress = sharedUploadProgressAssetIds
		:map( function( assetIds )
			return #assetIds
		end )

	local syncClientStream = catalog:getSyncClientStream()

	local isUploadingObs = syncClientStream
		:flatMapLatest( function( syncClient )
			return syncClient and syncClient:isPushingMetadata()
				or Rx.Observable.just( false )
		end )

	local isDownloadingObs = syncClientStream
		:flatMapLatest( function( syncClient )
			return syncClient and syncClient:isPullingMetadata()
				or Rx.Observable.just( false )
		end )

	local estimatedTimeObs = syncClientStream
		:flatMapLatest( function( syncClient )
			return syncClient and syncClient:getEstimatedTimeRemainingForUploads():startWith( 0 )
				or Rx.Observable.just( 0 )
		end )

	return {
		_catalog  = catalog,

		value     = {
			isUploading                       = isUploadingObs,
			isDownloading                     = isDownloadingObs,
			pendingUploadsToOz                = uploadingToOzProgress,
			pendingUploadAssetIds             = sharedUploadProgressAssetIds,
			pendingPhotoUploadsToOz           = androidOnlyVariable( getDetailedPhotoUploadProgress( catalog ) ),
			progressBinaryUploads             = getDetailedUploadProgress( catalog ),
			estimatedTimeRemainingForUploads  = estimatedTimeObs
		},

		models    = Model,

		events    = {},

		close     = function( _ ) end
	}

end

--------------------------------------------------------------------------------

--[[!
	\brief Get upload progress for assets within a specific album

	\param albumId (string) The album ID to monitor upload progress for
	
	\return Model with value Observable that emits progress information
--]]

function Model:getAlbumUploadProgress( albumId )
	return {
		value = LrmSyncStatusUtils.getAlbumUploadProgress( self._catalog, albumId )
	}
end

--------------------------------------------------------------------------------

return LrmSyncStatusModel
