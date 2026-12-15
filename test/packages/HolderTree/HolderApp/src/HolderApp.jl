module HolderApp

using HolderLow
using HolderLow: limit_of, doubled, kind_of, one_more, two_more, make_point, weight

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
