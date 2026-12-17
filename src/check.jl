# The check of a chain of edits: the edits are applied one after the other in
# this process, as a server applies them, and the program after the last one is
# compared with fresh loads of the final sources. A fresh load evaluates each
# tracked package from its sources, as a whole build does; the program of the
# chain must have the same digest (`oracle_lines`) and the same output.

"""
    ChainStep(name, edit!, undo!)

One edit of a chain: `edit!()` writes the edit into the sources, and `undo!()`
writes the text of before again, for an edit that the apply refuses.
"""
struct ChainStep
    name::String
    edit!::Function
    undo!::Function
end

# The tracked sources of the package `app` and of its path packages, as
# `file => module` pairs.
chain_tracked(app::String) = _merge_tracked(tracked_sources(app), _dependency_sources(app))

# The print of the project file of each tracked package: the folder above the
# `src` folder of each root file. A change of one is a change of an input.
function chain_projects(tracked)
    prints = Dict{String, String}()
    for (file, root) in tracked
        isempty(root) || continue
        project = joinpath(dirname(dirname(abspath(file))), "Project.toml")
        prints[project] = isfile(project) ? rc_text_print(read(project, String)) : "absent"
    end
    return prints
end

# The inputs that changed since `projects` (`chain_projects`) and since the load
# (`rc_changed_untracked_includes`), and the tracked files of now, or the error
# that the walk of the tracked files raised.
function chain_inputs(app::String, tracked::Function, projects::Dict{String, String})
    changed = String[path for (path, print) in projects
                     if (isfile(path) ? rc_text_print(read(path, String)) : "absent") != print]
    append!(changed, rc_changed_untracked_includes())
    now = try
        tracked(app)
    catch e
        push!(changed, string("the tracked files: ", sprint(showerror, e)))
        nothing
    end
    return changed, now
end

# A snapshot of the tracked sources into `dir`: the files, their dotted module
# paths, and their copies.
function chain_snapshot(tracked, dir::String)
    files = String[abspath(file) for (file, _) in tracked]
    roots = String[root for (_, root) in tracked]
    _reactive_copy_sources(files, roots, dir)
    touch(joinpath(dir, "reads.txt"))
    return _reactive_read_sources(dir)
end

# The module of the package `name`, which this process loaded. The name finds
# a package among the loaded ones, so the active project does not need to
# name it.
function chain_module(name::String)
    found = @lock Base.require_lock Module[mod for (pkg, mod) in Base.loaded_modules if pkg.name == name]
    length(found) == 1 ||
        error("CompilerServer: this process loaded ", length(found), " packages with the name ", name, ", and the digest needs one")
    return only(found)
end

# The modules of the packages `names`, which this process loaded.
chain_modules(names::Vector{String}) = Module[chain_module(name) for name in names]

# Write the digest of the packages `names` of this process to `file`. A holder runs it in a fork
# (`holder.jl`).
function write_digest(file::String, names::String...)
    lines, _ = oracle_lines(chain_modules(String[names...]))
    write(file, join(lines, '\n') * "\n")
    return 0
end

# The lines of the output: the code `output`, read in `Main` after a `using` of
# each package of `names`, answers them.
function chain_output(names::Vector{String}, output::String)
    for name in names
        Core.eval(Main, Expr(:using, Expr(:., Symbol(name))))
    end
    return String[string(line) for line in Base.invokelatest(() -> Core.eval(Main, Meta.parse(output)))]
end

# The digest and the output of a fresh process that loads the sources of now,
# for the packages `digest`.
function chain_fresh(app::String, digest::Vector{String}, output::String, file::String; tracked::Function = chain_tracked)
    tracked = tracked(app)
    files = String[abspath(f) for (f, _) in tracked]
    roots = String[r for (_, r) in tracked]
    code = """
        using CompilerServer
        const CS = CompilerServer
        CS.rc_load_tracked($(repr(files)), CS.rc_root_paths($(repr(roots))), $(repr(files)))
        lines, _ = CS.oracle_lines(CS.chain_modules($(repr(digest))))
        output = CS.chain_output($(repr(digest)), $(repr(output)))
        open($(repr(file)), "w") do io
            foreach(line -> println(io, line), lines)
            foreach(line -> println(io, "output ", line), output)
        end
        """
    env = copy(ENV)
    separator = Sys.iswindows() ? ';' : ':'
    env["JULIA_LOAD_PATH"] = join(LOAD_PATH, separator)
    env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, separator)
    run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$(something(Base.active_project(), "@.")) -e $code`, env))
    return readlines(file)
end

"""
    check_chain(app, steps; digest, output, must_refuse = Set{String}(), work = mktempdir())

Load the package `app` and its path packages from their sources, then apply
each step of `steps` as a server applies an edit. A step that the apply refuses
gets its text of before again. Then compare the program with two fresh loads
of the final sources: the lines of the digest and of the output that differ
between the two fresh loads are noise, and each other difference is a fault.
A step that `must_refuse` names must be refused, and each other step applied.
`digest` names the packages of the digest, and `output` is the code of a list
of the lines of the output, read in `Main` after a `using` of those packages.
`tracked(app)` gives the tracked files as `file => module` pairs; the default
is the tracked sources of `app` and of its path packages. With
`stop_at_refusal`, the chain ends at the first step that is not applied, and
`stopped_at` is its index. With `check_reach`, the trial of each apply compares
each candidate, and `reach_misses` holds a line for each candidate that differs
and that the rule of the reach left out (`RC_REACH_CHECK`); `reach` holds what
the rule gave for each step with a trial.
Answer a named tuple with the outcome of each step and the differences.
"""
function check_chain(app::String, steps::Vector{ChainStep}; digest::Vector{String}, output::String,
                     must_refuse::Set{String} = Set{String}(), work::String = mktempdir(), io::IO = stdout,
                     tracked::Function = chain_tracked, stop_at_refusal::Bool = false, check_reach::Bool = true)
    app = abspath(app)
    mkpath(work)
    RC_REACH_CHECK[] = check_reach
    reach_misses = String[]
    reach = String[]
    trace = joinpath(work, "trace.jl")
    touch(trace)
    snapshot = joinpath(work, "s0")
    first_tracked = tracked(app)
    projects = chain_projects(first_tracked)
    old_files, old_roots, old_copies = chain_snapshot(first_tracked, snapshot)
    rc_load_tracked(old_files, rc_root_paths(old_roots), old_copies)
    outcomes = Dict{String, Symbol}()
    reasons = Dict{String, String}()
    stopped_at = nothing
    for (k, step) in enumerate(steps)
        step.edit!()
        # An input that changed stops the step, as the driver stops a rebuild:
        # a project file, an included file that is not tracked, or tracked
        # files that the walk can not find.
        stopped, now_tracked = chain_inputs(app, tracked, projects)
        if now_tracked === nothing
            now_tracked = Pair{String, String}[]
        end
        files = String[abspath(f) for (f, _) in now_tracked]
        roots = String[r for (_, r) in now_tracked]
        dir = joinpath(work, "step-$k")
        mkpath(dir)
        spec = joinpath(dir, "spec.toml")
        refusal = joinpath(dir, "refusal.txt")
        _reactive_write_spec(spec, old_files, old_roots, old_copies, files, roots, joinpath(snapshot, "reads.txt"),
                             joinpath(dir, "reads.txt"), refusal, trace)
        outcome = !isempty(stopped) ? (reasons[step.name] = string("an input changed: ", join(stopped, ", ")); :refused) : try
            # The file is closed when the apply ends: the lines of the reach are
            # read from it below.
            open(joinpath(dir, "apply.log"), "w") do log
                redirect_stdout(() -> rc_apply_request(spec), log)
            end
            :applied
        catch e
            if e isa RcRefusal
                reasons[step.name] = isfile(refusal) ? read(refusal, String) : "refused"
                :refused
            else
                reasons[step.name] = sprint(showerror, e)
                :fault
            end
        end
        if isfile(joinpath(dir, "apply.log"))
            for line in eachline(joinpath(dir, "apply.log"))
                occursin("REACH MISS", line) && push!(reach_misses, string(step.name, ": ", line))
                startswith(line, "rc: replay: reach: ") && push!(reach, string(step.name, ": ", SubString(line, 20)))
            end
        end
        if outcome === :applied
            snapshot = joinpath(dir, "snapshot")
            old_files, old_roots, old_copies = chain_snapshot(now_tracked, snapshot)
        else
            step.undo!()
        end
        outcomes[step.name] = outcome
        expected = step.name in must_refuse ? :refused : :applied
        println(io, "    ", step.name, ": ", outcome, outcome === expected ? "" : string(" (FAULT: expected ", expected, ")"),
                outcome === :applied ? "" : string(": ", first(split(get(reasons, step.name, ""), '\n'))))
        flush(io)
        if stop_at_refusal && outcome !== :applied
            stopped_at = k
            break
        end
    end
    RC_REACH_CHECK[] = false
    lines, _ = Base.invokelatest(oracle_lines, chain_modules(digest))
    chain = vcat(lines, String["output " * line for line in chain_output(digest, output)])
    final = chain_fresh(app, digest, output, joinpath(work, "final.txt"); tracked)
    control = chain_fresh(app, digest, output, joinpath(work, "control.txt"); tracked)
    noise = Set{String}(symdiff(final, control))
    missing_lines = String[line for line in setdiff(final, chain) if !(line in noise)]
    extra_lines = String[line for line in setdiff(chain, final) if !(line in noise)]
    faults = String[name for (name, outcome) in outcomes
                    if outcome !== (name in must_refuse ? :refused : :applied)]
    return (outcomes = outcomes, reasons = reasons, faults = sort!(faults), missing_lines = missing_lines,
            extra_lines = extra_lines, noise = length(noise), lines = length(final), stopped_at = stopped_at,
            reach_misses = reach_misses, reach = reach)
end

# The entries of the record of valid code that name nothing valid, one line for each: a code
# instance that no call can run, or an instance of a method that dispatch does not find. The keep asks the
# questions of a record again after an edit (`compute_keep`), so a record must name valid code.
#
# The edges can also name a method itself: a match of a call that the compiler did not infer, because the
# result of the other matches was already `Any`. Such a call uses dispatch at run time, so Julia does not end the
# code when that method goes, and valid code names a method that dispatch does not find. This is no fault: when
# another change ends that code, the keep finds no method in that place and compiles the code again (`scan_edges!`).
function list_stale_entries()
    lines = String[]
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    for m in methods, mi in Base.specializations(m)
        isdefined(mi, :cache) || continue
        ci = mi.cache
        while true
            if ci.owner === nothing && is_valid_code(ci)
                for entry in list_entries(ci)
                    kind = find_stale_kind(entry)
                    isempty(kind) || push!(lines, string(kind, '\t', mi, '\t', entry))
                end
            end
            isdefined(ci, :next) || break
            ci = ci.next
        end
    end
    return sort!(lines)
end

# Each code instance and method instance that the record of `ci` names.
function list_entries(ci::Core.CodeInstance)
    found = Any[]
    if isdefined(ci, :edges)
        for item in ci.edges
            item isa Union{Core.CodeInstance, Core.MethodInstance} && push!(found, item)
        end
    end
    trace = has_read_traces() ? find_read_trace(ci) : nothing
    trace === nothing && return found
    append!(found, trace.copies)
    append!(found, trace.values)
    for read in trace.generated
        push!(found, read.instance)
    end
    return found
end

function find_stale_kind(@nospecialize(entry))
    entry isa Core.CodeInstance && entry.max_world != OPEN && return "ended code"
    entry isa Core.CodeInstance && (entry = Base.get_ci_mi(entry))
    method = (entry::Core.MethodInstance).def
    return method isa Method && !is_current(method) ? "replaced method" : ""
end

# Write the lines of `list_stale_entries` of this process to `file`. A holder runs it in a fork
# (`holder.jl`).
function write_stale_entries(file::String)
    lines = list_stale_entries()
    write(file, isempty(lines) ? "" : join(lines, '\n') * "\n")
    return 0
end
