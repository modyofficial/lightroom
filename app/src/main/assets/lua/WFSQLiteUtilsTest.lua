--[[----------------------------------------------------------------------------

WFSQLiteUtilsTest.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2011 Adobe Systems Incorporated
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

	-- WF.core.utils
local KSTableUtils = require 'KSTableUtils'
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.sqlite.database
local WFSQLiteUtils = require 'WFSQLiteUtils'


--============================================================================--

-- @mark WFSQLiteUtils test case

local WFSQLiteUtilsTest = {}

--------------------------------------------------------------------------------

local function testValuePair( luaValue, sqliteValue, sqliteDataType )

	local actualSqliteValue, actualSqliteDataType
		= WFSQLiteUtils.luaValueToSqliteValueAndType( luaValue )

	if actualSqliteValue ~= sqliteValue then
		error( string.format(
			"luaValueToSqliteValueAndType returned incorrect value: actual %s, expected %s",
				actualSqliteValue, sqliteValue ), 2 )
	end

	if actualSqliteDataType ~= sqliteDataType then
		error( string.format(
			"luaValueToSqliteValueAndType returned incorrect dataType: actual %s, expected %s",
				actualSqliteDataType, sqliteDataType ), 2 )
	end

	local actualLuaValue
		= WFSQLiteUtils.sqliteValueAndTypeToLuaValue( sqliteValue, sqliteDataType )

	if type( actualLuaValue ) ~= type( luaValue ) then
		error( string.format(
			"luaValueToSqliteValueAndType returned incorrect dataType: actual %s, expected %s",
				type( actualLuaValue ), type( luaValue ) ), 2 )
	end

	if type( luaValue ) == 'table' then

		if not KSTableUtils.deepEquals( actualLuaValue, luaValue, 10, true ) then

			error( "luaValueToSqliteValueAndType returned incorrect value (see debug log for mismatch location)", 2 )

		end

	else

		if actualLuaValue ~= luaValue then
			error( string.format(
				"luaValueToSqliteValueAndType returned incorrect value: actual %s, expected %s",
					actualLuaValue, luaValue ), 2 )
		end

	end

end


--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestNil( rxTest )

	rxTest:log( "Testing nil value conversion" )
	testValuePair( nil, nil, nil )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestBoolean( rxTest )

	rxTest:log( "Testing boolean value conversion" )
	testValuePair( false, 'false', 'boolean' )
	testValuePair( true, 'true', 'boolean' )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestString( rxTest )

	rxTest:log( "Testing string value conversion" )
	testValuePair( '', '', nil )
	testValuePair( 'false', 'false', nil )
	testValuePair( 'true', 'true', nil )
	testValuePair( '42', '42', nil )
	testValuePair( '{}', '{}', nil )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestNumber( rxTest )

	rxTest:log( "Testing number value conversion" )
	testValuePair( 0, 0, nil )
	testValuePair( 42, 42, nil )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestTable( rxTest )

	rxTest:log( "Testing table value conversion" )
	testValuePair( {}, '{\n}', 'table' )
	testValuePair( { a = 42 }, '{\n\ta = 42,\n}', 'table' )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestTableNameFromCreateTableStatement( rxTest )

	rxTest:log( "Testing table name extraction from CREATE TABLE statements" )
	local fn = WFSQLiteUtils.tableNameFromCreateTableStatement

	rxTest:expectEqual( nil, fn( 'CREATE TABLE blah' ) )
	rxTest:expectEqual( 'blah', fn( 'Create Table blah( foo )' ) )
	rxTest:expectEqual( 'blah', fn( 'CREATE TABLE blah( foo )' ) )
	rxTest:expectEqual( 'blah', fn( 'CREATE TABLE blah( foo ) bar( blop )' ) )

end

--------------------------------------------------------------------------------

function WFSQLiteUtilsTest.rxTestCreateVariableArgList( rxTest )

	rxTest:log( "Testing variable argument list creation" )
	local fn = WFSQLiteUtils.createVariableArgList

	rxTest:expectEqual( '', fn( -1 ) )
	rxTest:expectEqual( '', fn( 0 ) )
	rxTest:expectEqual( '?', fn( 1 ) )
	rxTest:expectEqual( '?, ?, ?, ?, ?', fn( 5 ) )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFSQLiteUtilsTest', WFSQLiteUtilsTest )
