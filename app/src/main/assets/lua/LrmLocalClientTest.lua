--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
___________________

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

	-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

if not WFPlatformInfo.isMobile() then
	return {}
end

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'

	-- lrmobile
local LrmLocalClient = require 'LrmLocalClient'

--==============================================================================

-- @mark LrmLocalClientTest namespace

--------------------------------------------------------------------------------

local LrmLocalClientTest = {}

--------------------------------------------------------------------------------

function LrmLocalClientTest.rxTestCallAllLocalClientMethods( rxTest )

	local indexSpecScript = 'LrmCatalogIndexDefinitions.lua'

	local catalogOptions = {
		indexDefinitions = indexSpecScript
	}

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, nil, catalogOptions )

	-- The following code verifies that all of the methods within LrmLocalClientImp
	-- are exposed as methods on the client-facing LrmLocalClient object. The code
	-- doesn't verify the methods work as expected, just that they're exposed through
	-- the three-tier architecture (LrmLocalClient -> LrmLocalClientMessageProcessor -> LrmLocalClientImp).

	-- Note that there are different testing syntaxes at play here. The "subscription"
	-- pattern is used to check that methods are routed to their proper handler via
	-- __index - those methods _also_ return empty observables, so the `waitFor`
	-- pattern will not work. `waitFor` is preferred, but as it stands the conversion
	-- away from empty observables has not happened yet.

	local localClient = LrmLocalClient( wfCatalog, indexSpecScript )
	local subscription

	-- Test purge operations
	----------------------------------------------------------------------------

	rxTest:waitFor( localClient:startContinuousPurge() )

	rxTest:waitFor( localClient:stopContinuousPurge() )

	-- Test space management
	----------------------------------------------------------------------------

	rxTest:waitFor( localClient:setPhotoCacheSize( 1000000 ) )

	subscription = localClient:getMaximumPhotoCacheSize():subscribe()
	subscription:dispose()

	-- Test protected ring buffer
	----------------------------------------------------------------------------

	rxTest:waitFor( localClient:addToProtectedRingBuffer( 'test-asset-id' ) )

	-- Test asset locking (protection from purge)
	----------------------------------------------------------------------------

	rxTest:waitFor( localClient:lockAssets( { 'asset-id-1', 'asset-id-2' } ) )

	rxTest:waitFor( localClient:unlockAssets( { 'asset-id-1', 'asset-id-2' } ) )

	-- Test volume status stream
	----------------------------------------------------------------------------

	subscription = localClient:getVolumeStatusStream():subscribe()
	subscription:dispose()

	-- Test preset/profile deletion stream
	----------------------------------------------------------------------------

	subscription = localClient:getDeleteFeedCallback():subscribe()
	subscription:dispose()


	-- Test SQLite fatal error code stream
	----------------------------------------------------------------------------

	subscription = localClient:getSQLiteFatalErrorCodeStream():subscribe()
	subscription:dispose()

	-- Test binary strategy
	----------------------------------------------------------------------------

	rxTest:waitFor( localClient:setBinaryStrategy( 'autoDownload' ) )

	-- Verify non-existent methods cause an error
	----------------------------------------------------------------------------

	rxTest:expectOnlyError( localClient:foo(), ':ignore:' )

	localClient:close()

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmLocalClientTest', LrmLocalClientTest )
