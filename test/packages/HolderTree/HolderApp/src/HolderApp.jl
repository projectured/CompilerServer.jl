module HolderApp

using HolderLow
using HolderLow: limit_of, add_limit, doubled, kind_of, make_point, weight
using HolderLow: LIMIT as NAMED

include("loop.jl")
include("callers.jl")

# The docstrings of the two packages: the name, the signature, the line and the text of each one.
function list_docstrings()
    found = String[]
    for mod in (HolderLow, HolderApp), (binding, documented) in Base.Docs.meta(mod), signature in documented.order
        docstring = documented.docs[signature]
        push!(found, string("docstring ", binding, " ", signature, " line ", docstring.data[:linenumber], " ", repr(join(docstring.text))))
    end
    return sort!(found)
end

"""
    report(file)

Write what each caller of this package gives into `file`, one line for each, and then the docstrings.
"""
function report(file::String)
    write(file, join([list_results(); list_docstrings()], '\n') * "\n")
    return 0
end

"""
    copy_source(file)

Copy the source of `HolderLow` that this process reads to `file`, and write the names of the network devices
of this process into `file` with `.devices`. The file with `.closed` says whether this process can read a folder
that its mode closes.
"""
function copy_source(file::String)
    write(file, read(joinpath(pkgdir(HolderLow), "src", "HolderLow.jl")))
    devices = [strip(first(split(line, ':'))) for line in readlines("/proc/self/net/dev")[3:end]]
    write(file * ".devices", join(devices, ' '))
    closed = mkdir(file * ".folder"; mode = 0o000)
    can_read = try
        readdir(closed)
        true
    catch failure
        failure isa Base.IOError || rethrow()
        false
    end
    write(file * ".closed", can_read ? "read" : "closed")
    return 0
end

"""
    report_place(file)

Write the standard input of this process, one variable of its environment, its control group and its processors
into `file`.
"""
function report_place(file::String)
    status = read("/proc/self/status", String)
    write(file, string("input = ", repr(read(stdin, String)), "\nvariable = ", repr(get(ENV, "HOLDER_TEST_VARIABLE", "")),
                       "\ngroup = ", chopprefix(readchomp("/proc/self/cgroup"), "0::"),
                       "\ncpus = ", match(r"Cpus_allowed_list:\s+(\S+)", status)[1], "\n"))
    return 0
end

precompile(report, (String,))
precompile(copy_source, (String,))
# The compiler runs these functions when it compiles `report`, so the package file has no machine code of them
# without a request. Their machine code calls the old body of a function that an edit changes.
precompile(scale_most, (Int,))
precompile(hide_more, (Int,))

end
