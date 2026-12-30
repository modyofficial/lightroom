--[[----------------------------------------------------------------------------

WFCatPersonTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2017 Adobe Systems Incorporated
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

	-- WF.core.string
local KSStringUtils = require 'KSStringUtils'

	-- WF.oz_client.managed_catalog
local WFCatMockCatalog = require 'WFCatMockCatalog'
local WFCatPerson = require 'WFCatPerson'

--------------------------------------------------------------------------------

local createFakeWFCatalog = WFCatMockCatalog.createFakeWFCatalog

--==============================================================================

local WFCatPersonTest = {}

--------------------------------------------------------------------------------

local function getPeopleList( wfCatalog, quiesceUntilUpToDate )
	return wfCatalog:indexStore():query {
		sql = [[SELECT docId, personId, parentId, hidden, name
				FROM person]],
		quiesceUntilUpToDate = quiesceUntilUpToDate,
	}
	:map( function( rows )
		local people = {}
		for i, row in ipairs( rows ) do
			local person = {}
			person.id = row[ 1 ]
			person.personId = row[ 2 ]
			person.parentId = row[ 3 ]
			person.hidden = row[ 4 ] ~= 0
			person.name = row[ 5 ]
			
			people[ #people + 1 ] = person
		end
	
		return people
	end )
end

--------------------------------------------------------------------------------

function WFCatPersonTest.rxTestAddPersons( rxTest )

	rxTest:setTimeLimit( 50 )

	local fakeWFCatalog = createFakeWFCatalog( rxTest )

	local personList = {
		{ 
			name = 'John',
			uuid = '1',
			hidden = false,
			cover = "a"
		},
		{ 
			name = 'Jane',
			uuid = '2',
			hidden = false,
			cover = "b"
		},
	}
	
	local addedDocs = rxTest:getFirstValue(
		WFCatPerson.addPersons( fakeWFCatalog, personList )
			:flatMap( function( )
				return fakeWFCatalog:docStore():changedDocs { fromChangeCounter = 1 }
			end ) )
	
	
	assert( addedDocs and #addedDocs == 2, "Persons documents not added" )
	assert( addedDocs[ 1 ].name == 'John', "Person name has not been added correctly" )
	assert( addedDocs[ 2 ].name == 'Jane', "Person name has not been added correctly" )
	assert( addedDocs[ 2 ]._id == '2', "Person uuid has not been added correctly" )

end

--------------------------------------------------------------------------------

function WFCatPersonTest.rxTestBasicPerson( rxTest )
	
	rxTest:setTimeLimit( 60 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local peopleData = rxTest:observe( getPeopleList( wfCatalog, true ) )

	local personList = {
		{ 
			name = 'John',
			uuid = 'ca09100b9fe0ba5c14e784e886642604',
			hidden = false,
			cover = "a"
		},
		{ 
			name = 'Jane',
			uuid = 'ca09100b9fe0ba5c14e784e886642605',
			hidden = false,
			cover = "b"
		},
	}
	rxTest:waitFor( WFCatPerson.addPersons( wfCatalog, personList ) )
	
	local expectedPeopleData = {
		{
			name = 'John',
			personId = 'ca09100b9fe0ba5c14e784e886642604',
			hidden = false,
			id = 1
		},
		{
			name = 'Jane',
			personId = 'ca09100b9fe0ba5c14e784e886642605',
			hidden = false,
			id = 2
		}
	}
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	rxTest:waitFor( WFCatPerson.updatePersonName( wfCatalog, "ca09100b9fe0ba5c14e784e886642605", "Mary" ) )
	expectedPeopleData[ 2 ].name = 'Mary'
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	local peopleIdNames = {
		{
			id = 2,
			name = "Jill"
		},
		{
			id = 1,
			name = "Jill"
		},
	}
	rxTest:waitFor( WFCatPerson.updatePeopleName( wfCatalog, peopleIdNames ) )
	expectedPeopleData[ 1 ].name = 'Jill'
	expectedPeopleData[ 2 ].name = 'Jill'
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	rxTest:waitFor( WFCatPerson.updatePersonName( wfCatalog, "ca09100b9fe0ba5c14e784e886642605", nil ) )
	expectedPeopleData[ 2 ].name = nil
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	rxTest:waitFor( WFCatPerson.hidePerson( wfCatalog, "ca09100b9fe0ba5c14e784e886642605", true ) )
	expectedPeopleData[ 2 ].hidden = true
	peopleData:expectDataWithinTime( 5, expectedPeopleData )

	local hidemap = {}
	hidemap["ca09100b9fe0ba5c14e784e886642604"] = true
	hidemap["ca09100b9fe0ba5c14e784e886642605"] = false
	rxTest:waitFor( WFCatPerson.hidePeople( wfCatalog, hidemap ) )
	expectedPeopleData[ 1 ].hidden = true
	expectedPeopleData[ 2 ].hidden = false
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	local personList2 = {
		{ 
			name = 'John',
			uuid = 'ca09100b9fe0ba5c14e784e886642606',
			hidden = false,
			cover = "b"
		},
		{ 
			name = 'Jane',
			uuid = 'ca09100b9fe0ba5c14e784e886642607',
			hidden = false,
			cover = "b"
		},
	}
	rxTest:waitFor( WFCatPerson.addPersons( wfCatalog, personList2 ) )
	

	local data = {
			name = 'Hello',
			personId = 'ca09100b9fe0ba5c14e784e886642606',
			hidden = false,
			id = 3
		}
	expectedPeopleData[ #expectedPeopleData + 1 ] = data
	
	local data1 = {
			name = 'World',
			personId = 'ca09100b9fe0ba5c14e784e886642607',
			hidden = false,
			id = 4
		}
	expectedPeopleData[ #expectedPeopleData + 1 ] = data1
	
	local personIds = {}
	personIds[1] = "ca09100b9fe0ba5c14e784e886642606"
	personIds[2] = 'ca09100b9fe0ba5c14e784e886642607'
	personIds[3] = "ca09100b9fe0ba5c14e784e886642604"
	rxTest:waitFor( WFCatPerson.shallowMergePeople( wfCatalog, "ca09100b9fe0ba5c14e784e886642604", personIds, 'Matt' ) )
	expectedPeopleData[ 1 ].name = 'Matt'
	expectedPeopleData[ 3 ].name = 'Matt'
	expectedPeopleData[ 3 ].parentId = "ca09100b9fe0ba5c14e784e886642604"
	expectedPeopleData[ 4 ].name = 'Matt'
	expectedPeopleData[ 4 ].parentId = "ca09100b9fe0ba5c14e784e886642604"
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	personIds = {
		{
			id = 3,
			name = "Matt"
		},
		{
			id = 4,
			name = "Matt"
		}
	}
	rxTest:waitFor( WFCatPerson.splitPeople( wfCatalog, personIds ) )
	expectedPeopleData[ 3 ].parentId = nil
	expectedPeopleData[ 4 ].parentId = nil
	peopleData:expectDataWithinTime( 5, expectedPeopleData )
	
	peopleData:dispose()
end

--------------------------------------------------------------------------------

-- WF-2939: person names are user-supplied single-line fields. Control
-- characters must be stripped at create and rename (single + bulk) before the
-- name is written into the synced person document.

function WFCatPersonTest.rxTestSanitizesPersonName( rxTest )

	rxTest:setTimeLimit( 60 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local personList = {
		{
			name = "Jo\1hn\127",
			uuid = 'ca09100b9fe0ba5c14e784e886642604',
			hidden = false,
		},
	}

	-- Create strips control characters from the name.
	local addedDocs = rxTest:getFirstValue(
		WFCatPerson.addPersons( wfCatalog, personList )
			:flatMap( function()
				return wfCatalog:docStore():changedDocs { fromChangeCounter = 1 }
			end ) )

	rxTest:expectEqual( "John", addedDocs[ 1 ].name )

	-- Single rename strips control characters.
	rxTest:waitFor( WFCatPerson.updatePersonName( wfCatalog, 'ca09100b9fe0ba5c14e784e886642604', "Ma\2ry\r" ) )
	local renamedDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( 'ca09100b9fe0ba5c14e784e886642604' ) )
	rxTest:expectEqual( "Mary", renamedDoc.name )

	-- Bulk rename strips control characters.
	rxTest:waitFor( WFCatPerson.updatePeopleName( wfCatalog,
		{ { id = 'ca09100b9fe0ba5c14e784e886642604', name = "Sa\9m\1" } } ) )
	local bulkDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( 'ca09100b9fe0ba5c14e784e886642604' ) )
	rxTest:expectEqual( "Sam", bulkDoc.name )

end

--------------------------------------------------------------------------------

-- WF-2939: shallowMergePeople writes the merged-bucket name onto both the parent
-- and the merged-in person documents on the sync write path, so control
-- characters must be stripped from the supplied name before it is persisted.

function WFCatPersonTest.rxTestShallowMergeSanitizesPersonName( rxTest )

	rxTest:setTimeLimit( 60 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local parentId = 'ca09100b9fe0ba5c14e784e886642604'
	local mergedId = 'ca09100b9fe0ba5c14e784e886642605'

	local personList = {
		{
			name = 'John',
			uuid = parentId,
			hidden = false,
		},
		{
			name = 'Jane',
			uuid = mergedId,
			hidden = false,
		},
	}
	rxTest:waitFor( WFCatPerson.addPersons( wfCatalog, personList ) )

	local personIds = { parentId, mergedId }
	rxTest:waitFor( WFCatPerson.shallowMergePeople( wfCatalog, parentId, personIds, "Ma\1tt\127" ) )

	-- The parent document name is sanitized.
	local parentDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( parentId ) )
	rxTest:expectEqual( "Matt", parentDoc.name )

	-- The merged-in document name is sanitized too.
	local mergedDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( mergedId ) )
	rxTest:expectEqual( "Matt", mergedDoc.name )

end

--------------------------------------------------------------------------------

-- WF-2940: person names are truncated to 256 code points at the sync write
-- path, after control-character stripping. Length is counted in Unicode code
-- points, so a multi-byte character counts as one.

function WFCatPersonTest.rxTestTruncatesPersonName( rxTest )

	rxTest:setTimeLimit( 60 )

	local wfCatalog = createFakeWFCatalog( rxTest )

	local maxCodePoints = 256
	local personId = 'ca09100b9fe0ba5c14e784e886642604'

	-- An over-length ASCII name is truncated to exactly the cap.
	local longName = string.rep( 'a', maxCodePoints + 50 )
	rxTest:waitFor( WFCatPerson.addPersons( wfCatalog, {
		{
			name = longName,
			uuid = personId,
			hidden = false,
		},
	} ) )

	local createdDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( personId ) )
	rxTest:expectEqual( maxCodePoints, KSStringUtils.lengthOfUTF8String( createdDoc.name ) )
	rxTest:expectEqual( string.rep( 'a', maxCodePoints ), createdDoc.name )

	-- A name that is exactly the cap is left unchanged.
	local exactName = string.rep( 'b', maxCodePoints )
	rxTest:waitFor( WFCatPerson.updatePersonName( wfCatalog, personId, exactName ) )
	local exactDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( personId ) )
	rxTest:expectEqual( exactName, exactDoc.name )

	-- Code points are counted, not bytes: a name of (cap + 1) emoji (4 bytes
	-- each) is truncated to exactly cap emoji, never cut mid-sequence.
	local emoji = '\240\159\152\128'
	local emojiName = string.rep( emoji, maxCodePoints + 1 )
	rxTest:waitFor( WFCatPerson.updatePersonName( wfCatalog, personId, emojiName ) )
	local emojiDoc = rxTest:getFirstValue( wfCatalog:docStore():docValue( personId ) )
	rxTest:expectEqual( maxCodePoints, KSStringUtils.lengthOfUTF8String( emojiDoc.name ) )
	rxTest:expectEqual( string.rep( emoji, maxCodePoints ), emojiDoc.name )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFCatPersonTest', WFCatPersonTest )
