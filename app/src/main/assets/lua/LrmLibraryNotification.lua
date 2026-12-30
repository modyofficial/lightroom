--[[----------------------------------------------------------------------------

LrmLibraryNotification.lua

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

--==============================================================================

local Rx = require 'Rx'

--------------------------------------------------------------------------------

local LrmLibraryNotification = {}

--------------------------------------------------------------------------------

function LrmLibraryNotification.notificationUnreadCountModel( self )

	local unreadCount = self.catalog:getSyncClientStream()
		:flatMapLatest( function( syncClient )
			return syncClient and syncClient:notificationUnreadCount()
				or Rx.Observable.just( 0 )
		end )

	return {
		value = unreadCount
	}

end

--------------------------------------------------------------------------------

function LrmLibraryNotification.notificationListModel( self )

	local result = self._wfCatalogStream
		
		:flatMap( function( wfCatalog )
		
			local freezeObservable = Rx.ReplaySubject( 0 )
		
			return self._syncManagerActivityControlObs
				:map( function( shouldSync, ... )
					return shouldSync
				end )
				:distinctUntilChanged()
				:flatMapLatest( function( shouldSync )

					local syncClient = self.catalog:getSyncClient()
					if not syncClient then
						return Rx.Observable.just( {}, true )
					end

					if not shouldSync then
						return syncClient:notificationList()
							:map( function( notificationList )
								return notificationList, true
							end )
					else
						local waitUntilSyncCycleComplete = true
						return syncClient:notificationList( waitUntilSyncCycleComplete )
					end

				end )
				:takeUntil( freezeObservable )
				:map( function( notificationList, offlineOrSyncCycleComplete )
					
					if offlineOrSyncCycleComplete then
						freezeObservable:onNext( true )
					end
				
					return notificationList
					
				end )
				
		end )

	return {
		value = result
	}

end

--------------------------------------------------------------------------------

function LrmLibraryNotification.setReadNotificationModel( self, notificationMarkRead, optNotificationMarkUnread )

	local result = self._wfCatalogStream

		:flatMap( function( wfCatalog )

			return self._syncManagerActivityControlObs
				:take( 1 )
				:filter( function( shouldSync, ... )
					return shouldSync
				end )
				:flatMap( function()

					local syncClient = self.catalog:getSyncClient()
					if syncClient then
						return syncClient:setReadNotification( notificationMarkRead, optNotificationMarkUnread )
					else
						return Rx.Observable.empty()
					end

				end )

		end )

	return {
		value = result
	}

end

--------------------------------------------------------------------------------

function LrmLibraryNotification.setVisitedNotificationModel( self, notificationMarkVisited, optNotificationMarkUnvisited )

	local result = self._wfCatalogStream

		:flatMap( function( wfCatalog )

			return self._syncManagerActivityControlObs
				:take( 1 )
				:filter( function( shouldSync, ... )
					return shouldSync
				end )
				:flatMap( function()

					local syncClient = self.catalog:getSyncClient()
					if syncClient then
						return syncClient:setVisitedNotification( notificationMarkVisited, optNotificationMarkUnvisited )
					else
						return Rx.Observable.empty()
					end

				end )

		end )

	return {
		value = result
	}

end

--------------------------------------------------------------------------------

function LrmLibraryNotification.notificationKillSwitchModel( self )

	local killSwitch = self.catalog:getSyncClientStream()
		:flatMapLatest( function( syncClient )
			return syncClient and syncClient:notificationKillSwitch()
				or Rx.Observable.just( false )
		end )

	return {
		value = killSwitch
	}

end

--==============================================================================

return LrmLibraryNotification
