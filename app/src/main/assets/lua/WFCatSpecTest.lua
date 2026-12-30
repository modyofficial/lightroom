--[[----------------------------------------------------------------------------

WFCatSpecTest.lua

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

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

    -- WF.oz_client.managed_catalog
local WFCatSpec = require 'WFCatSpec'
local WFCatUser = require 'WFCatUser'
local WFCatUtils = require 'WFCatUtils'


--============================================================================--

local WFCatSpecTest = {}

--------------------------------------------------------------------------------

local kUser1 = string.rep( '1', 32 )
local kCatalogId = string.rep( 'c', 32 )

--------------------------------------------------------------------------------

function WFCatSpecTest.rxTestBasic( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	local spec = WFCatSpec( user1, kCatalogId )

	rxTest:expectEqual( 'app://server-base', spec:serverBaseUrl() )
	rxTest:expectEqual( kCatalogId, spec:catalogId() )
	rxTest:expectEqual( '/v2/', spec:baseHref() )
	rxTest:expectEqual( '/v2/catalogs/' .. kCatalogId, spec:catalogHref() )
	rxTest:expectEqual( kUser1, spec:ozUserId() )
	rxTest:expectEqual( user1, spec:wfOzUser() )
	rxTest:expectEqual( 'string', type( tostring( spec ) ) )
	rxTest:expectEqual( 'app://server-base/v2/catalogs/' .. kCatalogId .. "/updates", spec:catalogUpdatesUrl() )
	rxTest:expectEqual( 'app://server-base/v2/spaces/updates', spec:spaceUploadUrl() )
	
	spec = WFCatSpec( user1, '/v2/catalogs/' .. kCatalogId )
	rxTest:expectEqual( kCatalogId, spec:catalogId() )
	rxTest:expectEqual( '/v2/', spec:baseHref() )
	rxTest:expectEqual( '/v2/catalogs/' .. kCatalogId, spec:catalogHref() )

end

--------------------------------------------------------------------------------

function WFCatSpecTest.rxTestInitValidatesArguments( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )

	rxTest:expectError( function()

		return WFCatSpec( user1, '/' )

	end )

	rxTest:expectError( function()

		return WFCatSpec( user1, 'abcd' )

	end )

	rxTest:expectError( function()

		return WFCatSpec( user1, '/v2/libraries/aaa' )

	end )

--[[
	-- TODO [scouten 2015-07-20]: Write new tests for :get and :put.

	local spec = WFCatSpec( user1, kCatalogId )

	rxTest:expectError( function()

		return spec:get( 'app://fake-url/fake' )
			-- FIXME, once implemented we should add a nightly test that
			-- does an unauthorized hit on /v2/ or something (?)

	end )

	rxTest:expectError( function()

		return spec:put( 'app://fake-url/fake' )
			-- FIXME, once implemented we should add a nightly test that
			-- does an unauthorized hit on /v2/ or something (?)

	end )
]]--

end

--------------------------------------------------------------------------------

function WFCatSpecTest.rxTestLocalCatalogIdSupport( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	local kLocalCatalogId = string.rep( 'a', 32 )
	
	-- Test default behavior: localCatalogId defaults to catalogId when not provided
	local spec = WFCatSpec( user1, kCatalogId )
	rxTest:expectEqual( kCatalogId, spec:catalogId() )
	rxTest:expectEqual( kCatalogId, spec:localCatalogId() )
	
	-- Test explicit localCatalogId: when provided, it should be different from catalogId
	local specWithLocalId = WFCatSpec( user1, kCatalogId, kLocalCatalogId )
	rxTest:expectEqual( kCatalogId, specWithLocalId:catalogId() )
	rxTest:expectEqual( kLocalCatalogId, specWithLocalId:localCatalogId() )
	
	-- Test that both IDs work correctly and are independent
	rxTest:expectNotEqual( specWithLocalId:catalogId(), specWithLocalId:localCatalogId() )

end

--------------------------------------------------------------------------------

function WFCatSpecTest.rxTestLocalCatalogIdValidation( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	
	-- Test invalid local catalog ID format should be rejected
	rxTest:expectError( function()
		return WFCatSpec( user1, kCatalogId, 'invalid-local-id' )
	end )
	
	-- Test too short local catalog ID should be rejected
	rxTest:expectError( function()
		return WFCatSpec( user1, kCatalogId, string.rep( 'a', 16 ) )
	end )
	
	-- Test too long local catalog ID should be rejected
	rxTest:expectError( function()
		return WFCatSpec( user1, kCatalogId, string.rep( 'a', 40 ) )
	end )

end

--------------------------------------------------------------------------------

function WFCatSpecTest.rxTestSetAndGetContent( rxTest )

	local user1 = WFCatUser( 'app://server-base', kUser1, ':memory:' )
	
	-- Create spec with global document ID (can be reset)
	local spec = WFCatSpec( user1, WFCatUtils.kGlobalDocumentId )

	local oldContent = spec:getContent()

	rxTest:expectEqual( oldContent, {
		catalogId = WFCatUtils.kGlobalDocumentId,
		localCatalogId = WFCatUtils.kGlobalDocumentId,
		catalogDoc = nil,
		baseHref = '/v2/',
		catalogHref = '/v2/catalogs/' .. WFCatUtils.kGlobalDocumentId,
		catalogUpdatesHref = '/v2/catalogs/' .. WFCatUtils.kGlobalDocumentId .. '/updates',
		spaceUploadHref = '/v2/spaces/updates'
	} )
	
	-- Create new content with separated IDs

	local kNewCatalogId = string.rep( 'a', 32 )
	local kNewLocalCatalogId = WFCatUtils.kGlobalDocumentId
	
	local anotherContent = {
		catalogId = kNewCatalogId,
		localCatalogId = kNewLocalCatalogId,
		catalogDoc = nil,
		baseHref = '/v2/',
		catalogHref = '/v2/catalogs/' .. kNewCatalogId,
		catalogUpdatesHref = '/v2/catalogs/' .. kNewCatalogId .. '/updates',
		spaceUploadHref = '/v2/spaces/updates'
	}
	
	-- Set the new content
	spec:setContent( anotherContent )
	
	local content = spec:getContent()
	rxTest:expectEqual( content, anotherContent )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatSpecTest', WFCatSpecTest )
