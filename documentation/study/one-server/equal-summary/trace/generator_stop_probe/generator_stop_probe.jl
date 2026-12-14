# The probe of the stop for a macro in a generated body (the door D6 of the study, README.md,
# "The read of the places that the audit did not read").
#
# The probe compiles the package `GeneratorProbe` into a package file, so that the stop of
# `holder-tree/stop.jl` can keep its code. A process then loads the file and changes the package:
# the macro `@scale` gives 100 in place of 1, and `step` gets a new body with an equal summary.
#
# - The case `made`: the generated body calls `step`, so the change ends the code of `made`.
#   The old macro makes `made(1)` return 1, the new macro 100.
# - The case `constant`: the generated body of `made_apart` does not call `step`, so its code
#   stays valid. `call_constant` calls `made_apart` with a constant argument and calls `step`
#   itself, so the change ends the code of `call_constant`. The old macro makes
#   `call_constant(2)` return 3, the new macro 102.
#
# The mode `stock` calls each case after the change, as Julia does. The mode `stop` first applies
# the stop (`stop_in_process.jl`). The probe runs both modes with each generator stub: the stub of
# JuliaLowering, and with `JULIA_USE_FLISP_LOWERING=1` the standard stub.
#
# Run it with the Julia that the stop runs on:
#     julia --startup-file=no generator_stop_probe.jl <a new folder for the depots and the output>

const PROBE = joinpath(@__DIR__, "GeneratorProbe")
const STOP_IN_PROCESS = joinpath(@__DIR__, "..", "stop_in_process.jl")

const CODE = """
using GeneratorProbe
const P = GeneratorProbe
const MODE = ARGS[1]
get_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing
function describe_trace(mi)
    isdefined(mi, :cache) || return "no code instance"
    isdefined(mi.cache, :analysis_results) || return "no trace"
    trace = Base.Compiler.traverse_analysis_results(get_trace, mi.cache)
    trace === nothing && return "no trace"
    return string("copies [", join(string.(trace.copies), ", "), "], values [", join(string.(trace.values), ", "), "]")
end
const INSTANCES = ("made(::Int)" => Base.method_instance(P.made, Tuple{Int}),
                   "made_apart(::Int)" => Base.method_instance(P.made_apart, Tuple{Int}),
                   "call_constant(::Int)" => Base.method_instance(P.call_constant, Tuple{Int}))
println("mode: ", MODE)
println("the generator of made: ", typeof(only(methods(P.made)).generator))
for (name, mi) in INSTANCES
    println("  the trace of ", name, ": ", describe_trace(mi))
end
println("before the change: made(1) = ", P.made(1), ", call_constant(2) = ", P.call_constant(2))
const WORLD = Base.get_world_counter()
const CHANGED = Base.IdSet{Any}(Any[which(P.step, (Int,)), only(methods(getfield(P, Symbol("@scale"))))])
Core.eval(P, :(macro scale()
    return 100
end))
Core.eval(P, :(@noinline step(x::Int) = identity(x)))
MODE == "stop" && include(ARGS[2])
if MODE == "stop"
    stop = apply_stop!(WORLD, CHANGED)
    println("the stop: ", describe_counts(stop))
    for (name, mi) in INSTANCES
        println("  ", name, ": ", describe_decision(stop, mi))
    end
end
println("after the change: made(1) = ", Base.invokelatest(P.made, 1),
        ", call_constant(2) = ", Base.invokelatest(P.call_constant, 2))
"""

function run_child(folder::String, lowering::String, mode::String)
    environment = copy(ENV)
    environment["JULIA_PROJECT"] = PROBE
    environment["JULIA_DEPOT_PATH"] = joinpath(folder, "depot-" * lowering) * ":"
    lowering == "flisp" && (environment["JULIA_USE_FLISP_LOWERING"] = "1")
    command = `$(Base.julia_cmd()) --startup-file=no -e $CODE $mode $STOP_IN_PROCESS`
    return read(ignorestatus(pipeline(setenv(command, environment); stderr = stdout)), String)
end

function main(folder::String)
    mkpath(folder)
    open(joinpath(folder, "output.txt"), "w") do output
        println(output, "Julia: ", Base.GIT_VERSION_INFO.commit_short, " (", VERSION, ")")
        for lowering in ("JuliaLowering", "flisp"), mode in ("stock", "stop")
            println(output, "=== ", lowering, " ", mode)
            print(output, run_child(folder, lowering, mode))
        end
    end
    print(read(joinpath(folder, "output.txt"), String))
end

main(ARGS[1])
