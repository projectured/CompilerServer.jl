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
    return (seconds = parse(Float64, t), rss = parse(Int, rss), ji = String(ji), so = String(so))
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
rm(clone; recursive = true, force = true)
