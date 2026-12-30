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

	-- WF.core.utils
local WFCloseSupport = require 'WFCloseSupport'
local WFArguments = require 'WFArguments'
local WFLogger = require 'WFLogger'

	-- WF.core.lua
local WFWorkerThread = require 'WFWorkerThread'

	-- WF.core.table
local WFTableArchiving = require 'WFTableArchiving'

--------------------------------------------------------------------------------

local check = assert( WFArguments.check )

local logger = WFLogger( 'LrmLocalClient' )

--------------------------------------------------------------------------------

local localClientMethods = {

	_localClientImp = false,
		-- (WFWorkerThread)

	WFCloseSupport.addCloseSupportMethods,

}

--------------------------------------------------------------------------------

function localClientMethods:__init( wfCatalog, optIndexSpecScript )

	check( 'LrmLocalClient', 'WFCatalog', '+string|nil' )

	optIndexSpecScript = optIndexSpecScript or 'WFCatIndexDefinitions.lua'

	-- Extract serializable information from wfCatalog
	local options = {
		serverBase = wfCatalog:ozUser():serverBaseUrl(),
		userId = wfCatalog:ozUserId(),
		userInfoCacheFolder = wfCatalog:ozUser():userInfoCacheFolder(),
		catalogId = wfCatalog:ozCatalogId(),
		localCatalogId = wfCatalog:localCatalogId(),
		rootCatalogPath = wfCatalog:fileSpec():rootPath(),
		docStorePath = wfCatalog:fileSpec():docStorePath(),
		catalogPath = wfCatalog:fileSpec():catalogPath(),
		indexSpecScript = optIndexSpecScript
	}

	-- Serialize options
	local optionsString = WFTableArchiving.tableToString( options )

	-- Create worker thread
	self:setOwned {
		_localClientImp = WFWorkerThread( 'LrmLocalClientMessageProcessor.lua', optionsString )
	}

	-- Register for cleanup
	WFCloseSupport.mustClose( self )

end

--------------------------------------------------------------------------------

function localClientMethods:__index( k )

	if not k then
		return
	end

	local localClientImpFn = function( _, ... )

		-- Guard: check if worker thread is closed
		if WFCloseSupport.hasBeenOrWillBeClosed( self._localClientImp ) then
			logger:warnf( "LrmLocalClient:%s called after close, returning empty Observable", k )
			return Rx.Observable.empty()
		end

		-- Delegate to worker thread
		logger:infof( "Now calling LrmLocalClientImp:%s via LrmLocalClient", k )
		return self._localClientImp:request( k, ... )

	end

	return localClientImpFn

end

--------------------------------------------------------------------------------

return Rx.Class( 'LrmLocalClient', localClientMethods )
