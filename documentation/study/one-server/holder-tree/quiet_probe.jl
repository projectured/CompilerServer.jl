# What the quiet time of 0.25 s of a workload catches: in each wait of the real
# workloads, the looks that see the window busy after the first look that saw it
# quiet, and the frames that no look made after that first quiet look.
#
#     bounded-run start NAME --memory 12G --cores 4 --time 60m -- \
#       tool/julia-worktree run WORKTREE -- julia --startup-file=no --threads=2,1 \
#       --project=environment/all $S/quiet_probe.jl
#
# The record of the first run is `record/workload/quiet-1.log`.
using ProjecturedAll
using ProjecturedPlatform
const AM = ProjecturedPlatform.ApplicationModule
using ProjecturedPlatform.DisplayModule: collect_workload_file_types

const WAITS = Any[]
const LABEL = Ref("")

function _look(editor)
    busy = AM._is_window_busy(editor)
    reasons = String[]
    if busy
        editor.operation === nothing || push!(reasons, "operation " * string(nameof(typeof(editor.operation))))
        editor.wake_pending[] && push!(reasons, "wake")
        for name in keys(editor.timers)
            push!(reasons, "timer " * string(name))
        end
        AM.has_workload_inputs(editor.backend) && push!(reasons, "inputs")
    end
    (busy, reasons, editor.frame_measurements.frame_count)
end

@eval AM function _wait_for_quiet_window(editor, deadline::Float64)
    start = time()
    quiet_since = time()
    first_quiet = nothing
    looks = 0
    deltas_after = Int[]
    relapses = String[]
    last_frames = nothing
    while time() < deadline && !editor.has_loop_ended
        answer = _call_on_loop(() -> Main._look(editor), editor, deadline)
        looks += 1
        if answer === nothing
            quiet_since = time()
        else
            busy, reasons, frames = answer
            if first_quiet !== nothing && last_frames !== nothing
                push!(deltas_after, frames - last_frames)
            end
            last_frames = frames
            if busy
                first_quiet === nothing || push!(relapses, string(round(time() - first_quiet; digits = 3), " s: ", join(reasons, ", ")))
                quiet_since = time()
            elseif first_quiet === nothing
                first_quiet = time()
            end
        end
        if time() - quiet_since >= _QUIET_WINDOW_SECONDS
            push!(Main.WAITS, (; label = Main.LABEL[], seconds = time() - start,
                               busy = first_quiet === nothing ? NaN : first_quiet - start,
                               looks, deltas_after, relapses))
            return true
        end
        sleep(0.005)
    end
    false
end

function report(label, waits)
    deltas = reduce(vcat, (w.deltas_after for w in waits); init = Int[])
    counts = Dict{Int,Int}()
    foreach(d -> counts[d] = get(counts, d, 0) + 1, deltas)
    relapses = sum(length(w.relapses) for w in waits; init = 0)
    println("== ", label, ": waits ", length(waits), ", seconds ", round(sum(w.seconds for w in waits); digits = 2),
            ", looks after the first quiet look ", length(deltas), ", frames between two of them ",
            sort(collect(counts)), ", busy looks after a quiet look ", relapses)
    for (i, w) in enumerate(waits)
        if !isempty(w.relapses) || any(>(1), w.deltas_after)
            println("   wait ", i, ": busy ", round(w.busy; digits = 3), " s, frames ", w.deltas_after,
                    " relapses ", w.relapses)
        end
    end
    flush(stdout)
end

function run_labeled(label, f)
    LABEL[] = label
    empty!(WAITS)
    t = @elapsed f()
    println("-- ", label, ": ", round(t; digits = 2), " s")
    report(label, copy(WAITS))
end

types = collect_workload_file_types()
println("types ", length(types), ": ", join(nameof.(types), " "))
run_labeled("window workload, first", () -> AM.run_window_workload())
run_labeled("window workload", () -> AM.run_window_workload())
for type in types
    run_labeled(string(nameof(type), ", first"), () -> AM.run_file_workload(type))
    run_labeled(string(nameof(type)), () -> AM.run_file_workload(type))
end
