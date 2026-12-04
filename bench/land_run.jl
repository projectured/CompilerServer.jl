# The run before a land: a history of the generated project (`history.jl`) through
# the compiler server, in a time budget (PD9 and D16 of the plan of the test
# project). Three phases, one after the other:
#
# 1. The two ways of each change: `history_run.jl` on the history.
# 2. The package files of each commit with stock and with parts, from the first
#    commit on, while the budget of the phase lasts. A version keeps its depot and
#    its store from commit to commit, as a worktree does.
# 3. The executable of each commit with stock (`run.jl app stock`) and with the
#    one command of this package (`CompilerServer.executable_build`), from the
#    first commit on, while the budget lasts. The report says how many fit.
#
# A task of the run reads the memory of each process below it once a second. A
# row of a build has the peak of the job of the run in the build (the sum of the
# proportional sizes of the processes), and the largest resident size of one process.
# A build of the executable with the one command has a peak for each of its steps,
# by the times that the command reports.
#
#   julia --project=<CompilerServer.jl> bench/land_run.jl WORK_FOLDER REPOSITORY [--budget SECONDS] [--tasks N] [--record FILE]
#
# `--tasks` is the count of fresh loads of the first phase at the same time, beside
# the process of the chain (6). `--record FILE` compares the measures of the run
# with a stored record (`record.jl`).
#
# WORK_FOLDER is made new. The budget is 1800 s with no option: the first phase
# runs whole, the second one takes half of the time that is left, and the third
# one the rest. A pair of builds after the first one of its phase starts only when
# the longest pair before it can end in the phase. The result is `land.tsv` in
# WORK_FOLDER, the measures of the run in `summary.tsv`, and a summary on the
# standard output. The run exits with 1 when it passes its budget or is worse than
# its record.

using CompilerServer
const CS = CompilerServer
include(joinpath(@__DIR__, "description.jl"))
include(joinpath(@__DIR__, "record.jl"))

const SERVER = dirname(@__DIR__)
const BENCH = @__DIR__

git(dir::String, arguments...) = readchomp(Cmd(`git $(collect(String, arguments))`; dir))

# ── The memory of the processes below this one ──────────────────────────────

# The process ids of each process below `root`, from the parent of each process.
function descendants(root::Integer)
    parents = Dict{Int, Int}()
    for name in readdir("/proc")
        pid = tryparse(Int, name)
        pid === nothing && continue
        stat = try
            read("/proc/$pid/stat", String)
        catch
            continue
        end
        fields = split(stat[findlast(')', stat) + 2:end])
        parents[pid] = parse(Int, fields[2])
    end
    found = Int[]
    for pid in keys(parents)
        p = pid
        while haskey(parents, p) && p > 1
            p = parents[p]
            p == Int(root) && (push!(found, pid); break)
        end
    end
    return found
end

# The value of the line `key` of a file of a process in `/proc`, in KiB.
function proc_kib(pid::Integer, file::String, key::String)
    try
        for line in eachline("/proc/$pid/$file")
            startswith(line, key) && return parse(Int, split(line)[2])
        end
    catch
    end
    return 0
end

# The name of the program of a process and the end of its command line: the start of
# the command of each Julia process is the same.
function command_of(pid::Integer)
    words = try
        split(read("/proc/$pid/cmdline", String), '\0'; keepempty = false)
    catch
        return ""
    end
    isempty(words) && return ""
    tail = join(words[2:end], ' ')
    return string(basename(words[1]), " … ", last(tail, 110))
end

# The samples of a run: for each second the time, the sum of the proportional sizes
# of the processes below this one, and the largest resident size of one of them with
# its command. The proportional size divides a shared page between the processes
# that share it, so a fork does not count its pages twice.
mutable struct Sampler
    samples::Vector{Tuple{Float64, Int, Int, String}}
    running::Bool
end

function start_sampler()
    sampler = Sampler(Tuple{Float64, Int, Int, String}[], true)
    @async try
        while sampler.running
            pids = descendants(getpid())
            sizes = [(proc_kib(pid, "status", "VmRSS:"), pid) for pid in pids]
            total = sum(pid -> proc_kib(pid, "smaps_rollup", "Pss:"), pids; init = 0)
            largest = isempty(sizes) ? (0, 0) : maximum(sizes)
            push!(sampler.samples, (time(), total, largest[1], largest[2] == 0 ? "" : command_of(largest[2])))
            sleep(1.0)
        end
    catch error
        println(stderr, "the sampler of the memory stopped: ", sprint(showerror, error))
    end
    return sampler
end

# The peak of the sum and of the largest process in the time from `t0` to `t1`, in MiB.
function peak_between(sampler::Sampler, t0::Float64, t1::Float64)
    inside = [s for s in sampler.samples if t0 <= s[1] <= t1]
    isempty(inside) && return (job = 0, process = 0, command = "")
    largest = inside[argmax([s[3] for s in inside])]
    return (job = maximum(s[2] for s in inside) ÷ 1024, process = largest[3] ÷ 1024, command = largest[4])
end

# ── The rows ────────────────────────────────────────────────────────────────

const COLUMNS = ("phase", "commit", "version", "what", "seconds", "job_peak_mib", "process_peak_mib", "process", "result")

function row!(io::IO, rows::Vector, fields...)
    values = String[replace(string(f), '\t' => ' ', '\n' => ' ') for f in fields]
    push!(rows, values)
    println(io, join(values, '\t'))
    flush(io)
    return values
end

function environment(tree::String, depot::String; server::Bool = true)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(server ? (tree, SERVER, "@stdlib") : (tree, "@stdlib"), ':')
    env["JULIA_DEPOT_PATH"] = join((depot, DEPOT_PATH...), ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    return env
end

# Run `command` and answer its output, its seconds and the times of its start and
# its end.
function timed_read(command::Cmd, log::String)
    t0 = time()
    ok = success(pipeline(command; stdout = log, stderr = log))
    return (ok = ok, text = read(log, String), seconds = time() - t0, t0 = t0, t1 = time())
end

# The steps that the one command times itself, one after the other. Each other step
# is a step that the process of the step before it reports, inside the time of that
# process.
const COMMAND_STEPS = ("normal_build", "package_files", "loaded_process", "next_process", "link", "results_process",
                       "changes_process", "changes_link")

# The name, the start and the end of each step of the text `name=seconds,…` of a
# build that started at `start`. The steps that a process reports go at the end of
# its time, because the start of the process comes before them.
function step_windows(text::AbstractString, start::Float64)
    steps = [(String(name), parse(Float64, seconds)) for (name, seconds) in split.(split(text, ','), '=')]
    windows = Tuple{String, Float64, Float64}[]
    t, k = start, 1
    while k <= length(steps)
        name, seconds = steps[k]
        push!(windows, (name, t, t + seconds))
        inner = k + 1
        while inner <= length(steps) && !(steps[inner][1] in COMMAND_STEPS)
            inner += 1
        end
        s = t + seconds - sum(last, steps[k + 1:inner - 1]; init = 0.0)
        for (inner_name, inner_seconds) in steps[k + 1:inner - 1]
            push!(windows, (inner_name, s, s + inner_seconds))
            s += inner_seconds
        end
        t += seconds
        k = inner
    end
    return windows
end

# The seconds that the next pair of builds of a phase can take: the longest pair
# after the first one, or twice the stock build of the first pair when there is no
# such pair. The first pair of a phase holds the first build, which takes longer.
next_pair_seconds(pairs::Vector{Float64}, first_stock::Float64) = length(pairs) > 1 ? maximum(pairs[2:end]) : 2 * first_stock

# The code of the one command of this package for the executable, in a process of its own.
const BUILD_CODE = """
using CompilerServer
r = CompilerServer.executable_build(ARGS[1], ARGS[2]; workload = ARGS[3], statements = [ARGS[4]])
println("WAY ", r.way, '\\t', r.reason, '\\t', join((string(name, "=", round(value; digits = 2)) for (name, value) in r.steps), ","))
"""

function run_land(arguments::Vector{String})
    rest = copy(arguments)
    budget = 1800.0
    tasks = 6
    record = ""
    while (index = findfirst(startswith("--"), rest)) !== nothing
        name, value = rest[index], rest[index + 1]
        name == "--budget" && (budget = parse(Float64, value))
        name == "--tasks" && (tasks = parse(Int, value))
        name == "--record" && (record = abspath(value))
        deleteat!(rest, index:index + 1)
    end
    work, repository = abspath(rest[1]), abspath(rest[2])
    started = time()
    rm(work; recursive = true, force = true)
    mkpath(work)
    commits = String.(split(git(repository, "rev-list", "--reverse", "HEAD"), '\n'))
    sampler = start_sampler()
    rows = Vector{String}[]
    io = open(joinpath(work, "land.tsv"), "w")
    println(io, join(COLUMNS, '\t'))

    # 1. The two ways of each change.
    log = joinpath(work, "two-ways.log")
    r = timed_read(`$(Base.julia_cmd()) --startup-file=no --threads=1 --project=$SERVER $(joinpath(BENCH, "history_run.jl"))
                    $(joinpath(work, "two-ways")) $repository --tasks $tasks`, log)
    peak = peak_between(sampler, r.t0, r.t1)
    summary = filter(line -> startswith(line, "commits ") || startswith(line, "not equal"), split(r.text, '\n'))
    row!(io, rows, "two ways", "all", "parts", "the history", round(r.seconds; digits = 1), peak.job, peak.process, peak.command,
         join(summary, "; "))

    # 2. The package files of each commit, with stock and with parts.
    phase_end = time() + (budget - (time() - started)) / 2
    tree = joinpath(work, "tree")
    run(`git clone -q --shared $repository $tree`)
    depots = Dict(version => mkpath(joinpath(work, "depot-$version")) for version in ("stock", "parts"))
    store = joinpath(work, "store")
    files_done = 0
    pairs, first_stock = Float64[], 0.0
    for (k, commit) in enumerate(commits)
        k == 1 || time() + next_pair_seconds(pairs, first_stock) <= phase_end || break
        pair_start = time()
        run(`git -C $tree checkout -q --force $commit`)
        for version in ("stock", "parts")
            log = joinpath(work, "files-$(k - 1)-$version.log")
            r = timed_read(setenv(`$(Base.julia_cmd()) --startup-file=no $(joinpath(BENCH, "run.jl")) build $version $store $SERVER $tree`,
                                  environment(tree, depots[version]; server = version == "parts")), log)
            peak = peak_between(sampler, r.t0, r.t1)
            lines = filter(line -> startswith(line, "RESULT "), split(r.text, '\n'))
            result = r.ok && !isempty(lines) ? chopprefix(last(lines), "RESULT ") : "FAILED, see $log"
            row!(io, rows, "package files", k - 1, version, "built|seconds|cpu|maxrss|llvm|kept|new", round(r.seconds; digits = 1),
                 peak.job, peak.process, peak.command, result)
            k == 1 && version == "stock" && (first_stock = r.seconds)
        end
        push!(pairs, time() - pair_start)
        files_done = k
    end

    # 3. The executable of each commit, with stock and with the one command.
    application = gen_application_name(gen_read_description(tree))
    exe_done = 0
    apps = Dict(version => joinpath(work, "app-$version") for version in ("stock", "parts"))
    pairs, first_stock = Float64[], 0.0
    for (k, commit) in enumerate(commits)
        k == 1 || time() + next_pair_seconds(pairs, first_stock) <= started + budget || break
        pair_start = time()
        run(`git -C $tree checkout -q --force $commit`)
        workload, statements = joinpath(tree, "workload.jl"), joinpath(tree, "statements.jl")
        for version in ("stock", "parts")
            log = joinpath(work, "exe-$(k - 1)-$version.log")
            command = version == "stock" ?
                setenv(`$(Base.julia_cmd()) --startup-file=no --project=$SERVER $(joinpath(BENCH, "run.jl")) app stock $tree $(apps[version]) $(joinpath(work, "exe-store"))`,
                       environment(SERVER, depots[version]; server = false)) :
                setenv(`$(Base.julia_cmd()) --startup-file=no --project=$SERVER -e $BUILD_CODE $(joinpath(tree, application)) $(apps[version]) $workload $statements`,
                       environment(SERVER, depots[version]; server = false))
            r = timed_read(command, log)
            peak = peak_between(sampler, r.t0, r.t1)
            way = filter(line -> startswith(line, "WAY ") || startswith(line, "APP "), split(r.text, '\n'))
            result = r.ok && !isempty(way) ? last(way) : "FAILED, see $log"
            row!(io, rows, "executable", k - 1, version, "the build", round(r.seconds; digits = 1), peak.job, peak.process, peak.command,
                 result)
            k == 1 && version == "stock" && (first_stock = r.seconds)
            # The peak of each step of the one command, by the times that it reports.
            if version == "parts" && startswith(result, "WAY ")
                for (name, t0, t1) in step_windows(split(result, '\t')[end], r.t0)
                    p = peak_between(sampler, t0, t1)
                    row!(io, rows, "executable step", k - 1, version, name, round(t1 - t0; digits = 2), p.job, p.process, p.command, "")
                end
            end
        end
        push!(pairs, time() - pair_start)
        exe_done = k
    end
    sampler.running = false
    close(io)
    total = time() - started
    println("the run before a land: ", round(total; digits = 1), " s of a budget of ", budget, " s; ", length(commits) - 1,
            " commits; the package files of ", files_done, " commits and the executable of ", exe_done, " commits fit")
    for values in rows
        values[1] == "executable step" && continue
        println("    ", rpad(values[1], 15), rpad(values[2], 5), rpad(values[3], 7), lpad(values[5], 8), " s, job ", lpad(values[6], 6),
                " MiB, process ", lpad(values[7], 6), " MiB  ", first(values[9], 150))
    end
    for values in rows
        values[1] == "executable step" || continue
        println("    the step ", rpad(values[4], 24), " of the executable of commit ", values[2], ": ", values[5], " s, job ", values[6],
                " MiB, process ", values[7], " MiB")
    end
    println("the peak of all: the job ", maximum(s[2] for s in sampler.samples; init = 0) ÷ 1024, " MiB, one process ",
            maximum(s[3] for s in sampler.samples; init = 0) ÷ 1024, " MiB")
    summary_file = write_measures(joinpath(work, "summary.tsv"), compute_land_measures(work))
    compared = isempty(record) ? 0 : compare_with_record(record, summary_file)
    return total <= budget && compared == 0 ? 0 : 1
end

abspath(PROGRAM_FILE) == (@__FILE__) && exit(run_land(ARGS))
