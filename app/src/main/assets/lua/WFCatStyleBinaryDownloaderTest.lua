--[[----------------------------------------------------------------------------

WFCatStyleBinaryDownloaderTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2018 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

------------------------------------------------------------------------------]]
	-- Rx
local Rx = require 'Rx'

	-- WF.core.lua
local KSData = require 'KSData'
local KSIdGenerator = require 'KSIdGenerator'
local KSPathUtils = require 'KSPathUtils'
local WFFileUtls = require 'WFFileUtils'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.oz_client.managed_catalog
local WFCatStyleBinaryDownloader = require 'WFCatStyleBinaryDownloader'
local WFCatSpecMock = require 'WFCatSpecMock'
local WFCatMockCatalog = require 'WFCatMockCatalog'

local WFRxHttpClient = require 'WFRxHttpClient'

--------------------------------------------------------------------------------

local kUserId = '87f526b44f9e41eca6cb5a550f84ceb6'
	-- Helpful bash one-liner. Put a new uuid on the clipboard (mac cmdline):
	-- uuidgen	| perl -p -e 's/-//g;s/[A-Z]/lc($&)/ge;' | pbcopy

local priority = WFRxHttpClient.requestPriorityLow
local cost = WFRxHttpClient.requestCostDefault

--==============================================================================

local WFCatStyleBinaryDownloaderTest = {}

--------------------------------------------------------------------------------

local function makeSuccessfulResponseHeaders( response )

	return {
		status_code = '200',
		[ 'content-length' ] = KSData.length( response ),
	}

end

--------------------------------------------------------------------------------

local function makeUrlResponse( url, responseString, maybeCost )

	local response = KSData.make( responseString )

	return {
		url = url,
		response = response,
		headers = makeSuccessfulResponseHeaders( response ),
		options = {
			requestCost = maybeCost or cost,
			requestPriority = priority,
			followRedirects = true,
			requestHeaders = {
				{
					header = "Prefer",
					value = "download-direct",
				},
			}
		}
	}

end

--------------------------------------------------------------------------------

	-- Like makeUrlResponse but without an options match, so the mock
	-- accepts the request regardless of priority/cost. Used by the
	-- duplicate-request tests which issue the same URL at several
	-- priorities.

local function makeUrlResponseAnyPriority( url, responseString )

	local response = KSData.make( responseString )

	return {
		url = url,
		response = response,
		headers = makeSuccessfulResponseHeaders( response ),
	}

end

--------------------------------------------------------------------------------

local function pack( ... )

	return { ... }

end

--------------------------------------------------------------------------------

local function matchesAssetRequest( assetId )

	return function( responseAssetId )

		return responseAssetId == assetId

	end

end
--------------------------------------------------------------------------------

local function makeResponseStreamForRequest( downloader, assetId )

	return downloader:getResponseStream()
		:where( matchesAssetRequest( assetId ) )
		:take( 1 )
end
--------------------------------------------------------------------------------

local function doOneDownload( downloader, assetId )

	local savedSubscription
	
	return Rx.Observable.create(
		function( observer )

			local responseStream = makeResponseStreamForRequest( downloader, assetId )
			
			savedSubscription = 
					responseStream:subscribe( observer )

			downloader:requestStyleBinary( assetId )
			
			return Rx.Disposable.create( function()

					-- TODO [ashj 2018-03-09]: When the stream is
					-- complete, this will get call. Can we
					-- differentiate?
					
					downloader:cancelStyleBinaryRequest( assetId )
					savedSubscription:dispose()

			end )
		
	end )
end

--------------------------------------------------------------------------------

local function ensureStyleDestinationFolderExistsfor( catalog )

	-- Make sure that the parent folder exists.
	-- Finding it using a dummy path.
	
	local dummyCameraProfilePath = catalog:fileSpec():pathForDCP( "Dummy.dcp" )
	local dummyPresetPath = catalog:fileSpec():pathForStyle( "6f607906eefa4e9fb80da8fde2805c11" )

	WFFileUtls.mkdir( KSPathUtils.parent( dummyCameraProfilePath ))
	WFFileUtls.mkdir( KSPathUtils.parent( dummyPresetPath ))
end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetStyleBinary( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponse( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
		} )
		
	local path = catalog:fileSpec():pathForStyle( assetId )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	local data = KSData.memoryMappedContentsOfFile( path )
	rxTest:expectSingleValue(

		Rx.Observable.just( tostring( data ) ),

		"pseudo-master" )
	
	data:close()
	
end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetStyleBinaryHttpError( rxTest )

	local errorMessage = "Not found"
	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			{
				url = "/v2/catalogs/blah/blah/master",
				fail = {
					errorMessage,
					headers = {
						status_code = '404',
					},
				},
				options = {
					requestCost = cost,
					requestPriority = priority,
					followRedirects = true,
					requestHeaders = {
						{
							header = "Prefer",
							value = "download-direct",
						},
					}
				}
			},
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = '6f607906eefa4e9fb80da8fde2805c11'

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
		} )
	
	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, false, errorMessage } )

end


--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetCameraProfileBinary( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponse( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"
	local fileName = "Dummy profile.dcp" 

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			subtype = "camera_profile",
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
			
			fileName = fileName,
		} )
		
	local path = catalog:fileSpec():pathForDCP( fileName )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	local data = KSData.memoryMappedContentsOfFile( path )
	rxTest:expectSingleValue(

		Rx.Observable.just( tostring( data ) ),

		"pseudo-master" )
	
	data:close()

end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetStyleBinaryDownloadAgain( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponse( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
			makeUrlResponse( "/v2/catalogs/blah/blah/master2", "pseudo-master2" ),
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
		} )
		
	local path = catalog:fileSpec():pathForStyle( assetId )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	local data = KSData.memoryMappedContentsOfFile( path )
	rxTest:expectSingleValue(

		Rx.Observable.just( tostring( data ) ),

		"pseudo-master" )
	
	data:close()
	
	-- Now change the asset master and try downloading again
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master2',
					},
				},
			},
		} )
		
	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	data = KSData.memoryMappedContentsOfFile( path )
	rxTest:expectSingleValue(

		Rx.Observable.just( tostring( data ) ),

		"pseudo-master2" )
	
	data:close()
end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetCameraProfileBinarySameFileName( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponse( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
			makeUrlResponse( "/v2/catalogs/blah/blah/master2", "pseudo-master2" ),
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"
	local fileName = "Dummy profile.dcp" 

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			subtype = "camera_profile",
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
			
			fileName = fileName,
		} )
		
	local path = catalog:fileSpec():pathForDCP( fileName )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	-- Download another camera profile with the same
	-- file name
	local assetId2 = KSIdGenerator.uuidInLowercaseHex()
	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId2,
			subtype = "camera_profile",
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master2',
					},
				},
			},
			
			fileName = fileName,
		} )
	
	local assetId2Path = KSPathUtils.child( KSPathUtils.parent( path ), "Dummy profile-2.dcp" )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId2 )
			:map( pack ),

		{ assetId2, true, assetId2Path } )
	

end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestGetCameraProfileBinaryDownloadAgain( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponse( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
			makeUrlResponse( "/v2/catalogs/blah/blah/master2", "pseudo-master2" ),
		} )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"
	local fileName = "Dummy profile.dcp" 

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			subtype = "camera_profile",
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
			
			fileName = fileName,
		} )
		
	local path = catalog:fileSpec():pathForDCP( fileName )

	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	
	
	-- Download again for the same asset
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master2',
					},
				},
			},
			
			fileName = fileName,
		} )
	
	rxTest:expectSingleValue(

		doOneDownload( downloader, assetId )
			:map( pack ),

		{ assetId, true, path } )
	

end

--------------------------------------------------------------------------------

	-- NMB-32698 regression: the duplicate-request handler in
	-- requestStyleBinary() indexed maybeInFlightRequest as a table
	-- (reading .request.httpPriority and .subscription) even though
	-- the stored value was a bare cancel function. Any second request
	-- for the same docId that carried a non-nil httpPriority would
	-- crash with "attempt to index local 'maybeInFlightRequest' (a
	-- function value)". Both tests below are crasher repros against
	-- the pre-fix code.

function WFCatStyleBinaryDownloaderTest.rxTestDuplicateRequestHigherPriorityDoesNotCrash( rxTest )

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			-- The low-priority request is cancelled before its
			-- HTTP call is dispatched to the mock, so only the
			-- high-priority request reaches the mock.
			makeUrlResponseAnyPriority( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
		},
		nil, true )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
		} )

	local path = catalog:fileSpec():pathForStyle( assetId )

	rxTest:expectSingleValue(

		Rx.Observable.create( function( observer )

				local responseStream = makeResponseStreamForRequest( downloader, assetId )
				local sub = responseStream:subscribe( observer )

				downloader:requestStyleBinary( assetId, WFRxHttpClient.requestPriorityLow )

				-- Before the fix this second call raised
				-- "attempt to index local 'maybeInFlightRequest'
				-- (a function value)".

				downloader:requestStyleBinary( assetId, WFRxHttpClient.requestPriorityHigh )

				return Rx.Disposable.create( function()
					sub:dispose()
				end )

			end )
			:map( pack ),

		{ assetId, true, path } )

end

--------------------------------------------------------------------------------

function WFCatStyleBinaryDownloaderTest.rxTestDuplicateRequestEqualOrLowerPriorityIgnored( rxTest )

	-- When a duplicate request arrives at equal or lower priority,
	-- the in-flight request continues and the new request is
	-- silently dropped. Only one mock response is consumed.

	local catalogSpec = WFCatSpecMock( '98db98bfd554470dab2f862a4b853c40', kUserId, rxTest,

		{
			makeUrlResponseAnyPriority( "/v2/catalogs/blah/blah/master", "pseudo-master" ),
		},
		nil, true )

	local catalog = WFCatMockCatalog.createWFCatalogForTestWithSpec( rxTest, catalogSpec )
	ensureStyleDestinationFolderExistsfor( catalog )

	local downloader = WFCatStyleBinaryDownloader( catalog )
	local assetId = "6f607906eefa4e9fb80da8fde2805c11"

	rxTest:waitFor(

		catalog:docStore():setDocValue {
			_id = assetId,
			_serverProvidedMetadata = {
				links = {
					[ '/rels/master' ] = {
						href = '/v2/catalogs/blah/blah/master',
					},
				},
			},
		} )

	local path = catalog:fileSpec():pathForStyle( assetId )

	rxTest:expectSingleValue(

		Rx.Observable.create( function( observer )

				local responseStream = makeResponseStreamForRequest( downloader, assetId )
				local sub = responseStream:subscribe( observer )

				downloader:requestStyleBinary( assetId, WFRxHttpClient.requestPriorityHigh )

				-- Equal-priority duplicate: pre-fix this crashed
				-- evaluating maybeInFlightRequest.request.httpPriority
				-- against a bare function. Post-fix it's a no-op.

				downloader:requestStyleBinary( assetId, WFRxHttpClient.requestPriorityHigh )

				-- Lower-priority duplicate: also a no-op. If the
				-- duplicate-detection path mistakenly re-issued the
				-- request, the mock would fail with "NO FURTHER
				-- REQUESTS" on the second dispatch.

				downloader:requestStyleBinary( assetId, WFRxHttpClient.requestPriorityLow )

				return Rx.Disposable.create( function()
					sub:dispose()
				end )

			end )
			:map( pack ),

		{ assetId, true, path } )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatStyleBinaryDownloaderTest', WFCatStyleBinaryDownloaderTest )
