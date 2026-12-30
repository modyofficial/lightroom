return function(self)
    local publish = self:publish()
    return publish:refCount(), publish
end
