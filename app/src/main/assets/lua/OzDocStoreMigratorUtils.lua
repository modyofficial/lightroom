--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2015 Adobe Systems Incorporated
All Rights Reserved.

NOTICE: All information contained herein is, and remain the property of
Adobe Systems Incorporated and its suppliers, if any. The intellectual and
technical concepts contained herein are proprietary to Adobe Systems
Incorporated and its suppliers and may be covered by U.S. and Foreign
Patents, patents in process, and are protected by trade secret or copyright
law.  Dissemination of this information or reproduction of this material is
strictly forbidden unless prior written permission is obtained from
Adobe Systems Incorporated.

This files contains utilities for the OzDocStoreMigratorTest.

----------------------------------------------------------------------------]]--

local KSPathUtils = require "KSPathUtils"

	-- WF.core.table
local WFTableArchiving = require 'WFTableArchiving'

local tableToString = assert( WFTableArchiving.tableToString )

local OzDocStoreMigratorUtils = {}

--------------------------------------------------------------------------------

local valueFnEnv = {} -- disallow all function calls

--------------------------------------------------------------------------------

 function OzDocStoreMigratorUtils.contentFromFlattenedValue( value )

	-- Lightweight sandboxing. The one potentially malicious piece of code
	-- somebody could inject (and they'd have to do it directly into the
	-- SQLite database) would be to put an infinite loop here.
	-- Some more potentially valuable approaches we could take are
	-- described in http://lua-users.org/wiki/SandBoxes.

	local valueFn = loadstring( 'return ' .. value )
	assert( type( valueFn ) == 'function' )
	setfenv( valueFn, valueFnEnv ) -- disallow all function calls

	return valueFn()

end

--------------------------------------------------------------------------------

function OzDocStoreMigratorUtils.getTestDataDocStorePath( name, externalPath )
	local dbPath
	
	if externalPath then
		dbPath = externalPath
	else
		dbPath = KSPathUtils.getStandardFilePath( 'testdata' )
		dbPath = KSPathUtils.child( dbPath, 'old-oz-docstore-migrator' )
	end
		
	dbPath = KSPathUtils.child( dbPath, name .. '.ozdocstore' )
	
	return dbPath
end

--------------------------------------------------------------------------------

function OzDocStoreMigratorUtils.writeFullV2Document( docStore, doc )
	
	docStore._exec( docStore._db, [[INSERT INTO docs( fullDocId ) VALUES( ? )]], doc.doc.fullDocId )

	doc.doc.localDocId = docStore._db:getLastInsertRowId()
	doc.label.localDocId = doc.doc.localDocId

	-- what to do about the parentRevSeq?

	local current

	for i, rev in ipairs( doc.revs ) do

		if not rev.revId then
			error("nil revId")
		end

		current = 0
		if i == #doc.revs then
			current = 1
		end

		docStore._exec( docStore._db,
			  [[INSERT INTO revs( localDocId, revId, current, deleted, content )
					VALUES( ?, ?, ?, ?, ? )]],
			  doc.doc.localDocId,
			  rev.revId,
			  current,
			  rev._deleted and 1 or 0,
			  tableToString( rev.content ) )
			  
		rev.sequence = docStore._db:getLastInsertRowId()
		doc.doc.mostRecentRevSequence = rev.sequence
		doc.doc.winningRevSequence = rev.sequence
		doc.label.revSeq = rev.sequence
	end

	docStore._exec( docStore._db,
		[[UPDATE docs
					SET winningRevSequence = ?,
						mostRecentRevSequence = ?,
						deleted = ?,
						hasConflicts = ?,
						annotation = ?
					WHERE localDocId = ?]],
			doc.doc.mostRecentRevSequence,
			doc.doc.winningRevSequence,
		  	(doc.doc.deleted == true or doc.doc.deleted == 1) and 1 or 0,
		  	doc.doc.hasConflicts == true and 1 or 0,
		  	tableToString( doc.doc.annotation ) ,
		  	doc.doc.localDocId )
	
	docStore._exec( docStore._db,
		  [[INSERT INTO labels( localDocId, revSequence, name )
				VALUES( ?, ?, ? )]],
		  doc.label.localDocId,
		  doc.label.revSequence,
		  doc.label.name )
				
end


-------------------------------------------------------------------------------

return OzDocStoreMigratorUtils
