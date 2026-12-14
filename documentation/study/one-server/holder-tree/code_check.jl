# The check of the code that the workloads run, step F4 of the plan
# `a-workload-step-waits-only-for-what-the-window-declares.md` of projectured-julia. The probe
# puts the bodies of `_wait_for_quiet_window` and of `run_application_workload` of before or of
# after the change, or of one half of it, into the module, so that each process compiles both in the same way, and runs
# the window workload and the file workload of each type one time. The list of `--trace-compile`
# is the record:
#
#     bounded-run start NAME --memory 12G --cores 4 --time 40m -- \
#       tool/julia-worktree run WORKTREE -- julia --startup-file=no --threads=2,1 \
#       --trace-compile=LIST --project=environment/all $S/code_check.jl before|after|wait|pointer|apart
#
# `code_check.py` compares the lists.
using ProjecturedAll
using ProjecturedPlatform
const AM = ProjecturedPlatform.ApplicationModule
using ProjecturedPlatform.DisplayModule: collect_workload_file_types

const SIDE = only(ARGS)
SIDE in ("before", "after", "wait", "pointer", "apart") ||
    error("The argument is before, after, wait, pointer or apart.")

# Each half of the change on its own: `wait` has the new wait and the old pointer limits, and
# `pointer` has the old wait and the new pointer limits. `apart` has the new wait, a tooltip
# delay of 0.2 s and a double click time of 0.1 s, so that the two timers fire in different
# frames.
const NEW_WAIT = SIDE in ("after", "wait", "apart")
const POINTER_LIMITS = SIDE in ("after", "pointer", "apart")
const SET_POINTER_LIMITS = SIDE == "apart" ?
    :(let pointer = get_settings_group!(settings, PointerSettings)
          pointer.dwell_delay = 0.2
          pointer.multi_click_max_interval = 0.1
      end) :
    :(_set_lowest_pointer_limits!(settings))

if NEW_WAIT
    @eval AM function _wait_for_quiet_window(editor, deadline::Float64)
        while time() < deadline && !editor.has_loop_ended
            _call_on_loop(() -> _is_window_busy(editor), editor, deadline) === false && return true
            sleep(0.005)
        end
        false
    end
else
    @eval AM function _wait_for_quiet_window(editor, deadline::Float64)
        quiet_since = time()
        while time() < deadline && !editor.has_loop_ended
            _call_on_loop(() -> _is_window_busy(editor), editor, deadline) === false ||
                (quiet_since = time())
            time() - quiet_since >= 0.25 && return true
            sleep(0.005)
        end
        false
    end
end
if POINTER_LIMITS
    @eval AM function run_application_workload(files::AbstractVector{<:Pair}; steps::AbstractVector{<:WorkloadStep},
                                               llm = nothing, timeout::Real = 300,
                                               backend::Backend = WorkloadBackend(; events = Event[]))
        directory = mktempdir()
        try
            for (name, text) in files
                write(joinpath(directory, name), text)
            end
            settings = make_application_settings(nothing; assistant = :none, mcp = false)
            $SET_POINTER_LIMITS
            logger = Base.CoreLogging.ConsoleLogger(stderr, Base.CoreLogging.Warn)
            editor = Base.CoreLogging.with_logger(logger) do
                run_editor!(; wait = false) do
                    _make_application_editor(String[], settings; backend, root = directory,
                                             width = 1280, height = 800, appearance = Appearance(),
                                             llm)
                end
            end
            run_workload_steps!(editor, steps; timeout)
        finally
            rm(directory; recursive = true, force = true)
        end
        nothing
    end
else
    @eval AM function run_application_workload(files::AbstractVector{<:Pair}; steps::AbstractVector{<:WorkloadStep},
                                               llm = nothing, timeout::Real = 300,
                                               backend::Backend = WorkloadBackend(; events = Event[]))
        directory = mktempdir()
        try
            for (name, text) in files
                write(joinpath(directory, name), text)
            end
            settings = make_application_settings(nothing; assistant = :none, mcp = false)
            logger = Base.CoreLogging.ConsoleLogger(stderr, Base.CoreLogging.Warn)
            editor = Base.CoreLogging.with_logger(logger) do
                run_editor!(; wait = false) do
                    _make_application_editor(String[], settings; backend, root = directory,
                                             width = 1280, height = 800, appearance = Appearance(),
                                             llm)
                end
            end
            run_workload_steps!(editor, steps; timeout)
        finally
            rm(directory; recursive = true, force = true)
        end
        nothing
    end
end

failed = 0
for (label, run) in vcat(["window workload" => () -> AM.run_window_workload()],
                         [string(type) => () -> AM.run_file_workload(type) for type in collect_workload_file_types()])
    seconds = @elapsed try
        run()
    catch exception
        global failed += 1
        println("ERROR in ", label, ": ", first(sprint(showerror, exception), 4000))
    end
    println("-- ", SIDE, ", ", label, ": ", round(seconds; digits = 2), " s")
    flush(stdout)
end
println("failed runs ", failed)
exit(failed == 0 ? 0 : 1)
