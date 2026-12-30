local Rx = require 'Rx'

local enumerableRepeat = Rx.internals.Enumerable.rep

return function(self, notifier)
    return enumerableRepeat(nil, self):catchWhen(notifier)
end
