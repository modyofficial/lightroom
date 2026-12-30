--[[----------------------------------------------------------------------------

WFCatImportConstants.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and are protected by all applicable
intellectual property laws, including trade secret and copyright laws.
Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

local WFCatImportConstants = {
	kNotSimilarToAnyExistingFile = "notSimilarToAnyExistingFile",
	kMaybeMatchesExistingFile = "maybeMatchesExistingFile",
	kMatchesExistingFile = "matchesExistingFile",
	kMatchesExistingFileWithinSession = "matchesExistingFileWithinSession",
	kMatchesExistingFileButAddedToAlbum = "matchesExistingFileButAddedToAlbum",
	kMissingOriginal = "missingOriginal",
	kMissingProxy = "missingProxy",
	kContributingAssetWithCustomProfile = "contributingAssetWithCustomProfile",
	kErrorCantReadMetadata = "errorCantReadMetadata",
	kErrorDuplicate = "errorDuplicate",
	kErrorAddingToAlbum = "errorAddingToAlbum",
	kErrorWhileContributing = "errorWhileContributing",
	kErrorWhileCopying = "errorWhileCopying",
	kError = "error",
	
	kMismatchWithExistingFile = "MismatchWithExistingFile",
	
	kImportSessionStarted = "ImportSessionStarted",
	
	--Operation types for import
	--AddAsset is for new asset addition
	kDocStoreOperation_AddAsset = 'AddAsset',
	--When existing asset's develop settings are updated
	kDocStoreOperation_UpdateAssetDevelop = 'UpdateAssetDevelop',
	--When existing asset is either upto date or asset's metadata is updated
	kDocStoreOperation_UpdateAsset = 'UpdateAsset',
	--Adding asset to album
	kDocStoreOperation_AddAlbumAsset = 'AddAlbumAsset',
	--Skipping duplicate asset addition
	kDocStoreOperation_DoNotAddThisDuplicate = 'DoNotAddThisDuplicate',
}

return WFCatImportConstants
