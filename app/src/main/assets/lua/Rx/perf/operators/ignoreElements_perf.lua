local Rx = require 'Rx'

local AbstractObserver = Rx.AbstractObserver
local CompositeDisposable = Rx.CompositeDisposable
local ObservableBase = Rx.ObservableBase

--------------------------------------------------------------------------------

local IgnoreElementsObserver = Rx.Class 'Rx.internals.IgnoreElementsObserver' {

    AbstractObserver,
        -- superclass

    _observer = false,
        -- (Observer)

    ----------------------------------------------------------------------------

    __init = function(self, observer)

        self._observer = observer

    end,

    ----------------------------------------------------------------------------

    next = function(...)
    end,

    ----------------------------------------------------------------------------

    error = function(self, ...)

        self._observer:onError(...)

    end,

    ----------------------------------------------------------------------------

    completed = function(self)

        self._observer:onCompleted()

    end,

}

--------------------------------------------------------------------------------

local IgnoreElementsObservable = Rx.Class 'Rx.internals.IgnoreElementsObservable' {

    ObservableBase,
        -- superclass

    _source = false,
        -- (Observable)

    ----------------------------------------------------------------------------

    __init = function(self, source)
        self._source = source
    end,

    ----------------------------------------------------------------------------

    subscribeCore = function(self, observer)

        local innerObserver = IgnoreElementsObserver(observer)
        return CompositeDisposable(
            self._source:subscribe(innerObserver),
            innerObserver)

    end,

}

--------------------------------------------------------------------------------

return function(self)
    return IgnoreElementsObservable(self)
end
