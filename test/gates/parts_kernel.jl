# The measurement of the package file of ProjecturedKernel from parts: a whole
# build writes each function of the file as a part into a store, and a rebuild
# after an edit takes the parts that still hold. Each write is compared with the
# stock writer on the same sources: its time, the functions that the writer
# compiles itself with LLVM, the parts that it keeps and the new ones, and the
# compile time of the precompile loop of the recorded list
# (`package/ProjecturedKernel/precompile/projectured.txt`) in a process that
# loads the file.
#
#   julia --project=<CompilerServer.jl> test/gates/parts_kernel.jl <work dir> <projectured-julia checkout>
using CompilerServer, Serialization
const CS = CompilerServer

function signatures(list)
    scope = CS.oracle_scope()
    sigs = Any[]
    for line in eachline(list)
        startswith(line, "Tuple{") || continue
        sig = try
            Core.eval(scope, Meta.parse(line))
        catch
            nothing
        end
        sig isa Type && push!(sigs, sig)
    end
    return sigs
end

function run_list(list)
    sigs = signatures(list)
    Base.cumulative_compile_timing(true)
    before = Base.cumulative_compile_time_ns()[1]
    for sig in sigs
        precompile(sig)
    end
    return round((Base.cumulative_compile_time_ns()[1] - before) / 1e9; digits = 2)
end

function child(mode, store, list)
    if mode == "plain" || mode == "parts"
        pkg = Base.identify_package("ProjecturedKernel")
        t = @elapsed mode == "plain" ? Base.compilecache(pkg) : CS.compilecache_with_parts(pkg, store)
        folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", "ProjecturedKernel")
        image = only(filter(endswith(".so"), readdir(folder; join = true)))
        compiled = count(l -> occursin(r" [tT] julia_", l), readlines(`nm $image`))
        w = mode == "parts" ? CS.apart_read_last(store) : (held = 0, new = 0, emit_seconds = 0.0, reasons = Dict())
        print(round(t; digits = 1), " s, ", compiled, " functions compiled by the writer, ", w.held, " parts kept, ",
              w.new, " new parts (", round(w.emit_seconds; digits = 1), " s of emission), ", filesize(image), " bytes",
              isempty(w.reasons) ? "" : string(", ", collect(w.reasons)))
    else
        @eval using ProjecturedKernel
        print(Base.invokelatest(run_list, list), " s of compile time in the precompile loop")
    end
end

if ARGS[1] in ("plain", "parts", "run")
    child(ARGS[1], ARGS[2], ARGS[3])
    exit(0)
end

work, checkout = abspath(ARGS[1]), abspath(ARGS[2])
rm(work; recursive = true, force = true)
mkpath(work)
clone = joinpath(work, "repo")
run(`git clone -q --shared $checkout $clone`)
kernel = joinpath(clone, "package", "ProjecturedKernel")
list = joinpath(kernel, "precompile", "projectured.txt")
store = joinpath(work, "store")
separator = Sys.iswindows() ? ';' : ':'
load_path = join(["@", dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
count_depots = Ref(0)
function run_child(mode)
    depot = mkpath(joinpath(work, "depot-$(count_depots[] += 1)"))
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    write_result = readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel $(@__FILE__) $mode $store $list`, env))
    run_result = readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel $(@__FILE__) run $store $list`, env))
    return string(write_result, "; ", run_result)
end
env = copy(ENV)
env["JULIA_LOAD_PATH"] = load_path
run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel -e 'import Pkg; Pkg.instantiate()'`, env))

println("WHOLE plain: ", run_child("plain"))
println("WHOLE parts: ", run_child("parts"))
base_store = joinpath(work, "base-store")
cp(store, base_store; force = true)

# The edits, each from the sources of the whole build and its store.
file = joinpath(clone, "source", "kernel", "reference", "ReferencePatternString.jl")
source = read(file, String)
edits = [
    "comment" => ("    # whose widened body is unresolvable under a trimmed build.\n" =>
                  "    # whose widened body is unresolvable under a trimmed build (row 4).\n"),
    "code" => ("\"unbalanced brackets in pattern string: \$text\"" =>
               "\"unbalanced brackets in the pattern string: \$text\""),
    "shift" => ("# Split a trailing `[…]` off a component, honouring escapes.\n" =>
                "# A component of a pattern.\n# Split a trailing `[…]` off a component, honouring escapes.\n"),
]
for (name, change) in edits
    changed = replace(source, change)
    changed == source && error("the edit $name does not apply")
    write(file, changed)
    rm(store; recursive = true, force = true)
    cp(base_store, store)
    try
        println("EDIT $name plain: ", run_child("plain"))
        println("EDIT $name parts: ", run_child("parts"))
    finally
        write(file, source)
    end
end
