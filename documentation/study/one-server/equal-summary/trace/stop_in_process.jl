# The stop of `holder-tree/stop.jl` in one process, for a probe that loads a package file.
#
# A holder of the tree applies the stop after it loads the file of a compiler child. A probe has
# no child and no file: it changes a function of a loaded package with `Core.eval`. This file
# applies the same functions of the stop in the same order, and compiles the new code of each
# member in the place of the load of the file.
#
# The stop keeps only code of an image, so the code that the probe wants to keep must come from a
# package file.

include(joinpath(@__DIR__, "..", "..", "holder-tree", "stop.jl"))

# Apply the stop to the change that replaced the methods `changed` after the world `world`: the
# list and the keep, new machine code for each member that kept code can reach, the test of the
# summaries, and a jump at each old entry of a member.
function apply_stop!(world::UInt, changed::Base.IdSet{Any})
    stop = compute_stop(world, changed)
    keep!(stop)
    for mi in list_members_to_compile(stop)
        precompile(mi.specTypes)
    end
    test_summaries!(stop, true)
    write_jumps!(stop)
    return stop
end

# Where the stop put `mi`: in the list, kept, in the cone with valid code, or outside the cone.
function describe_decision(stop::Stop, mi::Core.MethodInstance)
    mi in stop.list && return "in the list"
    mi in stop.kept && return "kept"
    return haskey(stop.cone, mi) ? "in the cone, with valid code" : "outside the cone"
end

# The counts of the stop that are not zero, in the order of their names.
function describe_counts(stop::Stop)
    names = sort!([key for (key, count) in stop.counts if count != 0])
    return join((string(name, "=", stop.counts[name]) for name in names), " ")
end
