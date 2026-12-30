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

	-- WF.core.models
local WFModelsUtils = require 'WFModelsUtils'

--==============================================================================

local WFModelsUtilsTest = {}

--==============================================================================

function WFModelsUtilsTest.rxTestAggregateModels( rxTest )

	local models = {}
	
	local subModel1 = {}
	subModel1.foo = function() end
	
	local subModel2 = {}
	subModel2.bar = function() end
	
	WFModelsUtils.aggregateModels( models, subModel1, subModel2 )
	
	rxTest:expectEqual( type( models.foo ), 'function' )
	rxTest:expectEqual( type( models.bar ), 'function' )
	
	local badModel = {}
	badModel.foo = function() end
	
	rxTest:expectError( function()
	
		WFModelsUtils.aggregateModels( models, badModel )
		
	end )
	
end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFModelsUtilsTest', WFModelsUtilsTest )
