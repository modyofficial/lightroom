return function(self, selector, thisArg)

    if thisArg then
        error("Rx.Observable:flatMapLatest: thisArg not supported", 2)
    end

    return self:select(selector):switch()

end
