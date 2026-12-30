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

----------------------------------------------------------------------------]]--

	-- WF.core.rxlua
local WFRxTestCase = require 'WFRxTestCase'

	-- WF.lrmobile
local LrmLibraryModelFactory = require 'LrmLibraryModelFactory'

--==============================================================================

local LrmLibraryModelFactoryTest = {}

--------------------------------------------------------------------------------

function LrmLibraryModelFactoryTest.rxTestModelAggregation( rxTest )

	local m1 = LrmLibraryModelFactory.makeLibrarySubModels()
	local m2 = LrmLibraryModelFactory.makeLibrarySubModels()
	
	rxTest:expectEqual( #m1, #m2 )
	
end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'LrmLibraryModelFactoryTest', LrmLibraryModelFactoryTest )
