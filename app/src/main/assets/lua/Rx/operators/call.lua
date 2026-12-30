return function(self, operatorFn, ...)

    if type(operatorFn) ~= 'function' then
        error("Observable:call: operatorFn must be a function", 2)
    end

    return operatorFn(self, ...)

end
