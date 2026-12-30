return function(self, bufferSize, windowSize, scheduler)
    local replay = self:replay(nil, bufferSize, windowSize, scheduler)
    return replay:refCount(), replay
end
