# The cost of deterministic object ids (`--deterministic-object-ids=yes`) on the
# package file of ProjecturedKernel: the time of the write and the peak memory of
# the precompile process, with and without the option, and the words in which two
# whole builds of the same sources differ, once both have one build id.
#
#   julia --project=<CompilerServer.jl> test/gates/ids_kernel.jl <work dir> <projectured-julia checkout>

# The largest resident size of a child process that ended, in bytes: `ru_maxrss`
# of `getrusage(RUSAGE_CHILDREN)`, after two `timeval`s, in KiB on Linux.
function children_maxrss()
    ru = zeros(UInt8, 256)
    ccall(:getrusage, Cint, (Cint, Ptr{UInt8}), -1, ru) == 0 || error("getrusage failed")
    return reinterpret(Int, ru[33:40])[1] * 1024
end

if ARGS[1] == "write"
    pkg = Base.identify_package("ProjecturedKernel")
    t = @elapsed Base.compilecache(pkg)
    folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", "ProjecturedKernel")
    files = readdir(folder; join = true)
    print(t, "|", children_maxrss(), "|", only(filter(endswith(".ji"), files)), "|", only(filter(endswith(".so"), files)))
    exit(0)
end

using CompilerServer
const CS = CompilerServer
const RUNS = 3

# A line for each object of the heap of the package file of ProjecturedKernel, in
# the order of the heap: its kind, and the types of a method or of an instance. An
# object that the loader replaced has `0xba` bytes in its header.
function describe(x)
    x isa Core.MethodInstance && return "MI " * string(x.specTypes)
    x isa Core.CodeInstance && return "CI " * string(Base.Compiler.get_ci_mi(x).specTypes)
    x isa Method && return "Method " * string(x.sig)
    x isa Core.Binding && return "Binding " * string(x.globalref)
    x isa Module && return "Module " * string(x)
    x isa DataType && return "DataType " * string(x)
    x isa Core.TypeName && return "TypeName " * string(x.name)
    return string(typeof(x))
end
function heap_order(ji)
    f = CS.read_package_file(ji)
    mod = Base.root_module(Base.identify_package("ProjecturedKernel"))
    small = cglobal(:jl_small_typeof, Ptr{Cvoid})
    lines = String[]
    for pos in sort(f.gctags)
        addr = ccall(:jl_image_object_at, Ptr{UInt64}, (Any, Csize_t), mod, (pos + 8) ÷ 8)
        t = unsafe_load(addr - 8) & ~UInt64(15)
        push!(lines, t == 0xbababababababab0 ? "replaced" : first(describe(unsafe_pointer_to_objref(Ptr{Cvoid}(addr))), 200))
    end
    return lines
end

if ARGS[1] == "order"
    @eval using ProjecturedKernel
    folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", "ProjecturedKernel")
    ji = only(filter(endswith(".ji"), readdir(folder; join = true)))
    Base.pkgorigins[Base.identify_package("ProjecturedKernel")].cachepath == ji || error("another file is loaded")
    write(ARGS[2], join(Base.invokelatest(heap_order, ji), "\n"))
    exit(0)
end

work, checkout = abspath(ARGS[1]), abspath(ARGS[2])
rm(work; recursive = true, force = true)
mkpath(work)
clone = joinpath(work, "repo")
run(`git clone -q --shared $checkout $clone`)
kernel = joinpath(clone, "package", "ProjecturedKernel")
separator = Sys.iswindows() ? ';' : ':'
env = copy(ENV)
env["JULIA_LOAD_PATH"] = join(["@", "@stdlib"], separator)
run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel -e 'import Pkg; Pkg.instantiate(); Pkg.precompile()'`, env))

function write_kernel(option, k)
    depot = mkpath(joinpath(work, "depot-$option-$k"))
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(["@", "@stdlib"], separator)
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    out = readchomp(setenv(`$(Base.julia_cmd()) --deterministic-object-ids=$option --startup-file=no --project=$kernel $(@__FILE__) write`, env))
    t, rss, ji, so = split(out, "|")
    order = joinpath(depot, "order.txt")
    env["JULIA_LOAD_PATH"] = join(["@", dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
    run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel $(@__FILE__) order $order`, env))
    return (seconds = parse(Float64, t), rss = parse(Int, rss), ji = String(ji), so = String(so), order = readlines(order))
end

differing(a, b) = filesize(a) == filesize(b) ? count(i -> i[1] != i[2], zip(read(a), read(b))) : -1
function words(a, b)
    classes = CS.link_differences(a, b)
    classes === nothing && return "files of other sizes"
    return isempty(classes) ? "none" : join(("$v $k" for (k, v) in sort!(collect(classes); by = last, rev = true)), ", ")
end

results = Dict("no" => [], "yes" => [])
for k in 1:RUNS, option in ("no", "yes")
    push!(results[option], write_kernel(option, k))
end
for option in ("no", "yes")
    r = results[option]
    println("option ", option, ": write ", join((round(x.seconds; digits = 2) for x in r), ", "), " s; peak of the precompile process ",
            join((round(Int, x.rss / 2^20) for x in r), ", "), " MiB; .ji ", filesize(r[1].ji), " bytes, .so ", filesize(r[1].so), " bytes")
end
for option in ("no", "yes")
    a, b = results[option][1], results[option][2]
    for x in (a, b)
        CS.link_build_id!(x.ji, x.so, 0x0123456789abcdef)
    end
    println("option ", option, ", two whole builds: .ji ", differing(a.ji, b.ji), " bytes, .so ", differing(a.so, b.so),
            " bytes differ; words of the .ji: ", words(a.ji, b.ji))
end
# Where the order of the objects of two whole builds with the option differs.
a, b = results["yes"][1].order, results["yes"][2].order
k = findfirst(i -> i > length(b) || a[i] != b[i], eachindex(a))
println("order of the objects of two whole builds with the option: ", length(a), " and ", length(b), " objects, ",
        count(i -> i > length(b) || a[i] != b[i], eachindex(a)), " places differ",
        k === nothing ? "" : string("; the first at object ", k, ":"))
if k !== nothing
    for i in max(1, k - 3):min(k + 6, length(a), length(b))
        println("   ", i, (i == k ? " > " : "   "), a[i], "  |  ", b[i])
    end
end
rm(clone; recursive = true, force = true)
