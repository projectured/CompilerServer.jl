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

"""
    copy_source(file)

Copy the source of `HolderLow` that this process reads to `file`, and write the names of the network devices
of this process into `file` with `.devices`.
"""
function copy_source(file::String)
    write(file, read(joinpath(pkgdir(HolderLow), "src", "HolderLow.jl")))
    devices = [strip(first(split(line, ':'))) for line in readlines("/proc/self/net/dev")[3:end]]
    write(file * ".devices", join(devices, ' '))
    return 0
end

precompile(report, (String,))
precompile(copy_source, (String,))
# The compiler runs these functions when it compiles `report`, so the package file has no machine code of them
# without a request. Their machine code calls the old body of a function that an edit changes.
precompile(scale_most, (Int,))
precompile(hide_more, (Int,))

end
