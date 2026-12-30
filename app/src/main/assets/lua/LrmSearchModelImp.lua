--[[----------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2017 Adobe Systems Incorporated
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

local Rx = require 'Rx'

local KSIdGenerator = require 'KSIdGenerator'
local WFMsgPack = require 'WFMsgPack'
local WFRxRunUntilDone = require 'WFRxRunUntilDone'

local WFCatSearchAndSort = require 'WFCatSearchAndSort'
local WFCatSearchSortOnlineHandler = require 'WFCatSearchSortOnlineHandler'
local WFSmartAlbumPredicateTranslator = require 'WFSmartAlbumPredicateTranslator'

--==============================================================================

local runUntilDone = WFRxRunUntilDone

local LrmSearchModelImp = {}

--------------------------------------------------------------------------------

function LrmSearchModelImp:searchModel()

	return {

		value = Rx.ReplaySubject( 1 ),

		models = {

			--------------------------------------------------
			-- semanticSearchMigrationStatus
			--
			-- Returns the semantic search migration status including:
			-- - isMigrationStarted: Whether semantic search migration has started
			-- - isIndexing: Whether semantic search indexing is in progress
			-- - isMigrationComplete: Whether migration is complete
			--------------------------------------------------

			semanticSearchMigrationStatus = function()

				return {
					value = self._wfCatalog:wfOzUser():getSemanticSearchFeatureFlags()
				}

			end

		},

		events = {
			
			-- TODO [jandrew 2026-01-23]: Remove these events once
			-- mobile clients fully switch to the WF Search APIs.

			updateSearchTable = function( _, startIndex, assetIds )

				local value = {}
				for i = 1, #assetIds do
					value[i] = {
						assetIds[i],
						startIndex + i,
					}
				end

				return self._wfCatalog:indexStore()
					:bulkInsertManualTable( 'TEMP_search', value )
					:call( runUntilDone )

			end,
			
			
			clearSearchTable = function()

				return self._wfCatalog:indexStore()
					:clearManualTable( 'TEMP_search' )
					:call( runUntilDone )

			end,
			
			updateSearchFilterCountTable = function( _, filterType, count )
				local value = { 
					{ filterType, count },
				}
				
				return self._wfCatalog:indexStore()
					:bulkInsertManualTable( 'TEMP_searchFilterCount', value )
					:call( runUntilDone )
			end,
			
			clearSearchFilterCountTable = function()
			
				return self._wfCatalog:indexStore()
					:clearManualTable( 'TEMP_searchFilterCount' )
					:call( runUntilDone )
			end,
		}
	}
end

--------------------------------------------------------------------------------
--@mark Search Filter Fields Reference
--------------------------------------------------------------------------------

--[[!
	All filter fields use USS v2 identifiers. See individual model documentation
	for which fields are applicable.

	Text Search:
		q                           (string)  Full-text search query

	Album/Scope:
		lightroom_album_id          (array)   Album IDs

	Rating & Flags:
		rating                      (array)   Values: 0, 1, 2, 3, 4, 5
		lightroom_flag              (array)   Values: "pick", "rejected", "unflagged"

	Boolean Filters (arrays containing true/false):
		lightroom_edited            (array)   Has edits applied
		lightroom_favorited         (array)   Is favorited
		lightroom_flash             (array)   Flash fired
		lightroom_depthmap          (array)   Has depth map
		lightroom_commented_on      (array)   Has comments

	Metadata Filters (arrays of strings):
		lightroom_keyword_lc        (array)   Keywords (lowercase)
		lightroom_camera            (array)   Camera model
		lightroom_lens              (array)   Lens model
		lightroom_location          (array)   Location
		lightroom_person            (array)   Person IDs

	EXIF Filters (arrays of strings):
		lightroom_iso               (array)   ISO speed, e.g. "100", "200"
		lightroom_ss                (array)   Shutter speed, e.g. "1/125"
		lightroom_fstop             (array)   Aperture, e.g. "2.8", "4.0"
		lightroom_flength           (array)   Focal length in mm, e.g. "50"
		lightroom_orientation       (array)   Values: "landscape", "portrait", "square"

	Asset Type:
		type                        (array)   Values: "image", "video"

	Date Filters (ISO 8601 datetime strings):
		capture_date_min            (string)  Capture date minimum
		capture_date_max            (string)  Capture date maximum
		lightroom_import_date_min   (string)  Import date minimum
		lightroom_import_date_max   (string)  Import date maximum

	Filter Logic:
		- Single array = OR logic: rating = { 3, 4, 5 } means "3 OR 4 OR 5 stars"
		- Multiple fields = AND logic: rating = { 5 } with lightroom_edited = { true }
		  means "5-star AND edited"
		- Nested arrays = AND logic (where supported):
		  lightroom_keyword_lc = { { "sunset" }, { "beach" } } means "sunset AND beach"
]]--

--------------------------------------------------------------------------------
--@mark Online Search Models
--------------------------------------------------------------------------------

--[[!
	\brief Get autocomplete suggestions for search text.

	\param onlineSearchTerms (table) Search parameters:
		- text (string, required): The partial text to autocomplete
		- limit (number, optional): Max suggestions (default: 10)
		- locale (string, optional): User locale, e.g. "en_US"
		- album_ids (table, optional): Restrict to specific album IDs

	Request example:
		{
			text = "sun",
			limit = 10,
			locale = "en_US",
			album_ids = { "album_id_1", "album_id_2" }
		}

	\return (table) Model with value observable that emits:
		- suggestions (table): Keyed by facet_key (e.g. "search", "keywords", "location")
			- Each contains array of { href, score, display_name, value }
		- metadata (table): { requestId, url, count, responseTime }

	Response example:
		{
			suggestions = {
				["search"] = {
					{ href = "...", score = 0.95, display_name = "sunset", value = "sunset" },
					{ href = "...", score = 0.90, display_name = "sunny", value = "sunny" }
				},
				["keywords"] = {
					{ href = "...", score = 0.85, display_name = "sunrise", value = "sunrise" }
				}
			},
			metadata = {
				requestId = "x-request-id",
				url = "https://adobesearch-ac.adobe.io/autocomplete/authcompletions",
				count = 3,
				responseTime = 0.123
			}
		}
]]--

function LrmSearchModelImp:autoCompleteSearch( onlineSearchTerms )

	return WFCatSearchSortOnlineHandler.getAutoCompleteValues(
			self._wfCatalogStream, onlineSearchTerms )

end

--------------------------------------------------------------------------------
--[[!
	\brief Get facet values for specified fields, scoped by current filters.

	\param onlineSearchTerms (table) Keyed by a query ID, each containing:
		- facets_fields (table, required): Fields to get facets for,
			e.g. { "lightroom_keyword_lc", "lightroom_camera" }
		- locale (table, optional): e.g. { "en_US" }
		- Any other filter field to scope facet results

	Request example:
		{
			["queryId"] = {
				facets_fields = { "lightroom_keyword_lc", "lightroom_camera" },
				locale = { "en_US" },
				lightroom_album_id = { "album_id" },
				capture_date_min = "2020-01-01T00:00:00Z",
				capture_date_max = "2024-12-31T23:59:59Z",
				rating = { 4, 5 }
			}
		}

	\return (table) Model with value observable that emits facet results keyed by field:
		- [field_name] = { { value, count, display_name }, ... }

	Response example:
		{
			["lightroom_keyword_lc"] = {
				{ value = "sunset", count = 150, display_name = "sunset" },
				{ value = "beach", count = 75, display_name = "beach" }
			},
			["lightroom_camera"] = {
				{ value = "Canon EOS R5", count = 200, display_name = "Canon EOS R5" }
			},
			...
		}
]]--

function LrmSearchModelImp:facetsValueOnlineSearch( onlineSearchTerms )

	return WFCatSearchAndSort.getFacetValues(
			self._wfCatalogStream, onlineSearchTerms )

end

--------------------------------------------------------------------------------
--[[!
	\brief Get metadata category keys (facet field information).

	\param onlineSearchTerms (table) Keyed by query ID, each containing:
		- q (string, optional): Text search to scope results
		- facets_fields (table, optional): Specific fields to get metadata for
		- Any filter field to scope metadata results

	Request example:
		{
			["queryId"] = {}
		}

	\return (table) Model with value observable that emits field metadata:
		- [canonical_name] = { display_name_1, display_name_2, ... }

	Response example:
		{
			["lightroom_keyword_lc"] = { "Keywords", "Tags" },
			["lightroom_camera"] = { "Camera", "Device" },
			["lightroom_location"] = { "Location" },
			...
		}
]]--

function LrmSearchModelImp:categoryKeys( onlineSearchTerms )

	return WFCatSearchSortOnlineHandler.categoryKeys(
			self._wfCatalogStream, onlineSearchTerms )

end

--------------------------------------------------------------------------------
--[[!
	\brief Execute an online search and populate the Search temporary SQLite
	index store table with search results.

	Matching asset IDs and their relevance scores are written to the SQLite
	table, which can then be joined with other tables for subsequent queries.

	\param onlineSearchTerms (table) Keyed by query ID, each containing any
		filter fields from the Filter Fields Reference above.

	Request example:
		{
			["queryId"] = {
				q = "sunset beach",
				lightroom_album_id = { "album_id" },
				rating = { 4, 5 },
				lightroom_keyword_lc = { "vacation" },
				capture_date_min = "2024-01-01T00:00:00Z",
				capture_date_max = "2024-12-31T23:59:59Z"
			}
		}

	\return (table) Model with value observable that emits:
		- totalAvailable (number): Total matching assets
		- executionStatus (string): "InProgress", "Completed", or "CompletedUnexpectedly"

	Response example:
		{
			totalAvailable = 150,
			executionStatus = "Completed"
		}
]]--

function LrmSearchModelImp:onlineSearch( onlineSearchTerms )

	return WFCatSearchAndSort.onlineSearch(
			self._wfCatalogStream, onlineSearchTerms )

end

--------------------------------------------------------------------------------
--[[!
	\brief Execute an online search for smart album contents.

	Looks up the smart album's predicates from the index store, translates them
	to USS search terms, and executes the online search.

	\param smartAlbumId (string) The smart_albumId from the smart_albums table
		(the Oz ID of the smart album document)

	\return (table) Model with value observable that emits:
		- totalAvailable (number): Total matching assets
		- executionStatus (string): "InProgress", "Completed", or "CompletedUnexpectedly"
		- error (string, optional): Error message if smart album not found

]]--

function LrmSearchModelImp:smartAlbumContentsSearch( smartAlbumId )

	local predicatesResult = self._wfCatalog:indexStore():queryOnce {
		sql = [[SELECT predicates FROM smart_albums WHERE smart_albumId = ?]],
		singleColumnQuery = true,
		quiesceUntilUpToDate = true,
		smartAlbumId
	}

	return {

		value = predicatesResult:flatMap( function( result )

			local packedPredicates = result[1]
			if not packedPredicates then
				return Rx.Observable.of( { error = "Smart album not found" } )
			end

			local predicates = WFMsgPack.unpack( packedPredicates )

			-- 2. Translate predicates to USS terms

			local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicates )

			-- 3. Execute using existing online search infrastructure

			local queryId = KSIdGenerator.uuidInLowercaseHex()

			local searchTerms = {
				[ queryId ] = onlineTerms
			}

			return WFCatSearchAndSort.onlineSearch( self._wfCatalogStream, searchTerms ).value

		end )

	}

end

--------------------------------------------------------------------------------

return LrmSearchModelImp
