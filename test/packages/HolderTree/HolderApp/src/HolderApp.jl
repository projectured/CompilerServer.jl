module HolderApp

using HolderLow
using HolderLow: limit_of, add_limit, doubled, kind_of, make_point, weight
using HolderLow: LIMIT as NAMED

include("loop.jl")
include("callers.jl")

"""
    report(file)

Write what each caller of this package gives into `file`, one line for each.
"""
function report(file::String)
    write(file, join(list_results(), '\n') * "\n")
    return 0
end

precompile(report, (String,))

end
