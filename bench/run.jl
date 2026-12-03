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
#   --executable SET   the steps that also build and run the executable: none,
#                      some (the first build, the edit of a leaf function, its
#                      taking back, and a new worktree) or all (some)
#   --executable-compare yes|no
#                      after each executable of the version with parts that is
#                      not the first build, also a whole build of that
#                      executable, to compare the two images (yes)
#   --agents N,...     the counts of worktrees that work at the same time, each
#                      with its own edit, build and tests (2,4,8)
#
# Besides `results.csv` (the builds), the run writes `measures.csv`: one row for
# each other measure of a step (the tests, the session of use, the frames, the
# executable, the agents), with its name and its value.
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

# A build: each stale package of the worktree `tree` in load order, with the writer
# of the version. One line for the results, from a process of its own.
function gen_build(version, store, server, tree)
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
    for p in gen_package_names(gen_read_description(tree))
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
    gen_build(ARGS[2], ARGS[3], ARGS[4], ARGS[5])
    exit(0)
end

# The build of the executable of the application of the worktree `tree` into `dir`,
# with the writer of the version, in a process of its own; one line for the results.
function gen_app(version, tree, dir, store)
    PC = Base.require(Base.PkgId(Base.UUID("9b87118b-4619-50d2-8e1e-99f35a4d4d9d"), "PackageCompiler"))
    CS = Base.require(Base.PkgId(Base.UUID("b9f42e07-4c72-477d-b783-e20d04cdfd76"), "CompilerServer"))
    opts = (incremental = true, cpu_target = "native", precompile_execution_file = joinpath(tree, "workload.jl"),
            precompile_statements_file = joinpath(tree, "statements.jl"), force = true)
    app = joinpath(tree, gen_application_name(gen_read_description(tree)))
    seconds = @elapsed version == "stock" ? Base.invokelatest(PC.create_app, app, dir; opts...) :
                                            Base.invokelatest(CS.create_app_with_parts, app, dir, store; opts...)
    usage = gen_children_usage()
    # The passes of the build, the parts that its first pass made, and the
    # functions that the writer of its last pass compiled itself.
    passes, new, writer = 1, 0, 0
    if version != "stock"
        news = Base.invokelatest(getproperty, CS, :APART_IMAGE_PASSES)
        passes, new = length(news), first(news)
        writer = Base.invokelatest(CS.apart_read_last, store).writer
    end
    print("\nAPP ", join((seconds, usage.cpu, usage.maxrss, passes, new, writer), "|"))
end

if length(ARGS) >= 1 && ARGS[1] == "app"
    gen_app(ARGS[2], ARGS[3], ARGS[4], ARGS[5])
    exit(0)
end

using Dates

function gen_options(args)
    options = Dict("seed" => "1", "size" => "small", "versions" => "stock,parts", "julia" => Base.julia_cmd().exec[1],
                   "server" => dirname(@__DIR__), "label" => "", "executable" => "some", "agents" => "2,4,8",
                   "executable-compare" => "yes")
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
# The packages of the project, in load order.
const GEN_NAMES = gen_package_names(gen_read_description(repo))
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
const MEASURES = joinpath(work, "measures.csv")
write(MEASURES, "label,version,scenario,step,measure,value\n")

# A row of `measures.csv`. A value holds no comma.
gen_measure(version, scenario, step, measure, value) = open(MEASURES, "a") do io
    println(io, join((options["label"], version, scenario, repr(step), measure, replace(string(value), "," => "+")), ","))
end

# The cores that this process may use: the image threads of a build of stock,
# and the threads of the emission of parts.
const GEN_CORES = Int(ccall(:uv_available_parallelism, Cuint, ()))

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
    setenv(`$julia --startup-file=no $(@__FILE__) build $version $store $(options["server"]) $tree`, gen_env(version, tree, depot))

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

# The full test suite of the worktree `tree` with the package files of its
# build: the wall time of its process, the unit files that do not pass, and the
# count of unit files. A test process that writes a package file did not test
# the code of the build.
function gen_tests(version, tree, depot)
    before = gen_cache_files(depot)
    t = time_ns()
    out = gen_try_read(setenv(`$julia --startup-file=no --compiled-modules=existing $(joinpath(@__DIR__, "run_tests.jl")) $tree`,
                              gen_env(version, tree, depot)))
    seconds = (time_ns() - t) / 1e9
    lines = filter(l -> startswith(l, "TEST "), split(out, '\n'))
    failed = String[String(split(l)[2]) for l in lines if split(l)[3] != "pass"]
    return (seconds = seconds, failed = gen_cache_files(depot) == before ? failed : ["REBUILT"], total = length(lines))
end

# The session of use and the frames of the application from the package files of
# the build: the output, the JIT compilations of the whole process, the times of
# the frames and the peak memory.
function gen_use(version, tree, depot)
    before = gen_cache_files(depot)
    trace = tempname()
    out = gen_try_read(setenv(`$julia --startup-file=no --trace-compile=$trace -e $(gen_entry_code(gen_read_description(tree)))`,
                              gen_env(version, tree, depot)))
    # Julia makes the file of the trace with its first statement: no file, no compilation.
    jit = isfile(trace) ? count(l -> startswith(l, "precompile("), readlines(trace)) : 0
    rm(trace; force = true)
    use = gen_parse_use(out, jit)
    gen_cache_files(depot) == before || return merge(use, (output = "REBUILT", trace = "REBUILT"))
    return use
end

function gen_parse_use(out, jit)
    lines = split(out, '\n')
    output = something(findfirst(l -> startswith(l, "output "), lines), 0)
    frames = something(findfirst(l -> startswith(l, "frames "), lines), 0)
    (output == 0 || frames == 0) &&
        return (output = "FAILED", trace = "FAILED", jit = jit, first = NaN, p50 = NaN, p99 = NaN, maxrss_mib = 0)
    trace = something(findfirst(l -> startswith(l, "trace "), lines), 0)
    f = split(lines[frames])
    return (output = String(lines[output]), trace = trace == 0 ? "FAILED" : String(lines[trace]), jit = jit,
            first = parse(Float64, f[3]), p50 = parse(Float64, f[5]),
            p99 = parse(Float64, f[7]), maxrss_mib = round(Int, parse(Int, f[9]) / 2^20))
end

# The outputs of stock for each step, which the other versions must give.
const EXPECTED_USE = Dict{Tuple{String, String, String}, String}()

function gen_same(version, scenario, step, kind, output)
    key = (scenario, step, kind)
    output in ("REBUILT", "FAILED") && return output
    version == "stock" && (EXPECTED_USE[key] = output; return "reference")
    haskey(EXPECTED_USE, key) || return "no reference"
    return output == EXPECTED_USE[key] ? "the same" : "OTHER"
end

# The tests and the session of use of a step, into `measures.csv`.
function gen_after_build(version, scenario, step, tree, depot)
    t = gen_tests(version, tree, depot)
    gen_measure(version, scenario, step, "test_seconds", round(t.seconds; digits = 2))
    gen_measure(version, scenario, step, "test_files", t.total)
    gen_measure(version, scenario, step, "test_failed", isempty(t.failed) ? "none" : join(t.failed, "+"))
    gen_measure(version, scenario, step, "test_verdict", gen_same(version, scenario, step, "tests", join(t.failed, "+")))
    u = gen_use(version, tree, depot)
    gen_measure(version, scenario, step, "use_output", gen_same(version, scenario, step, "use", u.output))
    gen_measure(version, scenario, step, "use_trace", gen_same(version, scenario, step, "use_trace", u.trace))
    gen_measure(version, scenario, step, "use_jit", u.jit)
    gen_measure(version, scenario, step, "frame_first_ms", round(u.first; digits = 2))
    gen_measure(version, scenario, step, "frame_p50_ms", round(u.p50; digits = 2))
    gen_measure(version, scenario, step, "frame_p99_ms", round(u.p99; digits = 2))
    gen_measure(version, scenario, step, "use_maxrss_mib", u.maxrss_mib)
    println(rpad(version, 6), " ", rpad(scenario, 22), " ", rpad(step, 52), " tests ", round(t.seconds; digits = 1), " s, ",
            length(t.failed), " of ", t.total, " fail; use ", u.jit, " jit, first frame ", round(u.first; digits = 1), " ms")
end

# The executable of a step: its build in a process of its own, its bytes, its
# starts, its output and its JIT compilations in use.
function gen_executable(version, scenario, step, tree, depot, store, dir)
    lines = gen_executable_build(version, tree, depot, store, dir)
    if isempty(lines)
        gen_measure(version, scenario, step, "exe_output", "FAILED")
        return
    end
    seconds, cpu, maxrss, passes, new, writer = split(chopprefix(last(lines), "APP "), "|")
    exe = joinpath(dir, "bin", gen_application_name(gen_read_description(tree)))
    image = joinpath(dir, "lib", "julia", "sys." * Base.Libc.Libdl.dlext)
    starts = Float64[]
    run_out = ""
    for i in 1:5
        t0 = time_ns()
        p = open(`$exe`)
        readline(p)
        push!(starts, (time_ns() - t0) / 1e6)
        run_out = read(p, String)
        wait(p)
    end
    trace = tempname()
    gen_try_read(`$exe --julia-args --trace-compile=$trace`)
    # Julia makes the file of the trace with its first statement: no file, no compilation.
    jit = isfile(trace) ? count(l -> startswith(l, "precompile("), readlines(trace)) : 0
    rm(trace; force = true)
    use = gen_parse_use(run_out, jit)
    bytes = sum(filesize(joinpath(r, f)) for (r, _, fs) in walkdir(dir) for f in fs)
    for (measure, value) in (("exe_build_seconds", round(parse(Float64, seconds); digits = 2)),
                             ("exe_build_cpu_seconds", round(parse(Float64, cpu); digits = 2)),
                             ("exe_build_peak_mib", round(Int, parse(Int, maxrss) / 2^20)),
                             ("exe_passes", parse(Int, passes)), ("exe_parts_new", parse(Int, new)),
                             ("exe_parts_writer", parse(Int, writer)),
                             ("exe_image_bytes", filesize(image)), ("exe_app_bytes", bytes),
                             ("exe_start_ms", round(sort(starts)[3]; digits = 1)),
                             ("exe_output", gen_same(version, scenario, step, "exe", use.output)),
                             ("exe_trace", gen_same(version, scenario, step, "exe_trace", use.trace)),
                             ("exe_jit", use.jit), ("exe_frame_first_ms", round(use.first; digits = 2)),
                             ("exe_frame_p99_ms", round(use.p99; digits = 2)), ("exe_maxrss_mib", use.maxrss_mib))
        gen_measure(version, scenario, step, measure, value)
    end
    println(rpad(version, 6), " ", rpad(scenario, 22), " ", rpad(step, 52), " executable ", seconds[1:min(end, 5)], " s in ",
            passes, " pass(es), ", new, " new parts, image ", filesize(image), " bytes, start ",
            round(sort(starts)[3]; digits = 1), " ms, ", jit, " jit")
    version == "parts" && scenario != "founding" && options["executable-compare"] == "yes" &&
        gen_executable_whole_compare(version, scenario, step, tree, depot, store, dir, image)
end

# The build of the executable of the application of the worktree `tree` into
# `dir`, in a process of its own: the lines of its results.
function gen_executable_build(version, tree, depot, store, dir)
    env = gen_env(version, tree, depot)
    env["JULIA_LOAD_PATH"] = join([options["server"], "@stdlib"], separator)
    # The build of the executable compiles the packages in an environment of its
    # own: into a depot of its own, so that the depot of the step holds only the
    # files of the builds of the steps.
    env["JULIA_DEPOT_PATH"] = join([mkpath(dir * "-depot"), DEPOT_PATH...], separator)
    env["JULIA_IMAGE_THREADS"] = string(GEN_CORES)
    out = gen_try_read(setenv(`$julia --startup-file=no --project=$(options["server"]) $(@__FILE__) app $version $tree $dir $store`, env))
    return filter(l -> startswith(l, "APP "), split(out, '\n'))
end

# The system image of the executable of a step against a whole build of the same
# sources. The harness moves the store of the step aside, builds the executable
# again with an empty store at the same path into the same folder and with the
# same depot (the image names the path of its store, and its product has the name
# of its folder), compares the two images, and puts the store of the step back.
function gen_executable_whole_compare(version, scenario, step, tree, depot, store, dir, image)
    mine = tempname(dirname(depot))
    aside = store * "-aside"
    differ = -1
    seconds = "0"
    cp(image, mine)
    mv(store, aside)
    try
        lines = gen_executable_build(version, tree, depot, store, dir)
        if !isempty(lines)
            seconds = first(split(chopprefix(last(lines), "APP "), "|"))
            differ = gen_bytes_differ(mine, image)
        end
    finally
        rm(store; recursive = true, force = true)
        mv(aside, store)
        rm(mine; force = true)
    end
    gen_measure(version, scenario, step, "exe_whole_bytes_differ", differ)
    gen_measure(version, scenario, step, "exe_whole_build_seconds", round(parse(Float64, seconds); digits = 2))
    println(rpad(version, 6), " ", rpad(scenario, 22), " ", rpad(step, 52), " the image against a whole build (",
            seconds[1:min(end, 5)], " s): ", differ, " bytes differ")
end

# The steps that build the executable too.
gen_with_executable(scenario, step) = options["executable"] == "all" ||
    options["executable"] == "some" && ((scenario == "founding") ||
                                        (scenario in ("edit", "taking back") && step == "the body of a leaf function") ||
                                        (scenario == "new worktree" && step == "the same commit"))

# The bytes of the newest package files (`.ji` and `.so`) of the packages of the
# project in a depot.
function gen_package_bytes(depot)
    ji = so = 0
    for p in GEN_NAMES
        folder = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)", p)
        isdir(folder) || continue
        files = filter(endswith(".ji"), readdir(folder; join = true))
        isempty(files) && continue
        newest = last(sort(files; by = mtime))
        ji += filesize(newest)
        so += filesize(chopsuffix(newest, ".ji") * "." * Base.Libc.Libdl.dlext)
    end
    return (ji = ji, so = so)
end

# The newest `.ji` file of a package in the folder `folder` of a depot whose name
# starts with `prefix`, and its `.so` file, or nothing.
function gen_newest_pair(folder, prefix = "")
    isdir(folder) || return nothing
    files = filter(f -> endswith(f, ".ji") && startswith(basename(f), prefix), readdir(folder; join = true))
    isempty(files) && return nothing
    ji = last(sort(files; by = mtime))
    return (ji, chopsuffix(ji, ".ji") * "." * Base.Libc.Libdl.dlext)
end

# The bytes that differ between two files; each byte of the longer file that the
# other does not have counts too.
function gen_bytes_differ(a, b)
    x, y = read(a), read(b)
    return count(((u, v),) -> u != v, zip(x, y)) + abs(length(x) - length(y))
end

# The package files of a step against a whole build of the same sources. The
# harness moves the files of the step aside, builds each package again with an
# empty store into the same depot (a file names the path of its depot), compares
# the newest `.ji` and `.so` file of each package, and puts the files of the
# step back for the next step.
function gen_whole_compare(version, scenario, step, tree, depot)
    compiled = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)")
    aside = mktempdir(dirname(depot))
    store = mktempdir(dirname(depot))
    differ = 0
    files = String[]
    try
        for p in GEN_NAMES
            isdir(joinpath(compiled, p)) && mv(joinpath(compiled, p), joinpath(aside, p))
        end
        r = gen_parse_build(gen_try_read(gen_build_cmd(version, tree, depot, store)))
        for p in GEN_NAMES
            # The file of the step is the newest of the environment of the whole
            # build: the name of a file is that of its environment, then its id.
            whole = gen_newest_pair(joinpath(compiled, p))
            env_prefix = whole === nothing ? "" : basename(whole[1])[1:findlast('_', basename(whole[1]))]
            mine = gen_newest_pair(joinpath(aside, p), env_prefix)
            if r.built == "FAILED" || mine === nothing || whole === nothing
                differ = -1
                push!(files, string(p, " missing"))
                continue
            end
            for (a, b, ext) in ((mine[1], whole[1], "ji"), (mine[2], whole[2], "so"))
                n = gen_bytes_differ(a, b)
                n == 0 && continue
                differ >= 0 && (differ += n)
                push!(files, string(p, ".", ext, " ", n))
            end
        end
    finally
        for p in GEN_NAMES
            rm(joinpath(compiled, p); recursive = true, force = true)
            isdir(joinpath(aside, p)) && mv(joinpath(aside, p), joinpath(compiled, p))
        end
        rm(aside; recursive = true, force = true)
        rm(store; recursive = true, force = true)
    end
    gen_measure(version, scenario, step, "whole_bytes_differ", differ)
    gen_measure(version, scenario, step, "whole_files_differ", isempty(files) ? "none" : join(files, "+"))
    println(rpad(version, 6), " ", rpad(scenario, 22), " ", rpad(step, 52), " against a whole build: ",
            differ == 0 ? "equal" : join(files, ", "))
end

function gen_step(version, scenario, step, tree, depot, store)
    r = gen_parse_build(gen_try_read(gen_build_cmd(version, tree, depot, store)))
    gen_row(version, scenario, step, r, gen_workload(version, tree, depot))
    bytes = gen_package_bytes(depot)
    gen_measure(version, scenario, step, "package_ji_bytes", bytes.ji)
    gen_measure(version, scenario, step, "package_so_bytes", bytes.so)
    gen_measure(version, scenario, step, "build_cpu_use", round(r.cpu / (r.seconds * GEN_CORES); digits = 3))
    gen_after_build(version, scenario, step, tree, depot)
    version == "parts" && gen_whole_compare(version, scenario, step, tree, depot)
    gen_with_executable(scenario, step) &&
        gen_executable(version, scenario, step, tree, depot, store, joinpath(dirname(depot), "app-" * basename(tree)))
end

# The edit of an agent: the body of a leaf function of the low package, with a
# constant of the agent, so that each agent makes code of its own.
function gen_agent_edit!(tree, k)
    target = gen_target(gen_read_description(tree), "leaf")
    file = joinpath(tree, target.file)
    write(file, replace(read(file, String), Regex("($(target.name)\\(x\\) = x \\* \\d+) \\+ 1") => SubstitutionString("\\1 + $(k + 10)");
                        count = 1))
end

# The tools of the builds and of the tests get their package files in the shared
# depot before any measure, so that no step compiles CompilerServer or Test.
for version in versions
    env = gen_env(version, repo, DEPOT_PATH[1])
    env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, separator)
    code = version == "parts" ? "using CompilerServer, Test" : "using Test"
    run(setenv(`$julia --startup-file=no -e $code`, env))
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
        version == "parts" && gen_whole_compare(version, "two at the same time", "worktree $k", t, dp)
    end
    # N agents at the same time: each makes a worktree, edits it, builds it and
    # runs its tests. The throughput is the cycles that they finish in an hour.
    for n in parse.(Int, split(options["agents"], ","))
        t0 = time_ns()
        tasks = map(1:n) do k
            @async begin
                t = tree("agents-$n-$k")
                gen_agent_edit!(t, k)
                dp = mkpath(joinpath(base, "depot-agents-$n-$k"))
                r = gen_parse_build(gen_try_read(gen_build_cmd(version, t, dp, store)))
                tests = gen_tests(version, t, dp)
                (r = r, tests = tests)
            end
        end
        results = fetch.(tasks)
        wall = (time_ns() - t0) / 1e9
        step = "$n agents"
        gen_measure(version, "agents", step, "agents_wall_seconds", round(wall; digits = 2))
        gen_measure(version, "agents", step, "agents_cycles_per_hour", round(n / wall * 3600; digits = 1))
        gen_measure(version, "agents", step, "agents_build_seconds_max", round(maximum(x.r.seconds for x in results); digits = 2))
        gen_measure(version, "agents", step, "agents_peak_mib_max", maximum(x.r.peak_mib for x in results))
        gen_measure(version, "agents", step, "agents_failed_builds", count(x -> x.r.built == "FAILED", results))
        gen_measure(version, "agents", step, "agents_tests_failed",
                    join(sort(unique(f for x in results for f in x.tests.failed)), "+"))
        println(rpad(version, 6), " ", rpad("agents", 22), " ", rpad(step, 52), " ", round(wall; digits = 1), " s for all, ",
                round(n / wall * 3600; digits = 1), " cycles in an hour")
    end
end
println("results: ", RESULTS)

# The guards of the gains against stock, when the run has both versions.
include(joinpath(@__DIR__, "guard.jl"))
if "stock" in versions && "parts" in versions
    print(GEN_DEFINITIONS)
    gen_guard(RESULTS) || exit(1)
end
