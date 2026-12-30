--[[----------------------------------------------------------------------------

NmbRootModelTest.lua

----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2020 Adobe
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
local Rx = require "Rx"

	-- com.adobe.wichitafoundation.core.utils
local WFPlatformInfo = require 'WFPlatformInfo'
local WFRxTestCase = require 'WFRxTestCase'

local WFCatIdUtils = require 'WFCatIdUtils'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFModelsUtils = require 'WFModelsUtils'
local WFDslOzWFRuntime = require 'WFDslOzWFRuntime'
local rapidjson = require 'rapidjson'

-- This model test is only valid on the Desktop platforms.

if not WFPlatformInfo.isDesktop then
	return {}
end

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'
local KSTableUtils  = require 'KSTableUtils'

	-- WF.oz_client.managed_catalog
local WFCatAlbumsTestFactory = require 'WFCatAlbumsTestFactory'
local WFCatAssetTestUtils    = require 'WFCatAssetTestUtils'
local WFCatAssetTestFactory = require 'WFCatAssetTestFactory'
local WFCatCollaborationActivityTestFactory = require 'WFCatCollaborationActivityTestFactory'
local WFCatEditDefaultsTestFactory = require 'WFCatEditDefaultsTestFactory'
local WFCatOzMaintenanceTracker = require 'WFCatOzMaintenanceTracker'
local WFCatOzMaintenanceTrackerTestFactory = require 'WFCatOzMaintenanceTrackerTestFactory'
local WFCatPhotoImportanceTestFactory = require 'WFCatPhotoImportanceTestFactory'
local WFCatStacksTestFactory = require 'WFCatStacksTestFactory'
local WFCatVersionsTestFactory = require 'WFCatVersionsTestFactory'

	-- Nmb
local NmbRootModel = require 'NmbRootModel'

--============================================================================--

local function createParentModelForTest( rxTest, wfCatalog )
	
	local MockSynchronizerMethods = {}

	function MockSynchronizerMethods.getOzMaintenanceNotificationStream()
		
		local optArgs = {
			httpErrorStream = wfCatalog:ozCatalogSpec():watchHttpErrors()
		}
		
		local stream = WFCatOzMaintenanceTracker.getOzMaintenanceNotificationStream( wfCatalog, optArgs )

		rxTest:finally( function()
		
			if stream then
				stream:dispose()
			end
		
		end )

		return stream

	end

	local MockSynchronizer = Rx.Class( 'WFCatSynchronizer', MockSynchronizerMethods )

	local wfCatSynchronizer = MockSynchronizer()

	local wfCatalogStream = Rx.Observable.just( wfCatalog, nil, nil, wfCatSynchronizer )

	return NmbRootModel.makeModel( wfCatalogStream, Rx.Observable.just( false ) )
	
end

--------------------------------------------------------------------------------

local submodelsByImplementation = {

	defaultParentModelConstructorFn = createParentModelForTest,

	[ 'WFCatOzMaintenanceTracker' ] = {
	
		[ 'getOzMaintenanceNotificationStream' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'getOzMaintenanceNotificationStream',
			
		}
		
	},
	
	[ 'WFCatPhotoImportance' ] = {
	
		[ 'increaseUploadPriorityForAsset' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'flagUploadAsHighPriority',
			
		}
		
	},
	
	[ 'WFCatPhotoImportance' ] = {
	
		[ 'removeUploadPriorityModifier' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'removeHighPriorityUploadFlag',
			
		}
		
	},
	
	[ 'WFCatAlbums' ] = {
	
		[ 'getAlbumListForAssetIds' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'getAlbumListForImages',
			
		}
	},
	
	[ 'WFCatStacks' ] = {
	
		[ 'deleteStack' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'ungroupStack',
			
		}
	},
	
	[ 'WFCatStacks' ] = {
	
		[ 'setCover' ] = {
		
			submodelNamespace = 'NmbRootModel',
			submodelName = 'setStackLeader',
			
		}
	}
	
}

--------------------------------------------------------------------------------

local NmbRootModelTest = WFCatOzMaintenanceTrackerTestFactory( submodelsByImplementation, {} )
NmbRootModelTest = WFCatVersionsTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatAssetTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatEditDefaultsTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatPhotoImportanceTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatAlbumsTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatStacksTestFactory( submodelsByImplementation, NmbRootModelTest )
NmbRootModelTest = WFCatCollaborationActivityTestFactory( submodelsByImplementation, NmbRootModelTest )

function NmbRootModelTest.setUp()

	WFCatIdUtils.debug_clearCaches()

end

--------------------------------------------------------------------------------

-- Verify that tagWithTetherSessionId writes _localOnly.tether.sessionId and
-- that the tetherSession IndexStore table reflects the tag so
-- LocalFilters_TetherSession can filter to the current session's photos.

function NmbRootModelTest.rxTestTetherSessionTagAndIndexStore( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = require( 'WFCatMockCatalog' ).createFakeWFCatalog( rxTest )

	local assetId = KSIdGenerator.uuidInLowercaseHex()
	local assetDocValue = WFCatAssetTestUtils.createAssetDocument(
		rxTest, wfCatalog, assetId, {} )

	rxTest:waitFor( wfCatalog:docStore():setDocValue( assetDocValue ) )

	local assetLocalId = rxTest:getFirstValue(
		wfCatalog:docStore():docValue( assetId ):pluck( '_localId' ) )

	rxTest:waitFor(
		require( 'WFCatAsset' ).tagWithTetherSessionId( wfCatalog, assetLocalId, 77 ) )

	-- Verify the overlay was written to the DocStore.
	local docValue = rxTest:getFirstValue( wfCatalog:docStore():docValue( assetId ) )
	local sessionId = KSTableUtils.derefOpt( docValue, '_localOnly', 'tether', 'sessionId' )
	rxTest:expectTrue( sessionId == 77,
		"_localOnly.tether.sessionId should be 77 after tagging" )

	-- Verify the IndexStore row exists so the SQL predicate can find the asset.
	local rows = rxTest:getFirstValue(
		wfCatalog:indexStore():queryOnce {
			sql  = [[SELECT docId FROM tetherSession WHERE sessionId = ? ORDER BY docId]],
			args = { 77 },
			quiesceUntilUpToDate = true,
		} )

	rxTest:expectTrue( #rows == 1,
		"IndexStore tetherSession table should have 1 row after tagging" )
	rxTest:expectTrue( rows[ 1 ][ 1 ] == assetLocalId,
		"IndexStore row docId should match the tagged asset" )

end

--------------------------------------------------------------------------------

-- lightKitDbBootstrap / parseDSLScript share the process-global LightKit
-- scratch db and ML bridge (WFDslOzWFRuntime), so leave it isolated for
-- whichever test runs next.
function NmbRootModelTest.tearDown()

	WFDslOzWFRuntime.lightKitResetScratchDb()

end


--============================================================================--
-- LightKit submodels (PR #6251 review): lightKitDbBootstrap and the rewired
-- parseDSLScript, invoked directly via WFModelsUtils.makeSubmodel -- the same
-- primitive the WFCatXTestFactory suites above use internally, just without
-- their domain-vs-submodel parity abstraction (these two submodels have no
-- raw-domain-function counterpart to compare against).
--============================================================================--


function NmbRootModelTest.rxTestLightKitDbBootstrapValidSchemaReturnsOkAndTables( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {
		tables = { foo = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	local result = rxTest:getFirstValue( submodel.value )
	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'foo', result.tables[ 1 ] )

end

--------------------------------------------------------------------------------

function NmbRootModelTest.rxTestLightKitDbBootstrapInvalidSchemaReturnsErrorTable( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	-- No "tables" key -- WFDslOzWFRuntime.lightKitBootstrapDb asserts and
	-- throws synchronously; the submodel's pcall converts that into a plain
	-- { error = ... } VALUE, not an Rx error, so the boundary can pack it.
	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {} )

	local result = rxTest:getFirstValue( submodel.value )
	rxTest:expectTrue( type( result.error ) == 'string' and #result.error > 0 )

end

--------------------------------------------------------------------------------

function NmbRootModelTest.rxTestLightKitDbBootstrapWithoutForceIsNoOp( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	-- getFirstValue (not just makeSubmodel) on the FIRST call too: the
	-- submodel's underlying pcall(lightKitBootstrapDb, ...) only runs once
	-- its .value observable is actually subscribed, so an unconsumed
	-- makeSubmodel call never bootstraps anything.
	rxTest:getFirstValue( WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} ).value )

	-- No force (nil, the 3rd submodel arg omitted): a second bootstrap
	-- through the submodel must be a no-op, leaving the FIRST schema's
	-- tables in place -- mirrors
	-- WFDslOzWFRuntimeTest.rxTestLightKitBootstrapDbIsIdempotentWithoutForce
	-- one layer up, through the model builder's force propagation.
	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
	} )

	local result = rxTest:getFirstValue( submodel.value )
	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'first', result.tables[ 1 ] )

end

--------------------------------------------------------------------------------

function NmbRootModelTest.rxTestLightKitDbBootstrapForceResetsScratchDb( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	-- getFirstValue on the FIRST call too (see the sibling no-force test's
	-- comment): otherwise this never actually bootstraps 'first', and the
	-- second call below would "replace" nothing -- force=true happens to
	-- bootstrap fresh regardless, which would mask that bug here.
	rxTest:getFirstValue( WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {
		tables = { first = { columns = { id = 'string' }, primaryKey = 'id' } },
	} ).value )

	-- force = true propagated through the submodel's 3rd arg must genuinely
	-- reset -- the second schema's table replaces the first's, not merges
	-- alongside it.
	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'lightKitDbBootstrap', {
		tables = { second = { columns = { id = 'string' }, primaryKey = 'id' } },
	}, true )

	local result = rxTest:getFirstValue( submodel.value )
	rxTest:expectTrue( result.ok )
	rxTest:expectEqual( 'second', result.tables[ 1 ] )

end

--------------------------------------------------------------------------------

function NmbRootModelTest.rxTestParseDSLScriptSuccessEmitsJsonString( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'parseDSLScript', '{ ok: true }' )

	local result = rxTest:getFirstValue( submodel.value )
	-- The WFModelConnection boundary can only marshal plain values, and a RAW
	-- DSL result can carry a metatable it can't pack -- so success must cross
	-- as a JSON STRING (lightKitSerialize), not the raw table.
	rxTest:expectTrue( type( result ) == 'string' )
	rxTest:expectTrue( rapidjson.decode( result ).ok )

end

--------------------------------------------------------------------------------

function NmbRootModelTest.rxTestParseDSLScriptRxErrorBecomesErrorTable( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	-- 'undeclared_table' is not in the auto-seeded default schema, so this
	-- fails asynchronously inside lightKitExecute's Observable (not a
	-- synchronous throw). The submodel's :catch converts that Rx onError into
	-- a plain { error = ... } VALUE on the stream, rather than letting the
	-- error cross the WFModelConnection boundary (which it also can't do).
	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'parseDSLScript',
		[[sql`SELECT 1 FROM undeclared_table`]] )

	local result = rxTest:getFirstValue( submodel.value )
	rxTest:expectTrue( type( result.error ) == 'string' and #result.error > 0 )

end

--------------------------------------------------------------------------------

-- Cross-transport (PR #6251 review): a schema bootstrapped via the path an
-- external harness uses (WFAgentHttpHandlers' /db/bootstrap is a bare
-- pcall(WFDslOzWFRuntime.lightKitBootstrapDb, body) -- see
-- rxTestDbBootstrapHappyPath in WFAgentHttpHandlersTest.lua) must be visible
-- to a SEPARATE, later parseDSLScript submodel invocation -- the in-app chat
-- bot's transport -- proving the two really do share one process-global
-- scratch db, not two independent ones.
function NmbRootModelTest.rxTestParseDSLScriptSeesDataBootstrappedByExternalHarness( rxTest )

	rxTest:setTimeLimit( 20 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	local parentModel = createParentModelForTest( rxTest, wfCatalog )

	WFDslOzWFRuntime.lightKitBootstrapDb( {
		tables = {
			notes = {
				columns = { id = 'string', body = 'string' },
				primaryKey = 'id',
			},
		},
	} )
	rxTest:getFirstValue( WFDslOzWFRuntime.lightKitExecute( wfCatalog,
		[[sql`INSERT INTO notes (id, body) VALUES ('n1', 'hello')`]] ) )

	local submodel = WFModelsUtils.makeSubmodel( parentModel, 'parseDSLScript',
		[[sql`SELECT body FROM notes WHERE id = 'n1'`]] )

	local result = rapidjson.decode( rxTest:getFirstValue( submodel.value ) )
	rxTest:expectEqual( 'hello', result[ 1 ] )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'NmbRootModelTest', NmbRootModelTest )
