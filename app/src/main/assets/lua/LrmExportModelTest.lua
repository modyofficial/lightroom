--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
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

local WFRxTestCase         = require 'WFRxTestCase'
local LrmCatalogTestHelper = require 'LrmCatalogTestHelper'
local LrmExportModel       = require 'LrmExportModel'
local WFCatAssetTestUtils  = require 'WFCatAssetTestUtils'
local fromBehavior         = require 'WFRxObservableBridge'

--------------------------------------------------------------------------------

local LrmExportModelTest = {}

local catalog, wfCatalog, docStore

function LrmExportModelTest.setUp()

	catalog, wfCatalog = LrmCatalogTestHelper.makeCatalogService()
	docStore = catalog:docStore()

end

--------------------------------------------------------------------------------

function LrmExportModelTest.tearDown()

	if catalog then
		catalog:close()
		catalog = nil
	end

end

--------------------------------------------------------------------------------

local function createAsset( rxTest, opts )

	local docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, opts )
	rxTest:waitFor( docStore:applyOverlay( docValue ) )
	return docValue._id

end

--------------------------------------------------------------------------------

local function waitForResult( rxTest, model )

	local result
	rxTest:waitFor(
		fromBehavior( model.valueB )
			:filter( function( v ) return v ~= nil end )
			:take( 1 )
			:tap( function( r ) result = r end )
	)
	return result

end

--------------------------------------------------------------------------------
-- No external XMP (video asset) → early return, valid=true, nil XMP path

function LrmExportModelTest.rxTestExportInfo_noExternalXmp( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	local info = result[ assetId ]
	rxTest:expectEqual( true, info.valid )
	rxTest:expectEqual( '',   info.localXmpDevelopPath )
	rxTest:expectEqual( nil,  info.selectedDigests )

end

--------------------------------------------------------------------------------
-- External XMP present + bypassXmpAuxDownload=true → download skipped

function LrmExportModelTest.rxTestExportInfo_bypassXmpAuxDownload( rxTest )

	local assetId = createAsset( rxTest )
	local model = LrmExportModel.makeModel( catalog, { assetId }, nil, true )
	local result = waitForResult( rxTest, model )

	local info = result[ assetId ]
	rxTest:expectEqual( true, info.valid )
	rxTest:expectEqual( '',   info.localXmpDevelopPath )
	rxTest:expectEqual( nil,  info.selectedDigests )

end

--------------------------------------------------------------------------------
-- importSource fields are surfaced on exportInfo

function LrmExportModelTest.rxTestExportInfo_importSourceFields( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	local info = result[ assetId ]
	rxTest:expectTrue( info.fileName ~= nil )
	rxTest:expectTrue( info.fileSize ~= nil )
	rxTest:expectTrue( info.importSHA ~= nil )

end

--------------------------------------------------------------------------------
-- isVideo flag reflects asset subtype

function LrmExportModelTest.rxTestExportInfo_isVideoFlag( rxTest )

	local imageId = createAsset( rxTest )
	local videoId = createAsset( rxTest, { docSubtype = 'video' } )
	local model = LrmExportModel.makeModel( catalog, { imageId, videoId }, nil, true )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( false, result[ imageId ].isVideo )
	rxTest:expectEqual( true,  result[ videoId ].isVideo )

end

--------------------------------------------------------------------------------
-- isSpaceAsset flag set when _spaceId is present

function LrmExportModelTest.rxTestExportInfo_isSpaceAsset( rxTest )

	local regularId = createAsset( rxTest, { docSubtype = 'video' } )
	local spaceId   = createAsset( rxTest, { docSubtype = 'video', isSpaceAsset = true } )
	local model = LrmExportModel.makeModel( catalog, { regularId, spaceId } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( false, result[ regularId ].isSpaceAsset )
	rxTest:expectEqual( true,  result[ spaceId ].isSpaceAsset )

end

--------------------------------------------------------------------------------
-- needsUpdateAISettings surfaced from develop settings

function LrmExportModelTest.rxTestExportInfo_needsUpdateAISettings( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	rxTest:waitFor( docStore:applyOverlay( {
		_id     = assetId,
		develop = { needsUpdateAISettings = true },
	} ) )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( true, result[ assetId ].needsUpdateAISettings )

end

--------------------------------------------------------------------------------
-- importedByUser surfaced from _serverProvidedMetadata

function LrmExportModelTest.rxTestExportInfo_importedByUser( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	rxTest:waitFor( docStore:applyOverlay( {
		_id                      = assetId,
		_serverProvidedMetadata  = { importedByUser = { id = 'user_abc' } },
	} ) )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( 'user_abc', result[ assetId ].importedByUser )

end

--------------------------------------------------------------------------------
-- c2paIngredientsAuxDigest is resolved from the c2pa ingredient's aux digest

function LrmExportModelTest.rxTestExportInfo_c2paIngredientAuxDigest( rxTest )

	local docValue = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, nil, { hasC2pa = true } )
	rxTest:waitFor( docStore:applyOverlay( docValue ) )
	local assetId = docValue._id

	local auxId          = docValue.importSource.c2paIngredients.aux_id
	local expectedDigest = docValue.aux[ auxId ].digest

	local model = LrmExportModel.makeModel( catalog, { assetId }, nil, true )
	local result = waitForResult( rxTest, model )

	rxTest:expectTrue( expectedDigest ~= nil and expectedDigest ~= '' )
	rxTest:expectEqual( expectedDigest, result[ assetId ].c2paIngredientsAuxDigest )

end

--------------------------------------------------------------------------------
-- No c2pa ingredient → c2paIngredientsAuxDigest defaults to empty string

function LrmExportModelTest.rxTestExportInfo_noC2paIngredient_emptyDigest( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( '', result[ assetId ].c2paIngredientsAuxDigest )

end

--------------------------------------------------------------------------------
-- aux_id present but no matching aux entry → getDigestForAuxId returns nil → ""

function LrmExportModelTest.rxTestExportInfo_c2paAuxIdWithoutMatchingAux( rxTest )

	local assetId = createAsset( rxTest, { docSubtype = 'video' } )
	rxTest:waitFor( docStore:applyOverlay( {
		_id          = assetId,
		importSource = { c2paIngredients = { aux_id = 'missing-aux-id' } },
	} ) )
	local model = LrmExportModel.makeModel( catalog, { assetId } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( '', result[ assetId ].c2paIngredientsAuxDigest )

end

--------------------------------------------------------------------------------
-- Multiple assets all resolved in a single model

function LrmExportModelTest.rxTestExportInfo_multipleAssets( rxTest )

	local id1 = createAsset( rxTest, { docSubtype = 'video' } )
	local id2 = createAsset( rxTest, { docSubtype = 'video' } )
	local id3 = createAsset( rxTest, { docSubtype = 'video' } )
	local model = LrmExportModel.makeModel( catalog, { id1, id2, id3 } )
	local result = waitForResult( rxTest, model )

	rxTest:expectEqual( true, result[ id1 ].valid )
	rxTest:expectEqual( true, result[ id2 ].valid )
	rxTest:expectEqual( true, result[ id3 ].valid )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmExportModelTest', LrmExportModelTest )
