# The gate of a system image whose code comes from parts (Step 10 of the plan):
# a system image of HazardApp with its workload as the precompile file, built by
# stock PackageCompiler. The gate times each build, takes the peak memory of the
# build process, counts the functions that the writer compiles with LLVM, and
# runs the workload with the image.
#
#   julia --project=<CompilerServer.jl> test/gates/parts_sysimage.jl <work dir>
using CompilerServer, PackageCompiler, Libdl, Pkg, Serialization
const CS = CompilerServer

const FIXTURES = joinpath(@__DIR__, "..", "fixtures", "m6_hazard")
const WORKLOAD = "HazardApp.report() * HazardApp.changes_report()"

# The largest resident size of a child process that ended, in bytes: `ru_maxrss`
# of `getrusage(RUSAGE_CHILDREN)`, after two `timeval`s, in KiB on Linux.
function children_maxrss()
    ru = zeros(UInt8, 256)
    ccall(:getrusage, Cint, (Cint, Ptr{UInt8}), -1, ru) == 0 || error("getrusage failed")
    return reinterpret(Int, ru[33:40])[1] * 1024
end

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
    print("\nRESULT ", t, "|", children_maxrss())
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
    t, rss = split(chopprefix(last(filter(l -> startswith(l, "RESULT "), split(out, '\n'))), "RESULT "), "|")
    return (seconds = parse(Float64, t), rss = parse(Int, rss), image = joinpath(work, "sys-$kind." * Libdl.dlext))
end

stock = build("stock")
expected = workload_output(stock.image)
println("stock: ", round(stock.seconds; digits = 1), " s, peak of the build ", round(Int, stock.rss / 2^20), " MiB, ",
        compiled_functions(stock.image), " functions compiled by the writer, ", filesize(stock.image), " bytes; workload: ",
        count(==('\n'), expected) + 1, " lines")

# A whole build with parts writes the store; a rebuild with no change takes the
# parts that hold.
store = joinpath(work, "store")
for kind in ("whole", "rebuild")
    r = build(kind, store)
    last = CS.apart_read_last(store)
    output = workload_output(r.image)
    println(kind, " with parts: ", round(r.seconds; digits = 1), " s, peak of the build ", round(Int, r.rss / 2^20), " MiB, ",
            compiled_functions(r.image), " functions compiled by the writer, ", last.held, " parts kept, ", last.new,
            " new parts (", round(last.emit_seconds; digits = 1), " s of emission), ", last.linked, " linked, ",
            filesize(r.image), " bytes, store ", store_bytes(store), " bytes; workload: ",
            output == expected ? "the same output" : "OTHER OUTPUT", isempty(last.reasons) ? "" : string("; ", collect(last.reasons)))
    output == expected || println(output)
end
