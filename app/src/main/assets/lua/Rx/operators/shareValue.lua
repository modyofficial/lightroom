return function(self, ...)
    local publishValue = self:publishValue(...)
    return publishValue:refCount(), publishValue
end
