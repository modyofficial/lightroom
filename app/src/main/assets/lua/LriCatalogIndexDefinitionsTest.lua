--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

----------------------------------------------------------------------------]]--

	-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

if not WFPlatformInfo.isiOS then
       return {}
end

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local WFTableMerge = require 'WFTableMerge'

	-- WF.oz_client.sync_engine
local WFOzSyncConstants = require 'WFOzSyncConstants'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'

local LrmCoreInfoIndexDefinitions = require 'LrmCoreInfoIndexDefinitions'

local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'

--------------------------------------------------------------------------------

local LriCatalogIndexDefinitionsTest = {}

--------------------------------------------------------------------------------

local TEST_TIMEOUT = 10

local catalogOptions = {
	indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
}

--------------------------------------------------------------------------------

local function makeAssetDoc()

	return {
		_localOnly = {
			files = {
				thumbnail2x = {
					path = 'blobs/...',
				},
				preview = {
					path = 'blobs/...',
				},
				proxy = {
					path = 'originals/foo_proxy.jpeg',
				},
			}
		}
	}

end

--------------------------------------------------------------------------------

-- @mark coreInfo table

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_ignorePhotoWithoutRenditionsAndProxy( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	-- Add one "photo" to the doc store.

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			width = 30,
			height = 20,
			captureDate = '2012-08-15T15:22:29',
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			width = 30,
			height = 20,
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					}
				}
			}
		} )

		-- Query result should be empty because this photo did not
		-- contain a thumbnail reference.

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId	FROM coreInfo]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_ImportedAssetWithReferencedMaster( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local localUrl = KSIdGenerator.uuid()

		-- Add one "photo" to the doc store.

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
			},
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					}
				},
				localUrl = localUrl,
			},
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId FROM coreInfo]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(
		{
			{ assetId }
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_FullAssetSet( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			userCreated = '2012-01-15T11:12:15',
			userUpdated = '2012-09-14T15:22:29',
			captureDate = '2012-08-15T15:22:29',
			_serverProvidedMetadata = {
				updated = '2012-09-15T15:22:29',
				importedByUser = {
						id = 'imported by someone',
					},
			},
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
					proxy = {
						path = 'originals/foo_proxy.jpeg',
					},
				},
				localUrl = 'asset-url://file.dng',
				lrm_customData = {
					importSettings = {
						currentRevision = "a88b0adc7ef44b8a9da42de956f91616",
						data = "eJztWEtz",
						isValidForCurrentRevision = false,
					},
				},
			},
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				fileName = 'File01.dng',
				importedBy = 'iPhone 10S',
				importTimestamp = '2012-01-15T11:12:15',
				hasEmbeddedDepthMap = true,
				camera = {
					name = "A camera maker",
				},
				lens = {
					name = "A lens"
				},
			},
			reviews = {
				[ KSIdGenerator.uuidInLowercaseHex() ] = {
					flag = 'pick',
				},
			},
			ratings = {
				[ KSIdGenerator.uuidInLowercaseHex() ] = {
					rating = 5,
				},
			},
			xmp = {
					dc = {
					rights = 'Copyright',
				},
				exif = {
					ExposureTime = { 100, 1 },
					FNumber = { 100, 1 },
					ApertureValue = { 100, 1 },
					FocalLength = { 100, 1 },
					ISOSpeedRatings = 100,
					FlashFired = true,
				},
				tiff = {
					Make = 'Make',
					Model = 'Model',
				},
				aux = {
					IsMergedPanorama = true,
					Lens = 'Lens',
				}
			},
			develop = {
				croppedWidth = 25,
				croppedHeight = 20,
				xmpCameraRaw = '<xmp fooEdit=0 />',
				userOrientation = 6,
				userUpdated = '2012-01-18T11:12:15'
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT 	captureDate, importTimestamp, importedBy,
						contentType, developUserUpdated, croppedWidth,
						croppedHeight, userOrientation, fileName, modifiedDate,
						width, height, hasEmbeddedDepthMap, apertureValue, isoSpeedRatings,
						exposureTime, flashFired, cameraMaker, cameraModel, lens, flag,
						rating, isVideo, localUrl, fnumber, isMergedPanorama, tmp_hasImportSettings,
						importSourceCameraName, importSourceLensName, importedByUser, syncStatus
				FROM coreInfo]],
				quiesceUntilUpToDate = true
		} )

	obs:expectDataWithinTime( 2, {
			{
				'2012-08-15T15:22:29', 			-- capture date
				'2012-01-15T11:12:15',			-- timestamp
				'iPhone 10S',					-- importedBy
				1000,							-- contentType
				'2012-01-18T11:12:15',			-- developUserUpdated
				25,								-- croppedWidth
				20,								-- croppedHeight
				6,								-- userOrientation
				'File01.dng',					-- fileName
				'2012-09-14T15:22:29',			-- modifiedDate
				30,								-- width
				20,								-- height
				1,								-- hasEmbeddedDepthMap
				'100.0',						-- apertureValue
				'100',							-- isoSpeedRatings
				'100',							-- exposureTime
				1,								-- flashFired
				'Make',							-- cameraMaker
				'Model',						-- cameraModel
				'Lens',							-- lens
				'pick',							-- flag
				5,								-- rating
				0,								-- isVideo
				'asset-url://file.dng',			-- localUrl
				'100.0',						-- fnumber
				1,								-- isMergedPanorama
				1,								-- tmp_hasImportSettings
				'A camera maker',				-- importSourceCameraMaker
				'A lens',						-- importSourceLensMaker
				'imported by someone',			-- importedByUser
				1,							-- syncStatus
			}
		} )
end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_VideoType( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
					proxies = {
						['1080p'] = {
							relativePath = 'originals/foo_proxy.jpeg',
						}
					}
				}
			},
			video = {
			},
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				contentType = 'video/mp4',
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[
				SELECT
					captureDate, importTimestamp, importedBy,
					contentType, developUserUpdated, croppedWidth,
					croppedHeight, userOrientation, fileName, modifiedDate,
					width, height, hasEmbeddedDepthMap, apertureValue, isoSpeedRatings,
					exposureTime, flashFired, cameraMaker, cameraModel, lens, flag,
					rating, isVideo, localUrl, fnumber, isMergedPanorama, tmp_hasImportSettings,
					importSourceCameraName, importSourceLensName
				FROM
					coreInfo
			]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(
		{
			{
				nil, 							-- capture date
				nil,							-- timestamp
				'',								-- importedBy
				2001,							-- contentType
				nil,							-- developUserUpdated
				30,								-- croppedWidth
				20,								-- croppedHeight
				nil,							-- userOrientation
				nil,							-- fileName
				nil,							-- modifiedDate
				30,								-- width
				20,								-- height
				nil,							-- hasEmbeddedDepthMap
				'',								-- apertureValue
				'',								-- isoSpeedRatings
				'',								-- exposureTime
				0,								-- flashFired
				nil,							-- cameraMaker
				nil,							-- cameraModel
				nil,							-- lens
				'unflagged',					-- flag
				0,								-- rating
				1,								-- isVideo
				nil,							-- localUrl
				'',								-- fnumber
				nil,							-- isMergedPanorama
				0,								-- tmp_hasImportSettings
				nil,							-- importSourceCameraMaker
				nil,							-- importSourceLensMaker
			}
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_RatedAssetFromAnonymous( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

		-- Add one "photo" to the doc store.

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
			},
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
				localUrl = KSIdGenerator.uuid(),
			},
			ratings = {
				[ WFOzSyncConstants.kGlobalDocumentId ] = {
					rating = 5,
				}
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, rating FROM coreInfo]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{
			{
				assetId,
				5
			}
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_ModifiedDate( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				fileName = 'file1',
			},
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
				localUrl = KSIdGenerator.uuid(),
			},
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT modifiedDate FROM coreInfo WHERE docId == ?]],
			quiesceUntilUpToDate = true,
			assetId
		} )

	obs:expectData(	{{ '2012-08-15T15:22:29' }} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			changedAtTime = '2012-08-17T15:22:29',
		} )

	obs:expectData(	{{ '2012-08-17T15:22:29' }} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			userUpdated = '2015-08-19',
		} )

	obs:expectData(	{{ '2015-08-19' }} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfo_ModifiedDateSort( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetId2 = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				fileName = 'file1',
			},
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
				localUrl = KSIdGenerator.uuid(),
			},
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId2,
			captureDate = '2012-08-15T15:22:29',
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				importTimestamp = '2015-08-15',
				fileName = 'file2',
			},
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
				localUrl = KSIdGenerator.uuid(),
			},
		} )


	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId FROM coreInfo ORDER BY modifiedDate DESC, captureDate DESC, fileName DESC]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{
			{
				assetId2
			},
			{
				assetId,
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			userUpdated = '2015-08-17',
		} )

	obs:expectData(	{
			{
				assetId,
			},
			{
				assetId2,
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId2,
			userUpdated = '2015-08-18',
		} )

	obs:expectData(	{
			{
				assetId2,
			},
			{
				assetId,
			}
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfoForAdobeCameraImages( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

		-- Add one "photo" to the doc store.

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
			},
			captureDate = '2012-08-15T15:22:29',
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
				localUrl = KSIdGenerator.uuid(),
			},
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, isCapturedWithAdobeCamera FROM coreInfo]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{
			{
				assetId,
				0
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			_id = assetId,
			xmp = {
				xmp = {
					CreatorTool = 'Adobe Camera 1.0',
				},
			}
		} )

	obs:expectData(	{
			{
				assetId,
				1
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			_id = assetId,
			xmp = {
				xmp = {
					CreatorTool = 5,
				},
			}
		} )

	obs:expectData(	{
			{
				assetId,
				0
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			_id = assetId,
			xmp = {
				xmp = {
					CreatorTool = 'Adobe Camera    3',
				},
			}
		} )

	obs:expectData(	{
			{
				assetId,
				1
			}
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCoreInfoIsDisplayable( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	-- asset without local binary and _serverProvidedMetadata links
	rxTest:expectEqual( false, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId
		}))

	-- asset has local master
	rxTest:expectEqual( true, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				localUrl = KSIdGenerator.uuid(),
			}
		}))

	rxTest:expectEqual( true, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				files = {
					master = {
						path = "/originals/file.jpeg"
					}
				}
			}
		}))

	rxTest:expectEqual( true, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				files = {
					latestMaster = {
						path = "/originals/file.jpeg"
					}
				}
			}
		}))

	-- asset has local proxy
	rxTest:expectEqual( true, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				files = {
					proxy = {
						path = "/originals/file_proxy.jpeg"
					}
				}
			}
		}))

	-- asset has _serverProvidedMetadata links
	rxTest:expectEqual( true, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					['/rels/proxy_type/2560'] = {
						href = 'catalogs/assets/revisions/proxies'
					},
					['/rels/master'] = {
						href = 'catalogs/assets/revisions/master'
					}
				}
			}
		}))

	-- Only support type asset
	rxTest:expectEqual( false, LrmCoreInfoIndexDefinitions.assetIsDisplayable(
		{
			type = 'album',
			subtype = 'collection',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			name = 'collection 2015',
			updated = '2012-08-15T15:22:29',
		}))
end

--------------------------------------------------------------------------------

-- @mark album_asset table

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestAlbumAssets( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local albumAssetId = KSIdGenerator.uuidInLowercaseHex()

	local docValue = makeAssetDoc()

	-- add displayable asset

	docValue = WFTableMerge.applyOverlay( docValue, {
		type = 'asset',
		subtype = 'image',
		_id = assetId,
		_localOnly = {
			files = {
				proxy = {
					path = 'originals/foo_proxy.jpeg',
				}
			}
		},
		importSource = {
			originalWidth = 200,
			originalHeight = 100,
		}
	} )

	rxTest:waitFor( docStore:applyOverlay( docValue ) )


	-- add album_asset

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album_asset',
			_id = albumAssetId,
			album = {
				id = albumId,
			},
			asset = {
				id = assetId,
			}
		} )

	-- verify result in index store

	local obs = rxTest:observe( indexStore:query {
		sql = [[SELECT
					coreInfo.docId
				FROM
					coreInfo
				LEFT JOIN
					album_asset
				ON
					album_asset.assetId == coreInfo.docId
				WHERE
					albumId == ?]],
		quiesceUntilUpToDate = true,
		albumId
	} )

	obs:expectData( {
		{ assetId }
	} )

end

--------------------------------------------------------------------------------

-- @mark albums table

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestAlbums( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local albumId1 = KSIdGenerator.uuidInLowercaseHex()
	local albumId2 = KSIdGenerator.uuidInLowercaseHex()
	local folderId1 = KSIdGenerator.uuidInLowercaseHex()
	local folderId2 = KSIdGenerator.uuidInLowercaseHex()
	local coverId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection',
			_id = albumId1,
			name = 'collection 2015',
			updated = '2012-08-15T15:22:29',
			-- parent not set
		} )

	-- Add two folders to the doc store.

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection_set',
			_id = folderId1,
			name = 'Folder 1',
			updated = '2017-07-20T15:22:29',
			-- parent not set
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection_set',
			_id = folderId2,
			name = 'Folder 2',
			updated = '2017-07-20T15:40:29',
			parent = {
				id = folderId1
			}
		} )

	-- Add another album to the doc store.

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection',
			_id = albumId2,
			name = '   Collection 2014   ',
			updated = '2012-08-15T15:22:29',
			parent = {
				id = folderId2
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, name, nameLC, updateTimeStamp, localTimeStamp, useOffline, coverId, parentId, subtype FROM albums]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				albumId1,
				'collection 2015',
				'collection 2015',
				'2012-08-15T15:22:29',
				nil,
				0,
				nil,
				'root',
				'collection'
			},
			{
				folderId1,
				'Folder 1',
				'folder 1',
				'2017-07-20T15:22:29',
				nil,
				0,
				nil,
				'root',
				'collection_set'
			},
			{
				folderId2,
				'Folder 2',
				'folder 2',
				'2017-07-20T15:40:29',
				nil,
				0,
				nil,
				folderId1,
				'collection_set'
			},
			{
				albumId2,
				'   Collection 2014   ',
				'collection 2014',
				'2012-08-15T15:22:29',
				nil,
				0,
				nil,
				folderId2,
				'collection'
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection',
			_id = albumId2,
			_localOnly = {
				useOffline = true,
				updateTimeStamp = '2015-11-09',
			},
			updated = { _delete = true },
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, useOffline, localTimeStamp, updateTimeStamp FROM albums WHERE docId = ?]],
			albumId2,
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				albumId2,
				1,
				'2015-11-09',
				'2015-11-09'
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection',
			_id = albumId2,
			_localOnly = {
				useOffline = true,
				updateTimeStamp = { _delete = true },
			},
			updated = { _delete = true },
			_serverProvidedMetadata = {
				updated = '2015-10-27',
			},
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, useOffline, localTimeStamp, updateTimeStamp FROM albums WHERE docId = ?]],
			albumId2,
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{
			{
				albumId2,
				1,
				nil,
				'2015-10-27'
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'album',
			subtype = 'collection',
			_id = albumId2,
			cover = {
				id = coverId,
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, coverId FROM albums WHERE docId = ?]],
			albumId2,
			quiesceUntilUpToDate = true
		} )

	obs:expectData(	{
			{
				albumId2,
				coverId,
			}
		} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestHideInOrganize( rxTest )

	rxTest:setTimeLimit( 40 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local albumId1 = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
		type = 'album',
		subtype = 'collection',
		_id = albumId1,
		name = 'collection 2015',
		updated = '2012-08-15T15:22:29',
		hideInOrganize = false

	} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, hideInOrganize FROM albums]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
		{
			albumId1, 0
		}
	} )

	rxTest:waitFor( docStore:applyOverlay {
		_id = albumId1,
		hideInOrganize = true

	} )

	obs:expectData( {
		{
			albumId1, 1
		}
	} )

	rxTest:waitFor( docStore:applyOverlay {
		_id = albumId1,
		hideInOrganize = { _delete = true }

	} )

	obs:expectData( {
		{
			albumId1, 0
		}
	} )

end

--------------------------------------------------------------------------------

-- @mark tests flags in coreInfo table

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestFlags( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local userId = KSIdGenerator.uuidInLowercaseHex()

	local docValue = makeAssetDoc()

	docValue = WFTableMerge.applyOverlay( docValue, {
		type = 'asset',
		subtype = 'image',
		_id = assetId,
	} )

	rxTest:waitFor( docStore:applyOverlay( docValue ) )

	local obs = rxTest:observe( indexStore:query{ sql =
				[[SELECT docId, flag FROM coreInfo]],
				quiesceUntilUpToDate = true
			} )

	obs:expectData( {
			{
				assetId,
				'unflagged'
			}
		} )


	docValue = makeAssetDoc()

	docValue = WFTableMerge.applyOverlay( docValue, {

		type = 'asset',
		subtype = 'image',
		_id = assetId,

		reviews = {
			[ userId ] = {
				date = '2015-11-09',
				flag = 'pick',
			}
		}

	} )

	rxTest:waitFor( docStore:applyOverlay( docValue ) )

	obs = rxTest:observe( indexStore:query{ sql =
				[[SELECT docId, flag FROM coreInfo]],
				quiesceUntilUpToDate = true
			} )

	obs:expectData( {
			{
				assetId,
				'pick'
			}
		} )

end

--------------------------------------------------------------------------------

-- @mark space

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestSpace( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local spaceId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'space',
			subtype = 'shared',
			_id = spaceId,
			private = false,
			download = false,
			updated = '2015-11-09',
			created = '2015-11-09'
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
				[[SELECT created, updateTimeStamp, private, download FROM space WHERE isDeleted == 0]],
				quiesceUntilUpToDate = true
			} )

	obs:expectData( {
			{
				'2015-11-09',
				'2015-11-09',
				0,
				0
			},
		} )


	rxTest:waitFor( docStore:applyOverlay {
			type = 'space',
			subtype = 'shared',
			_id = spaceId,
			updated = '2015-12-09',
			private = true,
		} )

	obs = rxTest:observe( indexStore:query{ sql =
				[[SELECT created, updateTimeStamp, private, download FROM space WHERE isDeleted == 0]],
				quiesceUntilUpToDate = true
			} )

	obs:expectData( {
			{
				'2015-11-09',
				'2015-12-09',
				1,
				0
			},
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'space',
			subtype = 'shared',
			_id = spaceId,
			created = { _delete = true },
			_localOnly = {
				created = '2014-01-10',
			}
		} )


	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT created, updateTimeStamp, private, download FROM space WHERE isDeleted == 0]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'2014-01-10',
				'2015-12-09',
				1,
				0
			},
		} )

end

--------------------------------------------------------------------------------

-- @mark persons

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestPersons( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local personId = KSIdGenerator.uuidInLowercaseHex()
	local personId2 = KSIdGenerator.uuidInLowercaseHex()
	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			_id = personId,
			type = 'asset',
			subtype = 'person',
			_serverProvidedMetadata = {
				links = {
					['/rels/rendition_type/thumbnail2x'] = {
						href = '/v2/abc',
					}
				},
				[ '/rels/people/similar/a655fbd' ] = {
					id = "a655fbd",
					href = "assets/a655fbd",
					confidence = 92
				},
				[ '/rels/people/similar/b758fbe' ] = {
					id = "b758fbe",
					href = "assets/b758fbe",
					confidence = 78
				},
			},
			name = 'foo',
			hidden = true,
			primary = 'abc',
			cover = {
				id = 'deadbeef'
			},
			rejected = {
				abcde123 = true,
				efabc321 = true,
				b758fbe = true,
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			_id = personId2,
			type = 'asset',
			subtype = 'person',
			_serverProvidedMetadata = {
				links = {
					['/rels/rendition_type/thumbnail2x'] = {
						href = '/v2/abc',
					}
				}
			},
		} )

	local people = {}

	people[personId] = {
		ConfidenceLevel = 70,
		Confirmed = true
	}
	people[personId2] = {
		ConfidenceLevel = 50,
		Rejected = true
	}

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
			},
			captureDate = '2012-08-15T15:22:29',
			xmp = {
				["mwg-rs"] = {
           			Regions = {
               			AppliedToDimensions = {
                   			w = 100,
                   			h = 33,
                   			unit = "pixel"
               			},
               			RegionList = {
                   			e72de4e2 = {
                       			Area = {
                           			x = .05,
                           			y = .03,
                           			w = .11,
                           			h = .13,
                           			unit = "normalized"
                       			},
                       			Type = "Face",
                       			Name = "Joe",
                       			Description = "Joe Blow",
                       			Extensions = {
                           			["adobe-fi"] = {
                               			Version = 1,
                               			Application = "Mona3",
                               			Timestamp = "2017-03-08T22:04:36.193Z",
                               			ConfidenceLevel = 10,
                               			Quality = 66,
                               			People = people,
                           			}
                       			}
                   			},
               			},
           			},
       			},
			},
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT personId, name, hidden, primaryId, cover, thumbnail_url FROM persons ORDER BY name]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				personId2,
				'',
				0,
				'',
				'',
				'/v2/abc'
			},
			{
				personId,
				'foo',
				1,
				'abc',
				'deadbeef',
				'/v2/abc'
			},
		} )

	local obs2 = rxTest:observe( indexStore:query{ sql =
		[[SELECT DISTINCT faces.assetId FROM faces INNER JOIN persons ON persons.personId == faces.personId WHERE persons.personId == ? ORDER BY faces.docId]],
		personId,
		quiesceUntilUpToDate = true,
	} )

	obs2:expectData( {
			{
				assetId
			}
		} )

end

--------------------------------------------------------------------------------

-- @mark avatarCacheReferences

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCachedAvatars( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local feedbackuserId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'feedbackuser',
			_id = feedbackuserId,
			avatars = {
				small2x = {
					md5 = 'md5-hash',
					size = 1000,
					epoch = 1,
				}
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, md5, avatarType, size, epoch FROM avatarCacheReferences]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				feedbackuserId,
				'md5-hash',
				'small2x',
				1000,
				1
			},
		} )

end

--------------------------------------------------------------------------------

-- @mark cacheReferences

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestCacheReferences( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			_id = assetId,
			subtype = 'image',
			importSource = {
				originalWidth = 500,
				originalHeight = 500,
			},
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
						fileSize = 5000
					},
					preview = {
						path = 'blobs/...',
						fileSize = 10000
					},
					proxy = {
						path = 'originals/...',
						fileSize = 500000
					},
					master = {
						path = 'originals/...',
						fileSize = 10000000
					}
				}
			},
			_serverProvidedMetadata = {
				links = {
					['/rels/rendition_type/thumbnail2x'] = {
						href = 'asset/...'
					},
					['/rels/rendition_type/2048'] = {
						href = 'asset/...'
					}
				}
			},
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, renditionName, size, hasUploaded, isTrash FROM cacheReferences ORDER BY size ASC]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{ assetId, 'thumbnail2x', 5000, 1, 0 },
			{ assetId, 'preview', 10000, 1, 0 },
			{ assetId, 'proxy', 500000, 1, 0 },
			{ assetId, 'original', 10000000, 0, 0 },
		} )

end

--------------------------------------------------------------------------------

-- @mark renditionRevision

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestRenditionRevisions_basic( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId_image = 'assetId_image'
	local assetId_video = 'assetId_video'

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId_image,
			_localOnly = {
				files = {
					thumbnail2x = {},
					preview = {},
				}
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = assetId_video,
			_localOnly = {
				files = {
					thumbnail2x = {},
					preview = {},
				}
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT assetId, renditionName FROM renditionRevisions ORDER BY assetId, renditionName]],
			quiesceUntilUpToDate = true
		} )

	obs:expectDataWithinTime( 1, {} )

	-- Apply links without master link to image
	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId_image,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/rendition_type/thumbnail2x' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/rendition_type/2048' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/proxy_type/2560' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/proxies/a5429e4c4bc7402bb8fb9102dbde4317'
					}
				},
			}
		} )

	obs:expectDataWithinTime( 1, {
			{
				assetId_image, 'preview',
			},
			{
				assetId_image, 'proxy',
			},
			{
				assetId_image, 'proxyWithoutMaster',
			},
			{
				assetId_image, 'thumbnail2x',
			}
		} )

	-- Apply links without master link to video
	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = assetId_video,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/rendition_type/thumbnail2x' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/rendition_type/2048' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/proxy_type/1080p' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/proxies/a5429e4c4bc7402bb8fb9102dbde4317'
					}
				},
			}
		} )

	obs:expectDataWithinTime( 1, {
			{
				assetId_image, 'preview',
			},
			{
				assetId_image, 'proxy',
			},
			{
				assetId_image, 'proxyWithoutMaster',
			},
			{
				assetId_image, 'thumbnail2x',
			},
			{
				assetId_video, 'preview',
			},
			{
				assetId_video, 'proxy',
			},
			{
				assetId_video, 'proxyWithoutMaster',
			},
			{
				assetId_video, 'thumbnail2x',
			}
		} )

	-- apply master links to image and video
	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId_image,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/master',
					}
				},
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = assetId_video,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/master',
					}
				},
			}
		} )

	obs:expectDataWithinTime( 1, {
			{
				assetId_image, 'master',
			},
			{
				assetId_image, 'preview',
			},
			{
				assetId_image, 'proxy',
			},
			{
				assetId_image, 'thumbnail2x',
			},
			{
				assetId_video, 'master',
			},
			{
				assetId_video, 'preview',
			},
			{
				assetId_video, 'proxy',
			},
			{
				assetId_video, 'thumbnail2x',
			}
		} )

	-- Add file paths to image and video
	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId_image,
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					preview = {
						path = 'blobs/...',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					proxy = {
						path = '<path>',
					},
					master = {
						path = '<path>'
					}
				}
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = assetId_video,
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					preview = {
						path = 'blobs/...',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					proxies = {
						[ '1080p' ] = {
							relativePath = '<path>'
						}
					},
					master = {
						path = '<path>'
					}
				}
			}
		} )

	obs:expectDataWithinTime( 1, {} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestRenditionRevisions_Aux( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )
	
	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local function sortResults( tbl )
	
		table.sort( tbl, function( a, b )
		
			if a[ 1 ] == b[ 1 ] then
			
				return a[ 2 ] > b[ 2 ]
			
			end
		
			return a[ 1 ] > b[ 1 ]
		
		end )
	
		return tbl
	
	end

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT assetId, renditionName FROM renditionRevisions ORDER BY assetId, renditionName]],
			quiesceUntilUpToDate = true
		}:map( sortResults ) )

	obs:expectDataWithinTime( 1, {} )

	-- Local Masks & Masks On Oz

	local optArguments = {
		hasDevelopAux = true
	}

	local docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, optArguments )

	rxTest:waitFor( docStore:setDocValue( docValue ) )

	local expected = {
		{
			docValue._id,
			'preview'
		},
		{
			docValue._id,
			'thumbnail2x'
		}
	}

	obs:expectDataWithinTime( 1, sortResults( expected ) )

	rxTest:waitFor( docStore:deleteDoc( docValue._id ) )

	-- Local Masks & No Masks On Oz

	optArguments = {
		hasDevelopAux = true,
		noDevelopAuxLinks = true
	}

	docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, optArguments )

	rxTest:waitFor( docStore:setDocValue( docValue ) )

	expected = {
		{
			docValue._id,
			'preview'
		},
		{
			docValue._id,
			'thumbnail2x'
		}
	}

	obs:expectDataWithinTime( 1, sortResults( expected ) )

	rxTest:waitFor( docStore:deleteDoc( docValue._id ) )
	
	-- No Local Masks & No Masks On Oz

	optArguments = {
		hasDevelopAux = true,
		noLocalDevelopAux = true,
		noDevelopAuxLinks = true
	}

	docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, optArguments )

	rxTest:waitFor( docStore:setDocValue( docValue ) )

	expected = {
		{
			docValue._id,
			'preview'
		},
		{
			docValue._id,
			'thumbnail2x'
		}
	}

	obs:expectDataWithinTime( 1, sortResults( expected ) )

	rxTest:waitFor( docStore:deleteDoc( docValue._id ) )

	-- No Local Masks & Masks On Oz

	-- This is the only case where the auxiliary objects should be emitted.
	
	optArguments = {
		hasDevelopAux = true,
		noLocalDevelopAux = true
	}

	docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, optArguments )

	rxTest:waitFor( docStore:setDocValue( docValue ) )

	expected = {
		{
			docValue._id,
			'preview'
		},
		{
			docValue._id,
			'thumbnail2x'
		},
		{
			docValue._id,
			'aux-proxy-2560'
		},
		{
			docValue._id,
			'aux-proxy-2560'
		},
		{
			docValue._id,
			'aux-proxy-2560'
		},
		{
			docValue._id,
			'aux-original'
		},
		{
			docValue._id,
			'aux-original'
		},
		{
			docValue._id,
			'aux-original'
		}
	}

	obs:expectDataWithinTime( 1, sortResults( expected ) )

	rxTest:waitFor( docStore:deleteDoc( docValue._id ) )

	-- no auxiliary objects should be emitted, because there is no develop settings link
	
	optArguments = {
		hasDevelopAux = true,
		noLocalDevelopAux = true,
		noDevelopSettingsLink = true
	}

	docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, optArguments )

	rxTest:waitFor( docStore:setDocValue( docValue ) )

	expected = {
		{
			docValue._id,
			'preview'
		},
		{
			docValue._id,
			'thumbnail2x'
		}
	}

	obs:expectDataWithinTime( 1, sortResults( expected ) )

	rxTest:waitFor( docStore:deleteDoc( docValue._id ) )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestRenditionRevisions_preferMaster( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/rendition_type/thumbnail2x' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/rendition_type/2048' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/renditions/835c23790d534b28b8b7bb99740d13ba',
					},
					[ '/rels/proxy_type/2560' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/proxies/a5429e4c4bc7402bb8fb9102dbde4317'
					},
					[ '/rels/master' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/master'
					}
				},
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT renditionName FROM renditionRevisions ORDER BY renditionName]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'master',
			},
			{
				'preview',
			},
			{
				'proxy',
			},
			{
				'thumbnail2x',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
				type = 'asset',
				subtype = 'image',
				_id = assetId,
				importSource = {
					fileSize = 4000000,
				}
			} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT renditionName FROM renditionRevisions ORDER BY renditionName]],
			quiesceUntilUpToDate = true
		} )


	obs:expectData( {
			{
				'master',
			},
			{
				'preview',
			},
			{
				'proxy',
			},
			{
				'thumbnail2x',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			doctype = 'image',
			_id = assetId,
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					preview = {
						path = '<hash>',
						contentId = '16b97d9d9e3042d09633c3878622d48a',
					},
					master = {
						path = 'Originals/...',
						contentId = 'b49de2520b4b4c2f903ecb8c851ffa71'
					}
				}
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT renditionName FROM renditionRevisions ORDER BY renditionName]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
		{
			'proxy',
		},
	} )

end

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestRenditionRevisions_masterAndProxySizeVideo( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'video',
			_id = assetId,
			importSource = {
				fileSize = 400000,
			},
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
				},
			},
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/master',
					},
					[ '/rels/proxy_type/1080p' ] = {
						href = 'catalogs/f50509f546184519afa38d4e55e442fc/assets/496e4bec7eff1bee558b4760ae00efa3/revisions/16b97d9d9e3042d09633c3878622d48a/proxies/5dcae4af',
						fileSize = 37664,
					}
				}
			}
		} )

	local obs = rxTest:observe( indexStore:query { sql =
			[[SELECT renditionName, size FROM renditionRevisions ORDER BY renditionName]],
			quiesceUntilUpToDate = true
		} )

	obs:expectDataWithinTime( 1, { { 'master', 400000 }, { 'proxy', 37664 } } )

end

--------------------------------------------------------------------------------

-- @mark assetProfileLink

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestAssetProfileLink( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...'
					},
					preview = {
						path = 'blobs/...',
					},
					proxy = {
						path = 'originals/foo_proxy.jpeg',
					},
				}
			},
			develop = {
				profiles = {
					camera = {
						href = '/v2/foo/master',
						filename = 'Adobe Standard.dcp',
					}
				}
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT subtype, fileName, masterUrl, uniqueId FROM assetProfileLinks]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'camera',
				'Adobe Standard.dcp',
				'/v2/foo/master',
				'/v2/foo/master',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			develop = {
				profiles = {
					lens = {
						href = '/v2/foo/master',
						filename = 'Adobe Standard.lcp',

					}
				}
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT subtype, fileName, masterUrl, uniqueId FROM assetProfileLinks ORDER BY subtype]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'camera',
				'Adobe Standard.dcp',
				'/v2/foo/master',
				'/v2/foo/master',
			},
			{
				'lens',
				'Adobe Standard.lcp',
				'/v2/foo/master',
				'/v2/foo/master',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			develop = {
				profiles = {
					lens = {
						href = 'foo/master',
						filename = 'Adobe Standard.lcp',

					}
				}
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			'SELECT subtype, fileName, masterUrl, uniqueId FROM assetProfileLinks ORDER BY subtype',
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'camera',
				'Adobe Standard.dcp',
				'/v2/foo/master',
				'/v2/foo/master',
			},
		} )

	-- test invalid lens profile href
	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			develop = {
				profiles = {
					lens = {
						href = 'foo/master',
						filename = { _delete = true }
					}
				}
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT subtype, fileName, masterUrl, uniqueId FROM assetProfileLinks ORDER BY subtype]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'camera',
				'Adobe Standard.dcp',
				'/v2/foo/master',
				'/v2/foo/master',
			},
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			develop = {
				profiles = {
					camera = {
						_delete = true,
					}
				}
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT subtype, fileName, masterUrl, uniqueId FROM assetProfileLinks ORDER BY subtype]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {} )

end

--------------------------------------------------------------------------------

-- @mark profileRegistration

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestProfileRegistration( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'profile',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			_localOnly = {
				subtype = 'camera',
				fileName = 'Adobe Standard Camera Landscape.dcp',
				uniqueId = 'foo/master',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'profile',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			_localOnly = {
				subtype = 'lens',
				fileName = 'Nikon D3200.lcp',
				uniqueId = 'foo/master',
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT subtype, fileName, uniqueId FROM profileRegistration ORDER BY subtype]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'camera',
				'Adobe Standard Camera Landscape.dcp',
				'foo/master'
			},
			{
				'lens',
				'Nikon D3200.lcp',
				'foo/master'
			},
		} )

end

--------------------------------------------------------------------------------

-- @mark importSource

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestImportSource_withLocalUrl( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				localUrl = '1234',
			},
			importSource = {
				sha256 = '5678',
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT localUrl, sha256 FROM coreInfo]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'1234',
				'5678',
			},
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'image',
			_id = assetId,
			_localOnly = {
				localUrl = '9876',
			},
			importSource = {
				_delete = true,
			}
		} )

	obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT localUrl, sha256 FROM coreInfo]],
			quiesceUntilUpToDate = true
		},
		':ignore:'
 	)

	obs:expectData( {
			{ '9876' },
		} )

end

--------------------------------------------------------------------------------

-- @mark presetsProfiles

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestPresetsAndProfiles( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	local assetId1 = KSIdGenerator.uuidInLowercaseHex()
	local assetId2 = KSIdGenerator.uuidInLowercaseHex()
	local assetId3 = KSIdGenerator.uuidInLowercaseHex()

	-- Create a remote preset and a remote profile

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'preset',
			_id = assetId1,
			_serverProvidedMetadata = {
				links =  {
					[ '/rels/master' ] = {
						href = "foo"
					}
				}
			},
			name = "a preset",
			importSource = {
				sha256 = '1234',
			}
		} )

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'profile',
			_id = assetId2,
			_serverProvidedMetadata = {
				links =  {
					[ '/rels/master' ] = {
						href = "bar"
					}
				}
			},
			name = "a profile",
			importSource = {
				sha256 = '5678',
			}
		} )

	-- Create a local preset which needs no saving

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'preset',
			_id = assetId3,
			name = "local preset",
			_localOnly = {
				files = {
					presetProfile = {
						path = 'some localpath',
						sha256 = '4444'
					},
				},
			},
			importSource = {
				sha256 = '4444',
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT docId, sha256 FROM presetsProfiles where needsSave = 1 ]],
			quiesceUntilUpToDate = true
		})

	obs:expectData( {
			{
				assetId1,
				'1234',
			},
			{
				assetId2,
				'5678',
			},
		} )

	obs:dispose()

	-- Locally save the preset from remote

	rxTest:waitFor( docStore:applyOverlay {
		_id = assetId1,
		_localOnly = {
			files = {
				presetProfile = {
					path = 'localpath',
					sha256 = '1234'
				},
			},
		},
	} )

	obs = rxTest:observe( indexStore:query{ sql =
		[[SELECT docId, sha256 FROM presetsProfiles where needsSave = 1 ]],
		quiesceUntilUpToDate = true
	})

	obs:expectData( {
			{
				assetId2,
				'5678',
			},
		} )

	obs:dispose()

	-- Remote updates the preset, master link not yet updated

	rxTest:waitFor( docStore:applyOverlay {
		_id = assetId1,
		_serverProvidedMetadata = {
			links =  {
				[ '/rels/master' ] = {
					href = "foo",
					invalid = true,
				}
			}
		},
		importSource = {
			sha256 = '2345',
		},
	} )

	obs = rxTest:observe( indexStore:query{ sql =
		[[SELECT docId, sha256 FROM presetsProfiles where needsSave = 1 ]],
		quiesceUntilUpToDate = true
	} )

	obs:expectData( {
			{
				assetId2,
				'5678',
			},
		} )

	obs:dispose()

	-- Remote updates the preset, new master link available

	rxTest:waitFor( docStore:applyOverlay {
		_id = assetId1,
		_serverProvidedMetadata = {
			links =  {
				[ '/rels/master' ] = {
					href = "new foo",
					invalid = { _delete = true },
				},
			}
		},
		importSource = {
			sha256 = 'deadbeef',
		},
	} )

	obs = rxTest:observe( indexStore:query{ sql =
		[[SELECT docId, sha256 FROM presetsProfiles where needsSave = 1 ]],
		quiesceUntilUpToDate = true
	} )

	obs:expectData( {
		{
			assetId2,
			'5678',
		},
		{
			assetId1,
			'deadbeef',
		},
	} )

end

--------------------------------------------------------------------------------

-- @mark trashAssets

--------------------------------------------------------------------------------

function LriCatalogIndexDefinitionsTest.rxTestTrashAssets_FullAssetSet( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'deleted_image',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			purgeDate = '2018-12-06T21:25:33.078Z',
			userCreated = '2012-01-15T11:12:15',
			userUpdated = '2012-09-14T15:22:29',
			captureDate = '2012-08-15T15:22:29',
			_serverProvidedMetadata = {
				updated = '2012-09-15T15:22:29',
				importedByUser = {
					id = 'imported by someone'
				},
			},
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
					proxy = {
					},
				},
				localUrl = 'asset-url://file.dng',
				lrm_customData = {
					importSettings = {
						currentRevision = "a88b0adc7ef44b8a9da42de956f91616",
						data = "eJztWEtz",
						isValidForCurrentRevision = false,
					},
				},
			},
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				fileName = 'File01.dng',
				fileSize = 55000000,
				importedBy = 'iPhone 10S',
				importTimestamp = '2012-01-15T11:12:15',
				hasEmbeddedDepthMap = true,
				camera = {
					name = "A camera maker",
				},
				lens = {
					name = "A lens"
				},
			},
			reviews = {
				[ KSIdGenerator.uuidInLowercaseHex() ] = {
					flag = 'pick',
				},
			},
			ratings = {
				[ KSIdGenerator.uuidInLowercaseHex() ] = {
					rating = 5,
				},
			},
			xmp = {
					dc = {
					rights = 'Copyright',
				},
				exif = {
					ExposureTime = { 100, 1 },
					FNumber = { 100, 1 },
					ApertureValue = { 100, 1 },
					FocalLength = { 100, 1 },
					ISOSpeedRatings = 100,
					FlashFired = true,
				},
				tiff = {
					Make = 'Make',
					Model = 'Model',
				},
				aux = {
					IsMergedPanorama = true,
					Lens = 'Lens',
				}
			},
			develop = {
				croppedWidth = 25,
				croppedHeight = 20,
				xmpCameraRaw = '<xmp fooEdit=0 />',
				userOrientation = 6,
				userUpdated = '2012-01-18T11:12:15'
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[SELECT
					purgeDate, originalFileSize,
					captureDate, importTimestamp, modifiedDate,
					contentType, duration, flag, rating,
					croppedWidth, croppedHeight, fileName, width, height,
					apertureValue, isoSpeedRatings, exposureTime, fnumber,
					cameraMaker, cameraModel, isVideo, localUrl, isMergedHDR, hasThumbnail,
					importedByUser, syncStatus
				FROM trashAssets]],
				quiesceUntilUpToDate = true
		} )

	obs:expectData( {
			{
				'2018-12-06T21:25:33.078Z',		-- purgeDate
				55000000,						-- originalFileSize
				'2012-08-15T15:22:29', 			-- capture date
				'2012-01-15T11:12:15',			-- timestamp
				'2012-09-14T15:22:29',			-- modifiedDate
				1000,							-- contentType
				nil,							-- duration
				'pick',							-- flag
				5,								-- rating
				25,								-- croppedWidth
				20,								-- croppedHeight
				'File01.dng',					-- fileName
				30,								-- width
				20,								-- height
				'100.0',						-- apertureValue
				'100',							-- isoSpeedRatings
				'100',							-- exposureTime
				'100.0',						-- fnumber
				'Make',							-- cameraMaker
				'Model',						-- cameraModel
				0,								-- isVideo
				'asset-url://file.dng',			-- localUrl
				0,								-- isMergedHDR
				1,								-- hasThumbnail
				'imported by someone',			-- importedByUser
				1,								-- syncStatus
			}
		} )

end

function LriCatalogIndexDefinitionsTest.rxTestTrashAssets_VideoType( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	local docStore = wfCatalog:docStore()
	local indexStore = wfCatalog:indexStore()

	rxTest:waitFor( docStore:applyOverlay {
			type = 'asset',
			subtype = 'deleted_video',
			_id = KSIdGenerator.uuidInLowercaseHex(),
			_localOnly = {
				files = {
					thumbnail2x = {
						path = 'blobs/...',
					},
					preview = {
						path = 'blobs/...',
					},
					proxies = {
						['1080p'] = {
							relativePath = 'originals/foo_proxy.jpeg',
						}
					}
				}
			},
			purgeDate = '2018-12-06T21:25:33.078Z',
			video = {
			},
			importSource = {
				originalWidth = 30,
				originalHeight = 20,
				contentType = 'video/mp4',
			}
		} )

	local obs = rxTest:observe( indexStore:query{ sql =
			[[
				SELECT
					purgeDate, originalFileSize,
					captureDate, importTimestamp, modifiedDate,
					contentType, duration, flag, rating,
					croppedWidth, croppedHeight, fileName, width, height,
					apertureValue, isoSpeedRatings, exposureTime, fnumber,
					cameraMaker, cameraModel, isVideo, localUrl, isMergedHDR, hasThumbnail
				FROM
					trashAssets
			]],
			quiesceUntilUpToDate = true
		} )

	obs:expectData(
		{
			{
				'2018-12-06T21:25:33.078Z',		-- purgeDate
				0,								-- originalFileSize
				nil, 							-- capture date
				nil,							-- timestamp
				nil,							-- modifiedDate
				2001,							-- contentType
				nil,							-- duration
				'unflagged',					-- flag
				0,								-- rating
				30,								-- croppedWidth
				20,								-- croppedHeight
				nil,							-- fileName
				30,								-- width
				20,								-- height
				"",								-- apertureValue
				"",								-- isoSpeedRatings
				"",								-- exposureTime
				"",								-- fnumber
				nil,							-- cameraMaker
				nil,							-- cameraModel
				1,								-- isVideo
				nil,							-- localUrl
				0,								-- isMergedHDR
				1,								-- hasThumbnail
			}
		} )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LriCatalogIndexDefinitionsTest', LriCatalogIndexDefinitionsTest )

