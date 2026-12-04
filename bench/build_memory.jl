# The memory of a first build of the executable of the generated test project
# with the one command of this package (`CompilerServer.executable_build`): by
# process, by time, and by kind of data.
#
#   julia --project=<CompilerServer.jl> bench/build_memory.jl WORK_FOLDER [--size SIZE] [--seed N] [--record FILE] [MODE...]
#
# Each mode is one first build, in a folder of its own in WORK_FOLDER:
#
#   natural      the build as it is (the mode when none is given)
#   collected    a full collection at each mark of the memory log, so that the
#                log shows the data that each process needs
#   hint=SIZE    the heap size hint SIZE (`JULIA_HEAP_SIZE_HINT`, for example
#                `hint=3G`) for each Julia process of the build
#
# `--size` is the size of the project (`medium`), and `--seed` its seed (1).
# The project is generated one time in WORK_FOLDER, and all modes build it.
#
# A task of the run reads the memory of each process below it four times a
# second. A build writes its memory log (`src/memory.jl`). The report of a mode
# has: the time and the processor time of the build, the peak of the job (the
# sum of the proportional sizes of the processes, which counts a page that a
# fork shares one time), each process with a large peak, the processes at the
# peak, and the marks of the log. The files of a mode are `samples.tsv`,
# `marks.tsv` and `build.log` in its folder.
#
# The measures of the run go to `summary.tsv` in WORK_FOLDER. `--record FILE`
# compares them with a stored record (`record.jl`), and the run then exits
# with 1 when a measure is worse than its bound. The record of the size
# `medium` is `bench/record/build-memory-medium.tsv`: a job with 8 cores.

const SERVER = dirname(@__DIR__)
include(joinpath(@__DIR__, "description.jl"))
include(joinpath(@__DIR__, "record.jl"))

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

# The values of the lines `keys` of a file of a process in `/proc`, in KiB.
function proc_kib(pid::Integer, file::String, keys)
    values = zeros(Int, length(keys))
    try
        for line in eachline("/proc/$pid/$file")
            for (i, key) in enumerate(keys)
                startswith(line, key) && (values[i] = parse(Int, split(line)[2]))
            end
        end
    catch
    end
    return values
end

# The end of the command line of a process: the start of the command of each
# Julia process of a build is the same.
function command_of(pid::Integer)
    words = try
        split(read("/proc/$pid/cmdline", String), '\0'; keepempty = false)
    catch
        return ""
    end
    isempty(words) && return ""
    return replace(string(basename(words[1]), " … ", last(join(words[2:end], ' '), 90)), '\t' => ' ', '\n' => ' ')
end

const SAMPLE_COLUMNS = ("time", "pid", "rss_anon", "rss_file", "pss", "private_dirty", "shared", "lazy_free", "command")

# Write one row for each process below this one into `file`, four times a
# second, until `running[]` is false. A size is in KiB.
function start_sampler(file::String)
    running = Ref(true)
    task = @async begin
        io = open(file, "w")
        println(io, join(SAMPLE_COLUMNS, '\t'))
        try
            while running[]
                now = time()
                for pid in descendants(getpid())
                    anon, filed, shmem = proc_kib(pid, "status", ("RssAnon:", "RssFile:", "RssShmem:"))
                    anon == 0 && continue
                    pss, dirty, shared_clean, shared_dirty, lazy =
                        proc_kib(pid, "smaps_rollup", ("Pss:", "Private_Dirty:", "Shared_Clean:", "Shared_Dirty:", "LazyFree:"))
                    println(io, join((now, pid, anon, filed + shmem, pss, dirty, shared_clean + shared_dirty, lazy, command_of(pid)), '\t'))
                end
                flush(io)
                sleep(0.25)
            end
        catch error
            println(stderr, "the sampler of the memory stopped: ", sprint(showerror, error))
        finally
            close(io)
        end
    end
    return running, task
end

# The processor seconds that the control group of this process used up to now.
function job_cpu_seconds()
    try
        group = last(split(first(l for l in eachline("/proc/self/cgroup") if startswith(l, "0::")), "::"))
        for line in eachline(string("/sys/fs/cgroup", group, "/cpu.stat"))
            startswith(line, "usage_usec") && return parse(Int, split(line)[2]) / 1e6
        end
    catch
    end
    return 0.0
end

# ── The build and its report ────────────────────────────────────────────────

# The code of the one command of this package for the executable, in a process
# of its own, as a first build.
const BUILD_CODE = """
using CompilerServer
r = CompilerServer.executable_build(ARGS[1], ARGS[2]; workload = ARGS[3], statements = [ARGS[4]], first = true, memory_log = ARGS[5])
println("WAY ", r.way, '\\t', r.reason, '\\t', join((string(name, "=", round(value; digits = 2)) for (name, value) in r.steps), ","))
"""

mib(kib) = round(Int, kib / 1024)

# The rows of the samples of a mode: (time, pid, anon, file, pss, private dirty, shared, lazy free, command).
function read_samples(file::String)
    rows = Tuple{Float64, Int, Int, Int, Int, Int, Int, Int, String}[]
    for line in Iterators.drop(eachline(file), 1)
        f = split(line, '\t')
        length(f) == length(SAMPLE_COLUMNS) || continue
        push!(rows, (parse(Float64, f[1]), parse(Int, f[2]), parse(Int, f[3]), parse(Int, f[4]), parse(Int, f[5]), parse(Int, f[6]),
                     parse(Int, f[7]), parse(Int, f[8]), String(f[9])))
    end
    return rows
end

# The rows of the memory log of a mode, as named tuples of strings; none when the build wrote no log.
read_marks(file::String) = isfile(file) ? [row for row in read_tsv_rows(file) if row.pid != "pid"] : []

# Print the report of the mode in `folder`, whose build started at `t0`, and
# answer its measures of memory: the peak of the job, the largest process, and
# the time of the collector in all processes with a mark, in MiB and seconds.
function report(folder::String, t0::Float64)
    rows = read_samples(joinpath(folder, "samples.tsv"))
    by_pid = Dict{Int, Vector{eltype(rows)}}()
    job = Dict{Float64, Int}()
    used = Dict{Float64, Int}()
    for row in rows
        push!(get!(() -> eltype(rows)[], by_pid, row[2]), row)
        job[row[1]] = get(job, row[1], 0) + row[5]
        used[row[1]] = get(used, row[1], 0) + row[5] - row[8]
    end
    peak_time, peak = isempty(job) ? (t0, 0) : argmax(last, collect(job))
    used_time, used_peak = isempty(used) ? (t0, 0) : argmax(last, collect(used))
    println("the peak of the job (the sum of the proportional sizes): ", mib(peak), " MiB at ", round(peak_time - t0; digits = 1), " s")
    println("the same without the pages that the system can take back (LazyFree): ", mib(used_peak), " MiB at ",
            round(used_time - t0; digits = 1), " s")
    println("the processes with a peak of 300 MiB or more: pid, from s, to s, peak anonymous MiB, the same without LazyFree, peak private dirty MiB, command")
    largest = 0
    for (pid, samples) in sort!(collect(by_pid); by = x -> x[2][1][1])
        top = maximum(s[3] for s in samples)
        largest = max(largest, top)
        top >= 300 * 1024 || continue
        println("  ", pid, '\t', round(samples[1][1] - t0; digits = 1), '\t', round(samples[end][1] - t0; digits = 1), '\t', mib(top), '\t',
                mib(maximum(s[3] - s[8] for s in samples)), '\t', mib(maximum(s[6] for s in samples)), '\t', samples[end][9])
    end
    println("the processes at the peak of the job: pid, anonymous MiB, LazyFree MiB, proportional MiB, private dirty MiB, shared MiB, command")
    for row in rows
        row[1] == peak_time && row[3] >= 100 * 1024 || continue
        println("  ", row[2], '\t', mib(row[3]), '\t', mib(row[8]), '\t', mib(row[5]), '\t', mib(row[6]), '\t', mib(row[7]), '\t', row[9])
    end
    marks = read_marks(joinpath(folder, "marks.tsv"))
    collector = Dict{String, Float64}()
    isempty(marks) || println("the marks: pid, s, resident MiB, LazyFree MiB, largest resident MiB, live MiB, malloc in use MiB, malloc free MiB, malloc large blocks MiB, compiled code MiB, collector s, collections (full), step")
    for mark in marks
        b(text) = round(Int, parse(Int, text) / 2^20)
        collector[mark.pid] = parse(Float64, mark.collector_seconds)
        println("  ", mark.pid, '\t', round(parse(Float64, mark.time) - t0; digits = 1), '\t', b(mark.resident), '\t', b(mark.lazy_free), '\t',
                b(mark.peak), '\t', b(mark.live), '\t', b(mark.malloc_used), '\t', b(mark.malloc_free), '\t', b(mark.malloc_mapped), '\t',
                b(mark.jit), '\t', round(parse(Float64, mark.collector_seconds); digits = 1), '\t', mark.collections, " (",
                mark.full_collections, ")\t", mark.step)
    end
    return (job = mib(peak), process = mib(largest), collector = sum(values(collector); init = 0.0))
end

function run_modes(arguments::Vector{String})
    rest = copy(arguments)
    size, seed, record = "medium", "1", ""
    while (index = findfirst(startswith("--"), rest)) !== nothing
        name, value = rest[index], rest[index + 1]
        name == "--size" && (size = value)
        name == "--seed" && (seed = value)
        name == "--record" && (record = abspath(value))
        deleteat!(rest, index:index + 1)
    end
    work = abspath(rest[1])
    modes = length(rest) > 1 ? rest[2:end] : ["natural"]
    project = joinpath(work, "project")
    isdir(project) || run(`$(Base.julia_cmd()) --startup-file=no $(joinpath(@__DIR__, "generate.jl")) $project $seed $size`)
    application = gen_application_name(gen_read_description(project))
    depot = mkpath(joinpath(work, "depot"))
    measures = Any[]
    failed = 0
    for mode in modes
        folder = joinpath(work, mode)
        rm(folder; recursive = true, force = true)
        mkpath(folder)
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join((SERVER, "@stdlib"), ':')
        env["JULIA_DEPOT_PATH"] = join((depot, DEPOT_PATH...), ':')
        env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
        env["COMPILER_SERVER_MEMORY_COLLECT"] = mode == "collected" ? "1" : "0"
        startswith(mode, "hint=") && (env["JULIA_HEAP_SIZE_HINT"] = String(chopprefix(mode, "hint=")))
        running, task = start_sampler(joinpath(folder, "samples.tsv"))
        t0 = time()
        cpu0 = job_cpu_seconds()
        log = joinpath(folder, "build.log")
        command = setenv(`$(Base.julia_cmd()) --startup-file=no --project=$SERVER -e $BUILD_CODE $(joinpath(project, application))
                          $(joinpath(folder, "app")) $(joinpath(project, "workload.jl")) $(joinpath(project, "statements.jl"))
                          $(joinpath(folder, "marks.tsv"))`, env)
        ok = success(pipeline(command; stdout = log, stderr = log))
        seconds = time() - t0
        cpu = job_cpu_seconds() - cpu0
        running[] = false
        wait(task)
        println("════ mode ", mode, ": ", ok ? "done" : "FAILED", " in ", round(seconds; digits = 1), " s; processor time of the job ",
                round(cpu; digits = 1), " s; load of the machine ", round.(Sys.loadavg(); digits = 1))
        for line in eachline(log)
            (startswith(line, "WAY ") || startswith(line, "CompilerServer: the executable")) && println(line)
        end
        ok || (failed += 1; println(last(read(log, String), 3000)))
        memory = report(folder, t0)
        for (root, _, files) in walkdir(joinpath(folder, "app")), file in files
            path = joinpath(root, file)
            (endswith(file, ".so") && filesize(path) > 20 * 2^20) && println("file ", path, ": ", round(Int, filesize(path) / 2^20), " MiB")
        end
        if ok
            push!(measures, (mode * ": the first build", seconds, "seconds"), (mode * ": the processor time of the job", cpu, "seconds"),
                  (mode * ": the time of the collector", memory.collector, "seconds"), (mode * ": the peak of the job", memory.job, "MiB"),
                  (mode * ": the peak of one process", memory.process, "MiB"))
        end
        flush(stdout)
    end
    summary = write_measures(joinpath(work, "summary.tsv"), measures)
    println("the measures of the run: ", summary)
    worse = isempty(record) ? 0 : compare_with_record(record, summary)
    return failed > 0 || worse != 0 ? 1 : 0
end

if abspath(PROGRAM_FILE) == @__FILE__
    exit(run_modes(ARGS))
end
