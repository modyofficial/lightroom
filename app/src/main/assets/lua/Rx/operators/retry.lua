local Rx = require 'Rx'

local enumerableRepeat = Rx.internals.Enumerable.rep

return function(self, retryCount)
    return enumerableRepeat(retryCount, self):catch()
end
