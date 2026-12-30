local Rx = require 'Rx'

local Subject = Rx.Subject

--------------------------------------------------------------------------------

local pauserPrototype = {

    Subject,
        -- superclass

}

--------------------------------------------------------------------------------

function pauserPrototype:pause()

    self:onNext(false)

end

--------------------------------------------------------------------------------

function pauserPrototype:resume()

    self:onNext(true)

end

--------------------------------------------------------------------------------

return Rx.Class('Rx.Pauser', pauserPrototype)
