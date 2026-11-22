# The harness of the measurements (Step 12 of the plan). It generates the test
# project as a git repository with two commits, and runs these scenarios for
# each version: the founding, each edit of `edits.jl` and its taking back, a new
# worktree of the same commit with the shared store, a worktree of the other
# commit, and two worktrees that build at the same time. Each step builds the
# stale package files of the chain in a process of its own, and writes one row
# into `<work dir>/results.csv`: the wall time and the CPU time of the builds,
# the peak memory of a writer, the functions that LLVM compiles, the parts kept
# and new, and whether the output of the workload equals the one of stock.
#
#   julia --project=<CompilerServer.jl> bench/run.jl <work dir> [options]
#
#   --seed N           the seed of the project (1)
#   --size S           small or medium (small)
#   --versions V,...   stock and parts (stock,parts)
#   --julia PATH       the Julia of the builds (this one)
#   --server PATH      the CompilerServer.jl of the writer with parts (this one)
#   --label TEXT       the label of this run in the results (the versions)
#
# A run of another version of our own is a run with other `--julia` and
# `--server` paths and another `--label`; `bench/table.jl` compares the rows of
# several runs.

include(joinpath(@__DIR__, "generate.jl"))
include(joinpath(@__DIR__, "edits.jl"))

# The resources of the children that ended: the largest resident size in bytes,
# and the CPU seconds (`getrusage(RUSAGE_CHILDREN)`, Linux layout).
function gen_children_usage()
    ru = zeros(UInt8, 256)
    ccall(:getrusage, Cint, (Cint, Ptr{UInt8}), -1, ru) == 0 || error("getrusage failed")
    words = reinterpret(Int, ru[1:40])
    return (maxrss = words[5] * 1024, cpu = words[1] + words[2] / 1e6 + words[3] + words[4] / 1e6)
end

# The functions that the writer compiled itself in an image: their symbols.
gen_llvm_functions(image) = count(l -> occursin(r" [tT] julia_", l), readlines(`nm $image`))

# A build: each stale package of the chain in order, with the writer of the
# version. One line for the results, from a process of its own.
function gen_build(version, store, server)
    CS = nothing
    if version == "parts"
        pushfirst!(LOAD_PATH, server)
        CS = Base.require(Base.PkgId(Base.UUID("b9f42e07-4c72-477d-b783-e20d04cdfd76"), "CompilerServer"))
        popfirst!(LOAD_PATH)
    end
    built = String[]
    seconds = 0.0
    llvm = 0
    kept = new = 0
    for p in GEN_PACKAGES
        pkg = Base.identify_package(p)
        Base.isprecompiled(pkg) && continue
        seconds += @elapsed version == "stock" ? Base.compilecache(pkg) :
                                                 Base.invokelatest(CS.compilecache_with_parts, pkg, store)
        push!(built, p)
        folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", p)
        image = last(sort(filter(endswith(".so"), readdir(folder; join = true)); by = mtime))
        llvm += gen_llvm_functions(image)
        if version == "parts"
            last_write = Base.invokelatest(CS.apart_read_last, store, first(Base.invokelatest(CS.apart_product, pkg)))
            kept += last_write.held
            new += last_write.new
        end
    end
    usage = gen_children_usage()
    print("\nRESULT ", join((join(built, "+"), seconds, usage.cpu, usage.maxrss, llvm, kept, new), "|"))
end

if length(ARGS) >= 1 && ARGS[1] == "build"
    gen_build(ARGS[2], ARGS[3], ARGS[4])
    exit(0)
end

using Dates

function gen_options(args)
    options = Dict("seed" => "1", "size" => "small", "versions" => "stock,parts", "julia" => Base.julia_cmd().exec[1],
                   "server" => dirname(@__DIR__), "label" => "")
    work = nothing
    i = 1
    while i <= length(args)
        a = args[i]
        if startswith(a, "--")
            options[a[3:end]] = args[i+1]
            i += 2
        else
            work = abspath(a)
            i += 1
        end
    end
    work === nothing && error("usage: run.jl <work dir> [options]")
    # A label is one field of the CSV file: no comma.
    isempty(options["label"]) && (options["label"] = replace(options["versions"], "," => "+"))
    options["label"] = replace(options["label"], "," => "+")
    return work, options
end

work, options = gen_options(ARGS)
rm(work; recursive = true, force = true)
mkpath(work)
julia = options["julia"]
versions = split(options["versions"], ",")
separator = Sys.iswindows() ? ';' : ':'

# The repository of the project: the base commit, and another commit on the
# branch `other` with an edit of a leaf function.
repo = joinpath(work, "repo")
generate(repo; seed = parse(Int, options["seed"]), size = Symbol(options["size"]))
git(args...) = run(pipeline(`git -C $repo $args`; stdout = devnull, stderr = devnull))
git("init", "-q", "-b", "main")
git("add", "-A")
git("-c", "user.name=bench", "-c", "user.email=bench@localhost", "commit", "-q", "-m", "base")
git("checkout", "-q", "-b", "other")
gen_apply_edit!(repo, "the body of a leaf function")
git("-c", "user.name=bench", "-c", "user.email=bench@localhost", "commit", "-q", "-am", "other")
git("checkout", "-q", "main")

const RESULTS = joinpath(work, "results.csv")
write(RESULTS, "label,version,scenario,step,built,seconds,cpu_seconds,peak_mib,llvm_functions,parts_kept,parts_new,output\n")

# The environment of a build of the worktree `tree` with the depot `depot`, and of
# its workload. The writer with parts loads CompilerServer.jl, so its load path
# names it. The name of a package file depends on the environment, so the
# workload runs in the environment of its build: else it does not find the
# files of the build, and writes its own.
function gen_env(version, tree, depot)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(version == "parts" ? [tree, options["server"], "@stdlib"] : [tree, "@stdlib"], separator)
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    return env
end

# Build the worktree `tree` with the depot `depot`: a command, so that two can run
# at the same time.
gen_build_cmd(version, tree, depot, store) =
    setenv(`$julia --startup-file=no $(@__FILE__) build $version $store $(options["server"])`, gen_env(version, tree, depot))

# A failed build: its row says so, and the run goes on.
const GEN_FAILED = (built = "FAILED", seconds = NaN, cpu = NaN, peak_mib = 0, llvm = 0, kept = 0, new = 0)

function gen_parse_build(out)
    lines = filter(l -> startswith(l, "RESULT "), split(out, '\n'))
    isempty(lines) && return GEN_FAILED
    line = last(lines)
    built, seconds, cpu, maxrss, llvm, kept, new = split(chopprefix(line, "RESULT "), "|")
    return (built = isempty(built) ? "-" : built, seconds = parse(Float64, seconds), cpu = parse(Float64, cpu),
            peak_mib = round(Int, parse(Int, maxrss) / 2^20), llvm = parse(Int, llvm),
            kept = parse(Int, kept), new = parse(Int, new))
end

# The files of the package files of a depot.
gen_cache_files(depot) =
    sort!([joinpath(root, f) for (root, _, files) in walkdir(joinpath(depot, "compiled")) for f in files])

# The output of the workload of the worktree `tree`, with the package files of its
# build. A workload that writes a package file runs code that its build did not
# write: its output is "REBUILT".
function gen_workload(version, tree, depot)
    before = gen_cache_files(depot)
    out = try
        readchomp(setenv(`$julia --startup-file=no $(joinpath(tree, "workload.jl"))`, gen_env(version, tree, depot)))
    catch
        "FAILED"
    end
    gen_cache_files(depot) == before || return "REBUILT"
    return out
end

# The output of a build command, or nothing when it fails.
gen_try_read(cmd) = try readchomp(cmd) catch; "" end

# The output of stock for each step, which the other versions must give.
const EXPECTED = Dict{Tuple{String, String}, String}()

function gen_row(version, scenario, step, r, output)
    key = (scenario, step)
    verdict = output in ("REBUILT", "FAILED") ? output :
              version == "stock" ? (EXPECTED[key] = output; "reference") :
              r.built == "FAILED" ? "FAILED" : !haskey(EXPECTED, key) ? "no reference" :
              output == EXPECTED[key] ? "the same" : "OTHER"
    open(RESULTS, "a") do io
        println(io, join((options["label"], version, scenario, repr(step), r.built, round(r.seconds; digits = 2),
                          round(r.cpu; digits = 2), r.peak_mib, r.llvm, r.kept, r.new, verdict), ","))
    end
    println(rpad(version, 6), " ", rpad(scenario, 22), " ", rpad(step, 52), " ", lpad(round(r.seconds; digits = 1), 6), " s ",
            lpad(r.peak_mib, 5), " MiB ", lpad(r.llvm, 5), " LLVM ", lpad(r.kept, 5), " kept ", lpad(r.new, 5), " new  ", verdict)
end

function gen_step(version, scenario, step, tree, depot, store)
    r = gen_parse_build(gen_try_read(gen_build_cmd(version, tree, depot, store)))
    gen_row(version, scenario, step, r, gen_workload(version, tree, depot))
end

for version in versions
    base = mkpath(joinpath(work, version))
    store = joinpath(base, "store")
    tree(name, commit = "main") = (path = joinpath(base, name);
                                   git("worktree", "add", "-q", "--detach", path, commit); path)
    a = tree("worktree-a")
    depot_a = mkpath(joinpath(base, "depot-a"))
    gen_step(version, "founding", "the first build", a, depot_a, store)
    for (name, _) in GEN_EDITS
        take_back = gen_apply_edit!(a, name)
        gen_step(version, "edit", name, a, depot_a, store)
        take_back()
        gen_step(version, "taking back", name, a, depot_a, store)
    end
    b = tree("worktree-b")
    gen_step(version, "new worktree", "the same commit", b, mkpath(joinpath(base, "depot-b")), store)
    c = tree("worktree-c", "other")
    gen_step(version, "new worktree", "another commit", c, mkpath(joinpath(base, "depot-c")), store)
    d, e = tree("worktree-d"), tree("worktree-e")
    depot_d, depot_e = mkpath(joinpath(base, "depot-d")), mkpath(joinpath(base, "depot-e"))
    tasks = [(@async gen_try_read(gen_build_cmd(version, t, dp, store))) for (t, dp) in ((d, depot_d), (e, depot_e))]
    outs = fetch.(tasks)
    for (k, (t, dp)) in enumerate(((d, depot_d), (e, depot_e)))
        gen_row(version, "two at the same time", "worktree $k", gen_parse_build(outs[k]), gen_workload(version, t, dp))
    end
end
println("results: ", RESULTS)

# The guards of the gains against stock, when the run has both versions.
include(joinpath(@__DIR__, "guard.jl"))
if "stock" in versions && "parts" in versions
    print(GEN_DEFINITIONS)
    gen_guard(RESULTS) || exit(1)
end
