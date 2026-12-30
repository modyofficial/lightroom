--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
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

	-- RxLua
local Rx = require 'Rx'

	-- WF.core.rxlua
local WFRxRunUntilDone = require 'WFRxRunUntilDone'


	-- WF.core.utils
local WFCloseSupport = require 'WFCloseSupport'
local WFArguments = require 'WFArguments'
local WFPlatformInfo = require 'WFPlatformInfo'

	-- WF.oz_client.managed_catalog
local WFCatalog = require 'WFCatalog'
local WFCatUser = require 'WFCatUser'
local WFCatSpec = require 'WFCatSpec'
local WFCatVolumeAgent = require 'WFCatVolumeAgent'
local WFCatPendingCommitHandler = require 'WFCatPendingCommitHandler'
local WFCatSyncAutoDeleter = require 'WFCatSyncAutoDeleter'

	-- WF.oz_client.doc_store
local OzCatalogServiceViaWFCatalog = require "OzCatalogServiceViaWFCatalog"


--------------------------------------------------------------------------------

local check = assert( WFArguments.check )
local runUntilDone = assert( WFRxRunUntilDone )

--------------------------------------------------------------------------------

local LrmLocalClientImp = {

	_catalog = false,
		-- (WFCatalog)

	_catalogPath = false,
		-- (string)

	_purgeAgent = false,
		-- (WFCatVolumeAgent)

	_purgeAgentStream = false,
		-- (ReplaySubject) Fires with the purge agent, once it has been initialized.

	_pendingCommitHandler = false,
		-- (WFCatPendingCommitHandler)

	_autoDeleter = false,
		-- (WFCatSyncAutoDeleter)

	WFCloseSupport.addCloseSupportMethods,

}

--------------------------------------------------------------------------------

function LrmLocalClientImp:__init( options )

	check( 'LrmLocalClientImp', 'table' )

	-- Extract required options
	local serverBase = assert( options.serverBase )
	local userId = assert( options.userId )
	local userInfoCacheFolder = assert( options.userInfoCacheFolder )
	local catalogId = assert( options.catalogId )
	local localCatalogId = options.localCatalogId
	local rootCatalogPath = assert( options.rootCatalogPath )
	local docStorePath = assert( options.docStorePath )
	local catalogPath = assert( options.catalogPath )
	local indexSpecScript = assert( options.indexSpecScript )

	-- Create WFCatUser, WFCatSpec, and WFCatalog like WFCatSyncClientBase does
	local user = WFCatUser( serverBase, userId, userInfoCacheFolder )
	local catSpec = WFCatSpec( user, catalogId, localCatalogId )

	local catArgs = {
		docStorePath = docStorePath,
		indexSpecScript = indexSpecScript,
		noCatalogSearch = true,
	}

	local catalog = WFCatalog( catSpec, rootCatalogPath, catArgs )
	local ozCatalog = OzCatalogServiceViaWFCatalog( Rx.Observable.just( catalog ) )

	self._catalog = catalog
	self._catalogPath = catalogPath

	-- Initialize purge agent stream
	self._purgeAgentStream = Rx.ReplaySubject( 1 )
	self._purgeAgentStream:onNext( false )

	local function trackPurgeAgent( purgeAgent )

		self._purgeAgentStream:onNext( purgeAgent )

		self:setOwned {
			_purgeAgent = purgeAgent,
		}

	end

	local purgeAgent
	local pendingCommitHandler
	local autoDeleter

	if WFPlatformInfo.isAndroid then

		ozCatalog:getDataCache()

			:map( function( dataCache )

				purgeAgent = WFCatVolumeAgent( catalog, catalogPath, nil, nil, dataCache )
				trackPurgeAgent( purgeAgent )

				pendingCommitHandler = WFCatPendingCommitHandler( catalog, purgeAgent )
				pendingCommitHandler:startCleanTask()

				-- Setup the Auto Deleter for Cascade Document Deletions

				autoDeleter = WFCatSyncAutoDeleter( catalog, nil, dataCache )

				self:setOwned {
					_autoDeleter = autoDeleter,
					_pendingCommitHandler = pendingCommitHandler,
				}

			end )

			:call( runUntilDone )

	else

		purgeAgent = WFCatVolumeAgent( catalog, catalogPath )
		trackPurgeAgent( purgeAgent )

		pendingCommitHandler = WFCatPendingCommitHandler( catalog, purgeAgent )
		pendingCommitHandler:startCleanTask()

		-- Setup the Auto Deleter for Cascade Document Deletions

		autoDeleter = WFCatSyncAutoDeleter( catalog )

		self:setOwned {
			_autoDeleter = autoDeleter,
			_pendingCommitHandler = pendingCommitHandler,
		}

	end

end

--------------------------------------------------------------------------------

local function getPurgeAgent( self )

	return self._purgeAgentStream

		:filter( function( purgeAgent )
			return not not purgeAgent
		end )

		:take( 1 )

		:replay( nil, 1 )

		:refCount()

end

--------------------------------------------------------------------------------

--[[!
	\brief Starts the purge agent.
	\return Observable<boolean> Fires with true once complete.
--]]

function LrmLocalClientImp:startContinuousPurge()

	check( 'LrmLocalClientImp' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:start()
		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Stops the purge agent.
	\return Observable<boolean> Fires with true once complete.
--]]

function LrmLocalClientImp:stopContinuousPurge()

	check( 'LrmLocalClientImp' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:stop()
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Force the purge agent to purge all purgeable binaries within the
			photo cache.

	\return Observable<true> Fires with true upon completion.

--]]

function LrmLocalClientImp:purgeImmediately()

	check( 'LrmLocalClientImp' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:clearCache()
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Ask the volume agent to provide n bytes of free space.

	\param desc (string) description of operation to use for debugging and diagnostic logs
	\param bytes (number) The number of bytes needed.
	\param forcePurge (boolean) If true, this API will purge binaries to make
		space, even if the resulting amount of free space is less than
		the requested bytes. If false or nil, this API will _only_ perform any
		purging in the event that the amount of space able to reclaimed
		is the equal to or greater than the requested bytes.

	\return Observable<number> The amount of free space, in bytes, that can be provided.

--]]

function LrmLocalClientImp:tryToClaimSpace( desc, bytes, forcePurge )

	check( 'LrmLocalClientImp', 'string', 'number', '?boolean' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:tryToClaimSpace( desc, bytes, forcePurge )
		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Updates the target cache size.
	\param targetCacheSize (number)
	\return Observable<boolean> Fires with true once complete.
--]]

function LrmLocalClientImp:setPhotoCacheSize( targetCacheSize )

	check( 'LrmLocalClientImp', 'number' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:setPhotoCacheSize( targetCacheSize )
		end )

end

--------------------------------------------------------------------------------

--[[!
	\brief Get the maximum size of the photo cache.
	\return Observable<number> Size in bytes.
--]]

function LrmLocalClientImp:getMaximumPhotoCacheSize()

	check( 'LrmLocalClientImp' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:getMaximumPhotoCacheSize()
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Purge an external develop settings file from disk if it has no
		references.

	\param externalDevelopSettingsFilename (string) File name.

	\return Observable<boolean> Fires with true once complete.

--]]

function LrmLocalClientImp:maybePurgeExternalDevelopSettingsFile( externalDevelopSettingsFilename )

	check( 'LrmLocalClientImp', '+string' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:maybePurgeExternalDevelopSettingsFile( externalDevelopSettingsFilename )
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Adds an asset to a ring buffer. Entries within the ring buffer are
		protected from purge. The ring buffer has a fixed size, and the oldest
		entries are cleared when the ring buffer grows too large.

	The primary use case for this API is to protect recently accessed and/or
		downloaded assets from purge.

	\param assetId (+string|number) The asset doc Id or local Id.

	\return Observable<boolean> Fires with true once complete.

--]]

function LrmLocalClientImp:addToProtectedRingBuffer( assetId )

	check( 'LrmLocalClientImp', '+string|number' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:addToProtectedRingBuffer( assetId )
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Protect a list of assets from various WF operations. This includes
		purge, as well as other tasks that should only operate on assets that
		are not currently in use.

		This API should be used during edit, and with operations such as export
		to prevent certain required binaries from being removed from the system.

	\param assetIds (table) A table containing asset ids or local ids.

	\return Observable<boolean> Fires with true once complete.

--]]

function LrmLocalClientImp:lockAssets( assetIds )

	check( 'LrmLocalClientImp', 'table' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:protectFromPurge( assetIds )
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Releases protection for the specific assets.
		See LrmLocalClientImp.lockAssets for more info.

	\param assetIds (table) A table containing asset ids or local ids.

	\return Observable<boolean> Fires with true once complete.

--]]

function LrmLocalClientImp:unlockAssets( assetIds )

	check( 'LrmLocalClientImp', 'table' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:releaseProtectionFromPurge( assetIds )
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Returns a stream that fires periodically with the status of the disk.
	\return (Rx ReplaySubject) Each event is a table containing the following:

		{
			isOutOfSpace = <boolean>,
			isOverTargetDiskSpaceUsage = <boolean>,
			remainingSpace = <bytes>
		}

--]]

function LrmLocalClientImp:getVolumeStatusStream()

	check( 'LrmLocalClientImp' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:getVolumeStatusStream()
		end )

end

--------------------------------------------------------------------------------

--[[!

	\brief Returns a stream that fires when a preset or profile is deleted.

	\return Observable<table> Fires with deletion events.

--]]

function LrmLocalClientImp:getDeleteFeedCallback()

	check( 'LrmLocalClientImp' )

	if self._purgeAgent then

		return self._purgeAgent:getPresetProfileDeletionStream()

	end

	return Rx.Observable.empty()

end

--------------------------------------------------------------------------------

--[[!
	\brief Sets the binary strategy for the purge agent.
	\param strategy (string) The binary strategy to use.
	\return Observable<boolean> Fires with true once complete.
--]]

function LrmLocalClientImp:setBinaryStrategy( strategy )

	check( 'LrmLocalClientImp', '+string' )

	return getPurgeAgent( self )
		:flatMap( function( purgeAgent )
			return purgeAgent:setBinaryStrategy( strategy )
		end )

end

--------------------------------------------------------------------------------

function LrmLocalClientImp:getSQLiteFatalErrorCodeStream()

	check( 'LrmLocalClientImp' )

	local docStore = self._catalog:docStore()
	local indexStore = self._catalog:indexStore()

	return Rx.Observable.merge(
			docStore:getSQLiteFatalErrorCodeStream(),
			indexStore:getSQLiteFatalErrorCodeStream() )

end

--------------------------------------------------------------------------------

function LrmLocalClientImp:close()

	check( 'LrmLocalClientImp' )

	if self._purgeAgentStream then
		self._purgeAgentStream:dispose()
		self._purgeAgentStream = nil
	end

end

--------------------------------------------------------------------------------

return Rx.Class( 'LrmLocalClientImp', LrmLocalClientImp )
