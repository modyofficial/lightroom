local Rx = require 'Rx'

--------------------------------------------------------------------------------

local recordedPrototype = {

    time = false,
        -- (number) Virtual time at which the value was produced

    value = false,
        -- (any) Value that was produced

}

--------------------------------------------------------------------------------

function recordedPrototype:__init(time, value)

    if type(time) ~= 'number' then
        error("Rx.testing.Recorded: time must be a number", 3)
    end

    self.time = time
    self.value = value

end

--------------------------------------------------------------------------------

function recordedPrototype:__eq(other)

    return self.time == other.time and self.value == other.value

end

--------------------------------------------------------------------------------

function recordedPrototype:__tostring()

    return string.format("%s@%s", tostring(self.value), tostring(self.time))

end

--------------------------------------------------------------------------------

return Rx.Class('Rx.testing.Recorded', recordedPrototype)
