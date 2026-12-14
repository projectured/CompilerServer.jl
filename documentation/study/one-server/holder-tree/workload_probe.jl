# Where the time of `run_file_workload(TextFile)` goes: for each step, the wait
# until the window is quiet, what keeps it busy, the find of the target, and the
# processor time. It runs the workload three times: the first run compiles.
#
#     bounded-run start NAME --memory 6G --cores 4 --time 20m -- \
#       tool/julia-worktree run WORKTREE -- julia --startup-file=no --threads=2,1 \
#       --project=environment/all $S/workload_probe.jl
#
# The record of the first run is `record/workload/steps-1.log`.
using ProjecturedPlatform
const AM = ProjecturedPlatform.ApplicationModule
using ProjecturedPlatform.SerializationModule: TextFile
using ProjecturedPlatform.DisplayModule: make_workload_file

processor_seconds() = let fields = split(read("/proc/self/stat", String))
    (parse(Int, fields[14]) + parse(Int, fields[15])) / 100
end

function busy_reasons(editor)
    reasons = String[]
    editor.operation === nothing || push!(reasons, "operation " * string(nameof(typeof(editor.operation))))
    editor.wake_pending[] && push!(reasons, "wake")
    for (name, due) in editor.timers
        push!(reasons, "timer " * string(name) * " in " * string(round(due - time(); digits = 3)))
    end
    AM.has_workload_inputs(editor.backend) && push!(reasons, "inputs")
    reasons
end

# The quiet time of the code that is loaded: 0.25 s before the plan of the waits, and none
# after it, when the first quiet look ends a wait.
const QUIET_SECONDS = isdefined(AM, :_QUIET_WINDOW_SECONDS) ? AM._QUIET_WINDOW_SECONDS : 0.0

# The copy of `_wait_for_quiet_window` that records each change of the reasons.
function wait_quiet(editor, deadline, log, t0)
    quiet_since = time()
    last = nothing
    polls = 0
    while time() < deadline && !editor.has_loop_ended
        reasons = AM._call_on_loop(() -> busy_reasons(editor), editor, deadline)
        polls += 1
        key = reasons === nothing ? ["call timeout"] : [replace(r, r" in -?[0-9.]+$" => "") for r in reasons]
        if key != last
            push!(log, (round(time() - t0; digits = 3), reasons === nothing ? key : reasons))
            last = key
        end
        quiet = reasons !== nothing && isempty(reasons)
        quiet || (quiet_since = time())
        quiet && time() - quiet_since >= QUIET_SECONDS && return (true, polls, quiet_since)
        sleep(0.005)
    end
    (false, polls, quiet_since)
end

function run_step(editor, step, deadline, t0)
    record = (; step = repr(step), log = Any[], waits = Any[], finds = Any[])
    while !editor.has_loop_ended
        w0 = time()
        ok, polls, quiet_since = wait_quiet(editor, deadline, record.log, t0)
        w1 = time()
        push!(record.waits, (busy = round(quiet_since - w0; digits = 3), wait = round(w1 - w0; digits = 3), polls))
        f0 = time()
        inputs = AM._call_on_loop(() -> AM.find_workload_inputs(editor, step), editor, deadline)
        f1 = time()
        push!(record.finds, (round(f1 - f0; digits = 3), inputs isa Vector{AM.WindowInput}))
        if inputs isa Vector{AM.WindowInput}
            AM._wait_for_held_frames_end(editor, deadline)
            AM.send_workload_inputs!(editor.backend, inputs)
            return record
        end
        sleep(0.05)
    end
    record
end

function run_probe(round_index)
    file = make_workload_file(TextFile)
    edits = AM._make_file_edit_steps(file.shown)
    steps = AM.WorkloadStep[AM._make_file_open_steps(file.name, file.shown)..., edits...,
                            AM.WorkloadKey(:t; ctrl = true), AM.WorkloadTyping("a"),
                            AM.WorkloadKey(:escape), AM.WorkloadKey(:w; ctrl = true)]
    directory = mktempdir()
    t0 = time(); c0 = processor_seconds(); k0 = Base.cumulative_compile_time_ns()[1]
    write(joinpath(directory, file.name), file.text)
    settings = AM.make_application_settings(nothing; assistant = :none, mcp = false)
    isdefined(AM, :_set_lowest_pointer_limits!) && AM._set_lowest_pointer_limits!(settings)
    logger = Base.CoreLogging.ConsoleLogger(stderr, Base.CoreLogging.Warn)
    editor = Base.CoreLogging.with_logger(logger) do
        AM.run_editor!(; wait = false) do
            AM._make_application_editor(String[], settings; backend = AM.WorkloadBackend(; events = AM.Event[]),
                                        root = directory, width = 1280, height = 800,
                                        appearance = AM.Appearance(), llm = nothing)
        end
    end
    t_start = time() - t0
    loop = editor.loop_task
    records = Any[]
    deadline = time() + 300
    for step in steps
        s0 = time() - t0; sc = processor_seconds()
        record = run_step(editor, step, deadline, t0)
        push!(records, (; start = round(s0; digits = 3), seconds = round(time() - t0 - s0; digits = 3),
                        processor = round(processor_seconds() - sc; digits = 2), record))
    end
    e0 = time()
    endlog = Any[]
    wait_quiet(editor, deadline, endlog, t0)
    e1 = time()
    AM._stop_workload_editor!(editor, loop)
    e2 = time()
    rm(directory; recursive = true, force = true)
    total = time() - t0
    println("== round ", round_index, ": total ", round(total; digits = 3), " s, processor ",
            round(processor_seconds() - c0; digits = 2), " s, compile ",
            round((Base.cumulative_compile_time_ns()[1] - k0) / 1e9; digits = 3), " s, start of the editor ",
            round(t_start; digits = 3), " s")
    for r in records
        println("-- at ", r.start, " s: ", r.record.step, ": ", r.seconds, " s, processor ", r.processor, " s")
        for w in r.record.waits
            println("     wait: busy ", w.busy, " s, total ", w.wait, " s, polls ", w.polls)
        end
        for f in r.record.finds
            println("     find: ", f[1], " s, found ", f[2])
        end
        for (t, reasons) in r.record.log
            println("     ", t, " ", isempty(reasons) ? "quiet" : join(reasons, ", "))
        end
    end
    println("-- end wait ", round(e1 - e0; digits = 3), " s, stop ", round(e2 - e1; digits = 3), " s")
    for (t, reasons) in endlog
        println("     ", t, " ", isempty(reasons) ? "quiet" : join(reasons, ", "))
    end
    flush(stdout)
end

println("threads ", Threads.nthreads(), " + ", Threads.nthreads(:interactive), ", quiet time ", QUIET_SECONDS, " s")
for i in 1:3
    run_probe(i)
end
