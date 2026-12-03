# A first measure of the reactive cycle (Step S6 of the plan
# test-project-builds.md). One process keeps the three packages of a worktree
# loaded from their sources, as the compiler server does. For each edit of
# `edits.jl` it applies the edit, runs the workload of the packages again, and
# gives the store the parts of the code that it compiled. Then the writers of the
# package files build, each in a process of its own, as in `run.jl`.
#
# The measure of each step: the time of the apply, of the workload and of the
# parts in the loaded process, the parts that it made, and the parts that the
# writers still made after it. With no part left for the writers, the loaded
# process made each part that the edit needs before a product is written.
#
#   JULIA_LOAD_PATH=<worktree>:<CompilerServer.jl>:@stdlib \
#       julia --threads=1 bench/reactive.jl <worktree> <store> <depot>
#
# With one Julia thread, the checks of an apply run in a fork of this process.
#
# The store and the depot must be empty folders or new paths.

using CompilerServer
const CS = CompilerServer
const C = Base.Compiler

include(joinpath(@__DIR__, "generate.jl"))
include(joinpath(@__DIR__, "edits.jl"))

const tree, store, depot = abspath.(ARGS[1:3])
const description = gen_read_description(tree)
const app = joinpath(tree, gen_application_name(description))
const server = dirname(@__DIR__)
const work = mktempdir()

# The writers of the stale package files of the worktree, as `run.jl` runs them.
function writers()
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join([tree, server, "@stdlib"], ':')
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    out = read(setenv(`$(Base.julia_cmd()) --startup-file=no $(joinpath(@__DIR__, "run.jl")) build parts $store $server $tree`, env), String)
    lines = filter(l -> startswith(l, "RESULT "), split(out, '\n'))
    isempty(lines) && return (built = "FAILED", seconds = NaN, kept = 0, new = -1)
    built, seconds, _, _, _, kept, new = split(chopprefix(last(lines), "RESULT "), "|")
    return (built = isempty(built) ? "-" : String(built), seconds = parse(Float64, seconds), kept = parse(Int, kept),
            new = parse(Int, new))
end

modules() = Module[Base.root_module(Base.identify_package(p)) for p in gen_package_names(description)]

# The resident memory of this process now, in MiB (`VmRSS` on Linux).
function resident_mib()
    for line in eachline("/proc/self/status")
        startswith(line, "VmRSS:") && return parse(Int, split(line)[2]) ÷ 1024
    end
    return 0
end

# The workload of each package, in the loaded process: the code that an edit
# made invalid compiles again.
function workload()
    return @elapsed for m in modules()
        Base.invokelatest(Base.invokelatest(getglobal, m, :report))
    end
end

# The method instances with code of this process that belong to the packages: a
# method of a package, or a method of another module for a type of a package.
function package_instances()
    world = Base.get_world_counter()
    mods = Set{Module}(modules())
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

# Whether the types of a method instance name an anonymous function of the top
# level, by the form of its name: two numbers of the counter of its module.
top_level_anonymous(mi::Core.MethodInstance) = occursin(r"var\"#\d+#\d+\"", string(mi.specTypes))

# The code instances that the last call of `server_parts` saw as the code of
# the packages. A function whose code instance is in the set is valid and its
# part was given before: Julia makes a new code instance for a function that an
# edit made invalid.
const SEEN = Base.IdSet{Core.CodeInstance}()

# Give the store the parts of the code of the packages in this process: the
# provider of a writer, with the code instances of this process. With
# `only_new`, the provider gets only the functions whose code instance is new
# since the last call: the code that an apply made invalid, and the new
# specializations. A new part can call a function that the list does not have:
# the provider names each callee from the closure of inference. Answer the
# counts, the functions of the list, and the time.
#
# With `skip_top`, the list has no function whose types name an anonymous
# function of the top level (`var"#12#13"`): Julia names it with a counter of
# its module, so a new evaluation in this process gives it a name that no
# writer has, and its part serves no build. This is a filter by the form of
# the name, for the measure only.
function server_parts(only_new::Bool = false, skip_top::Bool = false)
    held = new = given = 0
    reasons = ""
    seconds = @elapsed begin
        world = Base.get_world_counter()
        instances = package_instances()
        current = Core.CodeInstance[CS.apart_cached(mi, world) for mi in instances]
        list = only_new ? Any[mi for (mi, ci) in zip(instances, current) if !(ci in SEEN)] : instances
        skip_top && (list = Any[mi for mi in list if !top_level_anonymous(mi)])
        given = length(list)
        if !isempty(list)
            codeinfos = C.typeinf_ext_toplevel(list, UInt[world], C.TRIM_NO, false)[1]
            if only_new
                # Inference also answers the callees of the list: the provider
                # gets only the code that no call gave before.
                kept = Any[]
                for p in CS.apart_pairs(codeinfos)
                    p[1] in SEEN && continue
                    skip_top && top_level_anonymous(C.get_ci_mi(p[1])) && continue
                    push!(kept, p[1], p[2])
                end
                codeinfos = kept
            end
            CS.apart_parts_for_writer(store, codeinfos, false, "server", nothing)
            counts = CS.apart_read_last(store, "server")
            held, new = counts.held, counts.new
            reasons = join([string(k, " ", v) for (k, v) in sort!(collect(counts.reasons); by = last, rev = true)], ", ")
        end
        empty!(SEEN)
        foreach(ci -> push!(SEEN, ci), current)
        for mi in package_instances()
            ci = CS.apart_cached(mi, Base.get_world_counter())
            ci === nothing || push!(SEEN, ci)
        end
    end
    return (held = held, new = new, given = given, seconds = seconds, reasons = reasons)
end

# The state of the tracked sources that the process holds: the files, their
# module paths, their copies, the folder of the snapshot, and the prints of the
# project files.
function load!()
    tracked = CS.chain_tracked(app)
    snapshot = joinpath(work, "s0")
    files, roots, copies = CS.chain_snapshot(tracked, snapshot)
    seconds = @elapsed CS.rc_load_tracked(files, CS.rc_root_paths(roots), copies)
    return (files = files, roots = roots, copies = copies, snapshot = snapshot, projects = CS.chain_projects(tracked)), seconds
end

# Apply the sources of now to the process, as a server applies an edit
# (`check_chain` of CompilerServer.jl). Answer the new state, the outcome, the
# time and the reason of a refusal.
function apply!(state, k::Int)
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

function row(step, outcome, apply_s, workload_s, parts, w, reason = "")
    println(rpad(step, 64), rpad(outcome, 9), lpad(round(apply_s; digits = 2), 7), lpad(round(workload_s; digits = 2), 9),
            lpad(round(parts.seconds; digits = 2), 8), lpad(parts.given, 7), lpad(parts.new, 6), lpad(parts.held, 7), "  | ",
            lpad(round(w.seconds; digits = 2), 6), lpad(w.new, 5), "  ", w.built, isempty(reason) ? "" : "  (" * reason * ")",
            isempty(parts.reasons) ? "" : "  [" * parts.reasons * "]")
    flush(stdout)
end

function main()
    println("the first build by the writers, with an empty store: ", writers())
    state, load_s = load!()
    work_s = workload()
    println("the loaded process: the load ", round(load_s; digits = 2), " s, the workload ", round(work_s; digits = 2),
            " s, resident ", resident_mib(), " MiB")
    println("the checks of an apply run in ", CS.rc_fork_handle() >= 0 ? "a fork" : "new processes (start with --threads=1 for a fork)")
    println(rpad("step", 64), rpad("apply", 9), lpad("apply s", 7), lpad("work s", 9), lpad("parts s", 8), lpad("given", 7),
            lpad("new", 6), lpad("held", 7), "  | ", lpad("wr s", 6), lpad("new", 5), "  the writers built")
    none = (built = "-", seconds = 0.0, kept = 0, new = 0)
    # The packages are newer than the world of this function: each call that
    # reads them runs in the latest world.
    row("the parts of the loaded process, no edit", "-", 0.0, 0.0, Base.invokelatest(server_parts), none)
    row("the same again", "-", 0.0, 0.0, Base.invokelatest(server_parts), none)
    k = 0
    for (name, _) in GEN_EDITS
        take_back = gen_apply_edit!(tree, name)
        for (label, change) in (("edit: " * name, nothing), ("taking back: " * name, take_back))
            change === nothing || change()
            k += 1
            state, outcome, apply_s, reason = apply!(state, k)
            if outcome !== :applied
                row(label, string(outcome), apply_s, 0.0, (held = 0, new = 0, given = 0, seconds = 0.0, reasons = ""), none, reason)
                # The process holds the sources of before: the files take them again.
                label == "edit: " * name && take_back()
                break
            end
            work_s = try workload() catch e; println("  the workload fails: ", first(sprint(showerror, e), 200)); NaN end
            parts = Base.invokelatest(server_parts, true)
            row(label, "applied", apply_s, work_s, parts, writers())
        end
    end
    println("the loaded process at the end: resident ", resident_mib(), " MiB, peak ", Sys.maxrss() ÷ 2^20, " MiB")
end

abspath(PROGRAM_FILE) == (@__FILE__) && main()
