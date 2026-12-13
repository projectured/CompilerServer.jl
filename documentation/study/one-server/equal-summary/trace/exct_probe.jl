# A probe of the audit of the reads (README.md, "The audit: each place that reads a callee", door
# D1). Does a caller that the compiler infers in one run with its callee take the value of the
# exception of the callee, where the stored summary of the callee holds only the type? Run it two
# times with the Julia of the branch read-trace:
#
#   julia --startup-file=no exct_probe.jl run     the callee is inferred as a frame of the run of the caller
#   julia --startup-file=no exct_probe.jl cache   the callee is inferred and stored first
struct ProbeError <: Exception
    code::Int
end

@noinline thrower(x) = x > 0 ? throw(ProbeError(1)) : x

function catcher(x)
    try
        thrower(x)
        return nothing
    catch e
        return e.code == 1 ? :one : "other"
    end
end

find_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing

function show_code(f)
    mi = Base.method_instance(f, (Int,))
    ci = mi.cache
    trace = isdefined(ci, :analysis_results) ? Base.Compiler.traverse_analysis_results(find_trace, ci) : nothing
    println(f, ": rettype = ", ci.rettype, ", exctype = ", ci.exctype,
            ", trace = ", trace === nothing ? "none" : string("copies ", collect(trace.copies), " values ", collect(trace.values)))
end

mode = ARGS[1]
mode == "cache" && precompile(thrower, (Int,))
precompile(catcher, (Int,))
println("mode ", mode)
show_code(thrower)
show_code(catcher)
println("catcher(1) = ", repr(catcher(1)))
