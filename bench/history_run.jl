# The run of a history of the generated project (`history.jl`) through the compiler
# server, in the two ways that need no image. A process keeps the packages loaded
# from their sources and applies each commit as a server applies an edit. After an
# applied commit it runs the workload, gives the store the new parts of the code,
# and writes the digest of its program. A commit that the apply does not take ends
# the process, and a new process loads the project at that commit. Beside these
# processes, a new process for each commit loads the sources of the commit, and its
# digest is compared with the digest of the loaded process.
#
#   JULIA_LOAD_PATH=<repository copy>:<CompilerServer.jl>:@stdlib is set by the script.
#   julia --threads=1 --project=<CompilerServer.jl> bench/history_run.jl WORK_FOLDER REPOSITORY [--tasks N] [--fault COMMIT] [--record FILE]
#
# WORK_FOLDER is made new. `--tasks` is the count of fresh loads at the same time,
# beside the process of the chain (2 with no option). `--fault COMMIT` puts a fault into the apply of that commit by
# hand: the apply gets the text of before of one changed file, so it skips the
# forms of that file. The run must show that commit as not equal to its fresh load.
# `--record FILE` compares the measures of the run with a stored record
# (`record.jl`); the run then exits with 1 when it is worse than the record, and
# not when a commit is not equal to its fresh load, because the record holds that count.
#
# The result is `rows.tsv` in WORK_FOLDER, one row for each commit, the measures of
# the run in `summary.tsv`, and a summary on the standard output. The words of a row:
#   outcome    `loaded` for the commit of a new process, `applied`, `refused`,
#              `stopped` for an input that changed (a project file), or `fault`
#   seconds    the time of the load or of the apply
#   workload   the time of the workload after it: the code that the edit ended
#              compiles again
#   functions  the functions with new code after the workload
#   new, held  the parts that the store got and the parts that it had
#   peak       the largest resident size of the process in the step, in MiB
#   job        the largest memory of the job up to the step, in MiB
#   equal      `yes` when the digest of the loaded process is that of a fresh load

using CompilerServer
import TOML
const CS = CompilerServer
include(joinpath(@__DIR__, "loaded.jl"))
include(joinpath(@__DIR__, "record.jl"))

const SERVER = dirname(@__DIR__)
const COLUMNS = ("commit", "hash", "kinds", "outcome", "reason", "seconds", "workload", "parts_seconds", "functions", "new", "held",
                 "digest_seconds", "peak", "job", "equal", "differing")

git(dir::String, arguments...) = readchomp(Cmd(`git $(collect(String, arguments))`; dir))

# A line of a digest with the words of the value of a global in a fixed order: a
# table by object identity prints its entries in the order of their addresses,
# which each process gives differently.
function normalize_line(line::AbstractString)
    startswith(line, "global ") || return String(line)
    name, value = split(line, " = "; limit = 2)
    return string(name, " = ", join(sort!(split(value, r"[(), ]+"; keepempty = false)), ' '))
end

# The lines of the output of the project: the report of each package. The call goes
# through the module, with no `using` in `Main`: a name that `Main` can see prints
# with no module, and then the digest of a process depends on what ran before it.
output_lines(modules::Vector{Module}) = String[string(Base.invokelatest(Base.invokelatest(getglobal, m, :report))) for m in modules]

function read_names(tree::String)
    description = TOML.parsefile(joinpath(tree, "description.toml"))
    return String[package["name"] for package in description["packages"]], String(description["application"]["package"])
end

function write_digest(file::String, names::Vector{String})
    modules = CS.chain_modules(names)
    lines, _ = Base.invokelatest(CS.oracle_lines, modules)
    output = output_lines(modules)
    open(file, "w") do io
        foreach(line -> println(io, line), lines)
        foreach(line -> println(io, "output ", line), output)
    end
    return nothing
end

# ── One process: the load at a commit, and the commits that it applies ──────

function run_segment(work::String, clone::String, start::Int, fault::Int)
    commits = readlines(joinpath(work, "commits.txt"))
    checkout(commit) = run(`git -C $clone checkout -q --force $commit`)
    checkout(commits[start])
    names, application = read_names(clone)
    app = joinpath(clone, application)
    segment = mkpath(joinpath(work, "segment-$start"))
    # One store for each process of the run: a process after a commit that the
    # apply did not take finds the parts of the processes before it.
    store = joinpath(work, "store")
    seen = Base.IdSet{Core.CodeInstance}()
    rows = open(joinpath(work, "rows-$start.tsv"), "w")
    function row(k, outcome, reason, seconds, workload, parts, digest_seconds)
        println(rows, join((k - 1, commits[k][1:10], outcome, replace(reason, '\t' => ' '), round(seconds; digits = 3),
                            round(workload; digits = 3), round(parts.seconds; digits = 3), parts.given, parts.new, parts.held,
                            round(digest_seconds; digits = 3), loaded_peak_mib(), loaded_job_peak_mib()), '\t'))
        flush(rows)
    end
    loaded_reset_peak!()
    state, load_seconds = loaded_load!(app, segment)
    modules = CS.chain_modules(names)
    workload = loaded_workload(modules)
    parts = Base.invokelatest(loaded_parts!, seen, modules, store, false)
    digest_seconds = @elapsed write_digest(joinpath(work, "digest-$start.txt"), names)
    row(start, "loaded", "", load_seconds, workload, parts, digest_seconds)
    next = length(commits) + 1
    for k in (start + 1):length(commits)
        checkout(commits[k])
        hidden = nothing
        if k - 1 == fault
            # The fault: the apply sees the text of before of the first changed
            # source file, and the file gets the text of the commit again after it.
            changed = split(git(clone, "diff", "--name-only", commits[k - 1], commits[k], "--", ":(glob)*/src/*.jl", ":(exclude,glob)*Test/src/*.jl"), '\n')
            hidden = joinpath(clone, first(changed))
            text = read(hidden, String)
            write(hidden, git(clone, "show", string(commits[k - 1], ":", first(changed))) * "\n")
        end
        loaded_reset_peak!()
        state, outcome, seconds, reason = loaded_apply!(app, segment, state, k)
        hidden === nothing || write(hidden, text)
        if outcome !== :applied
            row(k, string(outcome), reason, seconds, 0.0, (seconds = 0.0, given = 0, new = 0, held = 0), 0.0)
            next = k
            break
        end
        workload = try
            loaded_workload(modules)
        catch error
            reason = string("the workload fails: ", first(sprint(showerror, error), 200))
            NaN
        end
        parts = Base.invokelatest(loaded_parts!, seen, modules, store, true)
        digest_seconds = @elapsed write_digest(joinpath(work, "digest-$k.txt"), names)
        row(k, "applied", reason, seconds, workload, parts, digest_seconds)
    end
    close(rows)
    write(joinpath(work, "next-$start.txt"), string(next))
    return nothing
end

# ── The digest of a fresh load of the sources of a commit ───────────────────

const FRESH_CODE = """
using CompilerServer
import TOML
const CS = CompilerServer
tree, file = ARGS
description = TOML.parsefile(joinpath(tree, "description.toml"))
names = String[package["name"] for package in description["packages"]]
tracked = CS.chain_tracked(joinpath(tree, description["application"]["package"]))
files = String[abspath(f) for (f, _) in tracked]
roots = String[r for (_, r) in tracked]
CS.rc_load_tracked(files, CS.rc_root_paths(roots), files)
modules = CS.chain_modules(names)
lines, _ = CS.oracle_lines(modules)
output = String[string(Base.invokelatest(Base.invokelatest(getglobal, m, :report))) for m in modules]
open(file, "w") do io
    foreach(line -> println(io, line), lines)
    foreach(line -> println(io, "output ", line), output)
end
"""

function environment(tree::String)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join((tree, SERVER, "@stdlib"), ':')
    return env
end

# Write the digest of a fresh load of the sources of the commit `k` to
# `fresh-K.txt`. Answer whether the load succeeded.
function load_fresh(work::String, clone::String, commits::Vector{String}, k::Int)
    tree = mkpath(joinpath(work, "fresh", string(k)))
    run(pipeline(Cmd(`git archive $(commits[k])`; dir = clone), Cmd(`tar -x -C $tree`)))
    file = joinpath(work, "fresh-$k.txt")
    command = `$(Base.julia_cmd()) --startup-file=no --threads=1 --project=$SERVER -e $FRESH_CODE $tree $file`
    log = joinpath(work, "fresh-$k.log")
    success(pipeline(setenv(command, environment(tree)); stdout = log, stderr = log)) || return false
    rm(tree; recursive = true)
    return true
end

# Compare the digest of the loaded process at the commit `k` with the digest of its
# fresh load. Answer whether they are equal and the count of the lines that differ;
# the lines go to `diff-K.txt`.
function compare_fresh(work::String, k::Int, loaded_fresh::Bool)
    loaded_fresh || return (equal = "no", differing = -1)
    fresh = Set(normalize_line(line) for line in eachline(joinpath(work, "fresh-$k.txt")))
    loaded = Set(normalize_line(line) for line in eachline(joinpath(work, "digest-$k.txt")))
    only_fresh, only_loaded = sort!(collect(setdiff(fresh, loaded))), sort!(collect(setdiff(loaded, fresh)))
    isempty(only_fresh) && isempty(only_loaded) && return (equal = "yes", differing = 0)
    open(joinpath(work, "diff-$k.txt"), "w") do io
        foreach(line -> println(io, "only in the fresh load: ", line), only_fresh)
        foreach(line -> println(io, "only in the loaded process: ", line), only_loaded)
    end
    return (equal = "no", differing = length(only_fresh) + length(only_loaded))
end

# ── The run ─────────────────────────────────────────────────────────────────

function take_option!(rest::Vector{String}, name::String, default::String)
    index = findfirst(==(name), rest)
    index === nothing && return default
    value = rest[index + 1]
    deleteat!(rest, index:index + 1)
    return value
end

function run_history(arguments::Vector{String})
    rest = copy(arguments)
    tasks = parse(Int, take_option!(rest, "--tasks", "2"))
    fault = parse(Int, take_option!(rest, "--fault", "-1"))
    record = take_option!(rest, "--record", "")
    work, repository = abspath(rest[1]), abspath(rest[2])
    started = time()
    rm(work; recursive = true, force = true)
    mkpath(work)
    clone = joinpath(work, "repo")
    run(`git clone -q --shared $repository $clone`)
    commits = String.(split(git(clone, "rev-list", "--reverse", "HEAD"), '\n'))
    write(joinpath(work, "commits.txt"), join(commits, '\n') * "\n")
    kinds = Dict{Int, Vector{String}}()
    for line in readlines(joinpath(clone, "history.tsv"))[2:end]
        commit, kind, _ = split(line, '\t')
        push!(get!(() -> String[], kinds, parse(Int, commit)), String(kind))
    end
    # The fresh loads of the commits run beside the processes of the chain: a fresh
    # load needs only the sources of its commit.
    fresh_loads = @async asyncmap(k -> load_fresh(work, clone, commits, k), eachindex(commits); ntasks = tasks)
    # The processes, one after the other: each one loads at a commit and applies
    # the commits after it up to the first one that it does not take.
    start, raw = 1, Vector{String}[]
    while start <= length(commits)
        log = joinpath(work, "segment-$start.log")
        command = `$(Base.julia_cmd()) --startup-file=no --threads=1 --project=$SERVER $(@__FILE__) --segment $work $clone $start $fault`
        run(pipeline(ignorestatus(setenv(command, environment(clone))); stdout = log, stderr = log))
        isfile(joinpath(work, "next-$start.txt")) || error("the process that loads at the commit $(start - 1) failed: see $log")
        append!(raw, [String.(split(line, '\t')) for line in eachline(joinpath(work, "rows-$start.tsv"))])
        next = parse(Int, read(joinpath(work, "next-$start.txt"), String))
        next == start && error("the process that loads at the commit $(start - 1) took no commit")
        start = next
    end
    chain_seconds = time() - started
    # The comparison for each commit whose program a process holds.
    loaded_fresh = fetch(fresh_loads)
    held = [parse(Int, fields[1]) + 1 for fields in raw if fields[3] in ("loaded", "applied")]
    compared = Dict(k => compare_fresh(work, k, loaded_fresh[k]) for k in held)
    open(joinpath(work, "rows.tsv"), "w") do io
        println(io, join(COLUMNS, '\t'))
        for fields in raw
            k = parse(Int, fields[1]) + 1
            names = get(kinds, k - 1, String[])
            listed = join((string(kind, " ", count(==(kind), names)) for kind in unique(names)), "; ")
            result = fields[3] in ("loaded", "applied") ? compared[k] : (equal = "-", differing = 0)
            println(io, join((fields[1], fields[2], listed, fields[3:end]..., result.equal, result.differing), '\t'))
        end
    end
    # The summary.
    rows = [NamedTuple{Symbol.(COLUMNS)}(Tuple(split(line, '\t'))) for line in readlines(joinpath(work, "rows.tsv"))[2:end]]
    number(text) = parse(Float64, text)
    applied = [row for row in rows if row.outcome == "applied"]
    loaded = [row for row in rows if row.outcome == "loaded"]
    refused = [row for row in rows if !(row.outcome in ("applied", "loaded"))]
    unequal = [row for row in rows if row.equal == "no"]
    println("commits ", length(commits) - 1, ": applied ", length(applied), ", not taken ", length(refused), ", loads ", length(loaded))
    for reason in unique(first(split(row.reason, ';')) for row in refused)
        println("    not taken, ", count(row -> startswith(row.reason, reason), refused), ": ", first(reason, 150))
    end
    println("not equal to a fresh load: ", length(unequal), isempty(unequal) ? "" : string(" (commits ", join((row.commit for row in unequal), ", "), ")"))
    for row in unequal
        println("    commit ", row.commit, " (", row.outcome, "), ", row.differing, " lines differ; its edits: ", row.kinds)
    end
    seconds = number.(getfield.(applied, :seconds))
    workloads = number.(getfield.(applied, :workload))
    steps = seconds .+ workloads .+ number.(getfield.(applied, :parts_seconds))
    println("an applied commit: the apply median ", quantile_of(seconds, 0.5), " s, largest ", quantile_of(seconds, 1.0),
            " s; the workload after it median ", quantile_of(workloads, 0.5), " s, largest ", quantile_of(workloads, 1.0),
            " s; the apply, the workload and the parts together median ", round(quantile_of(steps, 0.5); digits = 3), " s, largest ",
            round(quantile_of(steps, 1.0); digits = 3), " s")
    println("a load: median ", quantile_of(number.(getfield.(loaded, :seconds)), 0.5), " s with a workload of ",
            quantile_of(number.(getfield.(loaded, :workload)), 0.5), " s")
    println("functions with new code after an applied commit: median ", Int(quantile_of(number.(getfield.(applied, :functions)), 0.5)),
            ", largest ", Int(quantile_of(number.(getfield.(applied, :functions)), 1.0)), "; new parts median ",
            Int(quantile_of(number.(getfield.(applied, :new)), 0.5)), ", largest ", Int(quantile_of(number.(getfield.(applied, :new)), 1.0)))
    job_mib = max(maximum(parse.(Int, getfield.(rows, :job))), loaded_job_peak_mib())
    whole_seconds = time() - started
    println("peak memory: the largest process ", maximum(parse.(Int, getfield.(rows, :peak))), " MiB; the job ", job_mib, " MiB")
    println("time: the loads and the applies ", round(chain_seconds; digits = 1), " s; with the fresh loads ", round(whole_seconds; digits = 1), " s")
    summary_file = write_measures(joinpath(work, "summary.tsv"), compute_history_measures(rows; chain_seconds, whole_seconds, job_mib))
    println("by the kinds of edit of a commit: the commits that hold the kind, and the ones that the apply did not take")
    for kind in sort!(unique(kind for names in values(kinds) for kind in names))
        holding = [row for row in rows if row.outcome != "loaded" && occursin(kind * " ", row.kinds * " ")]
        isempty(holding) && continue
        println("    ", rpad(kind, 36), lpad(length(holding), 4), lpad(count(row -> row.outcome != "applied", holding), 4))
    end
    isempty(record) || return compare_with_record(record, summary_file)
    return isempty(unequal) ? 0 : 1
end

if abspath(PROGRAM_FILE) == @__FILE__
    if ARGS[1] == "--segment"
        run_segment(ARGS[2], ARGS[3], parse(Int, ARGS[4]), parse(Int, ARGS[5]))
    else
        exit(run_history(ARGS))
    end
end
