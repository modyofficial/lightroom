local Rx = require 'Rx'
local enumerableOf = Rx.internals.Enumerable.of

return function(...)
    return enumerableOf({ ... }):catch()
end
