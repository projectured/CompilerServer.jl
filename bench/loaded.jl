# What a script of `bench/` needs from a process that keeps the packages of a project
# loaded from their sources, as the compiler server does: the load, the apply of the
# sources of now, the workload, and the parts of the code that the process compiled.
# The script loads `CompilerServer` as `CS` before it includes this file.

const C = Base.Compiler

# The state of the tracked sources that the process holds: the files, their module
# paths, their copies, the folder of the snapshot, and the prints of the project
# files.
function loaded_load!(app::String, work::String)
    tracked = CS.chain_tracked(app)
    snapshot = joinpath(work, "s0")
    files, roots, copies = CS.chain_snapshot(tracked, snapshot)
    seconds = @elapsed CS.rc_load_tracked(files, CS.rc_root_paths(roots), copies)
    return (files = files, roots = roots, copies = copies, snapshot = snapshot, projects = CS.chain_projects(tracked)), seconds
end

# Apply the sources of now to the process, as a server applies an edit
# (`check_chain` of CompilerServer.jl). Answer the new state, the outcome
# (`:applied`, `:refused`, `:stopped` for an input that changed, or `:fault`), the
# time and the reason.
function loaded_apply!(app::String, work::String, state, k::Int)
    stopped, now = CS.chain_inputs(app, CS.chain_tracked, state.projects)
    now === nothing && return state, :stopped, 0.0, join(stopped, ", ")
    files = String[abspath(f) for (f, _) in now]
    roots = String[r for (_, r) in now]
    dir = mkpath(joinpath(work, "step-$k"))
    spec, refusal, trace = joinpath(dir, "spec.toml"), joinpath(dir, "refusal.txt"), joinpath(work, "trace.jl")
    touch(trace)
    CS._reactive_write_spec(spec, state.files, state.roots, state.copies, files, roots,
                            joinpath(state.snapshot, "reads.txt"), joinpath(dir, "reads.txt"), refusal, trace)
    isempty(stopped) || return state, :stopped, 0.0, join(stopped, ", ")
    outcome, reason = :applied, ""
    seconds = @elapsed try
        open(joinpath(dir, "apply.log"), "w") do io
            redirect_stdout(() -> CS.rc_apply_request(spec), io)
        end
    catch e
        outcome = e isa CS.RcRefusal ? :refused : :fault
        reason = e isa CS.RcRefusal ? (isfile(refusal) ? String(first(split(read(refusal, String), '\n'))) : "refused") :
                 first(sprint(showerror, e), 200)
    end
    outcome === :applied || return state, outcome, seconds, reason
    snapshot = joinpath(dir, "snapshot")
    f, r, c = CS.chain_snapshot(now, snapshot)
    return (files = f, roots = r, copies = c, snapshot = snapshot, projects = state.projects), outcome, seconds, reason
end

# The workload of each module, in the loaded process: the code that an edit made
# invalid compiles again. Answer the time.
loaded_workload(modules::Vector{Module}) = @elapsed for m in modules
    Base.invokelatest(Base.invokelatest(getglobal, m, :report))
end

# The method instances with code of this process that belong to the modules: a
# method of a module, or a method of another module for a type of a module.
function loaded_instances(modules::Vector{Module})
    world = Base.get_world_counter()
    mods = Set{Module}(modules)
    found = Any[]
    Base.visit(Core.methodtable) do m
        for mi in Base.specializations(m)
            ci = CS.apart_cached(mi, world)
            (ci === nothing || CS.apart_from_image(ci)) && continue
            (m.module in mods || any(tn -> tn.module in mods, CS.apart_typenames_of(mi.specTypes))) && push!(found, mi)
        end
    end
    return found
end

# Give the store the parts of the code of the modules in this process: the provider
# of a writer, with the code instances of this process. With `only_new`, the
# provider gets only the functions whose code instance is not in `seen`: the code
# that an apply made invalid, and the new specializations. `seen` then holds the
# code instances of now. Answer the counts of the parts that the store held and of
# the new ones, the count of the functions of the list, and the time.
function loaded_parts!(seen::Base.IdSet{Core.CodeInstance}, modules::Vector{Module}, store::String, only_new::Bool)
    held = new = given = 0
    seconds = @elapsed begin
        world = Base.get_world_counter()
        instances = loaded_instances(modules)
        current = Core.CodeInstance[CS.apart_cached(mi, world) for mi in instances]
        list = only_new ? Any[mi for (mi, ci) in zip(instances, current) if !(ci in seen)] : instances
        given = length(list)
        if !isempty(list)
            codeinfos = C.typeinf_ext_toplevel(list, UInt[world], C.TRIM_NO, false)[1]
            if only_new
                # Inference also answers the callees of the list: the provider gets
                # only the code that no call gave before.
                kept = Any[]
                for p in CS.apart_pairs(codeinfos)
                    p[1] in seen || push!(kept, p[1], p[2])
                end
                codeinfos = kept
            end
            CS.apart_parts_for_writer(store, codeinfos, false, "server", nothing)
            counts = CS.apart_read_last(store, "server")
            held, new = counts.held, counts.new
        end
        empty!(seen)
        foreach(ci -> push!(seen, ci), current)
        for mi in loaded_instances(modules)
            ci = CS.apart_cached(mi, Base.get_world_counter())
            ci === nothing || push!(seen, ci)
        end
    end
    return (held = held, new = new, given = given, seconds = seconds)
end

# The largest resident size of this process since the last call of
# `loaded_reset_peak!`, in MiB (`VmHWM` on Linux).
function loaded_peak_mib()
    for line in eachline("/proc/self/status")
        startswith(line, "VmHWM:") && return parse(Int, split(line)[2]) ÷ 1024
    end
    return 0
end
loaded_reset_peak!() = try
    write("/proc/self/clear_refs", "5")
    nothing
catch
    nothing
end

# The largest memory of the job of this process with each child process, in MiB:
# `memory.peak` of its control group, which also counts the file cache.
function loaded_job_peak_mib()
    try
        group = last(split(first(l for l in eachline("/proc/self/cgroup") if startswith(l, "0::")), "::"))
        return parse(Int, strip(read(joinpath("/sys/fs/cgroup", lstrip(group, '/'), "memory.peak"), String))) ÷ 2^20
    catch
        return 0
    end
end
