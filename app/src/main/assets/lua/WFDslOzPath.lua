--[[----------------------------------------------------------------------------

WFDslOzPath.lua

--------------------------------------------------------------------------------

ADOBE CONFIDENTIAL
------------------
Copyright 2026 Adobe
All Rights Reserved.

NOTICE: All information contained herein is, and remains the property of
Adobe and its suppliers, if any. The intellectual and technical concepts
contained herein are proprietary to Adobe and its suppliers and are protected
by all applicable intellectual property laws, including trade secret and
copyright laws. Dissemination of this information or reproduction of this
material is strictly forbidden unless prior written permission is obtained
from Adobe.

----------------------------------------------------------------------------]]


-- Public entry point for DSLOzPath - the path-style sibling of DSLOzQL
-- (WFDslOz).
--
-- Both dialects share the lexer, AST, evaluator, resolvers, router,
-- and pipe registry. WFDslOzPath uses WFDslOzPathParser instead of
-- WFDslOzParser; everything below the parser is identical.
--
-- Typical usage:
--
--     local WFDslOzPath = require 'WFDslOzPath'
--     local WFDslOzResolverRouter = require 'WFDslOzResolverRouter'
--
--     local router = WFDslOzResolverRouter.newWithCore( wfCatalog )
--     local script = [[
--         "some-album-id"
--         catalog.albums.$1.assets.asset.id
--     ]]
--
--     WFDslOzPath.run( script, router )
--         :subscribe( function( assetIds )
--             -- assetIds is an array of catalog asset ids
--         end )


local Rx = require 'Rx'

local WFDslOzLexer      = require 'WFDslOzLexer'
local WFDslOzPathParser = require 'WFDslOzPathParser'
local WFDslOzEvaluator  = require 'WFDslOzEvaluator'

local Observable = Rx.Observable


local WFDslOzPath = {}


--============================================================================--


-- Lex + parse the script into an AST. Returns ( scriptAst, errMsg ).
-- 'opts' may include 'knownOperators' as a hint for the parser to
-- disambiguate extension operator statements (see WFDslOzPathParser).
function WFDslOzPath.parse( scriptText, opts )
	assert( type( scriptText ) == 'string',
		'WFDslOzPath.parse: scriptText must be a string' )

	local tokens, lexErr = WFDslOzLexer.tokenize( scriptText )
	if lexErr then return nil, lexErr end

	local parserOpts
	if opts and opts.operators then
		parserOpts = parserOpts or {}
		parserOpts.knownOperators = {}
		for name in pairs( opts.operators ) do
			parserOpts.knownOperators[ name ] = true
		end
	end
	if opts and opts.knownOperators then
		parserOpts = parserOpts or {}
		parserOpts.knownOperators = parserOpts.knownOperators or {}
		for name in pairs( opts.knownOperators ) do
			parserOpts.knownOperators[ name ] = true
		end
	end

	local ast, parseErr = WFDslOzPathParser.parse( tokens, parserOpts )
	if parseErr then return nil, parseErr end

	return ast, nil
end

--------------------------------------------------------------------------------

-- Lex, parse, and evaluate. Returns Observable<Value>. Parse errors
-- flow through the Observable's error channel for a single error
-- handling surface.
function WFDslOzPath.run( scriptText, resolver, opts )
	assert( type( scriptText ) == 'string',
		'WFDslOzPath.run: scriptText must be a string' )
	assert( resolver ~= nil,
		'WFDslOzPath.run: resolver must not be nil' )

	local ast, err = WFDslOzPath.parse( scriptText, opts )
	if err then return Observable.throw( err ) end

	return WFDslOzEvaluator.run( ast, resolver, opts )
end


--============================================================================--

return WFDslOzPath
