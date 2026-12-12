# Probe H4: a child of `fork` starts threads that run tasks.
#
#   julia --threads=1 --gcthreads=1,0 fork_threads.jl OUT.tsv [--forks N] [--group N] [--threads N] [--interactive N]
#   julia --threads=4 --gcthreads=1,0 fork_threads.jl OUT.tsv --plain [--forks N]
#
# The first form is a holder: a process with one thread. It runs each piece of work one time, so
# its code is compiled, calls `jl_gc_freeze`, and then makes each child with `fork`. A child calls
# `jl_reinit_forked_child`, starts its threads with `jl_start_more_threads`, and does one piece of
# work. The two functions are in the branch `fork-threads` of Julia. `--threads` is the count of
# threads of the default pool of a child, and `--interactive` that of its interactive pool.
#
# The second form is a usual process with its threads from the command line. It runs the same
# workload with no fork, for the comparison of the times.
#
# Each row of OUT.tsv is one child:
#
#   check variant run ok status start_us reinit_us threads_us work_us total_us fork_us threads_used detail
#
# `variant` is `with` (the child calls `jl_reinit_forked_child`) or `without` (the child only takes
# its own file for the code of the JIT, so it can not damage the holder). `start_us` is the time
# from the call of `fork` in the holder to the first statement of the child. `total_us` is the time
# from the call of `fork` to the end of the child, as the holder sees it. `threads_used` is the
# count of different threads that ran a task of the work.

const O_CLOEXEC = Cint(0o2000000)
const SIGKILL = Cint(9)
const SIGTERM = Cint(15)
const WNOHANG = Cint(1)
const EINTR = Cint(4)

# A child that does not end is stopped by its alarm after this many seconds.
const CHILD_SECONDS = 30

# The count of threads of the interactive pool of a child.
const INTERACTIVE = Ref{Int}(0)

microseconds(from::UInt64, to::UInt64) = Int((to - from) ÷ 1000)

const TASKS = 16
const SIZE = 200_000
const EXPECTED = Ref{Vector{UInt64}}(UInt64[])

# ---- the work of a child ----------------------------------------------------------------------

# One task of the workload: it fills and sorts an array, and names the thread that ran it.
function work_one(index::Int, size::Int)
    values = Vector{UInt64}(undef, size)
    state = UInt64(index) * 0x9e3779b97f4a7c15
    for position in 1:size
        state ⊻= state << 13
        state ⊻= state >> 7
        state ⊻= state << 17
        values[position] = state
    end
    sort!(values)
    (values[size ÷ 2], Threads.threadid())
end

# The workload: `tasks` tasks from `Threads.@spawn`, then one collection with each thread stopped.
function run_workload(tasks::Int, size::Int)
    spawned = [Threads.@spawn work_one(index, size) for index in 1:tasks]
    results = Tuple{UInt64, Int}[fetch(task)::Tuple{UInt64, Int} for task in spawned]
    GC.gc(false)
    results
end

count_threads(results) = length(unique(last.(results)))

function check_workload()
    results = run_workload(TASKS, SIZE)
    (first.(results) == EXPECTED[], count_threads(results), "")
end

# The workload two times in one child. The detail is the time of the second run: the threads ran
# before, and the memory of the first run is free for it.
function check_workload_again()
    first_ok, _, _ = check_workload()
    start = time_ns()
    ok, used, _ = check_workload()
    (first_ok && ok, used, "second_us=$(microseconds(start, time_ns()))")
end

# Each thread of the default pool runs one task that is pinned to it.
function check_each_thread()
    count = Threads.nthreads()
    pool = Threads.threadpooltids(:default)
    tasks = Task[]
    for thread in pool
        task = Task(() -> Threads.threadid())
        task.sticky = true
        ccall(:jl_set_task_tid, Cint, (Any, Int16), task, thread - 1)
        schedule(task)
        push!(tasks, task)
    end
    seen = Int[fetch(task)::Int for task in tasks]
    interactive = Threads.nthreads(:interactive)
    ok = seen == pool && length(pool) == count && Threads.maxthreadid() == count + interactive &&
         Threads.threadpool() === (interactive == 0 ? :default : :interactive)
    (ok, length(unique(seen)),
     "nthreads=$(count) interactive=$(interactive) maxthreadid=$(Threads.maxthreadid()) main=$(Threads.threadpool())")
end

# The event loop: a sleep, a timer, a process and its exit, the output of a process through a pipe,
# and 200 tasks on other threads that each sleep. Each sleep is a timer of the loop, and the end of
# each task wakes the thread that waits for it.
function check_loop()
    sleep(0.02)
    fired = Channel{Int}(1)
    timer = Timer(_ -> put!(fired, 1), 0.01)
    timer_ok = take!(fired) == 1
    close(timer)
    process_ok = success(`true`)
    text_ok = read(`echo text`, String) == "text\n"
    threads = Set{Int}()
    total = 0
    for value in 1:200
        answer = fetch(Threads.@spawn (sleep(0.001); (value, Threads.threadid())))::Tuple{Int, Int}
        total += answer[1]
        push!(threads, answer[2])
    end
    ok = timer_ok && process_ok && text_ok && total == 20100
    (ok, length(threads), "timer=$(timer_ok) process=$(process_ok) text=$(text_ok) total=$(total)")
end

sum_of(::Val{N}) where {N} = sum(ntuple(index -> index * N, 8))

# The compiler in the child: a new function, and 32 new specializations that the threads compile
# at the same time. `base` makes the specializations new in each process that runs the check.
function check_compile(base::Int = 1000)
    name = gensym(:made)
    made = Core.eval(Main, :($name(value) = value * 3 + 1))
    first_results = Int[fetch(Threads.@spawn Base.invokelatest(made, value))::Int for value in 1:64]
    spawned = [Threads.@spawn (Base.invokelatest(sum_of, Val(base + value))::Int, Threads.threadid())
               for value in 1:32]
    second_results = Tuple{Int, Int}[fetch(task)::Tuple{Int, Int} for task in spawned]
    ok = first_results == [value * 3 + 1 for value in 1:64] &&
         first.(second_results) == [36 * (base + value) for value in 1:32]
    (ok, count_threads(second_results), "")
end

# A full collection after each thread allocated.
function check_collect()
    results = run_workload(TASKS, SIZE)
    kept = [fetch(Threads.@spawn collect(1:value)) for value in 1:200]
    GC.gc(true)
    ok = first.(results) == EXPECTED[] && sum(length, kept) == 20100
    (ok, count_threads(results), "")
end

# The memory that the child has alone, in kB: the pages that it shares with no other process.
function check_alone()
    text = read("/proc/self/smaps_rollup", String)
    alone = sum(parse(Int, found[1]) for found in eachmatch(r"Private_(?:Clean|Dirty):\s+(\d+) kB", text))
    (true, 1, "alone_kb=$(alone)")
end

# The random states: the task, the runtime, and the name of a temporary file.
function check_random()
    (true, 1, string(rand(UInt64), ' ', ccall(:jl_rand, UInt64, ()), ' ', basename(tempname())))
end

function run_check(check::Symbol)
    check === :workload && return check_workload()
    check === :workload_again && return check_workload_again()
    check === :each_thread && return check_each_thread()
    check === :loop && return check_loop()
    check === :compile && return check_compile(2000)
    check === :collect && return check_collect()
    check === :random && return check_random()
    check === :alone && return check_alone()
    check === :signal && return (true, 1, "ready")
    check === :exit && return check_workload()
    error("no check $(check)")
end

# ---- a child ------------------------------------------------------------------------------------

function write_raw(fd::Cint, text::String)
    ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, text, sizeof(text))
    nothing
end


# The body of a child. It does not return.
function run_child(check::Symbol, with::Bool, threads::Int, write_fd::Cint, forked::UInt64)
    start = time_ns()
    ccall(:alarm, Cuint, (Cuint,), CHILD_SECONDS)
    code = with ? ccall(:jl_reinit_forked_child, Cint, ()) : ccall(:jl_jit_reinit_forked_child, Cint, ())
    after_reinit = time_ns()
    added = threads + INTERACTIVE[] > 1 ?
            ccall(:jl_start_more_threads, Cint, (Int16, Int16), threads, INTERACTIVE[]) : Cint(0)
    after_threads = time_ns()
    ok, used, detail = try
        code == 0 || error("the start of the child answers $(code)")
        added == 0 || error("the start of the threads answers $(added)")
        run_check(check)
    catch exception
        (false, 0, replace(sprint(showerror, exception), r"\s+" => " "))
    end
    after_work = time_ns()
    fields = (ok, microseconds(forked, start), microseconds(start, after_reinit),
              microseconds(after_reinit, after_threads), microseconds(after_threads, after_work),
              used, detail)
    write_raw(write_fd, join(fields, '\t') * "\n")
    check === :signal && sleep(20)
    check === :exit && exit(7)
    ccall(:_exit, Cvoid, (Cint,), ok ? 0 : 1)
end

struct Child
    pid::Cint
    read_fd::Cint
    forked::UInt64
    fork_us::Int
end

function start_child(check::Symbol, with::Bool, threads::Int)
    fds = Vector{Cint}(undef, 2)
    ccall(:pipe2, Cint, (Ptr{Cint}, Cint), fds, O_CLOEXEC) == 0 || error("pipe2 failed")
    forked = time_ns()
    pid = ccall(:fork, Cint, ())
    pid == 0 && run_child(check, with, threads, fds[2], forked)
    after = time_ns()
    pid > 0 || error("fork failed")
    ccall(:close, Cint, (Cint,), fds[2])
    Child(pid, fds[1], forked, microseconds(forked, after))
end

# The first line that the child writes, or "" when the child ends with no line.
function read_line(fd::Cint)
    buffer = Vector{UInt8}(undef, 4096)
    bytes = UInt8[]
    while true
        count = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, buffer, length(buffer))
        count == -1 && Libc.errno() == EINTR && continue
        count <= 0 && break
        append!(bytes, view(buffer, 1:Int(count)))
        bytes[end] == UInt8('\n') && break
    end
    String(bytes)
end

function describe_status(status::Cint)
    signal = status & 0x7f
    signal == 0 ? "exit $((status >> 8) & 0xff)" : "signal $(signal)"
end

# Wait for the end of the child. With `seconds`, stop a child that does not end in that time.
function wait_child(pid::Cint, seconds::Float64 = Inf)
    status = Ref{Cint}(0)
    deadline = time() + seconds
    while true
        result = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, isfinite(seconds) ? WNOHANG : Cint(0))
        result == pid && return describe_status(status[])
        result == -1 && Libc.errno() != EINTR && return "waitpid failed"
        if isfinite(seconds)
            if time() > deadline
                ccall(:kill, Cint, (Cint, Cint), pid, SIGKILL)
                ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
                return "no end in $(seconds) s"
            end
            ccall(:usleep, Cint, (Cuint,), 1000)
        end
    end
end

# How a child must end. Julia ends by the signal when SIGTERM comes.
expected_status(check::Symbol) = check === :signal ? "signal 15" : check === :exit ? "exit 7" : "exit 0"

struct Row
    check::Symbol
    variant::String
    run::Int
    ok::Bool
    status::String
    numbers::Vector{Int}   # start, reinit, threads, work, total, fork: microseconds
    threads_used::Int
    detail::String
end

function finish_child(child::Child, check::Symbol, with::Bool, run::Int)
    line = chomp(read_line(child.read_fd))
    if check === :signal && !isempty(line)
        # The child must be in its sleep: Julia can not always end when the signal comes at
        # another place of the main thread.
        ccall(:usleep, Cint, (Cuint,), 200_000)
        ccall(:kill, Cint, (Cint, Cint), child.pid, SIGTERM)
    end
    status = wait_child(child.pid, check === :signal ? 3.0 : Inf)
    total = microseconds(child.forked, time_ns())
    ccall(:close, Cint, (Cint,), child.read_fd)
    fields = split(line, '\t')
    variant = with ? "with" : "without"
    length(fields) == 7 ||
        return Row(check, variant, run, false, status, [0, 0, 0, 0, total, child.fork_us], 0, "no answer")
    numbers = [parse(Int, fields[2]), parse(Int, fields[3]), parse(Int, fields[4]), parse(Int, fields[5]),
               total, child.fork_us]
    ok = fields[1] == "true" && status == expected_status(check)
    Row(check, variant, run, ok, status, numbers, parse(Int, fields[6]), String(fields[7]))
end

run_one(check::Symbol, with::Bool, threads::Int, run::Int = 1) =
    finish_child(start_child(check, with, threads), check, with, run)

# `count` children that run at the same time.
function run_group(check::Symbol, with::Bool, threads::Int, count::Int, first_run::Int = 1)
    children = [start_child(check, with, threads) for _ in 1:count]
    # the holder uses its event loop while the children use theirs
    sleep(0.01)
    success(`true`) || error("the holder can not run a process")
    [finish_child(child, check, with, first_run + index - 1) for (index, child) in enumerate(children)]
end

function write_row(io::IO, row::Row)
    println(io, join((row.check, row.variant, row.run, row.ok, row.status, row.numbers...,
                      row.threads_used, row.detail), '\t'))
    flush(io)
end

const HEADER = "check\tvariant\trun\tok\tstatus\tstart_us\treinit_us\tthreads_us\twork_us\ttotal_us\tfork_us\tthreads_used\tdetail"

# ---- the runs -----------------------------------------------------------------------------------

median_of(values) = isempty(values) ? 0 : sort(values)[(length(values) + 1) ÷ 2]
high_of(values, part) = isempty(values) ? 0 : sort(values)[max(1, ceil(Int, part * length(values)))]

function summarize(label::String, rows::Vector{Row})
    passed = count(row -> row.ok, rows)
    names = ("start", "reinit", "threads", "work", "total", "fork")
    parts = String[]
    for (index, name) in enumerate(names)
        values = [row.numbers[index] for row in rows]
        push!(parts, "$(name) $(median_of(values))/$(high_of(values, 0.9))/$(maximum(values; init = 0))")
    end
    used = [row.threads_used for row in rows]
    println("$(label): $(passed) of $(length(rows)) ok; us median/90%/max: ", join(parts, ", "),
            "; threads used $(minimum(used; init = typemax(Int))) to $(maximum(used; init = 0))")
    for row in rows
        row.ok || println("  not ok: run $(row.run) $(row.status) $(row.detail)")
    end
end

# The random values of two children: the task, the runtime, and the name of a temporary file.
function report_random(label::String, rows::Vector{Row})
    values = [split(row.detail, ' ') for row in rows]
    equal = length(values) == 2 && length(values[1]) == 3 && length(values[2]) == 3 ?
            join(("task", "runtime", "file")[[values[1][index] == values[2][index] for index in 1:3]], ", ") : "?"
    println("$(label): ", join((row.detail for row in rows), " | "), "; equal in the two children: ",
            isempty(equal) ? "none" : equal)
end

function option(arguments::Vector{String}, name::String, default::Int)
    index = findfirst(==(name), arguments)
    index === nothing ? default : parse(Int, arguments[index + 1])
end

function run_plain(path::String, forks::Int)
    EXPECTED[] = first.(run_workload(TASKS, SIZE))
    open(path, "w") do io
        println(io, HEADER)
        rows = Row[]
        for run in 1:forks
            start = time_ns()
            ok, used, detail = check_workload()
            work = microseconds(start, time_ns())
            push!(rows, Row(:workload, "plain", run, ok, "", [0, 0, 0, work, work, 0], used, detail))
            write_row(io, rows[end])
        end
        summarize("plain workload, $(Threads.nthreads()) threads", rows)
    end
end

# Run each piece of work in the holder, so that a child compiles as little as possible.
function warm_holder!()
    EXPECTED[] = first.(run_workload(TASKS, SIZE))
    for check in (check_workload, check_workload_again, check_each_thread, check_loop, check_compile, check_collect,
                  check_random, check_alone)
        ok, _, detail = check()
        ok || error("the holder fails $(check): $(detail)")
    end
    precompile(run_child, (Symbol, Bool, Int, Cint, UInt64))
    nothing
end

function run_holder(path::String, forks::Int, group::Int, threads::Int)
    Threads.nthreads() == 1 && Threads.maxthreadid() == 1 || error("the holder needs one thread")
    println("holder: a child gets $(threads) threads of the default pool and $(INTERACTIVE[]) of the interactive pool")
    warm_holder!()
    start = time_ns()
    serial_rows = [check_workload() for _ in 1:5]
    println("holder: workload with 1 thread and no fork: ",
            microseconds(start, time_ns()) ÷ 5, " us for each run; ", all(first, serial_rows))
    frozen = ccall(:jl_gc_freeze, Csize_t, ())
    println("holder: jl_gc_freeze answers $(frozen)")
    open(path, "w") do io
        println(io, HEADER)
        record(rows::Vector{Row}) = (foreach(row -> write_row(io, row), rows); rows)

        # the memory that a child has alone when its threads run
        for (default, interactive) in ((1, 0), (2, 1), (4, 1), (8, 1))
            saved = INTERACTIVE[]
            INTERACTIVE[] = interactive
            rows = record([run_one(:alone, true, default, run) for run in 1:5])
            INTERACTIVE[] = saved
            sizes = [parse(Int, split(row.detail, '=')[2]) for row in rows if startswith(row.detail, "alone_kb=")]
            println("alone, $(default) + $(interactive) threads: $(count(row -> row.ok, rows)) of $(length(rows)) ok; ",
                    "the child has $(median_of(sizes)) kB alone (median), $(minimum(sizes; init = typemax(Int))) to $(maximum(sizes; init = 0)) kB")
        end

        # the time to start the threads, and each thread runs a task
        for count in (2, 4, 8)
            rows = record([run_one(:each_thread, true, count, run) for run in 1:20])
            summarize("each_thread, $(count) threads", rows)
        end

        # what a child needs of its own
        summarize("signal, with", record([run_one(:signal, true, 1, run) for run in 1:3]))
        summarize("signal, without", record([run_one(:signal, false, 1, run) for run in 1:3]))
        report_random("random, with", record([run_one(:random, true, 1, run) for run in 1:2]))
        report_random("random, without", record([run_one(:random, false, 1, run) for run in 1:2]))
        summarize("exit, $(threads) threads", record([run_one(:exit, true, threads, run) for run in 1:5]))
        summarize("collect, $(threads) threads", record([run_one(:collect, true, threads, run) for run in 1:5]))
        summarize("compile, $(threads) threads", record([run_one(:compile, true, threads, run) for run in 1:5]))
        summarize("loop, $(threads) threads, one child", record([run_one(:loop, true, threads, run) for run in 1:5]))
        for with in (true, false)
            rows = Row[]
            for round in 1:5
                append!(rows, run_group(:loop, with, threads, group, length(rows) + 1))
            end
            summarize("loop, $(threads) threads, $(group) children at a time, $(with ? "with" : "without")", record(rows))
        end

        rows = record([run_one(:workload_again, true, threads, run) for run in 1:20])
        seconds = [parse(Int, split(row.detail, '=')[2]) for row in rows if startswith(row.detail, "second_us=")]
        summarize("workload two times, $(threads) threads", rows)
        println("  the second run of the workload in a child: median $(median_of(seconds)) us, most $(maximum(seconds; init = 0)) us")

        # the forks of the plan
        rows = record([run_one(:workload, true, threads, run) for run in 1:forks])
        summarize("workload, $(threads) threads, one child at a time", rows)
        rows = Row[]
        while length(rows) < forks
            append!(rows, run_group(:workload, true, threads, group, length(rows) + 1))
        end
        summarize("workload, $(threads) threads, $(group) children at a time", record(rows))
    end

    # the holder after the children
    ok, _, _ = check_workload()
    compiled = sum_of(Val(900_001)) == 36 * 900_001
    loop_ok, _, loop_detail = check_loop()
    println("holder after the children: workload $(ok), a new compile $(compiled), loop $(loop_ok) $(loop_detail), ",
            "threads $(Threads.nthreads())")
end

function main(arguments::Vector{String})
    path = arguments[1]
    forks = option(arguments, "--forks", 1000)
    INTERACTIVE[] = option(arguments, "--interactive", 0)
    if "--plain" in arguments
        run_plain(path, forks)
    else
        run_holder(path, forks, option(arguments, "--group", 8), option(arguments, "--threads", 4))
    end
end

main(ARGS)
