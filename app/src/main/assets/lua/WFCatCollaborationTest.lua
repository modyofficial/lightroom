--[[----------------------------------------------------------------------------

WFCatCollaborationTest.lua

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

----------------------------------------------------------------------------]]--

local Rx = require 'Rx'
local Observable = Rx.Observable

local KSIdGenerator = require 'KSIdGenerator'

local KSTableUtils = require 'KSTableUtils'
local WFArguments_uuid = require 'WFArguments_uuid'
local WFCatAlbums = require 'WFCatAlbums'
local WFCatCollaboration = require 'WFCatCollaboration'
local WFCatMetadataPuller = require 'WFCatMetadataPuller'
local WFCatMetadataPusher = require 'WFCatMetadataPusher'
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFRxTestCase = require 'WFRxTestCase'
local WFRxRunUntilDone = require 'WFRxRunUntilDone'
local WFCatAssetTestUtils = require 'WFCatAssetTestUtils'
local WFCatTestSession = require 'WFCatTestSession'
local WFPlatformInfo = require 'WFPlatformInfo'
local WFCapabilities = require 'WFCapabilities'
local WFCatCollaborationConstants = require 'WFCatCollaborationConstants'


--------------------------------------------------------------------------------

local cachedSpaceId = "bogus"

local kTestDate1 = "2011-11-11T11:11:11.111111Z"
local kTestDate2 = "2012-12-12T12:12:12.121212Z"
local kConstDate = 'kConstDate'

local kDefaultShareIsPrivate = true
local kMaxmiumDate = '9999-12-31T23:59:59Z'

--------------------------------------------------------------------------------

local WFCatCollaborationTest = {}

--------------------------------------------------------------------------------

local function createFakeWFCatalog( rxTest, expectedRequestResponse )

	local optArgs = {}
	
	if WFPlatformInfo.isMobile() then
		optArgs.indexDefinitions = 'LrmCatalogIndexDefinitions.lua'
	end

	return WFCatMockCatalog.createFakeWFCatalog( rxTest, nil, expectedRequestResponse, optArgs )
	
end

--------------------------------------------------------------------------------

-- Helper function to set up default entitlement data for tests
local function setDefaultEntitlementData( rxTest, catalog, options )
	options = options or {}
	local status = options.status or 'active'
	local freeSharingBeginDate = options.freeSharingBeginDate or '2023-03-01T00:00:00Z'
	local expiredDate = options.expiredDate
	
	local ozUser = catalog:ozUser()
	local entitlementData = {
		status = status,
		storage = { used = 0, limit = 2000000000, display_limit = 2000000000, warn = 1800000000 }
	}
	
	if expiredDate then
		entitlementData.expired_date = expiredDate
	end
	
	rxTest:waitFor( ozUser:userInfoCache():setDocValue( {
		_id = ozUser:userId(),
		entitlement = entitlementData,
		config = { free_sharing_begin_date = freeSharingBeginDate }
	} ) )
end

--------------------------------------------------------------------------------

local function expectedRequestResponse( albumId )
	
	return {
		{
			url = "url", -- "/v2/catalogs/<albumId>/albums/<albumId>"
			data = "data",
			options = {
				bypassRateLimiter = true,
				requestHeaders = {
					{
						header = "Content-Type",
						value = "application/json",
					},

				},
				requestMethod = "PUT",
				returnHttpErrorsAsData = true
			},
			dataFilter = function( data ) return "data" end,
			urlFilter = function( url ) return "url" end,
			response = "none",
			headers = {
				status_code = '201',
			},
		},
		{
			url = "url", -- "/v2/catalogs/<albumId>/spaces/<spaceId>"
			data = "data",
			options = {
				bypassRateLimiter = true,
				requestHeaders = {
					{
						header = "Content-Type",
						value = "application/json",
					},
					{
						header = "If-None-Match",
						value = albumId
					}
				},
				requestMethod = "PUT",
				returnHttpErrorsAsData = true
			},
			dataFilter = function( data ) return "data" end,
			urlFilter = function( url ) return "url" end,
			response = "none",
			headers = {
				status_code = '201',
			},
		},
		{
			url = "url", -- "/v2/catalogs/<albumId>/spaces/<spaceId>"
			data = "data",
			options = {
				bypassRateLimiter = true,
				returnHttpErrorsAsData = true
			},
			dataFilter = function( data ) return "data" end,
			urlFilter = function( url ) 
				cachedSpaceId = string.match( url, "spaces/(.+)" )
				return "url" 
			end,
			response = [[while (1) {} {"base":"https://photos-stage.adobe.io/v2/catalogs/0c20896ba35f42c9a3fb478fb82ad09a/","id":"]]..'<spaceId>'..[[",
				"type":"space","subtype":"shared","created":"2018-04-23T17:29:29.524635Z",
				"updated":"2018-04-23T17:29:30.126268Z","country_blocked":false,"createdOnClient":"AdobeNimbus-1.4.developer-OSX",
				"revision_ids":["d7c26c4d7f14139e6a1767f25bbdf3b5","0a236fccbf4ec0eed40fd2ef4e52580f"],"links":{"self":{"href":"spaces/<spaceId>"},
				"/rels/web_space":{"href":"http://bit.ly/2K7ltDy"},"/rels/space":{"href":"/v2/spaces/<spaceId>"},
				"/rels/space_resources":{"href":"/v2/spaces/<spaceId>/resources"}},
				"payload":{"private":]] .. tostring( kDefaultShareIsPrivate ) .. [[,"download":false,"metadata":false,"location":false,"allowInviteRequests":true}}]],
				headers = {
				status_code = '200',
			},

			responseFilter = function( response )
				response = response:gsub( '<spaceId>', cachedSpaceId )
				return response
			end,
			--fail = "Network connection lost",
		}
	}
	
end

--------------------------------------------------------------------------------

local function createAlbum( rxTest, catalog, albumId )
	
	rxTest:expectSingleValue(

			WFCatAlbums.createAlbum( catalog, 'WFCatCollaboration', nil, nil, nil, albumId )
				:map( function( localAlbumId, globalAlbumId )
					if albumId then
						return albumId == globalAlbumId
					else
						albumId = globalAlbumId
						return true
					end
				end )
				:takeLast( 1 )
			, true
		)
		
	return albumId
	
end

--------------------------------------------------------------------------------

--local function shareAlbum( rxTest, catalog, albumId )
--
--	-- share it
--	local spaceId
--	rxTest:expectSingleValue( WFCatCollaboration.shareAlbum( catalog, albumId ):tap( function( result) spaceId = result.id end ), ':ignore:' )
--
--	local sharedAlbums = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog ) )
--
--	-- check the get shares API to see if it's shared
--	sharedAlbums:expectDataWithinTime( 3, { { albumId = albumId, isPrivate = false, spaceId = spaceId } } )
--
--	return sharedAlbums, spaceId
--end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestShareAlbum( rxTest )
	
	rxTest:setTimeLimit( 5 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Set up default entitlement data
	setDefaultEntitlementData( rxTest, catalog )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestUnshareAlbum( rxTest )
	
	rxTest:setTimeLimit( 10 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Set up default entitlement data
	setDefaultEntitlementData( rxTest, catalog )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
		-- unshare it
	rxTest:waitFor( WFCatCollaboration.unshareAlbum( catalog, albumId ) )

	-- Wait deterministically for the space document to be updated with correct values
	local spaceDocObs = rxTest:observe( catalog:docStore():ongoingDocValue( spaceId ):map( function( doc ) return doc.private, doc.allowInviteRequests end ) )
	spaceDocObs:expectDataWithinTime( 3, true, false )

	-- Now verify through the getAllSharedAlbums API with updated values
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, true, false, false, ':ignore:' )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestDeleteAlbumShare( rxTest )
	
	rxTest:setTimeLimit( 5 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Set up default entitlement data
	setDefaultEntitlementData( rxTest, catalog )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )
	
	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	-- delete the album share
	rxTest:expectOnlyCompleted( WFCatCollaboration.deleteSharedAlbum( catalog, albumId ) )

	-- there should be no shares
	local sharedAlbumsAfterDelete = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog ) )
	sharedAlbumsAfterDelete:expectDataWithinTime( 3, { } )
	sharedAlbumsAfterDelete:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestDeleteAlbum( rxTest )

	-- when an album is deleted, it's share should be fully cleaned up too
	rxTest:setTimeLimit( 5 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Set up default entitlement data
	setDefaultEntitlementData( rxTest, catalog )
	
	local autoDeleter = require 'WFCatSyncAutoDeleter'( catalog, { delay = 0.1 } )
	assert( autoDeleter, "failed to instantiate autoDeleter" )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )
	
	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	local sharedAlbumsAfterDelete = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog ) )
	
	-- delete the album
	rxTest:waitFor( catalog:docStore():deleteDoc( albumId ) )
	
	local albumTable = rxTest:observe( catalog:indexStore():query { sql = [[ SELECT * FROM albums ]] } )
	
	albumTable:expectDataWithinTime( 3, { } )
	
	albumTable:dispose()
	
	-- check for shares
	sharedAlbumsAfterDelete:expectDataWithinTime( 3, { } )
	
	sharedAlbumsAfterDelete:dispose()
	
	-- since the high level shares API is unlikely to return any shares once the album is gone, make sure the
	-- space info really is cleared from the spaces tables
	local spaceTable = rxTest:observe( catalog:indexStore():query { sql = [[ SELECT * FROM space WHERE isDeleted == 0]] } )
	
	spaceTable:expectDataWithinTime( 3, { } )
	
	spaceTable:dispose()
	
	local spaceAlbumTable = rxTest:observe( catalog:indexStore():query { sql = [[ SELECT * FROM space_album ]] } )
	
	spaceAlbumTable:expectDataWithinTime( 3, { } )
	
	spaceAlbumTable:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestSharedAlbumUrl( rxTest )

	rxTest:setTimeLimit( 5 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )
	
	local sharedAlbumUrl = rxTest:observe( WFCatCollaboration.sharedAlbumUrl( catalog, albumId ) )
	
	-- shouldn't have a share url 
	sharedAlbumUrl:expectDataWithinTime( 3, nil ) 
	
	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	local sharedAlbumsWithUrl = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog ) )
	
	-- fake add a url for the space
	rxTest:waitFor( catalog:docStore():applyOverlay( 
			{ 
				_id = spaceId, 
				_serverProvidedMetadata = {
					links = {
						['/rels/web_space'] = {
							href = 'someurl'
						}
					}
				}
			} ) )
	
	sharedAlbumUrl:expectDataWithinTime( 3, 'someurl' )
		
	sharedAlbumUrl:dispose()
	sharedAlbumsWithUrl:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestSharedAlbumAttributes( rxTest )

	rxTest:setTimeLimit( 5 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	-- create album
	createAlbum( rxTest, catalog, albumId )

	local attributes = {

		download = true,
		metadata = true,
		location = true,
		pickedOnly = true,
		ratingAtLeast = 2,	
		hide_url = true,
		allow_anyone_can_upload = false,
		
		author = "Edvard Munch",
		title = "The Scream",
		description = "Anyone can look at The Scream and feel something",
		showTitle = true,
		showAuthor = true,
		showCaptions = true,
		showCover = true,
		themeId = "Single",
		styleId = "Light",
	}

	local setSharedAlbumAttributes = rxTest:observe( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, attributes ) )
	local getSharedAlbumAttributes = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId ) )

	-- should fail if there is no share on the album
	setSharedAlbumAttributes:expectError( "album is not shared" )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	-- check the get shares API to see if it's shared
	-- Check shared album state  
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )

	-- test the working api
	local expected = {
		comments_disabled = false,
		download = true,
		favorites_disabled = false,
		metadata = true,
		location = true,
		private = kDefaultShareIsPrivate,
		presentationFilters = true,
		id = spaceId,
		url = "http://bit.ly/2K7ltDy",
		pickedOnly = true,
		ratingAtLeast = 2,
		allowInviteRequests = true,
		hide_url = true,
		allow_anyone_can_upload = false,
		
		author = "Edvard Munch",
		title = "The Scream",
		description = "Anyone can look at The Scream and feel something",
		showTitle = true,
		showAuthor = true,
		showCaptions = true,
		showCover = true,
		themeId = "Single",
		styleId = "Light",
		
		invitationSharingDisallowed = false,
		invitationSharingAllowDomains = false,
		publicSharingDisallowed = true,
		requestAccessSharingDisallowed = false,
		anyoneCanUploadDisallowed = false,
		
		feedbackDisallowed = false,
		communityPostingDisallowed = false
	}

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, attributes ):call( WFRxRunUntilDone )
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )
	
	-- Make small change to ensure that other untouched changes are not reset to their default values
	expected.download = false
	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, { download = false } ):call( WFRxRunUntilDone )
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )


	-- attributes also returns a url if one exists, so test that too
	local url = 'someurl'
	rxTest:waitFor( catalog:docStore():applyOverlay(
			{
				_id = spaceId,
				_serverProvidedMetadata = {
					links = {
						['/rels/web_space'] = {
							href = url
						}
					}
				}
			} ), ':ignore:' )

	expected.url = url  -- add to the data we expect
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )
	
	setSharedAlbumAttributes:dispose()
	getSharedAlbumAttributes:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestSharedAlbumAttributes_allow_anyone_can_upload( rxTest )

	rxTest:setTimeLimit( 5 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	-- create album
	createAlbum( rxTest, catalog, albumId )

	local attributes = {

		download = true,
		metadata = true,
		location = true,
		pickedOnly = true,
		ratingAtLeast = 2,	
		hide_url = true,
		allow_anyone_can_upload = true,
		
		author = "Edvard Munch",
		title = "The Scream",
		description = "Anyone can look at The Scream and feel something",
		showTitle = true,
		showAuthor = true,
		showCaptions = true,
		showCover = true,
		themeId = "Single",
		styleId = "Light",
	}

	local setSharedAlbumAttributes = rxTest:observe( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, attributes ) )
	local getSharedAlbumAttributes = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId ) )

	-- should fail if there is no share on the album
	setSharedAlbumAttributes:expectError( "album is not shared" )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	-- check the get shares API to see if it's shared
	-- Check shared album state  
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )

	-- test the working api
	local expected = {
		comments_disabled = false,
		download = true,
		favorites_disabled = false,
		metadata = true,
		location = true,
		private = kDefaultShareIsPrivate,
		presentationFilters = true,
		id = spaceId,
		url = "http://bit.ly/2K7ltDy",
		pickedOnly = true,
		ratingAtLeast = 2,
		allowInviteRequests = true,
		hide_url = true,
		open_upload_until = kMaxmiumDate,
		allow_anyone_can_upload = true,
		
		author = "Edvard Munch",
		title = "The Scream",
		description = "Anyone can look at The Scream and feel something",
		showTitle = true,
		showAuthor = true,
		showCaptions = true,
		showCover = true,
		themeId = "Single",
		styleId = "Light",
		
		invitationSharingDisallowed = false,
		invitationSharingAllowDomains = false,
		publicSharingDisallowed = true,
		requestAccessSharingDisallowed = false,
		anyoneCanUploadDisallowed = false,
		
		feedbackDisallowed = false,
		communityPostingDisallowed = false
	}

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, attributes ):call( WFRxRunUntilDone )
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )
	
	-- Make small change to ensure that other untouched changes are not reset to their default values
	expected.download = false
	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, { download = false } ):call( WFRxRunUntilDone )
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )

	-- Set allow_anyone_can_upload to false and confirm that removes open_upload_until
	expected.open_upload_until = nil
	expected.allow_anyone_can_upload = false
	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, { allow_anyone_can_upload = false } ):call( WFRxRunUntilDone )
	getSharedAlbumAttributes:expectDataWithinTime( 3, expected )

	-- attributes also returns a url if one exists, so test that too
	local url = 'someurl'
	rxTest:waitFor( catalog:docStore():applyOverlay(
			{
				_id = spaceId,
				_serverProvidedMetadata = {
					links = {
						['/rels/web_space'] = {
							href = url
						}
					}
				}
			} ) )

	expected.url = url  -- add to the data we expect
	getSharedAlbumAttributes:expectDataWithinTime( 3,  expected  )
	
	setSharedAlbumAttributes:dispose()
	getSharedAlbumAttributes:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestCanInviteEmailAddress( rxTest )

	rxTest:setTimeLimit( 5 )
	
	local sharingPolicies = {
		invitationSharingDisallowed = false,
		invitationSharingAllowDomains = false,
		publicSharingDisallowed = false,
		requestAccessSharingDisallowed = false,
		anyoneCanUploadDisallowed = false,
		feedbackDisallowed = false,
		communityPostingDisallowed = false
	}
	
	rxTest:expectEqual( true, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobetest.com' ) )
	
	-- invitation sharing disallowed
	sharingPolicies.invitationSharingDisallowed = true
	
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobetest.com' ) )
	
	-- allowDomains with empty domain list
	sharingPolicies.invitationSharingDisallowed = false
	sharingPolicies.invitationSharingAllowDomains = true
	sharingPolicies.allowDomains = {}
	
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobetest.com' ) )
	
	-- allowDomains with domain list
	sharingPolicies.allowDomains = {
		'adobetest.com',
    	'gmail.com'
	}
	
	rxTest:expectEqual( true, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobetest.com' ) )
	rxTest:expectEqual( true, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@gmail.com' ) )
	rxTest:expectEqual( true, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'ABC@ADOBETEST.COM' ) )
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobe.com' ) )
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@adobetest' ) )
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@' ) )
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc' ) )
	
	rxTest:expectEqual( true, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@foo.bar.adobetest.com' ) )
	rxTest:expectEqual( false, WFCatCollaboration.DEBUG_canInviteEmailAddress( sharingPolicies, 'abc@foo.bar.google.com' ) )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestInviteByEmail( rxTest )
	
	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	local email = "tester.lightroom@gmail.com"
	
	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- Try to invite when space doesn't exist. Should not corrupt
 	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, email ) )
	
	local observeInvite = rxTest:observe( catalog:indexStore():query {
		sql = "SELECT spaceId, subtype, email, status, role FROM space_invite"
	} )
	
	observeInvite:expectDataWithinTime( 5, {} )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	-- invite again
	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, email ) )
	
	observeInvite:expectDataWithinTime( 5, {{ spaceId, 'single_use', email, 'open', 'viewer' }} )
	
end

--------------------------------------------------------------------------------

local function createFeedbackUser( i )
	return {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'feedbackuser',
		
		_serverProvidedMetadata = {
			full_name = string.format( 'Full Name %s', tostring( i ) ),
			email = string.format( 'person_%s@gmail.com', tostring( i ) ),
		},
	}
end

--------------------------------------------------------------------------------

local function createRequestDocument( spaceId, feedbackuserId, approvedUserId )
	return {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'spaceinvite',
		subtype = 'request',
		
		userCreated = kTestDate1,
		userUpdated = kTestDate2,
		space = {
			id = spaceId,
		},
		user = {
			id = feedbackuserId,
		},
		space_user = approvedUserId and {
			id = approvedUserId,
		},
			
		status = approvedUserId and "approved" or "open",
		role = "viewer",
	}
end

--------------------------------------------------------------------------------

local function createSpaceUserDocument( spaceId, feedbackuserId, optRole )

	return {
		_id = KSIdGenerator.uuidInLowercaseHex(),
		type = 'space_user',

		space = {
			id = spaceId,
		},
		user = {
			id = feedbackuserId,
		},
		
		_serverProvidedMetadata = {
			created = kTestDate1,
			updated = kTestDate2
		},

		status = "accepted",
		role = optRole or "viewer",
	}
	
end

--------------------------------------------------------------------------------

local function isUUID( value )
	return WFArguments_uuid.isUuid( value )
end

--------------------------------------------------------------------------------

local function sortByEmail( a, b )
	return a.email < b.email 
end

--------------------------------------------------------------------------------

local function sanitizeResult( observable, emailToIdMap )
	return observable
		:map( function( result )
		
			for _, data in ipairs( result ) do
				emailToIdMap[ data.email ] = data.id
				if type( data.id ) == 'number' then data.id = "valid_id" end
				if isUUID( data.userId ) then data.userId = "valid_userId" end
				
				if data.created and data.created ~= kTestDate1 then
					data.created = kConstDate
				end

				if data.updated and data.updated ~= kTestDate2 then
					data.updated = kConstDate
				end
			end
			
			return result
		
		end )
end

--------------------------------------------------------------------------------

local function sanitizeAndSortResult( observable, emailToIdMap )
	return sanitizeResult( observable, emailToIdMap )
		:map( function( result )
			table.sort( result, sortByEmail )
			return result
		end )
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestCollaboratorsBasic( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()
	
	-- Set up default entitlement data
	setDefaultEntitlementData( rxTest, catalog )
	
	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- Check initial shared album state
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	-- Update album attributes
	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, { allowInviteRequests = false, hide_url = true, } ):call( WFRxRunUntilDone )

	-- Check updated shared album state
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, false, true, ':ignore:' )
	
	-- Add some collaborators
	
	-- 1. Send e-mails
	rxTest:waitFor(
		Observable.combineLatest(
			WFCatCollaboration.inviteByEmail( catalog, albumId, "friend@gmail.com" ),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "brother@gmail.com", 'contributor' ),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "sister@gmail.com"),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "mother@gmail.com", 'editor' )
		)
	)
	
	-- 2. Add some users
	
	local feedbackUsers = {
		createFeedbackUser( 1 ),
		createFeedbackUser( 2 ),
		createFeedbackUser( 3 ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( feedbackUsers ) )
		
	-- 3. Simulate already added members
	local spaceUsers = {
		createSpaceUserDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 2 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 3 ]._id ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( spaceUsers ) )
	
	-- 4. Simulate incoming requests
	local requests = {
		createRequestDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 2 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 2 ]._id, spaceUsers[ 1 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 3 ]._id ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( requests ) )
		
	-- Check all the getters
	local invitationIds, requestIds, collaboratorIds = {}, {}, {}
	
	local getInvitations = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getInvitations( catalog, albumId ), invitationIds ) )
	local getPendingRequests = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getPendingRequests( catalog, albumId ), requestIds ) )
	local getCollaborators = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getCollaborators( catalog, albumId ), collaboratorIds ) )

	getInvitations:expectDataWithinTime( 3, table.sort( {
		{
			created = kConstDate,
			updated = kConstDate,
			email = "friend@gmail.com",
			id = "valid_id",
			role = "viewer",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "brother@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "sister@gmail.com",
			id = "valid_id",
			role = "viewer",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "mother@gmail.com",
			id = "valid_id",
			role = "editor",
			status = "open",
		},
	}, sortByEmail ) )

	getPendingRequests:expectDataWithinTime( 3, table.sort( {
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = false,
			role = "viewer",
			status = "approved",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 3 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 3 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
	}, sortByEmail ) )

	getCollaborators:expectDataWithinTime( 3, table.sort( {
		{
			contributionCount = 0,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 3 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 3 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
	}, sortByEmail ) )
	
	-- Make some updates
	local updates = {
		{ id = invitationIds[ "friend@gmail.com" ], role = 'contributor' },
		{ id = requestIds[ feedbackUsers[ 1 ]._serverProvidedMetadata.email ], role = 'contributor' },
		{ id = collaboratorIds[ feedbackUsers[ 1 ]._serverProvidedMetadata.email ], role = 'editor' },
		{ id = requestIds[ feedbackUsers[ 2 ]._serverProvidedMetadata.email ], status = 'rejected' },
		{ id = collaboratorIds[ feedbackUsers[ 2 ]._serverProvidedMetadata.email ], status = 'removed' },
		{ id = invitationIds[ 3 ], delete = true },
		{ id = requestIds[ feedbackUsers[ 3 ]._serverProvidedMetadata.email ], delete = true },
		{ id = collaboratorIds[ feedbackUsers[ 3 ]._serverProvidedMetadata.email ], delete = true },
	}
	
	WFCatCollaboration.updateCollaborators( catalog, updates ):call( WFRxRunUntilDone )
	
	-- Check that the updates have been reflected
	getInvitations:expectDataWithinTime( 3, table.sort( {
		{
			created = kConstDate,
			updated = kConstDate,
			email = "friend@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "brother@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "mother@gmail.com",
			id = "valid_id",
			role = "editor",
			status = "open",
		},
	}, sortByEmail ) )

	getPendingRequests:expectDataWithinTime( 3, table.sort( {
		{
			created = kTestDate1,
			updated = kConstDate,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "contributor",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kConstDate,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "rejected",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = false,
			role = "viewer",
			status = "approved",
			userId = "valid_userId",
		},
	}, sortByEmail ) )

	getCollaborators:expectDataWithinTime( 3, table.sort( {
		{
			contributionCount = 0,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			role = "editor",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kConstDate,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "removed",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kConstDate,
		},
	}, sortByEmail ) )
	
	-- Unshare the album
	WFCatCollaboration.unshareAlbum( catalog, albumId ):call( WFRxRunUntilDone )
	
	-- Check that all the collaborators have been removed
	getInvitations:expectDataWithinTime( 3, {} )
	getPendingRequests:expectDataWithinTime( 3, {} )
	getCollaborators:expectDataWithinTime( 3, {} )
	
	getInvitations:dispose()
	getPendingRequests:dispose()
	getCollaborators:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestHideObserverFromInviteeList( rxTest )

	rxTest:setTimeLimit( 10 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()

	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- Check initial shared album state
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, { allowInviteRequests = false, hide_url = true, } ) )

	-- Check updated shared album state
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, false, true, ':ignore:' )
	
	-- Add some collaborators
	
	-- 1. Send e-mails
	rxTest:waitFor(
		Observable.combineLatest(
			WFCatCollaboration.inviteByEmail( catalog, albumId, "friend@gmail.com" ),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "brother@gmail.com", 'contributor' ),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "sister@gmail.com"),
			WFCatCollaboration.inviteByEmail( catalog, albumId, "mother@gmail.com", 'editor' )
		)
	)
	
	-- 2. Add some users
	
	local feedbackUsers = {
		createFeedbackUser( 1 ),
		createFeedbackUser( 2 ),
		createFeedbackUser( 3 ),
		createFeedbackUser( 4 ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( feedbackUsers ) )
		
	-- 3. Simulate already added members
	local spaceUsers = {
		createSpaceUserDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 2 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 3 ]._id ),
		-- create observer role
		createSpaceUserDocument( spaceId, feedbackUsers[ 4 ]._id, "observer" ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( spaceUsers ) )
	
	-- 4. Simulate incoming requests
	local requests = {
		createRequestDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 2 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 2 ]._id, spaceUsers[ 1 ]._id ),
		createRequestDocument( spaceId, feedbackUsers[ 3 ]._id ),
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( requests ) )
		
	-- Check all the getters
	local invitationIds, requestIds, collaboratorIds = {}, {}, {}
	
	local getInvitations = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getInvitations( catalog, albumId ), invitationIds ) )
	local getPendingRequests = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getPendingRequests( catalog, albumId ), requestIds ) )
	local getCollaborators = rxTest:observe( sanitizeAndSortResult( WFCatCollaboration.getCollaborators( catalog, albumId ), collaboratorIds ) )

	getInvitations:expectDataWithinTime( 3, table.sort( {
		{
			created = kConstDate,
			updated = kConstDate,
			email = "friend@gmail.com",
			id = "valid_id",
			role = "viewer",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "brother@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "sister@gmail.com",
			id = "valid_id",
			role = "viewer",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "mother@gmail.com",
			id = "valid_id",
			role = "editor",
			status = "open",
		},
	}, sortByEmail ) )

	getPendingRequests:expectDataWithinTime( 3, table.sort( {
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = false,
			role = "viewer",
			status = "approved",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 3 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 3 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "open",
			userId = "valid_userId",
		},
	}, sortByEmail ) )

	getCollaborators:expectDataWithinTime( 3, table.sort( {
		{
			contributionCount = 0,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 3 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 3 ]._serverProvidedMetadata.full_name,
			id = 'valid_id',
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kTestDate2,
		},
	}, sortByEmail ) )
	
	-- Make some updates
	local updates = {
		{ id = invitationIds[ "friend@gmail.com" ], role = 'contributor' },
		{ id = requestIds[ feedbackUsers[ 1 ]._serverProvidedMetadata.email ], role = 'contributor' },
		{ id = collaboratorIds[ feedbackUsers[ 1 ]._serverProvidedMetadata.email ], role = 'editor' },
		{ id = requestIds[ feedbackUsers[ 2 ]._serverProvidedMetadata.email ], status = 'rejected' },
		{ id = collaboratorIds[ feedbackUsers[ 2 ]._serverProvidedMetadata.email ], status = 'removed' },
		{ id = invitationIds[ 3 ], delete = true },
		{ id = requestIds[ feedbackUsers[ 3 ]._serverProvidedMetadata.email ], delete = true },
		{ id = collaboratorIds[ feedbackUsers[ 3 ]._serverProvidedMetadata.email ], delete = true },
	}
	
	WFCatCollaboration.updateCollaborators( catalog, updates ):call( WFRxRunUntilDone )
	-- Check that the updates have been reflected
	getInvitations:expectDataWithinTime( 3, table.sort( {
		{
			created = kConstDate,
			updated = kConstDate,
			email = "friend@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "brother@gmail.com",
			id = "valid_id",
			role = "contributor",
			status = "open",
		},
		{
			created = kConstDate,
			updated = kConstDate,
			email = "mother@gmail.com",
			id = "valid_id",
			role = "editor",
			status = "open",
		},
	}, sortByEmail ) )

	getPendingRequests:expectDataWithinTime( 3, table.sort( {
		{
			created = kTestDate1,
			updated = kConstDate,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "contributor",
			status = "open",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kConstDate,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = true,
			role = "viewer",
			status = "rejected",
			userId = "valid_userId",
		},
		{
			created = kTestDate1,
			updated = kTestDate2,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			pendingApproval = false,
			role = "viewer",
			status = "approved",
			userId = "valid_userId",
		},
	}, sortByEmail ) )

	getCollaborators:expectDataWithinTime( 3, table.sort( {
		{
			contributionCount = 0,
			email = feedbackUsers[ 1 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			role = "editor",
			isSpaceOwner = false,
			isYou = false,
			status = "accepted",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kConstDate,
		},
		{
			contributionCount = 0,
			email = feedbackUsers[ 2 ]._serverProvidedMetadata.email,
			fullName = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			id = "valid_id",
			role = "viewer",
			isSpaceOwner = false,
			isYou = false,
			status = "removed",
			userId = "valid_userId",
			created = kTestDate1,
			updated = kConstDate,
		},
	}, sortByEmail ) )
	
	-- Unshare the album
	rxTest:waitFor( WFCatCollaboration.unshareAlbum( catalog, albumId ) )
	
	-- Check that all the collaborators have been removed
	getInvitations:expectDataWithinTime( 3, {} )
	getPendingRequests:expectDataWithinTime( 3, {} )
	getCollaborators:expectDataWithinTime( 3, {} )
	
	getInvitations:dispose()
	getPendingRequests:dispose()
	getCollaborators:dispose()

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestAlbumsSharedStatus( rxTest )

	rxTest:setTimeLimit( 30 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()
	
	-- Set up entitlement data using userInfoCache
	setDefaultEntitlementData( rxTest, catalog )
	
	local sharedAlbums = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog ) )
	
	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	
	rxTest:waitFor( docStore:setDocValue( feedbackUser ) )

	
	-- create album
	createAlbum( rxTest, catalog, albumId )

	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
	} } )
	
	-- Hide the URL
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		hide_url = true,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Make the album public
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		private = false,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = false,
		isInactive = false,
	} } )

	
	-- Make the album private
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		private = true,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Turn on invite requests
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		allowInviteRequests = true,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Turning on invite requests is useful only if the url is visible
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		hide_url = false,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
	} } )

	
	-- Make it private again & turn off access requests
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		private = true,
		allowInviteRequests = false,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Send an e-mail
	local invitationId
	local invitations = rxTest:observe( 
		WFCatCollaboration.getInvitations( catalog, albumId )
			:map( function( info )
				if info and info[ 1 ] and info[ 1 ].id then
					invitationId = info[ 1 ].id
					return true
				end
				
				return false
			end ) )
		
	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, "friend@gmail.com" ) )
	
	invitations:expectDataWithinTime( 3, true )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
	} } )
	
	-- Revoke the e-mail
	rxTest:waitFor( WFCatCollaboration.updateCollaborators( catalog, { {
		id = invitationId,
		delete = true,
	} } ) )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )
	
	
	-- New access request
	local requestId
	local requests = rxTest:observe( 
		WFCatCollaboration.getPendingRequests( catalog, albumId )
			:map( function( info )
				if info and info[ 1 ] and info[ 1 ].id then
					requestId = info[ 1 ].id
					return true
				end
				
				return false
			end ) )
		
	local requestDoc = createRequestDocument( spaceId, feedbackUser._id )
	
	rxTest:waitFor( docStore:setDocValue( requestDoc ) )
	
	requests:expectDataWithinTime( 3, true )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
	} } )

	
	-- Deny the access request
	rxTest:waitFor( WFCatCollaboration.updateCollaborators( catalog, { {
		id = requestId,
		status = 'rejected',
	} } ) )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Simulate an approved user
	local userId
	local collaborators = rxTest:observe( 
		WFCatCollaboration.getCollaborators( catalog, albumId )
			:map( function( info )
				if info and info[ 1 ] and info[ 1 ].id then
					userId = info[ 1 ].id
					return true
				end
				
				return false
			end ) )
		
	local spaceUserDoc = createSpaceUserDocument( spaceId, feedbackUser._id )
	
	rxTest:waitFor( docStore:setDocValue( spaceUserDoc ) )
	
	collaborators:expectDataWithinTime( 3, true )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
		nCollaborators = 1,
	} } )
	
	local feedbackUser2 = createFeedbackUser( 2 )
	local observerUserDoc = createSpaceUserDocument( spaceId, feedbackUser2._id, true )
	
	rxTest:waitFor( docStore:setDocValue( observerUserDoc ) )
	
	collaborators:expectDataWithinTime( 3, true )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = true,
		isInactive = false,
		nCollaborators = 1,
	} } )
	
	-- Remove the approved user
	rxTest:waitFor( WFCatCollaboration.updateCollaborators( catalog, { {
		id = userId,
		status = 'removed',
	} } ) )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )

	
	-- Make it public again
	rxTest:waitFor( WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId, {
		private = false,
		allowInviteRequests = false,
	} ) )

	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = true,
		isPrivate = false,
		isInactive = false,
	} } )

	
	-- Unshare the album
	rxTest:waitFor( WFCatCollaboration.unshareAlbum( catalog, albumId ) )
	
	sharedAlbums:expectDataWithinTime( 3, { [ albumId ] = {
		isShared = false,
	} } )
	
	collaborators:dispose()
	invitations:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestShareAlbum_testNightly( rxTest )
	
	rxTest:setTimeLimit( 60 )

	local catalogTestSession = WFCatTestSession( rxTest )


	local catalog = rxTest:getFirstValue(
		catalogTestSession:catalog() )

	local continuousTaskDelays = {
		progressiveBackoff = false,
		noWorkDelay = 1,
		maxNoWorkDelay = 1,
		errorDelay = 1,
		maxDelay = 1,
	}

	local options = {
		continuousTaskDelays = continuousTaskDelays,
		isCatalogPuller = true
	}

	local puller = WFCatMetadataPuller( catalog, "Test Puller", options )
	local pusher = WFCatMetadataPusher( catalog, options )
	
	rxTest:addCloseTarget( puller )
	rxTest:addCloseTarget( pusher )
	
	puller:getUpdatesContinuously()
	pusher:sendUpdatesContinuously()
	
	-- create album
	local albumId = createAlbum( rxTest, catalog )
	
	-- wait until album is on Oz
	local albumIsOnOz = rxTest:observe( 
							catalog:docStore():ongoingDocValue( albumId )
								:map( function( docValue )
									return docValue._serverProvidedMetadata ~= nil and 'albumIsOnOz' or 'albumIsNotOnOz'
								end ) )
								
	albumIsOnOz:expectDataWithinTime( 15, 'albumIsOnOz' )
	
	albumIsOnOz:dispose()
	
	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- check the get shares API to see if it's shared
	-- Check shared album state  
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	local hasSharedAlbumUrl = rxTest:observe( WFCatCollaboration.sharedAlbumUrl( catalog, albumId )
											:map( function( maybeUrl)
												if maybeUrl then 
													return not not string.match( maybeUrl, '^https://adobe.ly(.*)$' )
												end
												return false
											end ) )
											
	hasSharedAlbumUrl:expectDataWithinTime( 40, true )
	hasSharedAlbumUrl:dispose()
	
	puller:stopContinuousUpdates()
	pusher:stopContinuousUpdates()

end 

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestShareUnsyncedAlbum_testNightly( rxTest )

	rxTest:setTimeLimit( 60 )

	local catalogTestSession = WFCatTestSession( rxTest )

	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local continuousTaskDelays = {
		progressiveBackoff = false,
		noWorkDelay = 1,
		maxNoWorkDelay = 1,
		errorDelay = 1,
		maxDelay = 1,
	}

	local options = {
		continuousTaskDelays = continuousTaskDelays,
		isCatalogPuller = true
	}

	local puller = WFCatMetadataPuller( catalog, "Test Puller", options )
	rxTest:addCloseTarget( puller )

	puller:getUpdatesContinuously()

	-- create album

	local albumId = createAlbum( rxTest, catalog )

	-- Verify album is NOT yet on Oz

	local albumIsNotOnOz = rxTest:observe(
		catalog:docStore():ongoingDocValue( albumId )
			:map( function( docValue )
				return docValue._serverProvidedMetadata ~= nil and 'albumIsOnOz' or 'albumIsNotOnOz'
			end ) )

	albumIsNotOnOz:expectDataWithinTime( 3, 'albumIsNotOnOz' )

	-- share the album (this should trigger ensureAlbumOnOz via REST API)

	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId ) )

	-- Verify album is now on Oz (should have been pushed via REST in ensureAlbumOnOz)

	local albumIsOnOz = rxTest:observe(
		catalog:docStore():ongoingDocValue( albumId )
			:map( function( docValue )
				return docValue._serverProvidedMetadata ~= nil and 'albumIsOnOz' or 'albumIsNotOnOz'
			end ) )

	albumIsOnOz:expectDataWithinTime( 15, 'albumIsOnOz' )

	albumIsOnOz:dispose()

	-- Verify we got the shared album URL

	local hasSharedAlbumUrl = rxTest:observe(
		WFCatCollaboration.sharedAlbumUrl( catalog, albumId )
			:map( function( maybeUrl)
				if maybeUrl then
					return not not string.match( maybeUrl, '^https://adobe.ly(.*)$' )
				end
				return false
			end ) )

	hasSharedAlbumUrl:expectDataWithinTime( 40, true )
	hasSharedAlbumUrl:dispose()

	puller:stopContinuousUpdates()

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestShareAlbumWithPreconditionFailedError_testNightly( rxTest )
	
	rxTest:setTimeLimit( 80 )

	local catalogTestSession = WFCatTestSession( rxTest )


	local catalog = rxTest:getFirstValue(
		catalogTestSession:catalog() )

	local continuousTaskDelays = {
		progressiveBackoff = false,
		noWorkDelay = 1,
		maxNoWorkDelay = 1,
		errorDelay = 1,
		maxDelay = 1,
	}

	local options = {
		continuousTaskDelays = continuousTaskDelays,
		isCatalogPuller = true
	}

	local puller = WFCatMetadataPuller( catalog, "Test Puller", options )
	local pusher = WFCatMetadataPusher( catalog, options )
	
	rxTest:addCloseTarget( puller )
	rxTest:addCloseTarget( pusher )
	
	puller:getUpdatesContinuously()
	pusher:sendUpdatesContinuously()
	
	-- create album
	local albumId = createAlbum( rxTest, catalog )
	
	-- wait until album is on Oz
	local albumIsOnOz = rxTest:observe( 
							catalog:docStore():ongoingDocValue( albumId )
								:map( function( docValue )
									return docValue._serverProvidedMetadata ~= nil and 'albumIsOnOz' or 'albumIsNotOnOz'
								end ) )
								
	albumIsOnOz:expectDataWithinTime( 15, 'albumIsOnOz' )
	
	albumIsOnOz:dispose()
	
	-- share it
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )
	
	-- Check shared album state
	local sharedAlbumsObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	-- check the get shares API to see if it's shared
	local hasSharedAlbumUrl = rxTest:observe( WFCatCollaboration.sharedAlbumUrl( catalog, albumId )
											:map( function( maybeUrl)
												if maybeUrl then 
													return not not string.match( maybeUrl, '^https://adobe.ly(.*)$' )
												end
												return false
											end ) )
											
	hasSharedAlbumUrl:expectDataWithinTime( 40, true )
	hasSharedAlbumUrl:dispose()
	
	-- create space on Oz with the same albumId, this should receive 412 error
	local spaceId2 = nil
	rxTest:waitFor(
		WFCatCollaboration.DEBUG_createShareWithOz( catalog, albumId )
			:tap( function( result ) spaceId2 = result.id end )
			:take(1)
	)
	
	rxTest:expectEqual( spaceId, spaceId2 )
	
	-- Check shared album state after DEBUG_createShareWithOz
	local sharedAlbumsObs2 = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	sharedAlbumsObs2:expectDataWithinTime( 3, albumId, spaceId, kDefaultShareIsPrivate, true, false, ':ignore:' )
	
	puller:stopContinuousUpdates()
	pusher:stopContinuousUpdates()

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestHasSharedAlbumsWithDisplayFilters( rxTest )
	
	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- create album
	
	createAlbum( rxTest, catalog, albumId )

	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		false )

	-- share it
	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId ) )

	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		false )
	
	-- Add a display filter
	
	rxTest:waitFor( catalog:docStore():applyOverlay( {
			_id = albumId,
			presentation = {
				filters = {
					pickedOnly = true
				}
			}
		} ) )
		
	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		true )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetMigratedToUnfilteredAlbumId( rxTest )
	
	rxTest:setTimeLimit( 5 )
	
	local catalog = createFakeWFCatalog( rxTest )
	
	-- create album
	
	local albumId = createAlbum( rxTest, catalog )
		
	rxTest:expectSingleValue( WFCatCollaboration.getMigratedToUnfilteredAlbumId( catalog, albumId ),
		nil )
	
	-- "migrate" the album
	
	local migratedAlbumId = KSIdGenerator.uuidInLowercaseHex()
	
	rxTest:waitFor( catalog:docStore():applyOverlay( {
			_id = albumId,
			_serverProvidedMetadata = {
				migratedToUnfilteredAlbum = {
					id = migratedAlbumId
				}
			}
		} ) )
	
	rxTest:expectSingleValue( WFCatCollaboration.getMigratedToUnfilteredAlbumId( catalog, albumId ),
		migratedAlbumId )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestDeleteDisplayFiltersFromAlbum( rxTest )
	
	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- create album
	
	createAlbum( rxTest, catalog, albumId )

	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		false )

	-- share it

	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId ) )

	-- Add a display filter
	
	rxTest:waitFor( catalog:docStore():applyOverlay( {
			_id = albumId,
			presentation = {
				filters = {
					pickedOnly = true
				}
			}
		} ) )
		
	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		true )
	
	-- Delete the display filter
	
	rxTest:waitFor( WFCatCollaboration.deleteDisplayFiltersFromAlbum( catalog, albumId ) )
	
	-- Verify
	
	rxTest:expectSingleValue( WFCatCollaboration.hasSharedAlbumsWithDisplayFilters( catalog ),
		false )
	
end

--------------------------------------------------------------------------------

local function buildDocValue( rxTest, wfCatalog, assetId, overrides )

	assetId = assetId or KSIdGenerator.uuidInLowercaseHex()
	
	return WFCatAssetTestUtils.createAssetDocument( rxTest, wfCatalog, assetId, overrides )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetCollaboratorsCount( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()
	
	-- Create and share album.
	
	createAlbum( rxTest, catalog, albumId )

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ) ).id

	-- Add some feedbackUsers

	local feedbackUsers = {
		createFeedbackUser( 1 ),
		createFeedbackUser( 2 )
	}

	rxTest:waitFor( docStore:bulkSetDocValue( feedbackUsers ) )


	-- Simulate already added members
	
	local spaceUsers = {
		createSpaceUserDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 2 ]._id )
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( spaceUsers ) )
		
	local collaboratorIds = {}
		
	local getCollaborators = rxTest:observe( 
			sanitizeResult( WFCatCollaboration.getCollaborators( catalog, albumId ), collaboratorIds )
				:map( function( collaborators )
				
					local simplifiedResults = {}
				
					for _, collaborator in ipairs( collaborators ) do
					
						simplifiedResults[ #simplifiedResults + 1 ] = {
						
							count = collaborator.contributionCount,
							name = collaborator.fullName
						
						}
						
					end
				
					return simplifiedResults
					
				end ) )

	getCollaborators:expectDataWithinTime( 3, {
		{
			count = 0,
			name = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
		},
		{
			count = 0,
			name = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
		}
	} )
	
	-- Add images from collaborators and retest count.
	
	local owner1AssetId1 = KSIdGenerator.uuidInLowercaseHex()
	
	local owner1AssetDoc1 = buildDocValue( rxTest, catalog, owner1AssetId1 )
	KSTableUtils.setNested( owner1AssetDoc1, feedbackUsers[ 1 ]._id, '_serverProvidedMetadata', 'importedByUser', 'id' )
	
	rxTest:waitFor( catalog:docStore():setDocValue( owner1AssetDoc1 ) )
	
	rxTest:waitFor( catalog:docStore():setDocValue {
			_id = KSIdGenerator.uuidInLowercaseHex(),
			type = 'album_asset',
			album = { id = albumId },
			asset = { id = owner1AssetId1 }
		} )
		
	local owner1AssetId2 = KSIdGenerator.uuidInLowercaseHex()
	
	local owner1AssetDoc2 = buildDocValue( rxTest, catalog, owner1AssetId2 )
	KSTableUtils.setNested( owner1AssetDoc2, feedbackUsers[ 1 ]._id, '_serverProvidedMetadata', 'importedByUser', 'id' )
	
	rxTest:waitFor( catalog:docStore():setDocValue( owner1AssetDoc2 ) )
	
	rxTest:waitFor( catalog:docStore():setDocValue {
			_id = KSIdGenerator.uuidInLowercaseHex(),
			type = 'album_asset',
			album = { id = albumId },
			asset = { id = owner1AssetId2 }
		} )
	
	local owner2AssetId1 = KSIdGenerator.uuidInLowercaseHex()
	
	local owner2AssetDoc1 = buildDocValue( rxTest, catalog, owner2AssetId1 )
	KSTableUtils.setNested( owner2AssetDoc1, feedbackUsers[ 2 ]._id, '_serverProvidedMetadata', 'importedByUser', 'id' )
	
	rxTest:waitFor( catalog:docStore():setDocValue( owner2AssetDoc1 ) )
	
	rxTest:waitFor( catalog:docStore():setDocValue {
			_id = KSIdGenerator.uuidInLowercaseHex(),
			type = 'album_asset',
			album = { id = albumId },
			asset = { id = owner2AssetId1 }
		} )
	
	getCollaborators:expectDataWithinTime( 3, {
		{
			count = 2,
			name = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
		},
		{
			count = 1,
			name = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
		}
	} )
	
	getCollaborators:dispose()
	
end


--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetCollaboratorsSpaceOwnerAndYou( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()
	
	-- Create and share album.
	
	createAlbum( rxTest, catalog, albumId )

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ) ).id

	-- Make album a shared-with-you album.
	
	rxTest:waitFor( 
			catalog:docStore():applyOverlay {
				_id = albumId,
				_spaceId = spaceId,
				_localOnly = {
					JeffTest = true
				}
			} )
	
	-- Add some feedbackUsers
	
	local feedbackUsers = {
		createFeedbackUser( 1 ),
		createFeedbackUser( 2 )
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( feedbackUsers ) )
		
	-- Set owner and "you" on space.
	
	local youSpaceUserDoc = createSpaceUserDocument( spaceId, feedbackUsers[ 2 ]._id )

	rxTest:waitFor( docStore:setDocValue( youSpaceUserDoc ) )
	
	rxTest:waitFor( 
			catalog:docStore():applyOverlay {
			
				_id = spaceId,
				_serverProvidedMetadata = {
					owner = {
						id = feedbackUsers[ 1 ]._id
					},
					this_space_user = {
						id = youSpaceUserDoc._id
					}
				}
			} )
		
	local collaboratorIds = {}
		
	local getCollaborators = rxTest:observe( 
			sanitizeResult( WFCatCollaboration.getCollaborators( catalog, albumId ), collaboratorIds )
				:map( function( collaborators )
				
					local simplifiedResults = {}
				
					for _, collaborator in ipairs( collaborators ) do
					
						simplifiedResults[ #simplifiedResults + 1 ] = {
						
							name = collaborator.fullName,
							isYou = collaborator.isYou,
							isSpaceOwner = collaborator.isSpaceOwner,
							count = collaborator.contributionCount
						}
						
					end
				
					return simplifiedResults
					
				end ) )

	getCollaborators:expectDataWithinTime( 3, {
		{
			name = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			isYou = true,
			isSpaceOwner = false,
			count = 0
		},
		{
			name = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			isYou = false,
			isSpaceOwner = true,
			count = 0
		}
	} )
	
	-- Add images from the syncing user and owner to verify the count.
	
	local owner1AssetId1 = KSIdGenerator.uuidInLowercaseHex()
	
	local owner1AssetDoc1 = buildDocValue( rxTest, catalog, owner1AssetId1 )
	KSTableUtils.setNested( owner1AssetDoc1, feedbackUsers[ 1 ]._id, '_serverProvidedMetadata', 'importedByUser', 'id' )
	
	rxTest:waitFor( catalog:docStore():setDocValue( owner1AssetDoc1 ) )
	
	rxTest:waitFor( catalog:docStore():setDocValue {
			_id = KSIdGenerator.uuidInLowercaseHex(),
			type = 'album_asset',
			album = { id = albumId },
			asset = { id = owner1AssetId1 }
		} )
		
	local owner2AssetId1 = KSIdGenerator.uuidInLowercaseHex()
	
	local owner2AssetDoc1 = buildDocValue( rxTest, catalog, owner2AssetId1 )
		-- Don't set the importedByUser field here since it's "you"
	
	rxTest:waitFor( catalog:docStore():setDocValue( owner2AssetDoc1 ) )
	
	rxTest:waitFor( catalog:docStore():setDocValue {
			_id = KSIdGenerator.uuidInLowercaseHex(),
			type = 'album_asset',
			album = { id = albumId },
			asset = { id = owner2AssetId1 }
		} )
	
	getCollaborators:expectDataWithinTime( 3, {
		{
			name = feedbackUsers[ 2 ]._serverProvidedMetadata.full_name,
			isYou = true,
			isSpaceOwner = false,
			count = 1
		},
		{
			name = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			isYou = false,
			isSpaceOwner = true,
			count = 1
		}
	} )
	
	getCollaborators:dispose()
	
end


--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetInfoOfAllAlbumOwnersByAlbumId( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	local docStore = catalog:docStore()
	
	-- Create and share albums.
	
	createAlbum( rxTest, catalog, albumId )

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ) ).id

	-- Add some feedbackUsers

	local feedbackUsers = {
		createFeedbackUser( 1 ),
		createFeedbackUser( 2 )
	}

	rxTest:waitFor( docStore:bulkSetDocValue( feedbackUsers ) )

	-- Set owner and "you" on space.
	
	rxTest:waitFor( 
			catalog:docStore():applyOverlay {
			
				_id = spaceId,
				_serverProvidedMetadata = {
					owner = {
						id = feedbackUsers[ 1 ]._id
					},
					this_space_user = {
						id = feedbackUsers[ 2 ]._id
					}
				}
			} )
		
	-- Simulate already added members
	
	local spaceUsers = {
		createSpaceUserDocument( spaceId, feedbackUsers[ 1 ]._id ),
		createSpaceUserDocument( spaceId, feedbackUsers[ 2 ]._id )
	}
	
	rxTest:waitFor( docStore:bulkSetDocValue( spaceUsers ) )
		
	local ownersByAlbumIdStream = rxTest:observe(
			WFCatCollaboration.getInfoOfAllAlbumOwnersByAlbumId( catalog ) )

	ownersByAlbumIdStream:expectDataWithinTime( 3, {
		[ albumId ] =  {
			id = feedbackUsers[ 1 ]._id,
			name = feedbackUsers[ 1 ]._serverProvidedMetadata.full_name,
			outOfQuota = false,
			subscriptionLapsed = false,
		},
		
	} )
	
	ownersByAlbumIdStream:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetLrWebShareUrl( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Create album.
	
	createAlbum( rxTest, catalog, albumId )

	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId ), false )

	-- Share album.

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ) ).id

	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId ),
			string.format( "https://lightroom.adobe.com/shares/%s", spaceId ) )
	
	-- Test with Asset.
	
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	
	local docValue = buildDocValue( rxTest, catalog, assetId )
	
	rxTest:waitFor( catalog:docStore():setDocValue( docValue ) )
	
	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId, assetId ),
			string.format( "https://lightroom.adobe.com/shares/%s/albums/%s/assets/%s/activity",
					spaceId, albumId, assetId ) )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestGetLrWebShareUrl_RejectedAsset( rxTest )

	rxTest:setTimeLimit( 10 )
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Create album.
	
	createAlbum( rxTest, catalog, albumId )

	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId ), false )

	-- Share album.

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ) ).id

	-- Test with Asset.
	
	local assetId = KSIdGenerator.uuidInLowercaseHex()
	
	local docValue = buildDocValue( rxTest, catalog, assetId )
	
	rxTest:waitFor( catalog:docStore():setDocValue( docValue ) )
					
	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId, assetId ),
			string.format( "https://lightroom.adobe.com/shares/%s/albums/%s/assets/%s/activity",
					spaceId, albumId, assetId ) )
					
	-- Mark the asset as rejected from non-owner.
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
				_id = assetId,
				reviews = {
					[ 'foo' ] = {
						flag = 'reject'
					},
				},
			} )
					
	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId, assetId ),
			string.format( "https://lightroom.adobe.com/shares/%s/albums/%s/assets/%s/activity",
					spaceId, albumId, assetId ) )
	
	-- Mark the asset as rejected from owner.
	
	local userId = catalog:ozUserId()
	
	rxTest:waitFor(

		catalog:docStore():applyOverlay {
				_id = assetId,
				reviews = {
					[ userId ] = {
						flag = 'reject'
					},
				},
			} )
					
	rxTest:expectSingleValue( WFCatCollaboration.getLrWebShareUrl( catalog, albumId ), 
			string.format( "https://lightroom.adobe.com/shares/%s", spaceId ) )
	
end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestObserverUploadPermissions( rxTest )

	rxTest:setTimeLimit( 5 )

	-- Test with valid open_upload_until (future date)
	local futureDate = '2099-12-31T23:59:59Z'
	local canUpload = WFCatCollaboration.isSpaceOpenForUploads( futureDate )
	rxTest:expectEqual( true, canUpload )
	
	-- Test with expired open_upload_until (past date)
	local pastDate = '2020-01-01T00:00:00Z'
	local canUploadExpired = WFCatCollaboration.isSpaceOpenForUploads( pastDate )
	rxTest:expectEqual( false, canUploadExpired )
	
	-- Test with nil open_upload_until
	local canUploadNil = WFCatCollaboration.isSpaceOpenForUploads( nil )
	rxTest:expectEqual( false, canUploadNil )

end

--------------------------------------------------------------------------------

-- @mark Residual Mode Tests

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestResidualModeSpaceDeactivation( rxTest )

	rxTest:setTimeLimit( 15 )

	-- Define test dates
	local freeSharingBeginDate = '2023-03-01T00:00:00Z'
	local subscriptionExpiredAt = '2022-12-01T00:00:00Z' -- Expired before ship date
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, {} ) -- No HTTP requests expected since using optForceNoOz
	
	-- Set up entitlement data using userInfoCache
	setDefaultEntitlementData( rxTest, catalog, {
		status = WFCatCollaboration.kEntitlementStatusSubscriptionExpired,
		expiredDate = subscriptionExpiredAt,
		freeSharingBeginDate = freeSharingBeginDate
	} )
	
	rxTest:addCloseTarget( catalog )

	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	
	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser ) )

	-- Create album
	createAlbum( rxTest, catalog, albumId )
	
	-- Share the album (this will create the space and space_album association properly)
	-- Use optForceNoOz=true to skip HTTP requests in tests
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId, nil, nil, true ):pluck( 'id' ) )
	
	-- Update the space with userUpdated timestamp before freemium sharing ship date
	local beforeShipDate = '2023-01-01T00:00:00Z'
	rxTest:waitFor( catalog:docStore():applyOverlay( {
		_id = spaceId,
		userUpdated = beforeShipDate
	} ) )

	-- Wait deterministically for the space document to reflect the userUpdated change
	local spaceDocObs = rxTest:observe( catalog:docStore():ongoingDocValue( spaceId ):map( function( doc ) return doc.userUpdated end ) )
	spaceDocObs:expectDataWithinTime( 3, beforeShipDate )

	-- Wait for getAllSharedAlbums to pick up the updated timestamp from the index
	local timestampObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	timestampObs:expectDataWithinTime( 3, albumId, spaceId, ':ignore:', ':ignore:', ':ignore:', beforeShipDate )

	-- Test: Space should be deactivated when subscription expired
	-- Check that album is no longer shared
	local sharingStatusObs = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isInactive end )
	)
	sharingStatusObs:expectDataWithinTime( 3, true )

	-- Test: Re-enable sharing by updating userUpdated timestamp
	rxTest:expectSingleValue(
		WFCatCollaboration.reenableSpaceSharing( catalog, spaceId ),
		true
	)

	-- Verify the userUpdated timestamp was updated
	rxTest:expectSingleValue(
		catalog:docStore():docValue( spaceId )
			:map( function( spaceDoc )
				-- Just verify the timestamp is newer than the ship date
				local updateTime = spaceDoc.userUpdated
				return updateTime and updateTime > freeSharingBeginDate
			end ),
		true
	)

	-- Test: Space should be active again after re-enabling
	-- Check that album is shared
	local sharingStatusObs2 = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isShared and not statusByAlbumId[ albumId ].isInactive end )
	)
	sharingStatusObs2:expectDataWithinTime( 3, true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestResidualModeActiveSubscription( rxTest )

	rxTest:setTimeLimit( 10 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )
	
	-- Set up entitlement data using userInfoCache
	setDefaultEntitlementData( rxTest, catalog )
	
	rxTest:addCloseTarget( catalog )

	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	
	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser ) )

	-- Create album
	createAlbum( rxTest, catalog, albumId )
	
	-- Share the album (spaceId not used in this test)
	rxTest:waitFor( WFCatCollaboration.shareAlbum( catalog, albumId ) )

	-- Test: Space should remain active for users with active subscription
	-- This tests that residual mode logic is NOT applied when status != WFCatCollaboration.kEntitlementStatusSubscriptionExpired
	-- Check that album is shared
	local sharingStatusObs = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isShared end )
	)
	sharingStatusObs:expectDataWithinTime( 3, true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestReEnableSpaceSharingResidualMode( rxTest )

	rxTest:setTimeLimit( 15 )

	-- Define test dates
	local beforeShipDate = '2023-01-01T00:00:00Z'
	local freeSharingBeginDate = '2023-03-01T00:00:00Z'
	local subscriptionExpiredAt = '2022-12-01T00:00:00Z' -- Expired before ship date
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, {} ) -- No HTTP requests expected since using optForceNoOz
	
	-- Set up entitlement data using userInfoCache
	setDefaultEntitlementData( rxTest, catalog, {
		status = WFCatCollaboration.kEntitlementStatusSubscriptionExpired,
		expiredDate = subscriptionExpiredAt,
		freeSharingBeginDate = freeSharingBeginDate
	} )
	
	rxTest:addCloseTarget( catalog )

	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	
	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser ) )

	-- Create album
	createAlbum( rxTest, catalog, albumId )
	
	-- Share the album (this will create the space and space_album association properly)
	-- Use optForceNoOz=true to skip HTTP requests in tests
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId, nil, nil, true ):pluck( 'id' ) )
	
	-- Update the space with userUpdated timestamp before freemium sharing ship date
	rxTest:waitFor( catalog:docStore():applyOverlay( {
		_id = spaceId,
		userUpdated = beforeShipDate
	} ) )

	-- Wait deterministically for the space document to reflect the userUpdated change
	local spaceDocObs = rxTest:observe( catalog:docStore():ongoingDocValue( spaceId ):map( function( doc ) return doc.userUpdated end ) )
	spaceDocObs:expectDataWithinTime( 3, beforeShipDate )

	-- Wait for getAllSharedAlbums to pick up the updated timestamp from the index
	-- This ensures the index has been updated with the new userUpdated value
	local timestampObs = rxTest:observe( WFCatCollaboration.getAllSharedAlbums( catalog )
		:map( function(albums) 
			if #albums == 1 then
				local album = albums[1]
				return album.albumId, album.spaceId, album.isPrivate, album.allowInviteRequests, album.hide_url, album.updateTimeStamp
			end
		end )
	)
	timestampObs:expectDataWithinTime( 3, albumId, spaceId, ':ignore:', ':ignore:', ':ignore:', beforeShipDate )

	-- Test: Space should be deactivated (appear as non-shared) when subscription expired
	-- Check that album is no longer shared
	local sharingStatusObs = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isInactive end )
	)
	sharingStatusObs:expectDataWithinTime( 3, true )

	-- Test: Re-enable sharing by updating userUpdated timestamp
	rxTest:expectSingleValue(
		WFCatCollaboration.reenableSpaceSharing( catalog, spaceId ),
		true
	)

	-- Test: Space should be active again after re-enabling
	-- Check that album is shared
	local sharingStatusObs2 = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isShared end )
	)
	sharingStatusObs2:expectDataWithinTime( 3, true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestResidualModeTrialExpiredDeactivation( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Define test dates
	local beforeShipDate = '2023-01-01T00:00:00Z'
	local freeSharingBeginDate = '2023-03-01T00:00:00Z'
	local trialExpiredAt = '2022-12-01T00:00:00Z' -- Expired before ship date
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, {} ) -- No HTTP requests expected since using optForceNoOz
	
	-- Set up entitlement data using userInfoCache
	setDefaultEntitlementData( rxTest, catalog, {
		status = WFCatCollaboration.kEntitlementStatusTrialExpired,
		expiredDate = trialExpiredAt,
		freeSharingBeginDate = freeSharingBeginDate
	} )
	
	rxTest:addCloseTarget( catalog )

	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	
	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser ) )

	-- Create album
	createAlbum( rxTest, catalog, albumId )
	
	-- Share the album
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId, nil, nil, true ):pluck( 'id' ) )
	
	-- Update the space with userUpdated timestamp before freemium sharing ship date
	rxTest:waitFor( catalog:docStore():applyOverlay( {
		_id = spaceId,
		userUpdated = beforeShipDate
	} ) )

	-- Wait deterministically for the space document to reflect the userUpdated change
	local spaceDocObs = rxTest:observe( catalog:docStore():ongoingDocValue( spaceId ):map( function( doc ) return doc.userUpdated end ) )
	spaceDocObs:expectDataWithinTime( 3, beforeShipDate )

	-- Test: Space should be deactivated for trial_expired users too
	-- Check that album is no longer shared
	local sharingStatusObs = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isInactive end )
	)
	sharingStatusObs:expectDataWithinTime( 3, true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestResidualModeExpiredAfterShipDate( rxTest )

	rxTest:setTimeLimit( 10 )

	-- Define test dates: subscription expired AFTER free sharing ship date
	local freeSharingBeginDate = '2023-03-01T00:00:00Z'
	local subscriptionExpiredAt = '2023-06-01T00:00:00Z' -- Expired AFTER ship date
	local beforeShipDate = '2023-01-01T00:00:00Z' -- Space updated BEFORE ship date
	
	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, {} ) -- No HTTP requests expected
	
	-- Set up entitlement: subscription expired after free sharing began
	setDefaultEntitlementData( rxTest, catalog, {
		status = WFCatCollaboration.kEntitlementStatusSubscriptionExpired,
		expiredDate = subscriptionExpiredAt,
		freeSharingBeginDate = freeSharingBeginDate
	} )
	
	rxTest:addCloseTarget( catalog )

	-- Create a user as a prerequisite
	local feedbackUser = createFeedbackUser( 1 )
	rxTest:waitFor( catalog:docStore():setDocValue( feedbackUser ) )

	-- Create album
	createAlbum( rxTest, catalog, albumId )
	
	-- Share the album
	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId, nil, nil, true ):pluck( 'id' ) )
	
	-- Update the space with userUpdated timestamp BEFORE freeSharingBeginDate
	rxTest:waitFor( catalog:docStore():applyOverlay( {
		_id = spaceId,
		userUpdated = beforeShipDate
	} ) )

	-- Wait deterministically for the space document to reflect the userUpdated change
	local spaceDocObs = rxTest:observe( catalog:docStore():ongoingDocValue( spaceId ):map( function( doc ) return doc.userUpdated end ) )
	spaceDocObs:expectDataWithinTime( 3, beforeShipDate )

	-- Test: Space should remain ACTIVE even though subscription is expired
	-- because the subscription expired AFTER free sharing ship date
	-- Check that album is shared
	local sharingStatusObs = rxTest:observe( WFCatCollaboration.getSharingStatusByAlbumId( catalog )
		:map( function( statusByAlbumId ) return statusByAlbumId[ albumId ] and statusByAlbumId[ albumId ].isShared end )
	)
	sharingStatusObs:expectDataWithinTime( 3, true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestJoinPublicSpaceAsObserver_testNightly( rxTest )

	rxTest:setTimeLimit( 120 )

	-- Use hardcoded public space ID for testing
	-- This is a test public space maintained on stage environment for integration testing.
	-- Any public space Id on stage will work here.
	
	local publicSpaceId = 'e23c1629ef744526ada2f4253d7fbf3f'

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	-- Set up space feeds manager to sync space_user documents

	local WFCatOzTestSession = require 'WFCatOzTestSession'
	local spaceFeedArgs = { isPrefetchEnabled = true }
	local spaceFeedsManager = WFCatOzTestSession.createSpaceFeedsManager( rxTest, catalog, spaceFeedArgs )

	rxTest:finally( function()

		spaceFeedsManager:stopFetchingUpdates()
		spaceFeedsManager:stopSendingUpdates()

	end )

	-- Start space feeds manager

	spaceFeedsManager:reportCatalogInitialSyncIsComplete()
	spaceFeedsManager:startFetchingUpdates()
	spaceFeedsManager:startSendingUpdates()

	-- Call joinPublicSpaceAsObserver

	rxTest:expectSingleValue( WFCatCollaboration.joinPublicSpaceAsObserver( catalog, publicSpaceId ), true )

	-- Wait for the space_user document to sync via space feeds manager
	-- The document should have observer role and accepted status

	local spaceUserObserver = rxTest:observe( catalog:indexStore():query {
			sql = [[ SELECT spaceId, role, status
						FROM space_user
						WHERE spaceId == ? ]],
			publicSpaceId
		}

		:filter( function( rows )
			return #rows > 0
		end )

		:map( function( rows )
			local row = rows[ 1 ]
			return row[ 1 ], row[ 2 ], row[ 3 ]
		end ) )

	-- Wait for space_user document to appear with correct role and status

	spaceUserObserver:expectDataWithinTime( 60, publicSpaceId, WFCatCollaborationConstants.kRoles.observer, 'accepted' )

	spaceUserObserver:dispose()

	-- Cleanup

	rxTest:expectSingleValue( WFCatCollaboration._TEST_abandonSpace( catalog, publicSpaceId ), true )

	-- Local space doc should be deleted

	local spaceDocObserver = rxTest:observe( catalog:docStore():ongoingDocValue( publicSpaceId )
		:map( function( docValue )
			return docValue._empty
		end ) )

	spaceDocObserver:expectDataWithinTime( 60, true )
	spaceDocObserver:dispose()

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestJoinPublicSpaceAsObserver_AlreadyObserver( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	local publicSpaceId = KSIdGenerator.uuidInLowercaseHex()

	-- Create a space_user document with observer role

	local spaceUserDoc = createSpaceUserDocument( publicSpaceId, catalog:ozUserId(), WFCatCollaborationConstants.kRoles.observer )

	rxTest:waitFor( catalog:docStore():setDocValue( spaceUserDoc ) )

	-- Verify count of space_user documents is 1

	rxTest:expectSingleValue(
		catalog:indexStore():queryOnce {
			sql = [[ SELECT COUNT(*) FROM space_user WHERE spaceId == ? ]],
			singleColumnQuery = true,
			quiesceUntilUpToDate = true,
			publicSpaceId
		}
		:map( function( counts ) return counts[ 1 ] end ),
		1
	)

	-- Call joinPublicSpaceAsObserver when user is already an observer

	rxTest:expectSingleValue( WFCatCollaboration.joinPublicSpaceAsObserver( catalog, publicSpaceId ), true )

	-- Verify that no new space_user documents were created

	rxTest:expectSingleValue(
		catalog:indexStore():queryOnce {
			sql = [[ SELECT COUNT(*) FROM space_user WHERE spaceId == ? ]],
			singleColumnQuery = true,
			quiesceUntilUpToDate = true,
			publicSpaceId
		}
		:map( function( counts ) return counts[ 1 ] end ),
		1
	)

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestJoinPublicSpaceAsObserver_AlreadyMemberWithDifferentRole( rxTest )

	rxTest:setTimeLimit( 10 )

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	-- Test with each non-observer role

	local rolesToTest = {
		WFCatCollaborationConstants.kRoles.viewer,
		WFCatCollaborationConstants.kRoles.contributor,
		WFCatCollaborationConstants.kRoles.editor
	}

	for _, existingRole in ipairs( rolesToTest ) do

		local testSpaceId = KSIdGenerator.uuidInLowercaseHex()

		-- Create a space_user document with a non-observer role

		local spaceUserDoc = createSpaceUserDocument( testSpaceId, catalog:ozUserId(), existingRole )

		rxTest:waitFor( catalog:docStore():setDocValue( spaceUserDoc ) )

		-- Verify count of space_user documents is 1

		rxTest:expectSingleValue(
			catalog:indexStore():queryOnce {
				sql = [[ SELECT COUNT(*) FROM space_user WHERE spaceId == ? ]],
				singleColumnQuery = true,
				quiesceUntilUpToDate = true,
				testSpaceId
			}
			:map( function( counts ) return counts[ 1 ] end ),
			1
		)

		-- Call joinPublicSpaceAsObserver when user is already a member with different role
		-- This should throw an error

		rxTest:expectOnlyError( WFCatCollaboration.joinPublicSpaceAsObserver( catalog, testSpaceId ), ':ignore:' )

		-- Verify that no new space_user documents were created

		rxTest:expectSingleValue(
			catalog:indexStore():queryOnce {
				sql = [[ SELECT COUNT(*) FROM space_user WHERE spaceId == ? ]],
				singleColumnQuery = true,
				quiesceUntilUpToDate = true,
				testSpaceId
			}
			:map( function( counts ) return counts[ 1 ] end ),
			1
		)

	end

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestJoinPublicSpaceAsObserver_DuplicateJoin_testNightly( rxTest )

	rxTest:setTimeLimit( 60 )

	-- This test verifies that calling joinPublicSpaceAsObserver twice in a row
	-- (before the first join has synced) correctly handles the SpaceUserExistsError
	-- from Oz and returns success for both calls instead of throwing an error.

	local publicSpaceId = 'e23c1629ef744526ada2f4253d7fbf3f'

	local catalogTestSession = WFCatTestSession( rxTest )
	local catalog = rxTest:getFirstValue( catalogTestSession:catalog() )

	-- Set up space feeds manager to sync space_user documents

	local WFCatOzTestSession = require 'WFCatOzTestSession'
	local spaceFeedArgs = { isPrefetchEnabled = true }
	local spaceFeedsManager = WFCatOzTestSession.createSpaceFeedsManager( rxTest, catalog, spaceFeedArgs )

	rxTest:finally( function()

		spaceFeedsManager:stopFetchingUpdates()
		spaceFeedsManager:stopSendingUpdates()

	end )

	-- Start space feeds manager

	spaceFeedsManager:reportCatalogInitialSyncIsComplete()
	spaceFeedsManager:startFetchingUpdates()
	spaceFeedsManager:startSendingUpdates()

	-- First join attempt - should succeed with 201 Created

	rxTest:expectSingleValue( 
		WFCatCollaboration.joinPublicSpaceAsObserver( catalog, publicSpaceId ),
		true
	)

	-- IMMEDIATELY try to join again (before the first space_user has synced down)
	-- This should get a 403 SpaceUserExistsError from Oz, which we handle as success

	rxTest:expectSingleValue( 
		WFCatCollaboration.joinPublicSpaceAsObserver( catalog, publicSpaceId ),
		true
	)

	-- Wait for the space_user document to sync via space feeds manager
	-- The document should have observer role and accepted status

	local spaceUserObserver = rxTest:observe( catalog:indexStore():query {
		sql = [[ SELECT spaceId, role, status
					FROM space_user
					WHERE spaceId == ? ]],
		publicSpaceId
	}

	:filter( function( rows )
		return #rows > 0
	end )

	:map( function( rows )
		local row = rows[ 1 ]
		return row[ 1 ], row[ 2 ], row[ 3 ]
	end ) )

	spaceUserObserver:expectDataWithinTime( 60, publicSpaceId, WFCatCollaborationConstants.kRoles.observer, 'accepted' )
	spaceUserObserver:dispose()

	-- Cleanup

	rxTest:expectSingleValue( WFCatCollaboration._TEST_abandonSpace( catalog, publicSpaceId ), true )

end

--------------------------------------------------------------------------------

function WFCatCollaborationTest.rxTestIsRoleEnabled_testSerially( rxTest )

	-- Test that isRoleEnabled returns correct values for all roles and edge cases

	-- Cleanup capability after test
	rxTest:finally( function()
		WFCapabilities.setCapability( "enableObserverVisibility", nil )
	end )

	-- Test nil role
	rxTest:expectFalse( WFCatCollaboration.isRoleEnabled( nil ),
		"isRoleEnabled should return false for nil role" )

	-- Test invalid role
	rxTest:expectFalse( WFCatCollaboration.isRoleEnabled( "invalid_role" ),
		"isRoleEnabled should return false for invalid role" )

	-- Test empty string
	rxTest:expectFalse( WFCatCollaboration.isRoleEnabled( "" ),
		"isRoleEnabled should return false for empty string" )

	-- Test valid roles (editor, contributor, viewer) - should always be enabled
	rxTest:expectTrue( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.editor ),
		"isRoleEnabled should return true for editor role" )

	rxTest:expectTrue( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.contributor ),
		"isRoleEnabled should return true for contributor role" )

	rxTest:expectTrue( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.viewer ),
		"isRoleEnabled should return true for viewer role" )

	-- Test observer role with capability disabled (default)
	WFCapabilities.setCapability( "enableObserverVisibility", nil )
	rxTest:expectFalse( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.observer ),
		"isRoleEnabled should return false for observer role when capability is disabled" )

	-- Test observer role with capability enabled
	WFCapabilities.setCapability( "enableObserverVisibility", "true" )
	rxTest:expectTrue( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.observer ),
		"isRoleEnabled should return true for observer role when capability is enabled" )

	-- Test observer role with capability disabled again
	WFCapabilities.setCapability( "enableObserverVisibility", nil )
	rxTest:expectFalse( WFCatCollaboration.isRoleEnabled( WFCatCollaborationConstants.kRoles.observer ),
		"isRoleEnabled should return false for observer role when capability is disabled again" )

end

--------------------------------------------------------------------------------

-- WF-2939: the shared album/space description is a user-supplied multi-line
-- field. Control characters must be stripped before the value enters the synced
-- album story, while tabs and newlines are preserved and CRLF is normalized.

function WFCatCollaborationTest.rxTestSanitizesSharedAlbumDescription( rxTest )

	rxTest:setTimeLimit( 5 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	createAlbum( rxTest, catalog, albumId )

	local descriptionObs = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId )
		:map( function( attrs ) return attrs.description end ) )

	-- share the album so attributes can be written
	rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId,
		{ description = "Line1\r\nLine2\1\ttabbed" } ):call( WFRxRunUntilDone )

	-- Control characters stripped, tab/newline preserved, CRLF normalized.
	descriptionObs:expectDataWithinTime( 3, "Line1\nLine2\ttabbed" )

	descriptionObs:dispose()

end

--------------------------------------------------------------------------------

-- WF-2939: the shared album/space story title and author are user-supplied
-- single-line fields. Control characters must be stripped before they enter the
-- synced album story.

function WFCatCollaborationTest.rxTestSanitizesSharedAlbumTitleAndAuthor( rxTest )

	rxTest:setTimeLimit( 5 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	createAlbum( rxTest, catalog, albumId )

	local titleAndAuthorObs = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId )
		:map( function( attrs ) return attrs.title, attrs.author end ) )

	-- share the album so attributes can be written
	rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId,
		{ title = "My\1Title", author = "Ja\127ne" } ):call( WFRxRunUntilDone )

	-- Control characters stripped from both single-line fields.
	titleAndAuthorObs:expectDataWithinTime( 3, "MyTitle", "Jane" )

	titleAndAuthorObs:dispose()

end

--------------------------------------------------------------------------------

-- WF-2939: the invite email is a user-supplied single-line field. Control
-- characters must be stripped before the spaceinvite document is written.

function WFCatCollaborationTest.rxTestSanitizesInviteEmail( rxTest )

	rxTest:setTimeLimit( 10 )

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	local rawEmail = "tes\1ter@gmail.com"
	local expectedEmail = "tester@gmail.com"

	createAlbum( rxTest, catalog, albumId )

	local spaceId = rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	local observeInvite = rxTest:observe( catalog:indexStore():query {
		sql = "SELECT spaceId, subtype, email, status, role FROM space_invite"
	} )

	rxTest:waitFor( WFCatCollaboration.inviteByEmail( catalog, albumId, rawEmail ) )

	observeInvite:expectDataWithinTime( 5, {{ spaceId, 'single_use', expectedEmail, 'open', 'viewer' }} )

	observeInvite:dispose()

end

--------------------------------------------------------------------------------

-- WF-2940: the shared album/space description is truncated to 5000 code points
-- at the sync write path, after control-character stripping. Length is counted
-- in Unicode code points, so a multi-byte character counts as one.

function WFCatCollaborationTest.rxTestTruncatesSharedAlbumDescription( rxTest )

	rxTest:setTimeLimit( 5 )

	local maxCodePoints = 5000

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	createAlbum( rxTest, catalog, albumId )

	local descriptionObs = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId )
		:map( function( attrs ) return attrs.description end ) )

	-- share the album so attributes can be written
	rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	-- An over-length description built from an emoji (4 bytes, one code point)
	-- proves code points, not bytes, are counted; it is truncated to exactly
	-- the cap.
	local emoji = '\240\159\152\128'
	local longDescription = string.rep( emoji, maxCodePoints + 10 )

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId,
		{ description = longDescription } ):call( WFRxRunUntilDone )

	-- Matching the exact expected string (maxCodePoints emoji) also confirms the
	-- truncated length is exactly the cap.
	local expectedDescription = string.rep( emoji, maxCodePoints )
	descriptionObs:expectDataWithinTime( 3, expectedDescription )

	descriptionObs:dispose()

end

--------------------------------------------------------------------------------

-- WF-2940: the shared story title and author are single-line user-typed fields,
-- truncated to 256 code points at the sync write path after control-character
-- stripping. Length is counted in Unicode code points, so a multi-byte
-- character counts as one.

function WFCatCollaborationTest.rxTestTruncatesSharedAlbumTitleAndAuthor( rxTest )

	rxTest:setTimeLimit( 5 )

	local maxCodePoints = 256

	local albumId = KSIdGenerator.uuidInLowercaseHex()
	local catalog = createFakeWFCatalog( rxTest, expectedRequestResponse( albumId ) )

	createAlbum( rxTest, catalog, albumId )

	local titleObs = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId )
		:map( function( attrs ) return attrs.title end ) )
	local authorObs = rxTest:observe( WFCatCollaboration.getSharedAlbumAttributes( catalog, albumId )
		:map( function( attrs ) return attrs.author end ) )

	-- share the album so attributes can be written
	rxTest:getFirstValue( WFCatCollaboration.shareAlbum( catalog, albumId ):pluck( 'id' ) )

	-- An over-length title built from an emoji (4 bytes, one code point) proves
	-- code points, not bytes, are counted; both title and author truncate to the
	-- cap. The author uses over-length ASCII.
	local emoji = '\240\159\152\128'
	local longTitle = string.rep( emoji, maxCodePoints + 10 )
	local longAuthor = string.rep( 'a', maxCodePoints + 25 )

	WFCatCollaboration.setSharedAlbumAttributes( catalog, albumId,
		{ title = longTitle, author = longAuthor } ):call( WFRxRunUntilDone )

	titleObs:expectDataWithinTime( 3, string.rep( emoji, maxCodePoints ) )
	authorObs:expectDataWithinTime( 3, string.rep( 'a', maxCodePoints ) )

	titleObs:dispose()
	authorObs:dispose()

end

--==============================================================================

return WFRxTestCase.wrapSuite( 'WFCatCollaborationTest', WFCatCollaborationTest )
