--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2025 Adobe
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

local KSTableUtils = require 'KSTableUtils'

--------------------------------------------------------------------------------

local WFSmartAlbumPredicateTranslator = {}

--------------------------------------------------------------------------------
--@mark Field Mappings
--------------------------------------------------------------------------------

--[[!
	\brief Mapping from predicate class names to USS online search term names.

	See LrmSearchModelImp.lua "Search Filter Fields Reference" for field
	documentation.
]]--

local _classToOnlineTermName = {
	text = 'q',
	rating = 'rating',
	keyword = 'lightroom_keyword_lc',
	camera = 'lightroom_camera',
	location = 'lightroom_location',
	flag = 'lightroom_flag',
	edited = 'lightroom_edited',
	commented = 'lightroom_commented_on',
	favorited = 'lightroom_favorited',
	people = 'lightroom_person',
	type = 'type',
	iso = 'lightroom_iso',
	shutter_speed = 'lightroom_ss',
	fstop = 'lightroom_fstop',
	lens = 'lightroom_lens',
	orientation = 'lightroom_orientation',
	flash = 'lightroom_flash',
	depth_map = 'lightroom_depthmap',
	focal_length = 'lightroom_flength',
	album = 'lightroom_album_id',
}

--------------------------------------------------------------------------------

-- Reverse mapping: USS term name -> predicate class

local _onlineTermNameToClass = {}

for class, termName in pairs( _classToOnlineTermName ) do
	_onlineTermNameToClass[ termName ] = class
end

--------------------------------------------------------------------------------
--@mark Flag Value Mappings
--------------------------------------------------------------------------------

-- Flag value translation (predicate value -> online term value)
-- Online terms use strings: "pick", "rejected", "unflagged"

local _flagPredicateToOnlineTerm = {
	picked = 'pick',
	unflagged = 'unflagged',
	rejected = 'rejected',
}

-- Reverse flag value translation (online term value -> predicate value)

local _flagOnlineTermToPredicate = {
	pick = 'picked',
	unflagged = 'unflagged',
	rejected = 'rejected',
}

--------------------------------------------------------------------------------
--@mark Helper Functions
--------------------------------------------------------------------------------

--[[!
	\brief Convert a rating predicate term to an array of rating values.

	\param term (table) The predicate term containing op and value fields.

	\return (table) Array of rating values.
]]--

local function getRatingsListFromTerm( term )

	local ratingsList = {}
	local min, max

	if term.op == "is" then
		min, max = term.value, term.value
	elseif term.op == "is_greater_equal" then
		min, max = term.value, 5
	elseif term.op == "is_less_equal" then
		min, max = 0, term.value
	else
		return { term.value }
	end

	while min <= max do
		table.insert( ratingsList, min )
		min = min + 1
	end

	return ratingsList

end

--------------------------------------------------------------------------------

--[[!
	\brief Extract capture date range from a predicate term.

	\param term (table) The predicate term containing value.begin and value.end.

	\return (string, string) The min and max date values.
]]--

local function getCaptureDateRange( term )

	local dateRangeMin = KSTableUtils.derefOpt( term, 'value', 'begin' )
	local dateRangeMax = KSTableUtils.derefOpt( term, 'value', 'end' )

	return dateRangeMin, dateRangeMax

end

--------------------------------------------------------------------------------

--[[!
	\brief Append or update online terms, handling AND/OR combination logic.

	\param onlineTerms (table) The current online terms table.
	\param termName (string) The USS field name.
	\param newValues (table) The new values to add.

	\return (table) The updated online terms table.
]]--

local function appendOrUpdateOnlineTerms( onlineTerms, termName, newValues )

	local existing = onlineTerms[ termName ]

	if not existing then
		onlineTerms[ termName ] = newValues
	elseif type( existing ) == "table" and type( existing[ 1 ] ) == "table" then
		-- Already an array of arrays (AND combination)
		table.insert( existing, newValues )
	else
		-- Convert to array of arrays for AND combination
		onlineTerms[ termName ] = { existing, newValues }
	end

	return onlineTerms

end

--------------------------------------------------------------------------------
--@mark Predicate to Online Terms Translation
--------------------------------------------------------------------------------

--[[!
	\brief Process a single predicate term and add it to the online terms.

	\param class (string) The predicate class name.
	\param terms (table) The predicate terms containing the value.
	\param onlineTerms (table) The current online terms table.

	\return (table) The updated online terms table.
]]--

local function processPredicateTerm( class, terms, onlineTerms )

	if class == 'capture_date' then

		-- Capture date uses separate min/max fields

		local dateMin, dateMax = getCaptureDateRange( terms )

		if dateMin then
			onlineTerms[ 'capture_date_min' ] = dateMin
		end

		if dateMax then
			onlineTerms[ 'capture_date_max' ] = dateMax
		end

		return onlineTerms

	end

	local termName = _classToOnlineTermName[ class ]

	if not termName then
		return onlineTerms -- Unsupported class, skip
	end

	local values

	if class == 'rating' then
		values = getRatingsListFromTerm( terms )
	elseif class == 'flag' then
		values = { _flagPredicateToOnlineTerm[ terms.value ] }
	elseif class == 'text' then
		-- Text search is a plain string, not array
		onlineTerms[ termName ] = terms.value
		return onlineTerms
	else
		-- Simple value extraction - wrap in array
		values = { terms.value }
	end

	return appendOrUpdateOnlineTerms( onlineTerms, termName, values )

end

--------------------------------------------------------------------------------

--[[!
	\brief Recursively translate a predicate tree to online search terms.

	\param predicate (table) The predicate to translate.
	\param onlineTerms (table) The current online terms table.

	\return (table) The updated online terms table.
]]--

local function translatePredicate( predicate, onlineTerms )

	if not predicate then
		return onlineTerms
	end

	local class = predicate.class
	local terms = predicate.terms

	if class == "and" then

		-- Process each term in the AND

		for _, term in ipairs( terms or {} ) do
			onlineTerms = translatePredicate( term, onlineTerms )
		end

	elseif class == "or" then

		-- Collect all OR terms into single array

		local subClass
		local combinedValues = {}

		for _, term in ipairs( terms or {} ) do

			if not subClass then
				subClass = term.class
			end

			if term.class == subClass then
				table.insert( combinedValues, term.terms.value )
			end

		end

		if subClass and #combinedValues > 0 then

			local termName = _classToOnlineTermName[ subClass ]

			if termName then
				onlineTerms = appendOrUpdateOnlineTerms( onlineTerms, termName, combinedValues )
			end

		end

	else

		-- Leaf predicate

		onlineTerms = processPredicateTerm( class, terms, onlineTerms )

	end

	return onlineTerms

end

--------------------------------------------------------------------------------

--[[!
	\brief Translate smart album predicates to USS online search terms.

	\param predicates (table) The smart album predicates structure.

	\return (table) The USS online search terms.
]]--

function WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicates )

	return translatePredicate( predicates, {} )

end

--------------------------------------------------------------------------------
--@mark Online Terms to Predicate Translation
--------------------------------------------------------------------------------

--[[!
	\brief Convert a single online term value to a predicate.

	\param class (string) The predicate class name.
	\param value (any) The online term value.

	\return (table) The predicate structure, or nil if conversion failed.
]]--

local function createPredicateFromOnlineTerm( class, value )

	if class == 'rating' then

		-- For ratings, we need to determine the operator
		-- Single value -> 'is', consecutive from 0 -> 'is_less_equal',
		-- consecutive to 5 -> 'is_greater_equal'

		if type( value ) == 'table' then

			local sorted = {}

			for _, v in ipairs( value ) do
				table.insert( sorted, v )
			end

			table.sort( sorted )

			local min, max = sorted[ 1 ], sorted[ #sorted ]
			local isConsecutive = ( #sorted == ( max - min + 1 ) )

			if #sorted == 1 then

				return {
					class = 'rating',
					terms = { op = 'is', value = sorted[ 1 ] }
				}

			elseif isConsecutive and min == 0 then

				return {
					class = 'rating',
					terms = { op = 'is_less_equal', value = max }
				}

			elseif isConsecutive and max == 5 then

				return {
					class = 'rating',
					terms = { op = 'is_greater_equal', value = min }
				}

			else

				-- Non-standard range, use OR of individual ratings

				local orTerms = {}

				for _, v in ipairs( sorted ) do
					table.insert( orTerms, {
						class = 'rating',
						terms = { op = 'is', value = v }
					} )
				end

				return {
					class = 'or',
					terms = orTerms
				}

			end

		else

			return {
				class = 'rating',
				terms = { op = 'is', value = value }
			}

		end

	elseif class == 'capture_date' then

		-- Capture date comes as array { min, max }

		if type( value ) == 'table' and #value == 2 then

			return {
				class = 'capture_date',
				terms = {
					value = {
						begin = value[ 1 ],
						[ 'end' ] = value[ 2 ]
					}
				}
			}

		end

	elseif class == 'flag' then

		-- Flag values need reverse translation

		local flagValue = value

		if type( value ) == 'table' then
			flagValue = value[ 1 ]
		end

		local predicateValue = _flagOnlineTermToPredicate[ flagValue ]

		if predicateValue then

			return {
				class = 'flag',
				terms = { value = predicateValue }
			}

		end

	elseif class == 'text' then

		-- Text can be comma-separated

		return {
			class = 'text',
			terms = { value = value }
		}

	else

		-- Simple value types

		if type( value ) == 'table' then

			if #value == 1 then

				return {
					class = class,
					terms = { value = value[ 1 ] }
				}

			else

				-- Multiple values -> OR

				local orTerms = {}

				for _, v in ipairs( value ) do
					table.insert( orTerms, {
						class = class,
						terms = { value = v }
					} )
				end

				return {
					class = 'or',
					terms = orTerms
				}

			end

		else

			return {
				class = class,
				terms = { value = value }
			}

		end

	end

	return nil

end

--------------------------------------------------------------------------------

--[[!
	\brief Translate USS online search terms to smart album predicates.

	\param onlineTerms (table) The USS online search terms.

	\return (table) The smart album predicates structure, or nil if empty.
]]--

function WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	if not onlineTerms or not next( onlineTerms ) then
		return nil
	end

	local predicates = {}

	for termName, value in pairs( onlineTerms ) do

		local class = _onlineTermNameToClass[ termName ]

		if class then

			local predicate = createPredicateFromOnlineTerm( class, value )

			if predicate then
				table.insert( predicates, predicate )
			end

		end

	end

	if #predicates == 0 then

		return nil

	elseif #predicates == 1 then

		return predicates[ 1 ]

	else

		return {
			class = 'and',
			terms = predicates
		}

	end

end

--------------------------------------------------------------------------------

return WFSmartAlbumPredicateTranslator
