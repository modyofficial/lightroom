--[[----------------------------------------------------------------------------

LrClassicImportTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2023 Adobe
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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'

	-- wf.core
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require 'KSPathUtils'
local WFCrypto = require 'WFCrypto'
local WFFileUtils = require 'WFFileUtils'
local KSTableUtils = require 'KSTableUtils'
local WFPlatformInfo = require 'WFPlatformInfo'

if WFPlatformInfo.isMobile() then
	return {}
end

local LrClassicImport = require 'LrClassicImport'
local WFCatAssetAux = require 'WFCatAssetAux'

--------------------------------------------------------------------------------

local derefOpt = assert( KSTableUtils.derefOpt )

--------------------------------------------------------------------------------

local LrClassicImportTest = {}

--------------------------------------------------------------------------------

local testDataPath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ),
										"import-samples" )

local testDataFolder1 = KSPathUtils.child( testDataPath, "folder-1" )

--------------------------------------------------------------------------------

local function getCatalogDir( wfCatalog )

	local catalogId = wfCatalog:ozCatalogSpec():catalogId()

	local baseDir = WFCatAssetAux.getBasePath( wfCatalog )

	return baseDir, catalogId

end

--------------------------------------------------------------------------------

function LrClassicImportTest.rxTestAddImagesWithC2paToCatalog( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local optArgs = {
		hasC2pa = true,
	}
	
	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue, assetInfo = WFCatAssetTestUtils.createAssetDocument( rxTest, fakeWFCatalog, assetId, optArgs )
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue( assetDocValue ) )
	
	local catalogDir = getCatalogDir( fakeWFCatalog )
	local auxDigest1 = KSIdGenerator.uuidInLowercaseHex()
	local absoluteFilePath, relativePath = WFCatAssetAux.calculatePathUsingDigest( catalogDir, auxDigest1 )

	local parentDir = KSPathUtils.parent( absoluteFilePath )
	WFFileUtils.mkdir( parentDir )
	WFFileUtils.copy( assetInfo.c2paFilePath, absoluteFilePath )
	
	rxTest:finally( function()
		WFFileUtils.delete( absoluteFilePath )
	end )
	
	local importInfo = {
		c2paIngredients = {
			digest = auxDigest1,
			state = "Signed_Valid",
			version = 1,
		}
	}
	
	local actDocValue = LrClassicImport.DEBUG_maybeAddc2paIngredients( fakeWFCatalog, importInfo, assetDocValue )
	
	rxTest:expectSingleValue( actDocValue
					:map( function( assetDocValue )
						local auxId = WFCatAssetAux.getAuxIdForDigest( assetDocValue, auxDigest1 )
						local actC2paIngredients = { 
							state = derefOpt( assetDocValue, 'importSource', 'c2paIngredients', 'state'),
							version = derefOpt( assetDocValue, 'importSource', 'c2paIngredients', 'version'),
						}
						
						local actAux = derefOpt( assetDocValue, 'aux' , auxId )
						return { actC2paIngredients, actAux }
					end ),
					{
						{
							state = "Signed_Valid",
							version = 1,
							
						},
						{
							digest = auxDigest1,
							fileSize = assetInfo.c2paFileSize,
							sha256 = assetInfo.c2paSha256,
							type = 'c2pa',
						}
					}
					)

end

--------------------------------------------------------------------------------

function LrClassicImportTest.rxTestSetOriginalAndProxyInfo( rxTest )

	rxTest:setTimeLimit( 10 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue = WFCatAssetTestUtils.createAssetDocument( rxTest, fakeWFCatalog, assetId )
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue( assetDocValue ) )
	
	-- get new original and proxy binary info
	
	local testDataPath = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "import-samples" )
	local testDataFolder1 = KSPathUtils.child( testDataPath, "folder-1" )
	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )
	
	local newOriginalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local newOriginalSha256 = WFCrypto.digestFile( newOriginalFilePath, 'SHA256' )
	local newOriginalFileSize = WFFileUtils.fileAttributes( newOriginalFilePath ).fileSize
	
	local newProxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )
	local newProxySha256 = WFCrypto.digestFile( newProxyFilePath, 'SHA256' )
	local newProxyFileSize = WFFileUtils.fileAttributes( newProxyFilePath ).fileSize
	
	rxTest:waitFor( LrClassicImport.setOriginalAndProxyInfo( fakeWFCatalog, assetId, {
									filePath = newOriginalFilePath,
									fileSize = newOriginalFileSize,
									proxyFilePath = newProxyFilePath,
									proxyFileSize = newProxyFileSize,
								} ) )
									
	rxTest:expectSingleValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
			
				return derefOpt( docValue, 'importSource', 'sha256' ) == newOriginalSha256
					and derefOpt( docValue, 'importSource', 'proxySHA256' ) == newProxySha256
					and derefOpt( docValue, 'importSource', 'fileSize' ) == newOriginalFileSize
					and derefOpt( docValue, '_localOnly', 'files', 'original', 'master', 'sha256' ) == newOriginalSha256
					and derefOpt( docValue, '_localOnly', 'files', 'original', 'master', 'size' ) == newOriginalFileSize
					and derefOpt( docValue, '_localOnly', 'files', 'proxy', '2560', 'sha256' ) == newProxySha256
					and derefOpt( docValue, '_localOnly', 'files', 'proxy', '2560', 'size' ) == newProxyFileSize
					
			end )
		, true )
	

end

--------------------------------------------------------------------------------

function LrClassicImportTest.rxTestSetOriginalAndProxyInfo_priorC2paDeletedWhenOmitted( rxTest )

	rxTest:setTimeLimit( 10 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue = WFCatAssetTestUtils.createAssetDocument( rxTest, fakeWFCatalog, assetId, { hasC2pa = true } )
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue( assetDocValue ) )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )

	local newOriginalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local newOriginalFileSize = WFFileUtils.fileAttributes( newOriginalFilePath ).fileSize

	local newProxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )
	local newProxyFileSize = WFFileUtils.fileAttributes( newProxyFilePath ).fileSize

	rxTest:waitFor( LrClassicImport.setOriginalAndProxyInfo( fakeWFCatalog, assetId, {
									filePath      = newOriginalFilePath,
									fileSize      = newOriginalFileSize,
									proxyFilePath = newProxyFilePath,
									proxyFileSize = newProxyFileSize,
								} ) )

	rxTest:expectSingleValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )

				return derefOpt( docValue, 'importSource', 'c2paIngredients' ) == nil

			end )
		, true )

end

--------------------------------------------------------------------------------

function LrClassicImportTest.rxTestSetOriginalAndProxyInfo_invalidC2paPassesThrough( rxTest )

	rxTest:setTimeLimit( 10 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue = WFCatAssetTestUtils.createAssetDocument( rxTest, fakeWFCatalog, assetId )
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue( assetDocValue ) )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )

	local newOriginalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local newOriginalFileSize = WFFileUtils.fileAttributes( newOriginalFilePath ).fileSize
	local newOriginalSha256   = WFCrypto.digestFile( newOriginalFilePath, 'SHA256' )

	local newProxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )
	local newProxyFileSize = WFFileUtils.fileAttributes( newProxyFilePath ).fileSize

	-- c2paIngredients missing state and version -- treated as invalid
	rxTest:waitFor( LrClassicImport.setOriginalAndProxyInfo( fakeWFCatalog, assetId, {
									filePath        = newOriginalFilePath,
									fileSize        = newOriginalFileSize,
									proxyFilePath   = newProxyFilePath,
									proxyFileSize   = newProxyFileSize,
									c2paIngredients = { digest = KSIdGenerator.uuidInLowercaseHex() },
								} ) )

	rxTest:expectSingleValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )

				return derefOpt( docValue, 'importSource', 'sha256' ) == newOriginalSha256
					and derefOpt( docValue, 'importSource', 'c2paIngredients' ) == nil

			end )
		, true )

end

--------------------------------------------------------------------------------

function LrClassicImportTest.rxTestSetOriginalAndProxyInfo_validC2paCreatesAuxEntry( rxTest )

	rxTest:setTimeLimit( 10 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue, assetInfo = WFCatAssetTestUtils.createAssetDocument( rxTest, fakeWFCatalog, assetId, { hasC2pa = true } )
	rxTest:waitFor( fakeWFCatalog:docStore():setDocValue( assetDocValue ) )

	local catalogDir = getCatalogDir( fakeWFCatalog )
	local auxDigest = KSIdGenerator.uuidInLowercaseHex()
	local absoluteFilePath, relativePath = WFCatAssetAux.calculatePathUsingDigest( catalogDir, auxDigest )
	WFFileUtils.mkdir( KSPathUtils.parent( absoluteFilePath ) )
	WFFileUtils.copy( assetInfo.c2paFilePath, absoluteFilePath )
	rxTest:finally( function() WFFileUtils.delete( absoluteFilePath ) end )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )

	local newOriginalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local newOriginalFileSize = WFFileUtils.fileAttributes( newOriginalFilePath ).fileSize

	local newProxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )
	local newProxyFileSize = WFFileUtils.fileAttributes( newProxyFilePath ).fileSize

	rxTest:waitFor( LrClassicImport.setOriginalAndProxyInfo( fakeWFCatalog, assetId, {
									filePath        = newOriginalFilePath,
									fileSize        = newOriginalFileSize,
									proxyFilePath   = newProxyFilePath,
									proxyFileSize   = newProxyFileSize,
									c2paIngredients = {
										digest  = auxDigest,
										state   = 'Signed_Valid',
										version = 1,
									},
								} ) )

	rxTest:expectSingleValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )

				local auxId = WFCatAssetAux.getAuxIdForDigest( docValue, auxDigest )
				return {
					c2paState   = derefOpt( docValue, 'importSource', 'c2paIngredients', 'state' ),
					c2paVersion = derefOpt( docValue, 'importSource', 'c2paIngredients', 'version' ),
					auxDigest   = derefOpt( docValue, 'aux', auxId, 'digest' ),
				}

			end )
		, { c2paState = 'Signed_Valid', c2paVersion = 1, auxDigest = auxDigest } )

end

--------------------------------------------------------------------------------

-- WF-2939: Asset title is a single-line field and caption maps to a
-- multi-line field. When importing, control characters must be stripped from
-- the title and caption (keeping tabs/newlines for the caption) before they
-- are written into xmp.dc.title and xmp.dc.description.

function LrClassicImportTest.rxTestImportSanitizesTitleAndCaption( rxTest )

	rxTest:setTimeLimit( 20 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )
	local originalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local proxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )

	local originalFileSize = WFFileUtils.fileAttributes( originalFilePath ).fileSize
	local proxyFileSize = WFFileUtils.fileAttributes( proxyFilePath ).fileSize

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	local rawTitle = "ti\1tle"
	local expectedTitle = "title"

	local rawCaption = "line1\1\r\nline2\ttab"
	local expectedCaption = "line1\nline2\ttab"

	local importInfo = {
		uuid = assetId,
		fileName = "IMG_7763.JPG",
		filePath = originalFilePath,
		fileSize = originalFileSize,
		proxyFileName = "IMG_7763.DNG",
		proxyFilePath = proxyFilePath,
		proxyFileSize = proxyFileSize,
		width = 2048,
		height = 1024,
		fileCreationDate = "2019-12-11T10:09:08.765Z",
		userOrientation = 1,
		xmpCameraRaw = '<x:xmpmeta xmlns:x="adobe:ns:meta/"></x:xmpmeta>',
		title = rawTitle,
		caption = rawCaption,
	}

	rxTest:waitFor( LrClassicImport.addAssetArray( fakeWFCatalog, { importInfo } ) )

	rxTest:expectEqual( expectedTitle,
		rxTest:getFirstValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'title' )
			end ) ) )

	rxTest:expectEqual( expectedCaption,
		rxTest:getFirstValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'description' )
			end ) ) )

end

--------------------------------------------------------------------------------

-- WF-2940: on Classic import the asset title (xmp.dc.title) is truncated to
-- 1024 code points and the caption (xmp.dc.description) to 5000, after control
-- characters are stripped. Length is counted in Unicode code points, so an
-- emoji (4 bytes) counts as one and is never cut mid-sequence -- asserting the
-- persisted value equals exactly cap emoji confirms the code-point count.

function LrClassicImportTest.rxTestImportTruncatesTitleAndCaption( rxTest )

	rxTest:setTimeLimit( 20 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )
	local originalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local proxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )

	local originalFileSize = WFFileUtils.fileAttributes( originalFilePath ).fileSize
	local proxyFileSize = WFFileUtils.fileAttributes( proxyFilePath ).fileSize

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	local maxTitleCodePoints = 1024
	local maxCaptionCodePoints = 5000

	local emoji = '\240\159\152\128'
	local rawTitle = string.rep( emoji, maxTitleCodePoints + 10 )
	local rawCaption = string.rep( emoji, maxCaptionCodePoints + 10 )

	local importInfo = {
		uuid = assetId,
		fileName = "IMG_7763.JPG",
		filePath = originalFilePath,
		fileSize = originalFileSize,
		proxyFileName = "IMG_7763.DNG",
		proxyFilePath = proxyFilePath,
		proxyFileSize = proxyFileSize,
		width = 2048,
		height = 1024,
		fileCreationDate = "2019-12-11T10:09:08.765Z",
		userOrientation = 1,
		xmpCameraRaw = '<x:xmpmeta xmlns:x="adobe:ns:meta/"></x:xmpmeta>',
		title = rawTitle,
		caption = rawCaption,
	}

	rxTest:waitFor( LrClassicImport.addAssetArray( fakeWFCatalog, { importInfo } ) )

	rxTest:expectEqual( string.rep( emoji, maxTitleCodePoints ),
		rxTest:getFirstValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'title' )
			end ) ) )

	rxTest:expectEqual( string.rep( emoji, maxCaptionCodePoints ),
		rxTest:getFirstValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'xmp', 'dc', 'description' )
			end ) ) )

end

--------------------------------------------------------------------------------

-- WF-2939: importSource.fileName is a user-supplied single-line field. When
-- importing through LrClassic, control characters must be stripped before the
-- name is written into importSource.fileName.

function LrClassicImportTest.rxTestImportSanitizesFileName( rxTest )

	rxTest:setTimeLimit( 20 )

	local fakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	local testAssetsFolder = KSPathUtils.child( KSPathUtils.getStandardFilePath( 'testdata' ), "assets" )
	local originalFilePath = KSPathUtils.child( testDataFolder1, 'IMG_7763.JPG' )
	local proxyFilePath = KSPathUtils.child( testAssetsFolder, "IMG_7763.DNG" )

	local originalFileSize = WFFileUtils.fileAttributes( originalFilePath ).fileSize
	local proxyFileSize = WFFileUtils.fileAttributes( proxyFilePath ).fileSize

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	local rawFileName = "IMG_\1 7763.JPG"
	local expectedFileName = "IMG_ 7763.JPG"

	local importInfo = {
		uuid = assetId,
		fileName = rawFileName,
		filePath = originalFilePath,
		fileSize = originalFileSize,
		proxyFileName = "IMG_7763.DNG",
		proxyFilePath = proxyFilePath,
		proxyFileSize = proxyFileSize,
		width = 2048,
		height = 1024,
		fileCreationDate = "2019-12-11T10:09:08.765Z",
		userOrientation = 1,
		xmpCameraRaw = '<x:xmpmeta xmlns:x="adobe:ns:meta/"></x:xmpmeta>',
	}

	rxTest:waitFor( LrClassicImport.addAssetArray( fakeWFCatalog, { importInfo } ) )

	rxTest:expectEqual( expectedFileName,
		rxTest:getFirstValue( fakeWFCatalog:docStore():docValue( assetId )
			:map( function( docValue )
				return derefOpt( docValue, 'importSource', 'fileName' )
			end ) ) )

end

--------------------------------------------------------------------------------
-- convertKeywords tests
--------------------------------------------------------------------------------

-- Add path (no docValue): keywords present -> sets dc.subject
function LrClassicImportTest.rxTestConvertKeywordsAddPathWithKeywords( rxTest )

	local importInfo = { keywords = { ['Person|Child'] = true, ['Nature'] = true } }
	local xmp = {}

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp )

	rxTest:expectTrue( result.dc.subject['Person|Child'] == true, "Expected Person|Child in dc.subject" )
	rxTest:expectTrue( result.dc.subject['Nature'] == true, "Expected Nature in dc.subject" )

end

--------------------------------------------------------------------------------

-- Add path (no docValue): no keywords -> dc.subject not set
function LrClassicImportTest.rxTestConvertKeywordsAddPathNoKeywords( rxTest )

	local importInfo = { keywords = {} }
	local xmp = {}

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp )

	rxTest:expectTrue( result.dc == nil, "Expected dc.subject to not be set when no keywords" )

end

--------------------------------------------------------------------------------

-- Update path: keywords added in Classic that are not in Oz doc
function LrClassicImportTest.rxTestConvertKeywordsUpdatePathAddsNewKeywords( rxTest )

	local importInfo = {
		keywords = { ['Animal'] = true, ['Person|Child'] = true },
		keywordsSyncedToClassic = true,
	}
	local xmp = {}
	local docValue = { xmp = { dc = { subject = { ['Animal'] = true } } } }

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp, docValue )

	rxTest:expectTrue( result.dc.subject['Person|Child'] == true, "Expected Person|Child to be added" )
	rxTest:expectTrue( result.dc.subject['Animal'] == nil, "Animal already in Oz, should not be re-added" )

end

--------------------------------------------------------------------------------

-- Update path: keyword deleted in Classic, keywordsSyncedToClassic = true -> marked for deletion
function LrClassicImportTest.rxTestConvertKeywordsUpdatePathDeletesKeywordsWhenSynced( rxTest )

	local importInfo = {
		keywords = {},
		keywordsSyncedToClassic = true,
	}
	local xmp = {}
	local docValue = { xmp = { dc = { subject = { ['Nature'] = true } } } }

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp, docValue )

	rxTest:expectTrue( result.dc.subject['Nature']._delete == true, "Expected Nature to be marked for deletion" )

end

--------------------------------------------------------------------------------

-- Update path: keyword deleted in Classic, keywordsSyncedToClassic = false -> deletion skipped
function LrClassicImportTest.rxTestConvertKeywordsUpdatePathSkipsDeletionWhenNotSynced( rxTest )

	local importInfo = {
		keywords = {},
		keywordsSyncedToClassic = false,
	}
	local xmp = {}
	local docValue = { xmp = { dc = { subject = { ['Nature'] = true } } } }

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp, docValue )

	rxTest:expectTrue( result.dc == nil, "Expected no dc.subject changes when keywordsSyncedToClassic is false" )

end

--------------------------------------------------------------------------------

-- Update path: no diff between Classic and Oz -> dc.subject not set in xmp
function LrClassicImportTest.rxTestConvertKeywordsUpdatePathNoDiff( rxTest )

	local importInfo = {
		keywords = { ['Nature'] = true },
		keywordsSyncedToClassic = true,
	}
	local xmp = {}
	local docValue = { xmp = { dc = { subject = { ['Nature'] = true } } } }

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp, docValue )

	rxTest:expectTrue( result.dc == nil, "Expected no dc.subject when Classic and Oz keywords are identical" )

end

--------------------------------------------------------------------------------

-- Update path: no importInfo.keywords -> xmp returned unchanged
function LrClassicImportTest.rxTestConvertKeywordsUpdatePathNilKeywords( rxTest )

	local importInfo = { keywordsSyncedToClassic = true }
	local xmp = { existing = true }
	local docValue = { xmp = { dc = { subject = { ['Nature'] = true } } } }

	local result = LrClassicImport.DEBUG_convertKeywords( importInfo, xmp, docValue )

	rxTest:expectTrue( result.existing == true, "Expected xmp to be returned unchanged" )
	rxTest:expectTrue( result.dc == nil, "Expected no dc modifications" )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrClassicImportTest', LrClassicImportTest )
