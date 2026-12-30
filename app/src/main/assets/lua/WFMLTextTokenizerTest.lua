--[[----

ADOBE CONFIDENTIAL
---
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

---]]

local WFRxTestCase = require 'WFRxTestCase'
local KSPathUtils = require 'KSPathUtils'
local KSTableUtils = require 'KSTableUtils'
local WFMLTextTokenizerImp = require 'WFMLTextTokenizerImp'

local WFMLTextTokenizerTest = {}

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.setUpClass()
	-- Suite level setup
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.setUp()
	-- Test level setup
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.tearDown()
	-- Test level teardown
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.tearDownClass()
	-- Suite level teardown
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestInitializationWithInvalidFile( rxTest )
	
	-- Test constructor with non-existent file path
	local invalidPath = "/path/that/does/not/exist/vocab.txt"
	local tokenizer = WFMLTextTokenizerImp.WFMLTextTokenizer( invalidPath )
	
	rxTest:expectFalse( tokenizer:isInitialized(), "Tokenizer should not initialize with invalid file path" )
	rxTest:expectEqual( 0, tokenizer:getVocabularySize(), "Vocabulary size should be 0 for uninitialized tokenizer" )

end

--------------------------------------------------------------------------------

local function createTokenizerWithVocabFile( rxTest )

	local resourcePath = KSPathUtils.getStandardFilePath( 'testdata' )
	local vocabPath = KSPathUtils.child( resourcePath, 'bpe_simple_vocab_16e6.txt' )
	
	local tokenizer = WFMLTextTokenizerImp.WFMLTextTokenizer( vocabPath )

	rxTest:expectTrue( tokenizer:isInitialized(), "Tokenizer should be initialized" )
	
	return tokenizer

end

--------------------------------------------------------------------------------

local function testTokenization( rxTest, text, expectTokens, expectTokenSize )

	local tokenizer = createTokenizerWithVocabFile( rxTest )
	
	local tokens = tokenizer:encode( text )
	
	if expectTokens then

		rxTest:expectEqual( tokens, expectTokens, "Tokens should be the same" )
	
	else

		expectTokenSize = expectTokenSize or 2
		
		rxTest:expectTrue( #tokens > expectTokenSize, "Should have content tokens between start and end tokens" )
		rxTest:expectEqual( 49406, tokens[1], "First token should be start-of-text token" )
		rxTest:expectEqual( 49407, tokens[#tokens], "Last token should be end-of-text token" )
	
	end

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestBasicTokenization( rxTest )
	
	local text = "hello world"
	local expectTokens = { 49406, 3306, 1002, 49407 }

	testTokenization( rxTest, text, expectTokens )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestEmptyStringTokenization( rxTest )
	
	local text = ""
	local expectTokens = {}

	testTokenization( rxTest, text, expectTokens )
	
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestWhitespaceOnlyTokenization( rxTest )
	
	local text = "   \t\n  "
	local expectTokens = {}

	testTokenization( rxTest, text, expectTokens )
	
end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestSingleWordTokenization( rxTest )
	
	local text = "hello"
	local expectTokens = { 49406, 3306, 49407 }

	testTokenization( rxTest, text, expectTokens )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestSpecialCharactersTokenization( rxTest )
	
	local text = "hello, world! how's it going?"
	
	testTokenization( rxTest, text )
		
	end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestNumbersTokenization( rxTest )
	
	local text = "I have 123 apples and 456 oranges"
	
	testTokenization( rxTest, text )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestLongTextTokenization( rxTest )
	
	local longText = string.rep( "The quick brown fox jumps over the lazy dog. ", 20 )
	
	-- Should produce significantly more tokens for long text
	testTokenization( rxTest, longText, nil, 50 )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestCaseInsensitivity( rxTest )
	
	local tokenizer = createTokenizerWithVocabFile( rxTest )

	-- Test that uppercase and lowercase produce same tokens (tokenizer converts to lowercase)
	local tokens1 = tokenizer:encode( "HELLO WORLD" )
	local tokens2 = tokenizer:encode( "hello world" )
	
	rxTest:expectEqual( #tokens1, #tokens2, "Uppercase and lowercase should produce same number of tokens" )
	
	-- Compare all tokens
	rxTest:expectEqual( tokens1, tokens2, "Tokens should be the same" )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestConsistentTokenization( rxTest )
	
	local tokenizer = createTokenizerWithVocabFile( rxTest )

	-- Test that same text produces same tokens consistently
	local text = "The quick brown fox jumps over the lazy dog"
	local tokens1 = tokenizer:encode( text )
	local tokens2 = tokenizer:encode( text )
	
	rxTest:expectEqual( #tokens1, #tokens2, "Same text should produce same number of tokens" )
	
	-- Compare all tokens
	rxTest:expectEqual( tokens1, tokens2, "Token %d should be consistent across calls" )

end

--------------------------------------------------------------------------------

function WFMLTextTokenizerTest.rxTestCacheFunctionality( rxTest )
	
	local tokenizer = createTokenizerWithVocabFile( rxTest )

	-- Test cache functionality by tokenizing same text multiple times
	local text = "hello world"
	
	-- First tokenization (should populate cache)
	local tokens1 = tokenizer:encode( text )
	
	-- Test cache clearing
	tokenizer:clearCache()
	
	-- Tokenization after cache clear should still work
	local tokens2 = tokenizer:encode( text )
	
	-- Compare all tokens
	rxTest:expectEqual( tokens1, tokens2, "Tokens should be the same" )
	
end

--------------------------------------------------------------------------------

return WFRxTestCase.wrapSuite( 'WFMLTextTokenizerTest', WFMLTextTokenizerTest )
