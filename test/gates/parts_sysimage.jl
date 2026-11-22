# The gate of a system image whose code comes from parts (Step 10 of the plan):
# a system image of HazardApp with its workload as the precompile file, built by
# stock PackageCompiler. The gate times each build, takes the peak memory and the
# CPU time of the build process, counts the functions that the writer compiles
# with LLVM, and runs the workload with the image. The guards (G2 of the plan)
# check the gains of each build with parts against stock, and the gate fails when
# one is lost.
#
#   julia --project=<CompilerServer.jl> test/gates/parts_sysimage.jl <work dir>
using CompilerServer, PackageCompiler, Libdl, Pkg, Serialization
const CS = CompilerServer

const FIXTURES = joinpath(@__DIR__, "..", "fixtures", "m6_hazard")
const WORKLOAD = "HazardApp.report() * HazardApp.changes_report()"

# The resources of the child processes that ended: the largest resident size of
# one of them in bytes (`ru_maxrss`, in KiB on Linux) and their CPU seconds, user
# and system (`getrusage(RUSAGE_CHILDREN)`, Linux layout).
function children_usage()
    ru = zeros(UInt8, 256)
    ccall(:getrusage, Cint, (Cint, Ptr{UInt8}), -1, ru) == 0 || error("getrusage failed")
    words = reinterpret(Int, ru[1:40])
    return (maxrss = words[5] * 1024, cpu = words[1] + words[2] / 1e6 + words[3] + words[4] / 1e6)
end

const DEFINITIONS = """
What the numbers measure (one run of each build):
  s        the wall time of the call `create_sysimage` or `create_sysimage_with_parts`
           in a build process of its own: the workload run, the build process of
           PackageCompiler and the link.
  cpu      the CPU time (user and system, all threads) of the child processes of
           that build process, by `getrusage(RUSAGE_CHILDREN)`.
  peak     the largest resident size of one child process of that build process
           (the build process of PackageCompiler), by `getrusage(RUSAGE_CHILDREN)`.
  llvm     the `julia_` text symbols of the image: the functions that the writer
           compiled with LLVM itself.
  bytes    the size of the image file.
"""

# The bytes of the files of a store folder.
store_bytes(store) = sum((filesize(joinpath(root, f)) for (root, _, files) in walkdir(store) for f in files); init = 0)

# The functions that the writer compiled itself: their symbols in the image.
compiled_functions(image) = count(l -> occursin(r" [tT] julia_", l), readlines(`nm $image`))

if ARGS[1] == "build"
    kind, work, store = ARGS[2], ARGS[3], get(ARGS, 4, "")
    image = joinpath(work, "sys-$kind." * Libdl.dlext)
    options = (project = joinpath(work, "env"), sysimage_path = image, cpu_target = "native",
               precompile_execution_file = joinpath(FIXTURES, "workload.jl"))
    t = @elapsed isempty(store) ? PackageCompiler.create_sysimage(["HazardApp"]; options...) :
                                  CS.create_sysimage_with_parts(["HazardApp"], store; options...)
    usage = children_usage()
    print("\nRESULT ", t, "|", usage.maxrss, "|", usage.cpu)
    exit(0)
end

work = abspath(ARGS[1])
rm(work; recursive = true, force = true)
mkpath(work)
app = joinpath(work, "HazardApp")
cp(joinpath(FIXTURES, "HazardApp"), app)
env = joinpath(work, "env")
previous = Base.active_project()
Pkg.activate(env; io = devnull)
Pkg.develop(path = app; io = devnull)
Pkg.activate(previous; io = devnull)

# The output of the workload with `image`, with no `bench:` line, which holds
# timings. A run with no image gives another line `ccallable`: only an image has
# the C entry of the package.
function workload_output(image)
    out = readchomp(`$(Base.julia_cmd()) -J $image --startup-file=no --project=$env -e "using HazardApp; print($WORKLOAD)"`)
    return join(filter(l -> !startswith(l, "bench:"), split(out, '\n')), '\n')
end

# A build in a child process of its own, so that its peak is its own.
function build(kind, store = nothing)
    out = readchomp(`$(Base.julia_cmd()) --startup-file=no --project=$(dirname(dirname(pathof(CompilerServer)))) $(@__FILE__) build $kind $work $(something(store, ""))`)
    t, rss, cpu = split(chopprefix(last(filter(l -> startswith(l, "RESULT "), split(out, '\n'))), "RESULT "), "|")
    image = joinpath(work, "sys-$kind." * Libdl.dlext)
    return (seconds = parse(Float64, t), rss = parse(Int, rss), cpu = parse(Float64, cpu), image = image,
            llvm = compiled_functions(image), bytes = filesize(image))
end

print(DEFINITIONS)
stock = build("stock")
expected = workload_output(stock.image)
println("stock: ", round(stock.seconds; digits = 1), " s, ", round(stock.cpu; digits = 1), " s cpu, peak ",
        round(Int, stock.rss / 2^20), " MiB, ", stock.llvm, " llvm, ", stock.bytes, " bytes; workload: ",
        count(==('\n'), expected) + 1, " lines")

# The guards: for each build with parts, the measure and its bound as a factor of
# stock. A bound above 1 is a gap where stock is still better: the guard keeps it
# from more loss while it lasts. The gaps, measured on 2026-11-22 with 12 cores:
# the whole build compiles each function as a part with its record (3.59 times
# the wall time of stock, 1.95 times its CPU time); the image of parts exports
# the symbols of the parts and has more unwind tables (1.42 to 1.46 times the
# bytes of stock). The rebuild must not be above stock in any other measure.
const GUARDS = Dict(
    "whole" => (seconds = 4.0, cpu = 2.5, rss = 1.0, llvm = 1.0, bytes = 1.5),
    "rebuild" => (seconds = 1.0, cpu = 1.0, rss = 1.0, llvm = 1.0, bytes = 1.5))
failures = String[]

# A whole build with parts writes the store; a rebuild with no change takes the
# parts that hold.
store = joinpath(work, "store")
for kind in ("whole", "rebuild")
    r = build(kind, store)
    last = CS.apart_read_last(store)
    output = workload_output(r.image)
    println(kind, " with parts: ", round(r.seconds; digits = 1), " s, ", round(r.cpu; digits = 1), " s cpu, peak ",
            round(Int, r.rss / 2^20), " MiB, ", r.llvm, " llvm, ", r.bytes, " bytes; ", last.held, " parts kept, ", last.new,
            " new parts (", round(last.emit_seconds; digits = 1), " s of emission), ", last.linked, " linked, store ",
            store_bytes(store), " bytes; workload: ",
            output == expected ? "the same output" : "OTHER OUTPUT", isempty(last.reasons) ? "" : string("; ", collect(last.reasons)))
    output == expected || (println(output); push!(failures, "$kind: the output of the workload is not the one of stock"))
    for (measure, bound) in pairs(GUARDS[kind])
        p, q = getfield(r, measure), getfield(stock, measure)
        ok = p <= q * bound
        println("  ", ok ? "pass " : "FAIL ", kind, " ", measure, ": ", round(p; digits = 1), " <= ", bound, " x ",
                round(q; digits = 1), " of stock", bound > 1 ? " (a gap)" : "")
        ok || push!(failures, "$kind $measure: $p > $bound x $q of stock")
    end
end
if !isempty(failures)
    println(length(failures), " guards fail:")
    foreach(f -> println("  ", f), failures)
    exit(1)
end
println("all guards pass")
