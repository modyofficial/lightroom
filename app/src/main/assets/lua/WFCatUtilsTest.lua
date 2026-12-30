--[[----------------------------------------------------------------------------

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

------------------------------------------------------------------------------]]

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client
local WFCatUtils = require 'WFCatUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFOzSyncConstants = require 'WFOzSyncConstants'

--============================================================================--

local WFCatUtilsTest = {}

--------------------------------------------------------------------------------

local function createFakeWFCatalog( rxTest )
	
	local optArgs = {}
	
	if WFPlatformInfo.isMobile() then
		optArgs.indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
	end

	return WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, optArgs )

end

--------------------------------------------------------------------------------

function WFCatUtilsTest.rxTestCatalogIsAssociatedWithThisAccount( rxTest )

	local wfCatalog = createFakeWFCatalog( rxTest )

	-- Should return true for the global catalog, but not actual cache anything:

	local backupOzCatalogId = wfCatalog.ozCatalogId

	wfCatalog.ozCatalogId = function() return WFOzSyncConstants.kGlobalDocumentId end
		-- Mock out the ozCatalogId function to make it look like the global catalog

	rxTest:expectSingleValue( WFCatUtils.catalogIsAssociatedWithThisAccount( wfCatalog ), true, ':ignore:', ':ignore:' )

	rxTest:expectSingleValue( wfCatalog:docStore():localDocValue( 'accountCheck' ), {
			_empty = true,
			_id = "accountCheck",
		} )

	wfCatalog.ozCatalogId = backupOzCatalogId
		-- Restore real function

	-- Should be true if there's no previous association

	rxTest:expectSingleValue( WFCatUtils.catalogIsAssociatedWithThisAccount( wfCatalog ), true, ':ignore:', ':ignore:' )

	-- Associate the catalog with different account

	local accountCheckDocument = {
		_id = 'accountCheck',
		accountId = KSIdGenerator.uuidInLowercaseHex()
	}

	rxTest:waitFor( wfCatalog:docStore():setLocalDocValue( accountCheckDocument ) )

	rxTest:expectSingleValue( WFCatUtils.catalogIsAssociatedWithThisAccount( wfCatalog ), false, ':ignore:', ':ignore:' )

	-- Should still return false, even if it's a global catalog:

	backupOzCatalogId = wfCatalog.ozCatalogId

	wfCatalog.ozCatalogId = function() return WFOzSyncConstants.kGlobalDocumentId end
		-- Mock out the ozCatalogId function to make it look like the global catalog

	rxTest:expectSingleValue( WFCatUtils.catalogIsAssociatedWithThisAccount( wfCatalog ), false, ':ignore:', ':ignore:' )

	wfCatalog.ozCatalogId = backupOzCatalogId
		-- Restore real function

	-- Associate the catalog with the correct account

	accountCheckDocument = {
		_id = 'accountCheck',
		accountId = wfCatalog:ozUserId()
	}

	rxTest:waitFor( wfCatalog:docStore():setLocalDocValue( accountCheckDocument ) )

	rxTest:expectSingleValue( WFCatUtils.catalogIsAssociatedWithThisAccount( wfCatalog ), true, ':ignore:', ':ignore:' )

end

--------------------------------------------------------------------------------

function WFCatUtilsTest.rxTestIsGlobalDocumentId( rxTest )

	-- Test that isGlobalDocumentId returns true for the global document ID
	
	local globalDocId = '00000000000000000000000000000000'
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( globalDocId ), true )
	
	-- Also test using the constant from WFOzSyncConstants if available
	if WFOzSyncConstants then
		rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( WFOzSyncConstants.kGlobalDocumentId ), true )
	end
	
	-- Test that isGlobalDocumentId returns false for non-global document IDs
	
	local regularDocId = KSIdGenerator.uuidInLowercaseHex()
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( regularDocId ), false )
	
	local anotherDocId = '12345678901234567890123456789012'
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( anotherDocId ), false )
	
	-- Test edge cases
	
	-- Test with nil - this should return false (not crash)
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( nil ), false )
	
	-- Test with empty string
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( '' ), false )
	
	-- Test with shorter string
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( '0000' ), false )
	
	-- Test with longer string
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( '000000000000000000000000000000000' ), false )
	
	-- Test with similar but different string (one character different)
	rxTest:expectEqual( WFCatUtils.isGlobalDocumentId( '00000000000000000000000000000001' ), false )

end

--------------------------------------------------------------------------------

function WFCatUtilsTest.rxTestCreateBaseOverlayWithUserCreatedFields( rxTest )

	local id = KSIdGenerator.uuidInLowercaseHex()

	-- Valid ISO8601 string is passed through unchanged
	local pastDate = '2023-04-15T08:30:00.000Z'
	local overlay = WFCatUtils.createBaseOverlayWithUserCreatedFields( id, pastDate )
	rxTest:expectEqual( overlay._id, id )
	rxTest:expectEqual( overlay.userCreated, pastDate )

	-- nil falls back to now (userCreated == userUpdated)
	overlay = WFCatUtils.createBaseOverlayWithUserCreatedFields( id, nil )
	rxTest:expectEqual( overlay.userCreated, overlay.userUpdated )

	-- Empty string falls back to now
	overlay = WFCatUtils.createBaseOverlayWithUserCreatedFields( id, '' )
	rxTest:expectEqual( overlay.userCreated, overlay.userUpdated )

	-- Non-date string falls back to now
	overlay = WFCatUtils.createBaseOverlayWithUserCreatedFields( id, 'not-a-date' )
	rxTest:expectEqual( overlay.userCreated, overlay.userUpdated )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatUtilsTest', WFCatUtilsTest )
