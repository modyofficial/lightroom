--[[----------------------------------------------------------------------------

WFCatStaleBinaryRemoverTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2017 Adobe Systems Incorporated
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

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.self_test
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.core.utils
local KSIdGenerator = require 'KSIdGenerator'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatStaleBinaryRemover = require 'WFCatStaleBinaryRemover'
local WFCatFileSpec = require 'WFCatFileSpec'

--============================================================================--

local WFCatStaleBinaryRemoverTest = {}

--------------------------------------------------------------------------------

local mockIdleDownloader = {
	_staleStream = false,
}

function mockIdleDownloader:__init()
	self._staleStream = Rx.Subject()
end

function mockIdleDownloader:clearRecentlyDownloadedStatus( localId, binaryType )
	self._staleStream:onNext( localId, binaryType )
end

function mockIdleDownloader:getStaleStream()
	return self._staleStream
end

local IdleDownloader = Rx.Class 'WFCatIdleDownloader'( mockIdleDownloader )

--------------------------------------------------------------------------------

local function basicDocValue( binaryType, realSha256, localCopySha256, isMarkedForOfflineUse, proxySHA256 )

	local maybeLocalOriginal = binaryType == 'original' and
	{
		master = {
			sha256 = localCopySha256,
			relativePath = 'path/to/original.jpg',
			volumeGuid = 'foo',
			size = 100,
		}
	}

	local maybeLocalProxy = binaryType == 'proxy' and
	{
		[ '2560' ] = {
			sha256 = localCopySha256,
			relativePath = 'path/to/proxy.jpg',
			volumeGuid = 'foo',
			size = 50,
		},
	}

	return {

		type = 'asset',
		subtype = 'image',

		importSource = {
			importTimestamp = "2015-05-26T17:34:23-07:00",
			fileName = "Image.jpg",
			sha256 = realSha256,
			proxySHA256 = proxySHA256,
		},
		
		_localOnly = {
			isMarkedForOfflineUse = not not isMarkedForOfflineUse,
			files = {
				original = maybeLocalOriginal,
				proxy = maybeLocalProxy
			}
		},

		_serverProvidedMetadata = {
			revision_ids = {
				KSIdGenerator.uuidInLowercaseHex()
			},
			links = {
			
				[ '/rels/master' ] = {
					href = 'path/to/original.jpg',
				},
				[ '/rels/proxy_type/2560' ] = {
					href = 'path/to/proxy.jpg',
				}
			}
		}

	}
	
end

--------------------------------------------------------------------------------

local function createAsset( rxTest, wfCatalog, binaryType, isStale, isStaleBecauseOfNoSHA256, isMarkedForOfflineUse )

	local docId = KSIdGenerator.uuidInLowercaseHex()
	
	local realSha256 = KSIdGenerator.uuidInLowercaseHex()
	
	local localCopySha256
	
	if isStale then
		localCopySha256 = KSIdGenerator.uuidInLowercaseHex()
	elseif not isStaleBecauseOfNoSHA256 then
		localCopySha256 = realSha256
	end
	
	local docValue = basicDocValue( binaryType, realSha256, localCopySha256, isMarkedForOfflineUse )
	docValue._id = docId
	
	rxTest:waitFor( wfCatalog:docStore():setDocValue( docValue ) )
	
	local localId
	
	rxTest:expectSingleValue(
		wfCatalog:docStore():docValue( docId )
			:map( function( docValue )
			
				localId = docValue._localId
				return true
				
			end ), true )
			

	return localId

end

--------------------------------------------------------------------------------

local function checkIfRemoved( rxTest, catalog, localId )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( localId )
			:map( function( docValue )
			
				return {
					WFCatFileSpec.getOriginalVolumeGuidFromDocValue( docValue ),
					WFCatFileSpec.getOriginalRelativePathFromDocValue( docValue ),
				}
				
			end ), { nil, nil } )

end

--------------------------------------------------------------------------------

local function checkIfPresent( rxTest, catalog, localId )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( localId )
			:map( function( docValue )
			
				return {
					WFCatFileSpec.getOriginalVolumeGuidFromDocValue( docValue ) and true,
					WFCatFileSpec.getOriginalRelativePathFromDocValue( docValue ) and true,
				}
				
			end ), { true, true } )

end

--------------------------------------------------------------------------------

local function checkIfProxyRemoved( rxTest, catalog, localId )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( localId )
			:map( function( docValue )

				return {
					WFCatFileSpec.getProxyVolumeGuidFromDocValue( docValue ),
					WFCatFileSpec.getProxyRelativePathFromDocValue( docValue ),
				}

			end ), { nil, nil } )

end

--------------------------------------------------------------------------------

local function checkIfProxyPresent( rxTest, catalog, localId )

	rxTest:expectSingleValue(
		catalog:docStore():docValue( localId )
			:map( function( docValue )

				return {
					WFCatFileSpec.getProxyVolumeGuidFromDocValue( docValue ) and true,
					WFCatFileSpec.getProxyRelativePathFromDocValue( docValue ) and true,
				}

			end ), { true, true } )

end

--------------------------------------------------------------------------------

function WFCatStaleBinaryRemoverTest.rxTestBasic( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	local stale = true
	
	-- Create Stale Originals
	
	local localId1 = createAsset( rxTest, wfCatalog, 'original', stale )
	createAsset( rxTest, wfCatalog, 'original' )
	local localId3 = createAsset( rxTest, wfCatalog, 'original', stale )
	
	-- Create Stale Proxies
	
	local localId4 = createAsset( rxTest, wfCatalog, 'proxy', stale )
	createAsset( rxTest, wfCatalog, 'proxy' )
	local localId6 = createAsset( rxTest, wfCatalog, 'proxy', stale )
	
	-- Create the mock downloader
	
	local idleDownloader = IdleDownloader()
	
	local staleObserver = rxTest:observe( idleDownloader:getStaleStream() )
		
	-- Create the Binary Remover
	
	local staleBinaryRemover = WFCatStaleBinaryRemover( wfCatalog, idleDownloader )
	
	staleObserver:expectData( localId1, 'original' )
	staleObserver:expectData( localId3, 'original' )
	staleObserver:expectData( localId4, 'proxy' )
	staleObserver:expectData( localId6, 'proxy' )
	
	-- Make sure the assets were removed.
	
	checkIfRemoved( rxTest, wfCatalog, localId1 )
	checkIfRemoved( rxTest, wfCatalog, localId3 )
	checkIfRemoved( rxTest, wfCatalog, localId4 )
	checkIfRemoved( rxTest, wfCatalog, localId6 )
	
	rxTest:finally( function()
	
		staleBinaryRemover:close()
	
	end )
	
end

--------------------------------------------------------------------------------

function WFCatStaleBinaryRemoverTest.rxTestStaleBecauseOfNoSha256( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	local stale = true
	
	-- Create Stale Originals
	
	local localId1 = createAsset( rxTest, wfCatalog, 'original', stale )

	-- Create Stale Originals Because of No Local SHA256
	
	local localId2 = createAsset( rxTest, wfCatalog, 'original', false, stale )
	local localId3 = createAsset( rxTest, wfCatalog, 'original', false, stale )
	
	-- Create Non Stale Originals w/ No Local SHA256
	
	local isMarkedForOfflineUse = true
	
	local localId4 = createAsset( rxTest, wfCatalog, 'original', false, stale, isMarkedForOfflineUse )
	local localId5 = createAsset( rxTest, wfCatalog, 'original', false, stale, isMarkedForOfflineUse )
	
	local idleDownloader = IdleDownloader()
	
	local staleObserver = rxTest:observe( idleDownloader:getStaleStream() )
		
	-- Create the Binary Remover
	
	local staleBinaryRemover = WFCatStaleBinaryRemover( wfCatalog, idleDownloader )
	
	staleObserver:expectData( localId1, 'original' )
	staleObserver:expectData( localId2, 'original' )
	staleObserver:expectData( localId3, 'original' )
	
	-- Make sure the stale assets were removed.
	
	checkIfRemoved( rxTest, wfCatalog, localId1 )
	checkIfRemoved( rxTest, wfCatalog, localId2 )
	checkIfRemoved( rxTest, wfCatalog, localId3 )
	
	-- Make sure the non-stale assets were not.
	
	checkIfPresent( rxTest, wfCatalog, localId4 )
	checkIfPresent( rxTest, wfCatalog, localId5 )
	
	rxTest:finally( function()
	
		staleBinaryRemover:close()
	
	end )
	
end

--------------------------------------------------------------------------------

function WFCatStaleBinaryRemoverTest.rxTestProxyWithNoLocalSha256NotStale( rxTest )

	rxTest:setTimeLimit( 10 )

	local wfCatalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- NMB-34600: a proxy saved via the 9.4 downloadToFile path has a local
	-- relativePath and volumeGuid but no stored proxy sha256, while importSource
	-- carries a proxySHA256 that differs from the original's sha256. The old
	-- stale check fell back to that proxySHA256, compared it against the
	-- original's sha256, and falsely flagged the proxy as stale, driving an
	-- infinite strip/re-download loop. Such a proxy must NOT be treated as stale.

	local realSha256 = KSIdGenerator.uuidInLowercaseHex()
	local proxySHA256 = KSIdGenerator.uuidInLowercaseHex()

	local noShaDocId = KSIdGenerator.uuidInLowercaseHex()

	local noLocalShaProxy =
			basicDocValue( 'proxy', realSha256, nil, false, proxySHA256 )
	noLocalShaProxy._id = noShaDocId

	rxTest:waitFor( wfCatalog:docStore():setDocValue( noLocalShaProxy ) )

	local noShaLocalId

	rxTest:expectSingleValue(
		wfCatalog:docStore():docValue( noShaDocId )
			:map( function( docValue )

				noShaLocalId = docValue._localId
				return true

			end ), true )

	-- Also create a genuinely stale proxy (stored sha differs from the
	-- original's) to prove the remover is active and still removes real
	-- stale proxies under the no-fallback check.

	local stale = true
	local staleLocalId = createAsset( rxTest, wfCatalog, 'proxy', stale )

	local idleDownloader = IdleDownloader()

	local staleObserver = rxTest:observe( idleDownloader:getStaleStream() )

	local staleBinaryRemover = WFCatStaleBinaryRemover( wfCatalog, idleDownloader )

	-- Only the genuinely stale proxy is reported and removed.

	staleObserver:expectData( staleLocalId, 'proxy' )

	checkIfProxyRemoved( rxTest, wfCatalog, staleLocalId )

	-- The proxy with no local sha256 is left intact.

	checkIfProxyPresent( rxTest, wfCatalog, noShaLocalId )

	rxTest:finally( function()

		staleBinaryRemover:close()

	end )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatStaleBinaryRemoverTest', WFCatStaleBinaryRemoverTest )
