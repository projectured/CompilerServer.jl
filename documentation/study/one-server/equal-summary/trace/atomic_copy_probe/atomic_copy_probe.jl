# The probe of the copy that `ExpandAtomicModifyPass` makes in an image.
#
# The pass reads the body of the function of an atomic modify and inlines it into the caller
# (`llvm-expand-atomic-modify.cpp`). After it inlines the function, it can read and inline the
# body of a function that the function calls, if that body is in the same module. An image gives
# no safepoint at the entry to a small code instance, so that the pass can inline it
# (`aotcompile.cpp:1259-1260`). The trace of the inference writes no entry for that copy.
#
# The probe compiles the package `AtomicCopyProbe` into a package file. It prints the trace of
# each code instance of the file, the inferred code of `apply_noinline`, and the machine code of the two callers and of the two callees in the
# file, with the atomic instructions and the calls of each.
#
# Run it with the Julia of the branch `current-code`:
#     julia --startup-file=no atomic_copy_probe.jl <a new folder for the depot and the output>

const PROBE = joinpath(@__DIR__, "AtomicCopyProbe")
const NAMES = ("change_direct!", "change_through!", "apply_noinline", "add_value")

const CODE = """
using AtomicCopyProbe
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
println("the trace of each code instance of the file:")
for f in (AtomicCopyProbe.change_direct!, AtomicCopyProbe.change_through!,
          AtomicCopyProbe.apply_noinline, AtomicCopyProbe.add_value)
    print_traces(f)
end
println("the inferred code of apply_noinline:")
println(Base.code_typed(AtomicCopyProbe.apply_noinline, (Int, Int))[1])
box = AtomicCopyProbe.Box(1)
println("change_direct!(Box(1), 2) = ", AtomicCopyProbe.change_direct!(box, 2))
box = AtomicCopyProbe.Box(1)
println("change_through!(Box(1), 2) = ", AtomicCopyProbe.change_through!(box, 2))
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

function main(folder::String)
    mkpath(folder)
    depot = joinpath(folder, "depot")
    environment = copy(ENV)
    environment["JULIA_PROJECT"] = PROBE
    environment["JULIA_DEPOT_PATH"] = depot * ":"
    command = `$(Base.julia_cmd()) --startup-file=no -e $CODE`
    run_output = read(setenv(command, environment), String)
    files = String[]
    compiled = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)", "AtomicCopyProbe")
    isdir(compiled) && append!(files, filter(endswith(".so"), readdir(compiled; join=true)))
    open(joinpath(folder, "output.txt"), "w") do output
        println(output, "Julia: ", Base.GIT_VERSION_INFO.commit_short, " (", VERSION, ")")
        println(output, "the run of the package:")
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
