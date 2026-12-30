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

----------------------------------------------------------------------------]]--

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	--WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require 'KSPathUtils'
local WFFileUtils = require 'WFFileUtils'
local WFPlatformInfo = require 'WFPlatformInfo'

    -- WF.oz_client.managed_catalog
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'

    -- WF.sqlite.doc_store
local WFRxDocStoreUtils = require 'WFRxDocStoreUtils'

--============================================================================--

local WFRxDocStoreUtilsTest = {}

--------------------------------------------------------------------------------

local _wfCatalog

local function createFakeWFCatalogForTestSuite( rxTest )

	if not _wfCatalog then

		local optArgs = {
			keepOpenAfterTestFinishes = true
		}

		if WFPlatformInfo.isMobile() then
			optArgs.indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
		end

		_wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest , nil, nil, optArgs )

	end

	return _wfCatalog

end

--------------------------------------------------------------------------------

local function buildDocValue( rxTest, overrides )

	local assetId = KSIdGenerator.uuidInLowercaseHex()

	local wfCatalog = createFakeWFCatalogForTestSuite( rxTest )

	local docValue, expectedData = WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId, overrides )

	return docValue, expectedData, wfCatalog

end

--------------------------------------------------------------------------------

function WFRxDocStoreUtilsTest.rxTestDumpSyncingDocsToPath( rxTest )

	rxTest:setTimeLimit( 5 )

	local overrides = {
		noMasterLink = true
	}

	local docValue, wfCatalog, _

	for _ = 1, 5 do
		docValue, _, wfCatalog = buildDocValue( rxTest, overrides )
		rxTest:waitFor( wfCatalog:docStore():setDocValue( docValue ) )
	end

	local parentDir =
			KSPathUtils.child(
					KSPathUtils.getStandardFilePath( 'temp' ),
					KSIdGenerator.uuidInLowercaseHex() )

	WFFileUtils.mkdir( parentDir )

	rxTest:finally( function()
		WFFileUtils.deleteDirectory( parentDir )
	end )

	local path = KSPathUtils.child( parentDir, rxTest:testName() )

	-- Simple test that only verifies the DB is created.

	path = rxTest:getFirstValue( WFRxDocStoreUtils.dumpSyncingDocsToPath( wfCatalog, path ) )

	rxTest:expectEqual( 'file', WFFileUtils.exists( path ) )

end

--------------------------------------------------------------------------------

function WFRxDocStoreUtilsTest.rxTestDumpSyncingDocsToPathIncludesErrorDocs( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = createFakeWFCatalogForTestSuite( rxTest )
	local docStore = wfCatalog:docStore()

	-- Create an error document
	local errorDocId = KSIdGenerator.uuidInLowercaseHex()
	local errorDoc = {
		_id = errorDocId,
		type = 'error',
		subtype = 'ResourceNotFoundError',
		_serverProvidedMetadata = {
			errors = {
				{ message = 'test error' }
			},
			source = {
				id = KSIdGenerator.uuidInLowercaseHex(),
				revision_id = KSIdGenerator.uuidInLowercaseHex(),
				type = 'asset',
				action = 'update'
			}
		}
	}

	rxTest:waitFor( docStore:setDocValue( errorDoc ) )

	-- Verify the error document was created in the original doc store
	local originalDoc = rxTest:getFirstValue( docStore:docValue( errorDocId ) )
	rxTest:expectEqual( 'error', originalDoc.type, 'Original error doc should have type error' )

	local parentDir =
			KSPathUtils.child(
					KSPathUtils.getStandardFilePath( 'temp' ),
					KSIdGenerator.uuidInLowercaseHex() )

	WFFileUtils.mkdir( parentDir )

	rxTest:finally( function()
		-- This is often failing with an error 32 (resource in use) on Windows CI machines
		-- so we wrap in a pcall to avoid test failures.
		-- There is also some extra code in the Jenkins job to clean up temp directories on Windows
		-- after the tests complete.
		pcall( WFFileUtils.deleteDirectory, parentDir )
	end )

	local path = KSPathUtils.child( parentDir, rxTest:testName() )

	-- Dump syncing docs and verify the DB is created
	path = rxTest:getFirstValue( WFRxDocStoreUtils.dumpSyncingDocsToPath( wfCatalog, path ) )

	rxTest:expectEqual( 'file', WFFileUtils.exists( path ) )

	-- Open the dumped database using WFReadOnlyDocStore and verify error doc is included
	local WFReadOnlyDocStore = require 'WFReadOnlyDocStore'
	local readOnlyDocStore = WFReadOnlyDocStore.WFReadOnlyDocStore( path )

	-- Verify the error document is in the dumped database
	local archiveResult = readOnlyDocStore:docArchive( errorDocId )
	rxTest:expectTrue( archiveResult ~= nil, 'docArchive should return a result' )
	rxTest:expectTrue( #archiveResult > 0, 'docArchive result should not be empty' )

	local archive = archiveResult[ 1 ]
	rxTest:expectTrue( archive._empty ~= true, 'Error document should not be empty' )

	local readDoc = WFRxDocStoreUtils.unpackDocValue( archiveResult )
	rxTest:expectEqual( 'error', readDoc.type, 'Document type should be error' )
	rxTest:expectEqual( 'ResourceNotFoundError', readDoc.subtype, 'Document subtype should match' )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFRxDocStoreUtilsTest', WFRxDocStoreUtilsTest )
