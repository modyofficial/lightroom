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

local WFRxTestCase = require 'WFRxTestCase'
local WFSmartAlbumPredicateTranslator = require 'WFSmartAlbumPredicateTranslator'

--------------------------------------------------------------------------------

local WFSmartAlbumPredicateTranslatorTest = {}

--------------------------------------------------------------------------------
--@mark Simple Single Predicates
--------------------------------------------------------------------------------


function WFSmartAlbumPredicateTranslatorTest.rxTestSimpleRatingPredicate( rxTest )

	local predicate = {
		class = 'rating',
		terms = {
			op = 'is',
			value = 5
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 5 }, result.rating )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRatingGreaterEqual( rxTest )

	local predicate = {
		class = 'rating',
		terms = {
			op = 'is_greater_equal',
			value = 3
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 3, 4, 5 }, result.rating )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRatingLessEqual( rxTest )

	local predicate = {
		class = 'rating',
		terms = {
			op = 'is_less_equal',
			value = 2
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 0, 1, 2 }, result.rating )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestSimpleKeywordPredicate( rxTest )

	local predicate = {
		class = 'keyword',
		terms = {
			value = 'sunset'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'sunset' }, result.lightroom_keyword_lc )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestSimpleTextPredicate( rxTest )

	local predicate = {
		class = 'text',
		terms = {
			value = 'beach'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( 'beach', result.q )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestFlagPickedPredicate( rxTest )

	local predicate = {
		class = 'flag',
		terms = {
			value = 'picked'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'pick' }, result.lightroom_flag )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestFlagRejectedPredicate( rxTest )

	local predicate = {
		class = 'flag',
		terms = {
			value = 'rejected'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'rejected' }, result.lightroom_flag )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestFlagUnflaggedPredicate( rxTest )

	local predicate = {
		class = 'flag',
		terms = {
			value = 'unflagged'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'unflagged' }, result.lightroom_flag )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestCaptureDatePredicate( rxTest )

	local predicate = {
		class = 'capture_date',
		terms = {
			value = {
				begin = '2024-01-01T00:00:00Z',
				[ 'end' ] = '2024-12-31T23:59:59Z'
			}
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( '2024-01-01T00:00:00Z', result.capture_date_min )
	rxTest:expectEqual( '2024-12-31T23:59:59Z', result.capture_date_max )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestCaptureDateOnlyBegin( rxTest )

	local predicate = {
		class = 'capture_date',
		terms = {
			value = {
				begin = '2024-01-01T00:00:00Z'
			}
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( '2024-01-01T00:00:00Z', result.capture_date_min )
	rxTest:expectEqual( nil, result.capture_date_max )

end

--------------------------------------------------------------------------------
--@mark AND Combination of Predicates
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestAndCombination( rxTest )

	local predicate = {
		class = 'and',
		terms = {
			{
				class = 'rating',
				terms = {
					op = 'is_greater_equal',
					value = 4
				}
			},
			{
				class = 'keyword',
				terms = {
					value = 'vacation'
				}
			}
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 4, 5 }, result.rating )
	rxTest:expectEqual( { 'vacation' }, result.lightroom_keyword_lc )

end

--------------------------------------------------------------------------------
--@mark OR Combination of Predicates
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestOrCombinationSameClass( rxTest )

	local predicate = {
		class = 'or',
		terms = {
			{
				class = 'keyword',
				terms = {
					value = 'sunset'
				}
			},
			{
				class = 'keyword',
				terms = {
					value = 'sunrise'
				}
			}
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'sunset', 'sunrise' }, result.lightroom_keyword_lc )

end

--------------------------------------------------------------------------------
--@mark Nested AND/OR Structures
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestNestedAndOr( rxTest )

	local predicate = {
		class = 'and',
		terms = {
			{
				class = 'rating',
				terms = {
					op = 'is',
					value = 5
				}
			},
			{
				class = 'or',
				terms = {
					{
						class = 'keyword',
						terms = {
							value = 'nature'
						}
					},
					{
						class = 'keyword',
						terms = {
							value = 'landscape'
						}
					}
				}
			}
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 5 }, result.rating )
	rxTest:expectEqual( { 'nature', 'landscape' }, result.lightroom_keyword_lc )

end

--------------------------------------------------------------------------------
--@mark Invalid/Empty Predicates
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestNilPredicate( rxTest )

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( nil )

	rxTest:expectEqual( {}, result )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestEmptyPredicate( rxTest )

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( {} )

	rxTest:expectEqual( {}, result )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestUnsupportedClass( rxTest )

	local predicate = {
		class = 'unsupported_class',
		terms = {
			value = 'test'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( {}, result )

end

--------------------------------------------------------------------------------
--@mark Additional Field Types
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestCameraPredicate( rxTest )

	local predicate = {
		class = 'camera',
		terms = {
			value = 'Canon EOS R5'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'Canon EOS R5' }, result.lightroom_camera )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestEditedPredicate( rxTest )

	local predicate = {
		class = 'edited',
		terms = {
			value = true
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { true }, result.lightroom_edited )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestAlbumPredicate( rxTest )

	local predicate = {
		class = 'album',
		terms = {
			value = 'album-id-123'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'album-id-123' }, result.lightroom_album_id )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestTypePredicate( rxTest )

	local predicate = {
		class = 'type',
		terms = {
			value = 'video'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'video' }, result.type )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestOrientationPredicate( rxTest )

	local predicate = {
		class = 'orientation',
		terms = {
			value = 'landscape'
		}
	}

	local result = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( predicate )

	rxTest:expectEqual( { 'landscape' }, result.lightroom_orientation )

end

--------------------------------------------------------------------------------
--@mark Reverse Translation: Online Terms -> Predicates
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseSimpleKeyword( rxTest )

	local onlineTerms = {
		lightroom_keyword_lc = { 'sunset' }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'keyword', result.class )
	rxTest:expectEqual( 'sunset', result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseRatingIs( rxTest )

	local onlineTerms = {
		rating = { 5 }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'rating', result.class )
	rxTest:expectEqual( 'is', result.terms.op )
	rxTest:expectEqual( 5, result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseRatingGreaterEqual( rxTest )

	local onlineTerms = {
		rating = { 3, 4, 5 }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'rating', result.class )
	rxTest:expectEqual( 'is_greater_equal', result.terms.op )
	rxTest:expectEqual( 3, result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseRatingLessEqual( rxTest )

	local onlineTerms = {
		rating = { 0, 1, 2 }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'rating', result.class )
	rxTest:expectEqual( 'is_less_equal', result.terms.op )
	rxTest:expectEqual( 2, result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseFlagPicked( rxTest )

	local onlineTerms = {
		lightroom_flag = { 'pick' }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'flag', result.class )
	rxTest:expectEqual( 'picked', result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseFlagRejected( rxTest )

	local onlineTerms = {
		lightroom_flag = { 'rejected' }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'flag', result.class )
	rxTest:expectEqual( 'rejected', result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseText( rxTest )

	local onlineTerms = {
		q = 'beach'
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'text', result.class )
	rxTest:expectEqual( 'beach', result.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseMultipleKeywordsToOr( rxTest )

	local onlineTerms = {
		lightroom_keyword_lc = { 'sunset', 'sunrise' }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'or', result.class )
	rxTest:expectEqual( 2, #result.terms )
	rxTest:expectEqual( 'keyword', result.terms[ 1 ].class )
	rxTest:expectEqual( 'sunset', result.terms[ 1 ].terms.value )
	rxTest:expectEqual( 'keyword', result.terms[ 2 ].class )
	rxTest:expectEqual( 'sunrise', result.terms[ 2 ].terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseMultipleTermsToAnd( rxTest )

	local onlineTerms = {
		rating = { 5 },
		lightroom_keyword_lc = { 'vacation' }
	}

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'and', result.class )
	rxTest:expectEqual( 2, #result.terms )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseNilOnlineTerms( rxTest )

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( nil )

	rxTest:expectEqual( nil, result )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestReverseEmptyOnlineTerms( rxTest )

	local result = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( {} )

	rxTest:expectEqual( nil, result )

end

--------------------------------------------------------------------------------
--@mark Round-Trip Tests
--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripSimpleRating( rxTest )

	local original = {
		class = 'rating',
		terms = { op = 'is', value = 5 }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.op, roundTripped.terms.op )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripRatingGreaterEqual( rxTest )

	local original = {
		class = 'rating',
		terms = { op = 'is_greater_equal', value = 3 }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.op, roundTripped.terms.op )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripRatingLessEqual( rxTest )

	local original = {
		class = 'rating',
		terms = { op = 'is_less_equal', value = 2 }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.op, roundTripped.terms.op )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripKeyword( rxTest )

	local original = {
		class = 'keyword',
		terms = { value = 'sunset' }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripFlagPicked( rxTest )

	local original = {
		class = 'flag',
		terms = { value = 'picked' }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripText( rxTest )

	local original = {
		class = 'text',
		terms = { value = 'beach' }
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( original.class, roundTripped.class )
	rxTest:expectEqual( original.terms.value, roundTripped.terms.value )

end

--------------------------------------------------------------------------------

function WFSmartAlbumPredicateTranslatorTest.rxTestRoundTripKeywordsOr( rxTest )

	local original = {
		class = 'or',
		terms = {
			{ class = 'keyword', terms = { value = 'sunset' } },
			{ class = 'keyword', terms = { value = 'sunrise' } }
		}
	}

	local onlineTerms = WFSmartAlbumPredicateTranslator.translatePredicatesToOnlineTerms( original )
	local roundTripped = WFSmartAlbumPredicateTranslator.translateOnlineTermsToPredicates( onlineTerms )

	rxTest:expectEqual( 'or', roundTripped.class )
	rxTest:expectEqual( 2, #roundTripped.terms )
	rxTest:expectEqual( 'keyword', roundTripped.terms[ 1 ].class )
	rxTest:expectEqual( 'keyword', roundTripped.terms[ 2 ].class )

	-- Values may be in different order, so check both are present

	local values = {
		roundTripped.terms[ 1 ].terms.value,
		roundTripped.terms[ 2 ].terms.value
	}

	table.sort( values )
	rxTest:expectEqual( { 'sunrise', 'sunset' }, values )

end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFSmartAlbumPredicateTranslatorTest', WFSmartAlbumPredicateTranslatorTest )
