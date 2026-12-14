# The probe of the copy that `ExpandAtomicModifyPass` makes in an image (the door D7 of the study,
# README.md, "The read of the places that the audit did not read").
#
# The pass reads the body of the function of an atomic modify and inlines it into the caller
# (`llvm-expand-atomic-modify.cpp`). After it inlines the function, it can read and inline the
# body of a function that the function calls, if that body is in the same module. An image gives
# no safepoint at the entry to a small code instance, so that the pass can inline it
# (`aotcompile.cpp:1259-1260`).
#
# The probe compiles the package `AtomicCopyProbe` into a package file. The package has three
# callers with an atomic modify:
#
# - `change_direct!`: the function of the modify is `add_value`.
# - `change_through!`: the function of the modify is `apply_noinline`, which calls `add_value`.
# - `change_chain!`: the function of the modify is `apply_chain`, which calls `level_1`, which
#   calls `level_2`, which calls `level_3`.
#
# A process loads the file and prints the trace of each code instance and the inferred code of
# `apply_noinline`. It then changes the package: `add_value` and `level_2` each get a new body
# with an equal summary, which adds 100. The mode `stock` calls each caller after the change, as
# Julia does. The mode `stop` first applies the stop of `holder-tree/stop.jl`
# (`stop_in_process.jl`). The old bodies make each caller return `1 => 3`, the new bodies
# `1 => 103`.
#
# The probe then prints the machine code of each function in the file, with the atomic
# instructions and the calls of each.
#
# Run it with the Julia that the stop runs on:
#     julia --startup-file=no atomic_copy_probe.jl <a new folder for the depot and the output>

const PROBE = joinpath(@__DIR__, "AtomicCopyProbe")
const STOP_IN_PROCESS = joinpath(@__DIR__, "..", "stop_in_process.jl")
const NAMES = ("change_direct!", "change_through!", "change_chain!", "apply_noinline", "add_value", "apply_chain",
               "level_1", "level_2", "level_3")

const CODE = """
using AtomicCopyProbe
const P = AtomicCopyProbe
const MODE = ARGS[1]
get_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing
function print_traces(f)
    for mi in Base.specializations(only(methods(f)))
        ci = isdefined(mi, :cache) ? mi.cache : nothing
        while ci !== nothing
            trace = isdefined(ci, :analysis_results) ?
                Base.Compiler.traverse_analysis_results(get_trace, ci) : nothing
            if trace === nothing
                println("  ", mi.specTypes, ": no trace")
            else
                println("  ", mi.specTypes, ": copies [", join(string.(trace.copies), ", "),
                        "], values [", join(string.(trace.values), ", "), "]")
            end
            ci = isdefined(ci, :next) ? ci.next : nothing
        end
    end
end
const CALLERS = ("change_direct!" => P.change_direct!, "change_through!" => P.change_through!,
                 "change_chain!" => P.change_chain!)
# Each call goes through dispatch, so that it runs the machine code of the caller in the file.
run_each() = join((string(name, "(Box(1), 2) = ", Base.invokelatest(f, P.Box(1), 2)) for (name, f) in CALLERS), ", ")
println("mode: ", MODE)
if MODE == "stock"
    println("the trace of each code instance of the file:")
    for f in (P.change_direct!, P.change_through!, P.change_chain!, P.apply_noinline, P.add_value,
              P.apply_chain, P.level_1, P.level_2, P.level_3)
        print_traces(f)
    end
    println("the inferred code of apply_noinline:")
    println(Base.code_typed(P.apply_noinline, (Int, Int))[1])
end
println("before the change: ", run_each())
const WORLD = Base.get_world_counter()
const CHANGED = Base.IdSet{Any}(Any[which(P.add_value, (Int, Int)), which(P.level_2, (Int, Int))])
Core.eval(P, :(add_value(a::Int, b::Int) = a + b + 100))
Core.eval(P, :(level_2(a::Int, b::Int) = (@noinline level_3(a, b)) + 100))
MODE == "stop" && include(ARGS[2])
if MODE == "stop"
    stop = apply_stop!(WORLD, CHANGED)
    println("the stop: ", describe_counts(stop))
    for (name, f) in CALLERS
        println("  ", name, ": ", describe_decision(stop, Base.method_instance(f, Tuple{P.Box, Int})))
    end
end
println("after the change: ", Base.invokelatest(run_each))
"""

# The names of the functions of the file whose name starts with `julia_<name>_`. A symbol of
# the file writes `!` as `NOT.`.
function find_symbols(file::String, name::String)
    prefix = "julia_" * replace(name, "!" => "NOT.") * "_"
    symbols = String[]
    for line in eachline(`nm $file`)
        fields = split(line)
        length(fields) == 3 || continue
        startswith(fields[3], prefix) && push!(symbols, String(fields[3]))
    end
    return symbols
end

function write_function!(output::IO, file::String, symbol::String)
    lines = readlines(`objdump -d --no-show-raw-insn --disassemble=$symbol $file`)
    start = findfirst(line -> occursin("<$symbol>:", line), lines)
    body = start === nothing ? String[] : lines[(start + 1):end]
    body = filter(line -> !isempty(strip(line)) && !startswith(line, "Disassembly of"), body)
    atomics = filter(line -> occursin(r"\block\b|cmpxchg|xadd", line), body)
    calls = filter(line -> occursin(r"\bcall", line), body)
    println(output, "  $symbol: $(length(body)) instructions")
    println(output, "    atomic instructions: $(length(atomics))")
    foreach(line -> println(output, "      ", strip(line)), atomics)
    println(output, "    calls: $(length(calls))")
    foreach(line -> println(output, "      ", strip(line)), calls)
    println(output, "    all instructions:")
    foreach(line -> println(output, "      ", strip(line)), body)
end

function run_child(depot::String, mode::String)
    environment = copy(ENV)
    environment["JULIA_PROJECT"] = PROBE
    environment["JULIA_DEPOT_PATH"] = depot * ":"
    command = `$(Base.julia_cmd()) --startup-file=no -e $CODE $mode $STOP_IN_PROCESS`
    return read(ignorestatus(pipeline(setenv(command, environment); stderr = stdout)), String)
end

function main(folder::String)
    mkpath(folder)
    depot = joinpath(folder, "depot")
    run_output = run_child(depot, "stock") * run_child(depot, "stop")
    files = String[]
    compiled = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)", "AtomicCopyProbe")
    isdir(compiled) && append!(files, filter(endswith(".so"), readdir(compiled; join=true)))
    open(joinpath(folder, "output.txt"), "w") do output
        println(output, "Julia: ", Base.GIT_VERSION_INFO.commit_short, " (", VERSION, ")")
        println(output, "the runs of the package:")
        print(output, run_output)
        println(output, "package files: ", length(files))
        for file in files
            println(output, "the machine code of the file ", basename(file), ":")
            for name in NAMES
                symbols = find_symbols(file, name)
                isempty(symbols) && println(output, "  julia_$(name)_*: not in the file")
                foreach(symbol -> write_function!(output, file, symbol), symbols)
            end
        end
    end
    print(read(joinpath(folder, "output.txt"), String))
end

main(ARGS[1])
