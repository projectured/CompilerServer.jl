# The probe of the stop for a generated body (the door D6 of the study, README.md, "The read of
# the places that the audit did not read").
#
# The probe compiles the package `GeneratorProbe` into a package file, so that the stop of
# `holder-tree/stop.jl` can keep its code. A process then loads the file and changes the package.
# Each case gives `step` a new body with an equal summary. This change ends the code of each
# caller of `step`: `made`, `call_constant` and `made_weighted`. The code of `made_apart` stays
# valid.
#
# - The case `macro`: the macro `@scale` also changes, and gives 100 in place of 1. A new run of
#   the generator of `made` and of `made_apart` gives another body. `made(1)` returns 1 with the
#   old macro and 100 with the new macro. `call_constant(2)` returns 3 and 102.
# - The case `callee`: only `step` changes. A new run of each generator gives the same body.
# - The case `generator-call`: the function `weight` also changes, and gives 100 in place of 1.
#   The generator of `made_weighted` calls `weight`. A generator runs in the world of the
#   definition of its method, so a new run calls the old `weight` and gives the same body.
#
# The mode `stock` calls each function after the change, as Julia does. The mode `stop` first
# applies the stop (`stop_in_process.jl`). The probe runs both modes with each generator stub: the
# stub of JuliaLowering, and with `JULIA_USE_FLISP_LOWERING=1` the standard stub. The last line of
# each case says whether the stop gives the result of stock.
#
# Run it with the Julia that the stop runs on:
#     julia --startup-file=no generator_stop_probe.jl <a new folder for the depots and the output>

const PROBE = joinpath(@__DIR__, "GeneratorProbe")
const STOP_IN_PROCESS = joinpath(@__DIR__, "..", "stop_in_process.jl")
const CASES = ("macro", "callee", "generator-call")
const RESULT = "after the change: "

const CODE = """
using GeneratorProbe
const P = GeneratorProbe
const MODE = ARGS[1]
const CASE = ARGS[2]
get_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing
describe_value(value) = value === nothing ? "nothing" : value isa Core.CodeInfo ?
    string("a body of ", length(value.code), " statements") : string(value)
function describe_trace(mi)
    isdefined(mi, :cache) || return "no code instance"
    isdefined(mi.cache, :analysis_results) || return "no trace"
    trace = Base.Compiler.traverse_analysis_results(get_trace, mi.cache)
    trace === nothing && return "no trace"
    text = string("copies [", join(string.(trace.copies), ", "), "], values [", join(string.(trace.values), ", "), "]")
    hasfield(typeof(trace), :generated) || return text
    entries = [string(entry.instance, " ", entry.kind == Base.Compiler.READ_BODY ? "body" : "limit method", ": ",
                      describe_value(entry.value)) for entry in trace.generated]
    return string(text, ", generated [", join(entries, ", "), "]")
end
const INSTANCES = ("made(::Int)" => Base.method_instance(P.made, Tuple{Int}),
                   "made_apart(::Int)" => Base.method_instance(P.made_apart, Tuple{Int}),
                   "call_constant(::Int)" => Base.method_instance(P.call_constant, Tuple{Int}),
                   "made_weighted(::Int)" => Base.method_instance(P.made_weighted, Tuple{Int}))
describe_results() = string("made(1) = ", Base.invokelatest(P.made, 1),
                            ", call_constant(2) = ", Base.invokelatest(P.call_constant, 2),
                            ", made_weighted(1) = ", Base.invokelatest(P.made_weighted, 1))
println("mode: ", MODE, ", case: ", CASE)
println("the generator of made: ", typeof(only(methods(P.made)).generator))
for (name, mi) in INSTANCES
    println("  the trace of ", name, ": ", describe_trace(mi))
end
println("before the change: ", describe_results())
const WORLD = Base.get_world_counter()
const CHANGED = Base.IdSet{Any}(Any[which(P.step, (Int,))])
if CASE == "macro"
    push!(CHANGED, only(methods(getfield(P, Symbol("@scale")))))
    Core.eval(P, :(macro scale()
        return 100
    end))
elseif CASE == "generator-call"
    push!(CHANGED, which(P.weight, ()))
    Core.eval(P, :(weight() = 100))
end
Core.eval(P, :(@noinline step(x::Int) = identity(x)))
MODE == "stop" && include(ARGS[3])
if MODE == "stop"
    stop = apply_stop!(WORLD, CHANGED)
    println("the stop: ", describe_counts(stop))
    for (name, mi) in INSTANCES
        println("  ", name, ": ", describe_decision(stop, mi))
    end
    for note in stop.notes
        println("  note: ", replace(note, '\\t' => " | "))
    end
end
println("$RESULT", describe_results())
"""

function run_child(folder::String, lowering::String, mode::String, case::String)
    environment = copy(ENV)
    environment["JULIA_PROJECT"] = PROBE
    environment["JULIA_DEPOT_PATH"] = joinpath(folder, "depot-" * lowering) * ":"
    lowering == "flisp" && (environment["JULIA_USE_FLISP_LOWERING"] = "1")
    command = `$(Base.julia_cmd()) --startup-file=no -e $CODE $mode $case $STOP_IN_PROCESS`
    return read(ignorestatus(pipeline(setenv(command, environment); stderr = stdout)), String)
end

# The line of a child with the results after the change, or "" when the child printed none.
function find_result(text::String)
    for line in split(text, '\n')
        startswith(line, RESULT) && return String(line)
    end
    return ""
end

function main(folder::String)
    mkpath(folder)
    open(joinpath(folder, "output.txt"), "w") do output
        println(output, "Julia: ", Base.GIT_VERSION_INFO.commit_short, " (", VERSION, ")")
        for case in CASES, lowering in ("JuliaLowering", "flisp")
            results = String[]
            for mode in ("stock", "stop")
                println(output, "=== ", case, " ", lowering, " ", mode)
                text = run_child(folder, lowering, mode, case)
                print(output, text)
                push!(results, find_result(text))
            end
            println(output, "=== ", case, " ", lowering, ": the stop gives the result of stock: ",
                    !isempty(results[1]) && results[1] == results[2])
        end
    end
    print(read(joinpath(folder, "output.txt"), String))
end

main(ARGS[1])
