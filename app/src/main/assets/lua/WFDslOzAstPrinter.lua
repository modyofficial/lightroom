--[[----------------------------------------------------------------------------

WFDslOzAstPrinter.lua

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


-- Visual AST printer for DslOzPath scripts. Intended for debugging and
-- test introspection. Not used in production paths.
--
-- Public API:
--
--     WFDslOzAstPrinter.format( ast )  -> string
--
--         Returns a human-readable indented tree representation of 'ast'
--         (a script node from WFDslOzPathParser).
--
--     WFDslOzAstPrinter.dump( source )  -> string
--
--         Lexes and parses 'source', then returns format() of the result.
--         On lex / parse error returns an error string prefixed
--         with 'ERROR:'.


local WFDslOzLexer      = require 'WFDslOzLexer'
local WFDslOzPathParser = require 'WFDslOzPathParser'


local WFDslOzAstPrinter = {}


--============================================================================--
-- Helpers
--============================================================================--


-- Returns a short inline string for a register ref ($N or $N.a.b).
local function fmtReg( node )
    local s = '$' .. tostring( node.index )
    if node.path and #node.path > 0 then
        s = s .. '.' .. table.concat( node.path, '.' )
    end
    return s
end

--------------------------------------------------------------------------------

-- Returns a compact inline string for scalar value nodes, or nil when the
-- node needs multi-line treatment (arrays, objects, complex regs).
local function inlineVal( node )
    if node == nil then return 'nil' end
    local t = node.type
    if t == 'value_string'    then return string.format( '%q', node.value ) end
    if t == 'value_number'    then return tostring( node.value ) end
    if t == 'value_bool'      then return tostring( node.value ) end
    if t == 'value_null'      then return 'null' end
    if t == 'value_uuid'      then return 'uuid' end
    if t == 'value_sandboxuuid' then return 'sandboxuuid' end
    if t == 'value_reg' then
        if #node.path == 0 then return fmtReg( node ) end
        -- paths with segments are still compact enough to inline
        return fmtReg( node )
    end
    if t == 'value_field' then
        -- Current-element field reference used as a comparison RHS
        -- (field-vs-field, DSL V2 Section 6), e.g. '@.payload.height'.
        return '@.' .. table.concat( node.path, '.' )
    end
    if t == 'value_lookup' then
        -- Sibling-lookup used as a comparison operand (a catalog re-fetch),
        -- DSL V2 Section 6, e.g. 'catalog.assets.(@.id).id'.
        local suffix = {}
        for _, name in ipairs( node.navs or {} ) do suffix[ #suffix + 1 ] = name end
        for _, name in ipairs( node.tailPath ) do suffix[ #suffix + 1 ] = name end
        local tail = #suffix > 0 and ( '.' .. table.concat( suffix, '.' ) ) or ''
        return node.root .. '.(@.' .. table.concat( node.keyPath, '.' ) .. ')' .. tail
    end
    if t == 'value_element_pipe' then
        -- Per-row `(@.path | op ...)` used as a comparison operand (Step 7.3a).
        local path = ( node.path and #node.path > 0 )
                and ( '@.' .. table.concat( node.path, '.' ) ) or '@'
        local ops = {}
        for _, pipe in ipairs( node.pipes or {} ) do
            ops[ #ops + 1 ] = pipe.name
        end
        local tail = ( node.tail and #node.tail > 0 )
                and ( '.' .. table.concat( node.tail, '.' ) ) or ''
        return '(' .. path .. ' | ' .. table.concat( ops, ' | ' ) .. ')' .. tail
    end
    return nil  -- array / object: needs child lines
end

--------------------------------------------------------------------------------

-- Returns a compact inline string for a field path array.
local function fmtField( path )
    return table.concat( path, '.' )
end


--============================================================================--
-- Core recursive formatter
--============================================================================--


local fmtNode  -- forward declaration for mutual recursion


-- Format a map-body descriptor (produced by the 'map' pipe parser).
local function fmtMapBody( body, depth )
    local ind  = string.rep( '  ', depth )
    local ind2 = string.rep( '  ', depth + 1 )
    if body == nil then return ind .. '(nil)' end

    if body.kind == 'element_path' then
        local path = ( body.path and #body.path > 0 )
            and ( '@.' .. table.concat( body.path, '.' ) )
            or '@'
        return ind .. 'element_path  ' .. path
            .. '  -- project a field from the current element'

    elseif body.kind == 'sibling_lookup' then
        local suffix = {}
        for _, name in ipairs( body.navs or {} ) do suffix[ #suffix + 1 ] = name end
        for _, name in ipairs( body.tailPath ) do suffix[ #suffix + 1 ] = name end
        return ind .. 'sibling_lookup  '
            .. body.root
            .. '[.' .. table.concat( body.keyPath, '.' ) .. ']'
            .. ( #suffix > 0 and ( '.' .. table.concat( suffix, '.' ) ) or '' )
            .. '  -- query by current-row key, then navigate/project the result'

    elseif body.kind == 'value' then
        return ind .. 'value  -- yield a static value for each element\n'
            .. fmtNode( body.value, depth + 1 )

    elseif body.kind == 'element_pipe' then
        local path = ( body.path and #body.path > 0 )
            and ( '@.' .. table.concat( body.path, '.' ) )
            or '@'
        local ops = {}
        for _, pipe in ipairs( body.pipes or {} ) do
            ops[ #ops + 1 ] = pipe.name
        end
        local tail = ( body.tail and #body.tail > 0 )
            and ( '.' .. table.concat( body.tail, '.' ) )
            or ''
        return ind .. 'element_pipe  (' .. path .. ' | '
            .. table.concat( ops, ' | ' ) .. ')' .. tail
            .. '  -- per-row sub-pipeline over the current element'

    elseif body.kind == 'object_literal' then
        local lines = { ind .. 'object_literal  -- build a new object from per-field expressions' }
        for _, entry in ipairs( body.entries ) do
            lines[ #lines + 1 ] = ind2 .. entry.key .. ':'
            lines[ #lines + 1 ] = fmtMapBody( entry.body, depth + 2 )
        end
        return table.concat( lines, '\n' )

    elseif body.kind == 'nested_map' then
        return ind .. 'nested_map  -- map a per-row child value with a rebound @\n'
            .. ind2 .. 'source:\n' .. fmtMapBody( body.source, depth + 2 ) .. '\n'
            .. ind2 .. 'body:\n' .. fmtMapBody( body.body, depth + 2 )

    elseif body.kind == 'body_projection' then
        return ind .. 'body_projection  .' .. table.concat( body.path or {}, '.' )
            .. '\n' .. fmtMapBody( body.body, depth + 1 )

    else
        return ind .. '(unknown map body kind: ' .. tostring( body.kind ) .. ')'
    end
end

--------------------------------------------------------------------------------

-- Format any AST node. Returns a string (lines joined with '\n').
function fmtNode( node, depth )
    depth = depth or 0
    local ind  = string.rep( '  ', depth )
    local ind2 = string.rep( '  ', depth + 1 )

    local parts = {}
    local function line( s ) parts[ #parts + 1 ] = ind .. s end
    local function child( n )
        if n ~= nil then
            parts[ #parts + 1 ] = fmtNode( n, depth + 1 )
        end
    end

    if node == nil then
        line( '(nil)' )
        return table.concat( parts, '\n' )
    end

    local t = node.type


    -----------------------------------------------------------------------
    -- Script / statements
    -----------------------------------------------------------------------

    if t == 'script' then
        line( 'script  -- top-level program; statements run sequentially, result is final $1' )
        for _, stmt in ipairs( node.statements ) do child( stmt ) end


    elseif t == 'literal_stmt' then
        line( 'literal_stmt  -- evaluates value and writes it to $1' )
        child( node.value )


    elseif t == 'redirect' then
        line( 'redirect  > $' .. node.regIndex
            .. '  -- binds current $1 into $' .. node.regIndex .. '; pipeline value consumed' )


    elseif t == 'redirect_put' then
        local hdr = 'redirect_put  > catalog.' .. node.root
        if node.createModeFromUuid then hdr = hdr .. '  [create?]' end
        hdr = hdr .. '  [-> DocStore]  -- merge-patch writes $1 into the path; yields nothing'
        line( hdr )
        if node.filter then child( node.filter ) end
        for _, nav in ipairs( node.navs or {} ) do child( nav ) end


    elseif t == 'query_expr' then
        local hdr = 'query_expr  ' .. node.root
        if node.sigil then hdr = hdr .. '  sigil=' .. node.sigil end
        hdr = hdr .. '  [-> IndexStore]  -- queries table, applies filter/nav/pipes, sets $1'
        line( hdr )
        if node.filter     then child( node.filter ) end
        for _, nav  in ipairs( node.navs  or {} ) do child( nav  ) end
        if node.projection then child( node.projection ) end
        for _, pipe in ipairs( node.pipes or {} ) do child( pipe ) end


    elseif t == 'put_stmt' then
        local hdr = 'put_stmt  ' .. node.root
        if node.relationOp then hdr = hdr .. '  rel=' .. node.relationOp end
        if node.createMode  then hdr = hdr .. '  [create]' end
        hdr = hdr .. '  [-> DocStore]  -- creates or updates a record; writes resulting doc to $1'
        line( hdr )
        if node.filter then child( node.filter ) end
        for _, nav in ipairs( node.navs or {} ) do child( nav ) end
        if node.body   then child( node.body )   end


    elseif t == 'del_stmt' then
        line( 'del_stmt  ' .. node.root .. '  [-> DocStore]  -- deletes matching record; sets $1 to nil' )
        if node.filter then child( node.filter ) end
        for _, nav in ipairs( node.navs or {} ) do child( nav ) end


    elseif t == 'sql_stmt' then
        line( 'sql_stmt  [-> scratch]  -- executes raw SQL against the scratch store; sets $1 to result rows' )
        parts[ #parts + 1 ] = ind2 .. '`' .. node.sqlTemplate .. '`'


    elseif t == 'operator_stmt' then
        line( 'operator_stmt  -- applies pipe operator to $1 in-place (path dialect)' )
        child( node.pipe )


    elseif t == 'expr_root' then
        line( 'expr_root  ( ... )  -- runs the inner statements as a self-contained '
            .. 'sub-pipeline; sets $1 to its result' )
        for _, s in ipairs( node.statements or {} ) do child( s ) end


    -----------------------------------------------------------------------
    -- Conditions
    -----------------------------------------------------------------------

    elseif t == 'cond_pk' then
        local iv = inlineVal( node.ref )
        if iv then
            line( 'cond_pk  ' .. iv .. '  -- primary-key equality shorthand' )
        else
            line( 'cond_pk  -- primary-key equality shorthand' )
            child( node.ref )
        end


    elseif t == 'cond_binop' then
        local field = fmtField( node.field )
        local iv    = inlineVal( node.value )
        if iv then
            line( 'cond_binop  ' .. field .. ' ' .. node.op .. ' ' .. iv
                .. '  -- field comparison' )
        else
            line( 'cond_binop  ' .. field .. ' ' .. node.op .. '  -- field comparison' )
            child( node.value )
        end


    elseif t == 'cond_in' then
        line( 'cond_in  ' .. fmtField( node.field ) .. '  -- set membership test' )
        child( node.values )


    elseif t == 'cond_undefined' then
        line( 'cond_undefined  ' .. fmtField( node.field )
            .. '  -- field IS NULL / absent check' )


    elseif t == 'cond_not' then
        line( 'cond_not  -- logical NOT' )
        child( node.cond )


    elseif t == 'cond_and' then
        line( 'cond_and  -- logical AND (both must hold)' )
        child( node.left )
        child( node.right )


    elseif t == 'cond_or' then
        line( 'cond_or  -- logical OR (either suffices)' )
        child( node.left )
        child( node.right )


    elseif t == 'cond_lookup_binop' then
        local lu = node.lookup
        local iv = inlineVal( node.value )
        local suffix = {}
        for _, name in ipairs( lu.navs or {} ) do suffix[ #suffix + 1 ] = name end
        for _, name in ipairs( lu.tailPath ) do suffix[ #suffix + 1 ] = name end
        local lhs = lu.root
            .. '[.' .. table.concat( lu.keyPath, '.' ) .. ']'
            .. ( #suffix > 0 and ( '.' .. table.concat( suffix, '.' ) ) or '' )
        if iv then
            line( 'cond_lookup_binop  ' .. lhs .. ' ' .. node.op .. ' ' .. iv
                .. '  -- join to sibling table by current-row key, compare result field' )
        else
            line( 'cond_lookup_binop  ' .. lhs .. ' ' .. node.op
                .. '  -- join to sibling table by current-row key, compare result field' )
            child( node.value )
        end


    elseif t == 'cond_pipe_binop' then
        local p = node.pipe
        local ops = {}
        for _, pipe in ipairs( p.pipes or {} ) do
            ops[ #ops + 1 ] = pipe.name
        end
        local pathStr = ( p.path and #p.path > 0 )
                and ( '@.' .. table.concat( p.path, '.' ) ) or '@'
        local tailStr = ( p.tail and #p.tail > 0 )
                and ( '.' .. table.concat( p.tail, '.' ) ) or ''
        local lhs = '(' .. pathStr .. ' | ' .. table.concat( ops, ' | ' )
                .. ')' .. tailStr
        local iv = inlineVal( node.value )
        if iv then
            line( 'cond_pipe_binop  ' .. lhs .. ' ' .. node.op .. ' ' .. iv
                .. '  -- per-row sub-pipeline compared to operand' )
        else
            line( 'cond_pipe_binop  ' .. lhs .. ' ' .. node.op
                .. '  -- per-row sub-pipeline compared to operand' )
            child( node.value )
        end


    elseif t == 'cond_expr_binop' then
        line( 'cond_expr_binop  ' .. node.op
            .. '  -- general expression comparison' )
        child( node.left )
        child( node.right )


    elseif t == 'cond_expr_in' then
        line( 'cond_expr_in  -- general expression membership test' )
        child( node.left )
        child( node.values )


    -----------------------------------------------------------------------
    -- Navigation
    -----------------------------------------------------------------------

    elseif t == 'nav' then
        line( 'nav  ' .. node.name .. '  -- traverse relationship to child collection' )
        if node.filter then child( node.filter ) end


    -----------------------------------------------------------------------
    -- Projections
    -----------------------------------------------------------------------

    elseif t == 'proj_single' then
        line( 'proj_single  ' .. fmtField( node.path )
            .. '  -- extract one field from each result doc' )


    elseif t == 'proj_tuple' then
        line( 'proj_tuple  -- extract ordered multi-field tuple per doc' )
        for _, fp in ipairs( node.fields ) do
            parts[ #parts + 1 ] = ind2 .. fmtField( fp )
        end


    elseif t == 'proj_record' then
        line( 'proj_record  -- extract named key-value record per doc' )
        for _, item in ipairs( node.items ) do
            parts[ #parts + 1 ] = ind2
                .. item.key .. ': ' .. fmtField( item.path )
        end


    -----------------------------------------------------------------------
    -- Pipes
    -----------------------------------------------------------------------

    elseif t == 'pipe' then
        local pipeDesc = ({
            single  = 'unwrap single-element array; error if count != 1',
            filter  = 'retain elements matching condition',
            map     = 'transform each element via map body',
            count   = 'replace array with element count',
        })[ node.name ] or 'apply pipe operator'
        line( 'pipe  ' .. node.name .. '  -- ' .. pipeDesc )
        if node.args ~= nil then
            local a = node.args
            if type( a ) == 'table' and a.type ~= nil then
                -- Condition or value node.
                child( a )
            elseif type( a ) == 'table' and a.kind ~= nil then
                -- Map-body descriptor.
                parts[ #parts + 1 ] = fmtMapBody( a, depth + 1 )
            end
        end


    -----------------------------------------------------------------------
    -- Values
    -----------------------------------------------------------------------

    elseif t == 'value_string' then
        line( 'value_string  ' .. string.format( '%q', node.value ) .. '  -- string literal' )

    elseif t == 'value_number' then
        line( 'value_number  ' .. tostring( node.value ) .. '  -- numeric literal' )

    elseif t == 'value_bool' then
        line( 'value_bool  ' .. tostring( node.value ) .. '  -- boolean literal' )

    elseif t == 'value_null' then
        line( 'value_null  -- null literal' )

    elseif t == 'value_uuid' then
        line( 'value_uuid  -- generates a fresh UUID at eval time' )

    elseif t == 'value_sandboxuuid' then
        line( 'value_sandboxuuid  -- the write-sandbox folder id at eval time' )

    elseif t == 'value_reg' then
        line( 'value_reg  ' .. fmtReg( node )
            .. '  -- dereference register (optionally walk field path)' )

    elseif t == 'value_field' then
        line( 'value_field  @.' .. table.concat( node.path, '.' )
            .. '  -- current-element field reference (field-vs-field RHS)' )

    elseif t == 'value_array' then
        line( 'value_array  [' .. #node.items .. ']  -- array literal with '
            .. #node.items .. ' item' .. ( #node.items == 1 and '' or 's' ) )
        for _, item in ipairs( node.items ) do child( item ) end

    elseif t == 'value_object' then
        line( 'value_object  -- key-value object literal' )
        for _, entry in ipairs( node.entries ) do
            local key = type( entry.key ) == 'string'
                and entry.key
                or fmtReg( entry.key )
            parts[ #parts + 1 ] = ind2 .. key .. ':'
            parts[ #parts + 1 ] = fmtNode( entry.value, depth + 2 )
        end


    -----------------------------------------------------------------------
    -- Fallback
    -----------------------------------------------------------------------

    else
        line( '(unknown node type: ' .. tostring( t ) .. ')' )
    end

    return table.concat( parts, '\n' )
end


--============================================================================--
-- Public API
--============================================================================--


function WFDslOzAstPrinter.format( ast )
    return fmtNode( ast, 0 )
end

--------------------------------------------------------------------------------

function WFDslOzAstPrinter.dump( source )
    assert( type( source ) == 'string', 'dump: source must be a string' )

    local tokens, lexErr = WFDslOzLexer.tokenize( source )
    if lexErr then return 'ERROR: ' .. lexErr end

    local ast, parseErr = WFDslOzPathParser.parse( tokens )
    if parseErr then return 'ERROR: ' .. parseErr end

    return fmtNode( ast, 0 )
end


--============================================================================--

return WFDslOzAstPrinter
