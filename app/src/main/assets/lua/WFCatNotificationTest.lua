--[[----------------------------------------------------------------------------

WFCatNotificationTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2020 Adobe Systems Incorporated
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

	-- WF.core.utils
local KSDate = require 'KSDate'
local KSIdGenerator = require 'KSIdGenerator'
local KSJsonEncoder = require 'KSJsonEncoder'
local WFRxDatabase = require 'WFRxDatabase'

	-- notification
local WFCatNotification = require 'WFCatNotification'

	-- catalog mock
local WFCatMockCatalog = require 'WFCatMockCatalog'

	-- WF.core.os
local WFPlatformInfo = require 'WFPlatformInfo'

--==============================================================================

local WFCatNotificationTest = {}

--------------------------------------------------------------------------------

local TEST_TIMEOUT = 4

local function notificationDbSetUp( rxTest )

	local db = WFRxDatabase( ':memory:' , 'LrRxNotificationDbDefinitions.lua', '1.1' )

	rxTest:finally( function()
		db:close()
	end )

	return db

end

--------------------------------------------------------------------------------

local function addOneCommentNotification( rxTest, notificationDb, optDate )

	optDate = optDate or KSDate.timeInIso8601Format()

	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local subtype = "comment"
	local time = optDate
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "comment",
		targetDestination = "asset",
		primaryImage = "asset",
		secondaryImage = "person",
		text = "{person/full_name} commented on 1 photo",
		subtext = "{full_period_phrase} in {album/name}",
		asset = {
			id = "assetId",
			subtype = "image",
			thumbnail_url = "asset_thumbnail_url"
		},
		album = {
			id = "albumId",
			name = "albumName"
		},
		comment = {
			id = "commentId",
			body = "commentBody"
		}
	}
	
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )
	
	local newRows = {
		{ notificationId, subtype, time, false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )
	
	rxTest:observe( notificationDb:query( {
			sql = "SELECT notificationId FROM notifications WHERE subtype = ?", "comment"
		} ) )
		:expectDataWithinTime( 2, {{ notificationId }} )
		
	payload.notificationId = notificationId
	payload.subtype = subtype
	payload.time = time
	payload.read = false
	payload.visited = false
	
	return payload
	
end

--------------------------------------------------------------------------------

local function addOneFavoriteNotification( rxTest, notificationDb, optDate )

	optDate = optDate or KSDate.timeInIso8601Format()

	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local subtype = "favorite"
	local time = optDate
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "favorite",
		targetDestination = "asset",
		primaryImage = "asset",
		secondaryImage = "person",
		text = "{person/full_name} liked 1 photo",
		subtext = "{full_period_phrase} in {album/name}",
		asset = {
			id = "assetId",
			subtype = "image",
			thumbnail_url = "asset_thumbnail_url"
		},
		album = {
			id = "albumId",
			name = "albumName"
		},
		person = {
			id = "personId",
			full_name = "person_full_name",
			thumbnail_url = "person_thumbnail_url"
		},
		favorite = {
			id = "favoriteId"
		}
	}
	
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )

	local newRows = {
		{ notificationId, subtype, time, false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )
	
	rxTest:observe( notificationDb:query( {
			sql = "SELECT notificationId FROM notifications WHERE subtype = ?", "favorite"
		} ) )
		:expectDataWithinTime( 2, {{ notificationId }} )
	
	payload.notificationId = notificationId
	payload.subtype = subtype
	payload.time = time
	payload.read = false
	payload.visited = false
	
	return payload
	
end

--------------------------------------------------------------------------------

local function addOneAggregatedAssetAddedNotification( rxTest, notificationDb, optDate )

	optDate = optDate or KSDate.timeInIso8601Format()

	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local subtype = "favorite"
	local time = optDate
	local payload = {

		targetDestination =  "album",
		secondaryImage = "person",
		-- secondaryImageUI is deliberately omitted
		primaryImage = "asset",
		primaryImageUI = "asset-stack",
		text =  "{person/full_name} added {unique_count} photos.",
		subtext = "{full_period_phrase} in {album/name}",

		unique_count = 2,
		unique_count_field = "asset",
		aggregated_notifications = {
			{
				type = "com.adobe.lightroom",
				subtype = "asset-added",
				catalog_id = "dc513417b7374775a2c071b679c6959b",
				space_id = "b44deae353c44887bbc1153b6317204f",
				asset = {
					id = "69c13b869a1f4886b07073b06fbe0d15",
					thumbnail_url = "https://photos-stage.adobe.io/v2/catalogs/dc513417b7374775a2c071b679c6959b/assets/69c13b869a1f4886b07073b06fbe0d15/revisions/03b55c6818014b9c88e77696e07f362b/renditions/ae0c2797803317e96de8cb15fdcb5762",
					subtype = "image"
				},
				album = {
					id = "79c2d76d0be643b49bda50af3622a1ea",
					name = "Sammlung Falckenberg"
				},
				person = {
					id = "b2d1cad69bf1f9c840e3b90cf6dfe7b5",
					full_name = "Kasper Koenig",
					thumbnail_url = "https://photos-stage.adobe.io/v2/avatars/b2d1cad69bf1f9c840e3b90cf6dfe7b5/20201119174542/small"
				}
			},
			{
				type = "com.adobe.lightroom",
				subtype = "asset-added",
				catalog_id = "dc513417b7374775a2c071b679c6959b",
				space_id = "b44deae353c44887bbc1153b6317204f",
				asset = {
					id = "46ab60c9228c4c058bb00703218968a5",
					thumbnail_url = "https://photos-stage.adobe.io/v2/catalogs/dc513417b7374775a2c071b679c6959b/assets/46ab60c9228c4c058bb00703218968a5/revisions/f0dba2930c4e4048bfb0ccb6b8980960/renditions/7aa882caf3451143111589ce15b958be",
					subtype = "image"
				},
				album = {
					id = "79c2d76d0be643b49bda50af3622a1ea",
					name = "Sammlung Falckenberg"
				},
				person = {
					id = "b2d1cad69bf1f9c840e3b90cf6dfe7b5",
					full_name = "Kasper Koenig",
					thumbnail_url = "https://photos-stage.adobe.io/v2/avatars/b2d1cad69bf1f9c840e3b90cf6dfe7b5/20201119174542/small"
				}
			}
		},
		
		type = "com.adobe.lightroom",
		subtype = "asset-added",
		catalog_id = "dc513417b7374775a2c071b679c6959b",
		space_id = "b44deae353c44887bbc1153b6317204f",
		asset = {
			id = "69c13b869a1f4886b07073b06fbe0d15",
			thumbnail_url = "https://photos-stage.adobe.io/v2/catalogs/dc513417b7374775a2c071b679c6959b/assets/69c13b869a1f4886b07073b06fbe0d15/revisions/03b55c6818014b9c88e77696e07f362b/renditions/ae0c2797803317e96de8cb15fdcb5762",
			subtype = "image"
		},
		album = {
			id = "79c2d76d0be643b49bda50af3622a1ea",
			name = "Sammlung Falckenberg"
		},
		person = {
			id = "b2d1cad69bf1f9c840e3b90cf6dfe7b5",
			full_name = "Kasper Koenig",
			thumbnail_url = "https://photos-stage.adobe.io/v2/avatars/b2d1cad69bf1f9c840e3b90cf6dfe7b5/20201119174542/small"
		}
	}
	
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )

	local newRows = {
		{ notificationId, subtype, time, false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )
	
	rxTest:observe( notificationDb:query( {
			sql = "SELECT notificationId FROM notifications WHERE subtype = ?", "favorite"
		} ) )
		:expectDataWithinTime( 2, {{ notificationId }} )
	
	payload.notificationId = notificationId
	payload.subtype = subtype
	payload.time = time
	payload.read = false
	payload.visited = false
	
	return payload
	
end

--------------------------------------------------------------------------------

local function stripWobblyBits( notifications )

	local result = {}

	for i = 1, #notifications do
				
		local notification = notifications[ i ]
	
		notification.time = "time"
		
	end
	
	return result

end
--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestNotificationList( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local notificationDb = notificationDbSetUp( rxTest )

	local notificationObs = rxTest:observe( WFCatNotification.notificationList( notificationDb )
		:map( stripWobblyBits ) )

	rxTest:finally( function()
		notificationObs:dispose()
	end )

	notificationObs:expectData( {} )
	
	local commentNotification = WFCatNotification.DEBUG_synthesizeFieldsAndReverse(
		addOneCommentNotification( rxTest, notificationDb ) )
	
	local favoriteNotification = WFCatNotification.DEBUG_synthesizeFieldsAndReverse(
		addOneFavoriteNotification( rxTest, notificationDb ) )

	-- most recent on top
	notificationObs:expectDataWithinTime( 2, stripWobblyBits {
			commentNotification,
			favoriteNotification
		} )
	
	-- Verify access-request is NOT in the default allow list (it is added per-platform in clientSubtypeAllowList)
	local allowList = WFCatNotification.defaultSubtypeAllowList()
	rxTest:expectEqual( nil, allowList[ "access-request" ] )
	
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestNotificationListSynthesizedFields( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local notificationDb = notificationDbSetUp( rxTest )
	local notificationObs = rxTest:observe( WFCatNotification.notificationList( notificationDb ) )
	rxTest:finally( function()
		notificationObs:dispose()
	end )
	
	notificationObs:expectData( {} )

	local aggregatedAssetAdded = addOneAggregatedAssetAddedNotification( rxTest, notificationDb )

	-- synthesize the fields manually
	aggregatedAssetAdded[ 'asset-stack' ] = {
		{
			id = "46ab60c9228c4c058bb00703218968a5",
			thumbnail_url = "https://photos-stage.adobe.io/v2/catalogs/dc513417b7374775a2c071b679c6959b/assets/46ab60c9228c4c058bb00703218968a5/revisions/f0dba2930c4e4048bfb0ccb6b8980960/renditions/7aa882caf3451143111589ce15b958be",
		},
		{
			id = "69c13b869a1f4886b07073b06fbe0d15",
			thumbnail_url = "https://photos-stage.adobe.io/v2/catalogs/dc513417b7374775a2c071b679c6959b/assets/69c13b869a1f4886b07073b06fbe0d15/revisions/03b55c6818014b9c88e77696e07f362b/renditions/ae0c2797803317e96de8cb15fdcb5762"
		}
	}

	aggregatedAssetAdded.secondaryImageUI = aggregatedAssetAdded.secondaryImage
	
	-- and reverse the order
	aggregatedAssetAdded.aggregated_notifications[ 2 ], aggregatedAssetAdded.aggregated_notifications[ 1 ] =
		aggregatedAssetAdded.aggregated_notifications[ 1 ], aggregatedAssetAdded.aggregated_notifications[ 2 ]

	notificationObs:expectDataWithinTime( 2, {
		aggregatedAssetAdded
	} )

end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestNotificationUnreadCount( rxTest )

	local notificationDb = notificationDbSetUp( rxTest )
	
	local notificationUnreadCountObs = rxTest:observe( WFCatNotification.notificationUnreadCount( notificationDb ) )
	rxTest:finally( function()
		notificationUnreadCountObs:dispose()
	end )
	
	notificationUnreadCountObs:expectData( 0 )
	
	addOneCommentNotification( rxTest, notificationDb )

	notificationUnreadCountObs:expectDataWithinTime( 2, 1 )
	
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestSetReadNotification( rxTest )

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local notificationDb = notificationDbSetUp( rxTest )

	local notificationObs = rxTest:observe( WFCatNotification.notificationList( notificationDb ) )
	rxTest:finally( function()
		notificationObs:dispose()
	end )

	notificationObs:expectData( {} )
	
	local commentNotification = WFCatNotification.DEBUG_synthesizeFieldsAndReverse( 
		addOneCommentNotification( rxTest, notificationDb ) )
	local commentNotificationId = commentNotification.notificationId
	
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )
		
	rxTest:expectSingleValue( WFCatNotification.setReadNotification( notificationDb, { commentNotificationId } ), 1 )
	
	commentNotification.read = true
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )

	-- set to unread
	rxTest:expectSingleValue( WFCatNotification.setReadNotification( notificationDb, {}, { commentNotificationId } ), 1 )
	
	commentNotification.read = false
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )
	
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestSetVisitedNotification( rxTest )

	local notificationDb = notificationDbSetUp( rxTest )

	local notificationObs = rxTest:observe( WFCatNotification.notificationList( notificationDb ) )
	rxTest:finally( function()
		notificationObs:dispose()
	end )

	notificationObs:expectData( {} )
	
	local commentNotification = WFCatNotification.DEBUG_synthesizeFieldsAndReverse( 
		addOneCommentNotification( rxTest, notificationDb ) )
	local commentNotificationId = commentNotification.notificationId
	
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )
		
	rxTest:expectSingleValue( WFCatNotification.setVisitedNotification( notificationDb, { commentNotificationId } ), 1 )
	
	commentNotification.visited = true
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )

	-- set to unvisited
	rxTest:expectSingleValue( WFCatNotification.setVisitedNotification( notificationDb, {}, { commentNotificationId } ), 1 )
	
	commentNotification.visited = false
	notificationObs:expectDataWithinTime( 2, {
		commentNotification
	} )
	
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestNotificationInfoTable( rxTest )

	rxTest:setTimeLimit(10)

	local notificationDb = notificationDbSetUp( rxTest )
	
	rxTest:waitFor( notificationDb:bulkInsertOrReplace( "notificationInfo", 
															{{ "previousLink", "http://previousLink" }} ) )
	
	local notificationUnreadCountObs = rxTest:observe( WFCatNotification.notificationUnreadCount( notificationDb ) )
	rxTest:finally( function()
		notificationUnreadCountObs:dispose()
	end )
	
	notificationUnreadCountObs:expectData( 0 )
	
	rxTest:observe( notificationDb:query({
			sql = "SELECT value FROM notificationInfo WHERE key = ?",
			"previousLink"
		}))
		:expectDataWithinTime( 2, {{ "http://previousLink" }} )
		:dispose()
	
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestDeleteNotificationsOlderThan( rxTest )
	
	rxTest:setTimeLimit( 10 )
	
	local notificationDb = notificationDbSetUp( rxTest )
	
	local sevenDaysAgo = KSDate.shiftIso8601DateTime( KSDate.timeInIso8601Format(), - ( 7 * 24 * 60 * 60 ) )
	local tenDaysAgo = KSDate.shiftIso8601DateTime( KSDate.timeInIso8601Format(), - ( 10 * 24 * 60 * 60 ) )
	
	local notificationObs = rxTest:observe( WFCatNotification.notificationList( notificationDb ) )
	rxTest:finally( function()
		notificationObs:dispose()
	end )
	
	local favorite = WFCatNotification.DEBUG_synthesizeFieldsAndReverse(
		addOneFavoriteNotification( rxTest, notificationDb, sevenDaysAgo ) )
	local comment = WFCatNotification.DEBUG_synthesizeFieldsAndReverse(
		addOneCommentNotification( rxTest, notificationDb, tenDaysAgo ) )
	
	notificationObs:expectDataWithinTime( 2, {
			favorite,
			comment
		} )
	
	rxTest:waitFor( WFCatNotification.deleteNotificationsOlderThan( notificationDb, 15 ) )
	
	notificationObs:expectDataWithinTime( 2, {
			favorite,
			comment
		} )
	
	rxTest:waitFor( WFCatNotification.deleteNotificationsOlderThan( notificationDb, 9 ) )
	
	notificationObs:expectDataWithinTime( 2, {
			favorite,
		} )
		
	rxTest:waitFor( WFCatNotification.deleteNotificationsOlderThan( notificationDb, 5 ) )
	
	notificationObs:expectDataWithinTime( 2, { } )
		
end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestAccessRequestWithPrefetchedStatus( rxTest )

	if not WFPlatformInfo.isMobile() then return end

	rxTest:setTimeLimit( 10 )

	local notificationDb = notificationDbSetUp( rxTest )
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )
	
	-- Create a space_invite document
	local inviteId = KSIdGenerator.uuidInLowercaseHex()
	local inviteDoc = {
		_id = inviteId,
		type = "spaceinvite",
		subtype = "request",
		status = "open",
		role = "viewer",
		user = {
			id = KSIdGenerator.uuidInLowercaseHex()
		},
		space = {
			id = "test_space_id"
		},
		_serverProvidedMetadata = {
			created = "2024-01-01T00:00:00Z",
			updated = "2024-01-01T00:00:00Z"
		}
	}
	
	rxTest:waitFor( catalog:docStore():setDocValue( inviteDoc ) )
	
	-- Add access-request notification
	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "access-request",
		catalog_id = "test_catalog_id",
		space_id = "test_space_id",
		targetDestination = "invite",
		primaryImage = "person",
		primaryImageUI = "person",
		text = "John Doe wants to join:",
		subtext = "Vacation Photos",
		invite_access_request = {
			id = inviteId,
			user_id = "user_123"
		},
		album = {
			id = "album_456",
			name = "Vacation Photos"
		},
		person = {
			id = "person_789",
			full_name = "John Doe",
			thumbnail_url = "https://example.com/avatar.jpg"
		}
	}
	
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )
	local newRows = {
		{ notificationId, "access-request", KSDate.timeInIso8601Format(), false, payloadJsonString, false, true }
	}
	
	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )
	
	-- Get notifications with pre-fetched status and verify
	-- Pass the mobile allow list explicitly since defaultSubtypeAllowList excludes access-request
	local mobileAllowList = WFCatNotification.defaultSubtypeAllowList()
	mobileAllowList[ 'access-request' ] = true

	local notifications = rxTest:getFirstValue(
		WFCatNotification.notificationListWithAccessRequestStatus( catalog, notificationDb, mobileAllowList ) )

	rxTest:expectEqual( 1, #notifications )

	local notif = notifications[ 1 ]

	-- Verify basic notification fields
	rxTest:expectEqual( "access-request", notif.subtype )
	rxTest:expectEqual( "John Doe", notif.person.full_name )
	rxTest:expectEqual( "Vacation Photos", notif.album.name )

	-- Verify ANS-provided invite info
	rxTest:expectNotEqual( nil, notif.invite_access_request )
	rxTest:expectEqual( inviteId, notif.invite_access_request.id )

	-- Verify pre-fetched status
	rxTest:expectNotEqual( nil, notif.access_request_status )
	rxTest:expectEqual( inviteId, notif.access_request_status.id )
	rxTest:expectEqual( "open", notif.access_request_status.status )
	rxTest:expectEqual( "viewer", notif.access_request_status.role )
	rxTest:expectEqual( true, notif.access_request_status.isPending )
	rxTest:expectNotEqual( nil, notif.access_request_status.created )
	rxTest:expectNotEqual( nil, notif.access_request_status.updated )

end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestAccessRequestWithUnresolvableInviteIsDeleted( rxTest )

	if not WFPlatformInfo.isMobile() then return end

	rxTest:setTimeLimit( 10 )

	local notificationDb = notificationDbSetUp( rxTest )
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Do NOT insert an invite doc into the doc store - simulates a deleted/rejected invite

	-- Add access-request notification referencing the missing invite
	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local inviteId = KSIdGenerator.uuidInLowercaseHex()
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "access-request",
		catalog_id = "test_catalog_id",
		space_id = "test_space_id",
		targetDestination = "invite",
		primaryImage = "person",
		primaryImageUI = "person",
		text = "Jane Doe wants to join:",
		subtext = "Summer Photos",
		invite_access_request = {
			id = inviteId,
			user_id = "user_456"
		},
		album = {
			id = "album_789",
			name = "Summer Photos"
		},
		person = {
			id = "person_123",
			full_name = "Jane Doe",
			thumbnail_url = "https://example.com/avatar2.jpg"
		}
	}

	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )
	local newRows = {
		{ notificationId, "access-request", KSDate.timeInIso8601Format(), false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )

	-- Pass the mobile allow list explicitly since defaultSubtypeAllowList excludes access-request
	local mobileAllowList = WFCatNotification.defaultSubtypeAllowList()
	mobileAllowList[ 'access-request' ] = true

	-- Call notificationListWithAccessRequestStatus
	local notifications = rxTest:getFirstValue(
		WFCatNotification.notificationListWithAccessRequestStatus( catalog, notificationDb, mobileAllowList ) )

	rxTest:expectEqual( 0, #notifications )

	-- Verify notification has been deleted from the DB
	local remainingNotifications = rxTest:getFirstValue(
		WFCatNotification.notificationList( notificationDb, mobileAllowList ):take( 1 ) )

	rxTest:expectEqual( 0, #remainingNotifications )

end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestDesktopNotificationListUnaffectedByAccessRequestPrefetch( rxTest )

	if not WFPlatformInfo.isDesktop then return end

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local notificationDb = notificationDbSetUp( rxTest )
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Insert a regular comment notification
	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "comment",
		targetDestination = "asset",
		primaryImage = "asset",
		text = "Someone commented on your photo",
	}
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )
	local newRows = {
		{ notificationId, "comment", KSDate.timeInIso8601Format(), false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )

	local allowList = WFCatNotification.defaultSubtypeAllowList()
	local notifications = rxTest:getFirstValue(
		WFCatNotification.notificationListWithAccessRequestStatus( catalog, notificationDb, allowList ) )

	-- Notification should be returned without access_request_status
	rxTest:expectEqual( 1, #notifications )
	rxTest:expectEqual( "comment", notifications[ 1 ].subtype )
	rxTest:expectEqual( nil, notifications[ 1 ].access_request_status )

end

--------------------------------------------------------------------------------

function WFCatNotificationTest.rxTestDesktopAccessRequestNotificationExcluded( rxTest )

	if not WFPlatformInfo.isDesktop then return end

	rxTest:setTimeLimit( TEST_TIMEOUT )

	local notificationDb = notificationDbSetUp( rxTest )
	local catalog = WFCatMockCatalog.createFakeWFCatalog( rxTest )

	-- Insert an access-request notification
	local notificationId = KSIdGenerator.uuidInLowercaseHex()
	local payload = {
		type = "com.adobe.lightroom",
		subtype = "access-request",
		targetDestination = "invite",
		text = "John Doe wants to join:",
		invite_access_request = {
			id = KSIdGenerator.uuidInLowercaseHex(),
			user_id = "user_123"
		},
	}
	local payloadJsonString = KSJsonEncoder.prettyPrint( payload )
	local newRows = {
		{ notificationId, "access-request", KSDate.timeInIso8601Format(), false, payloadJsonString, false, true }
	}

	rxTest:waitFor( notificationDb:bulkInsert( "notifications", newRows ) )

	-- Desktop allow list does not include access-request
	local allowList = WFCatNotification.defaultSubtypeAllowList()
	rxTest:expectEqual( nil, allowList[ 'access-request' ] )

	local notifications = rxTest:getFirstValue(
		WFCatNotification.notificationListWithAccessRequestStatus( catalog, notificationDb, allowList ) )

	-- access-request notification must be excluded on Desktop
	rxTest:expectEqual( 0, #notifications )

end

--==============================================================================

return WFRxTestCase.wrapSuite( 'WFCatNotificationTest', WFCatNotificationTest )
