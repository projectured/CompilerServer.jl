# A statement exports each name that an inner module exports, by a loop. The
# edit takes a name out of the export line of the inner module. The evaluation
# of the statement again takes no export back, so the apply must refuse.
module ReexportStatementNameLeft
    module Inner
        export first_name, second_name
        first_name() = 1
        second_name() = 2
    end
using .Inner
for _name in names(Inner)
    _name === :Inner || Core.eval(@__MODULE__, Expr(:export, _name))
end
shown() = (sort!(filter(!=(:ReexportStatementNameLeft), names(@__MODULE__))), first_name())
end
