# The gate of the file of changes (`src/changes.jl`): the executable of the
# generated test project of `bench/`, with the image of its first build and a
# file of changes for an edit, gives the output of the edited sources, and
# compiles no function of the project when it runs.
#
#   julia --project=<CompilerServer.jl> test/gates/changes.jl <work dir> [reuse | reuse-build] [medium] [check-reach]
#         [check-stored | no-results] [check-record] [<edit> ...]
#
# The first build: the executable in the normal way (the app folder, the
# store), then the loaded process of `bench/changes_base.jl`, whose fork writes
# the image of the executable; the image holds the program and this package.
# Then, for each edit of `bench/edits.jl` (or the edits given): the edit goes
# into the worktree, a new process starts from the image and writes the file of
# changes (`CompilerServer.changes_build`), the gate links it and puts it beside
# the image, and the executable runs. Its first two lines (ready, and the
# checksums) are compared with a session from the edited sources, and so are
# the docstrings of the project in a process with the image and the file, and
# the exports, the used modules and the imported names of each module of the
# project. Each case starts from the sources of the first build; the last two
# cases have two edits. The gate takes the names of the packages and of the
# entry from the description of the project.
# With `reuse`, the first build of the work dir stays. With `reuse-build`, the
# normal build stays and the first image is made again: the image holds the
# code of this package. With `medium`, the generated project has its medium
# size (36 units in each file group, and not 8). With `check-reach`, the trial
# of each apply compares each candidate, and the gate fails when a candidate
# differs that the rule of the reach left out (`CompilerServer.RC_REACH_CHECK`).
#
# After the first image, a process from it writes the results of the image
# into the base folder (`CompilerServer.changes_results`), and the trial of
# each edit takes them in place of its first half. With `check-stored`, each
# trial computes these results too, and the gate fails when one differs
# (`CompilerServer.RC_STORED_CHECK`). With `no-results`, the base folder has no
# results, and each trial computes its first half.
#
# The results process writes the record of each form too (what its evaluation
# used), and the trial of each edit spares a candidate whose record holds
# nothing that the edit touched. With `check-record`, each trial evaluates the
# spared candidates too, and the gate fails when one differs
# (`CompilerServer.RC_RECORD_CHECK`). It needs Linux and the Julia of this
# package.
#
# The results process writes the owner map of the image too
# (`CompilerServer.pages_write_owner_map`). An edit that makes the build
# evaluate a statement again gives a file of changes when the check of the
# written pages accepts each word that the evaluation wrote (`src/pages.jl`).
# The application exports each exported name of the low package again by a
# loop, so "an export of a function of the first build" is such an edit. Its
# loop for the middle package also keeps the names in a list: for each edit of
# `GEN_DATA_EDITS`, the answer must be the whole image, with a reason that
# names the list.
#
# The module `Kernel` of the application and its module `Names` show each other
# the names that the low package and the first part package export, and the
# application shows them again. An edit that takes a name out of an export
# line of one of the two packages needs the replay of the shown names
# (`rc_shown_start!`), which finds each module that shows the name: the names
# of each module must be those of a session from the edited sources. For the
# part package (`GEN_LEAVE_EDITS`) and for the low package (`leaving_low`) the
# answer must be a file of changes. For the low package the build also
# evaluates the two loops of that package again. The compile of such a loop
# writes the table of the global roots of the runtime, and the check of the
# written pages accepts the words of the table.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const reuse = "reuse" in ARGS
const reuse_build = reuse || "reuse-build" in ARGS
const server = dirname(dirname(@__DIR__))
const bench = joinpath(server, "bench")
include(joinpath(bench, "edits.jl"))
const project_size = "medium" in ARGS ? "medium" : "small"
const description = gen_model_description(; seed = 1, size = Symbol(project_size))
const packages = gen_package_names(description)
const application = gen_application_name(description)
const check_reach = "check-reach" in ARGS
const check_stored = "check-stored" in ARGS
const no_results = "no-results" in ARGS
const check_record = "check-record" in ARGS
const given = String[a for a in ARGS[2:end] if !(a in ("reuse", "reuse-build", "medium", "check-reach", "check-stored", "no-results",
                                                       "check-record"))]
# The edits that take a name out of an export line of the low package: the last
# name of a line, and a whole line.
const leaving_low = ["a changed export line", "an export line that leaves"]
# Each edit that takes a name out of an export line.
const leaving = vcat(String[first(e) for e in GEN_LEAVE_EDITS], leaving_low)
# An export that makes the build evaluate the loops of the application again,
# and a body with a new string in a function that the application defines after
# the loops: the definition of the method writes the table of the global roots
# of the runtime inside the check of the written pages, and the answer must be
# a file of changes.
const rooted_after_a_statement = ["an export of a function of the first build",
                                  "the body of a leaf function of the application with a new text"]
const cases = isempty(given) ? vcat([[first(e)] for e in GEN_EDITS], [[first(e)] for e in GEN_DOC_EDITS],
                                     [[first(e)] for e in GEN_RECORD_EDITS], [[first(e)] for e in GEN_NAME_EDITS],
                                     [[first(e)] for e in GEN_DATA_EDITS], [[first(e)] for e in GEN_ROOT_EDITS],
                                     [[e] for e in leaving], [["the body of a leaf function", "a new function"]],
                                     [rooted_after_a_statement]) :
              [[e] for e in given]
# The edits that a file of changes must carry: the answer "whole image" is a
# failure of the gate for them.
const carried = vcat(String[first(e) for e in vcat(GEN_DOC_EDITS, GEN_NAME_EDITS, GEN_LEAVE_EDITS, GEN_ROOT_EDITS)], leaving_low)
# The edits that the check of the written pages must refuse: the answer must be
# the whole image, and its reason must name the global whose data the
# evaluation wrote.
const refused = Dict{String, String}(first(e) => "at the global $application.KEPT_NAMES" for e in GEN_DATA_EDITS)
const julia = Base.julia_cmd().exec[1]
const tree, store, app, out, base = (joinpath(work, name) for name in ("tree", "store", "app", "out", "base"))
const exe = joinpath(app, "bin", application)
const image = joinpath(app, "lib", "julia", "sys.so")
const package = joinpath(tree, application)
depot(name) = join([joinpath(work, name), DEPOT_PATH...], ':')
first_lines(text) = join(first(split(text, '\n'), 2), '\n')
# The third line of the output is a stack trace, with the line of each frame.
trace_line(text) = get(split(text, '\n'), 3, "")
function environment(load_path, depot_name)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = depot(depot_name)
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["JULIA_IMAGE_THREADS"] = string(Sys.CPU_THREADS)
    return env
end
session(depot_name) = read(setenv(`$julia --startup-file=no -e $(gen_entry_code(description))`,
                                  environment("$tree:@stdlib", depot_name)), String)
# The docstrings of the project in a process: one line for each, with its
# binding, its signature and its text.
const docs_code = """
texts = String[]
for mod in Base.Docs.modules
    String(nameof(Base.moduleroot(mod))) in $(repr(packages)) || continue
    for (binding, multidoc) in Base.Docs.meta(mod), sig in multidoc.order
        push!(texts, string(binding, " :: ", sig, " :: ", repr(join(multidoc.docs[sig].text))))
    end
end
foreach(println, sort!(texts))
"""
session_docs(depot_name) = read(setenv(`$julia --startup-file=no -e $("using $application\n" * docs_code)`,
                                       environment("$tree:@stdlib", depot_name)), String)
# The names of the project in a process: one line for each module, with its
# exports, the modules that it uses, and the names that it binds by a `using`
# line with names or an `import`; then the value of each function of a module
# whose name starts with `probe`. The edits of names add such a function and no
# call of it, so no build compiles it: this call compiles it in the program.
const names_code = """
function walk_modules!(seen, mod)
    mod in seen && return seen
    push!(seen, mod)
    for name in names(mod; all = true)
        isdefinedglobal(mod, name) || continue
        value = getglobal(mod, name)
        value isa Module && parentmodule(value) === mod && value !== mod && walk_modules!(seen, value)
    end
    return seen
end
seen = Module[]
for mod in Base.loaded_modules_array()
    String(nameof(mod)) in $(repr(packages)) && walk_modules!(seen, mod)
end
for mod in sort!(seen; by = string)
    used = sort!(String[string(m) for m in ccall(:jl_module_usings, Any, (Any,), mod)])
    imported = sort!(Symbol[name for name in names(mod; all = true, imported = true, usings = true)
                            if Base.binding_kind(mod, name) in (Base.PARTITION_KIND_EXPLICIT, Base.PARTITION_KIND_IMPORTED,
                                                                Base.PARTITION_KIND_CONST_IMPORT)])
    println(mod, " exports ", sort!(filter(!=(nameof(mod)), names(mod))), " uses ", used, " imports ", imported)
end
for mod in sort!(seen; by = string), name in sort!(names(mod; all = true))
    startswith(String(name), "probe") && isdefinedglobal(mod, name) && getglobal(mod, name) isa Function || continue
    println(mod, " ", name, " gives ", Base.invokelatest(getglobal(mod, name), 2))
end
"""
session_names(depot_name) = read(setenv(`$julia --startup-file=no -e $("using $application\n" * names_code)`,
                                        environment("$tree:@stdlib", depot_name)), String)
fastest(f, n) = minimum(@elapsed(f()) for _ in 1:n)

if !(reuse_build && isfile(joinpath(work, "build.done")))
    rm(work; recursive = true, force = true)
    mkpath(work)
    println("=== the project and the normal build of its executable")
    run(pipeline(`$julia --startup-file=no $(joinpath(bench, "generate.jl")) $tree 1 $project_size`; stdout = devnull))
    cp(tree, joinpath(work, "tree-first"))
    t = @elapsed run(pipeline(setenv(`$julia --startup-file=no --project=$server $(joinpath(bench, "run.jl")) app parts $tree $app $store`,
                                     environment("$server:@stdlib", "app-depot")); stdout = devnull))
    println("    ", round(t; digits = 1), " s, image ", filesize(image), " bytes")
    write(joinpath(work, "reference-first.txt"), read(`$exe`, String))
    touch(joinpath(work, "build.done"))
end
if !(reuse && isfile(joinpath(work, "first.done")))
    rm(joinpath(work, "first.done"); force = true)
    rm(tree; recursive = true, force = true)
    cp(joinpath(work, "tree-first"), tree)
    rm(out; recursive = true, force = true)
    rm(base; recursive = true, force = true)
    println("=== the first image: the loaded process and its fork")
    base_image = unsafe_string(Base.JLOptions().image_file)
    loaded = `$julia --startup-file=no --pkgimages=no --cpu-target=native --deterministic-object-ids=yes --sysimage=$base_image
              --output-o=$(joinpath(out, "unused.o.a")) --threads=1 --gcthreads=1,0
              $(joinpath(bench, "changes_base.jl")) $tree $store $(joinpath(work, "loaded-depot")) $out $base`
    mkpath(out)
    t = @elapsed for line in eachline(setenv(loaded, environment("$tree:$server:@stdlib", "loaded-depot")))
        startswith(line, "CB ") && println("    ", line)
    end
    isfile(joinpath(out, "image.o.a")) || error("the fork wrote no archive, see ", joinpath(out, "image.o.a.log"))
    linked = joinpath(out, "first", "sys.so")
    tl = @elapsed failure = CS.executable_link_image(joinpath(out, "image.o.a"), linked, joinpath(out, "link.log"))
    isempty(failure) || error(failure)
    cp(linked, image; force = true)
    println("    the loaded process ", round(t; digits = 1), " s, the link ", round(tl; digits = 1), " s, image ", filesize(image), " bytes")
    touch(joinpath(work, "first.done"))
end
# The process of the changes starts from the image by another name, which has
# no file of changes beside it: a hard link. Julia names its image by the real
# path, so a process that starts from a symbolic link loads the file of
# changes of the build before.
const base_image_link = joinpath(base, "sys.so")
rm(base_image_link; force = true)
hardlink(image, base_image_link)
rm(tree; recursive = true, force = true)
cp(joinpath(work, "tree-first"), tree)
rm(CS.changes_folder(image); recursive = true, force = true)

failures = String[]
# The results of the image, by a process from it.
const results_file = joinpath(base, CS.CHANGES_RESULTS)
const record_file = joinpath(base, CS.CHANGES_RECORD)
if no_results
    rm(results_file; force = true)
    rm(record_file; force = true)
    println("=== no results of the image: each trial computes its first half")
else
    results_code = """
    let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(CS).uuid)"), "CompilerServer"))
        ccall(:_exit, Cvoid, (Cint,), CS.changes_results_main(ARGS))
    end
    """
    results_log = joinpath(work, "results-process.log")
    cmd = setenv(`$julia --startup-file=no --sysimage=$base_image_link --threads=1 --gcthreads=1,0 -e $results_code
                  $base $(joinpath(work, "results"))`, environment("$tree:@stdlib", "changes-depot"))
    code = 0
    t_results = @elapsed open(results_log, "w") do io
        code = CS.executable_exit_code(run(pipeline(ignorestatus(cmd); stdout = io, stderr = io)))
    end
    answer = filter(l -> startswith(l, "CR "), readlines(results_log))
    println("=== the results of the image: the process ", round(t_results; digits = 2), " s", isempty(answer) ? "" : string("; ", last(answer)))
    for line in readlines(results_log)
        startswith(line, "rc: pages: ") && println("    ", replace(line, "rc: pages: " => ""))
        startswith(line, "rc: results: the replay of the shown names: ") && println("    ", replace(line, "rc: results: " => ""))
    end
    code == 0 && isfile(results_file) || push!(failures, "the results process failed with the exit code $code, see $results_log")
    # The record holds the names that the statements of the image show: with
    # no such names, the trial of an edit of `leaving` has no replay.
    !isfile(record_file) || any(line -> startswith(line, "replay done "), readlines(record_file)) ||
        push!(failures, "the replay of the shown names did not settle the statement names of the image, see $results_log")
    CS.rc_has_use_record() && !isfile(record_file) && push!(failures, "the results process wrote no record of the forms, see $results_log")
end
reference_first = first_lines(read(joinpath(work, "reference-first.txt"), String))
first_output = first_lines(read(`$exe`, String))
first_output == reference_first || push!(failures, "the executable with the first image and no file of changes: the output is\n$first_output\nand that of the normal build is\n$reference_first")
t_first = fastest(() -> read(`$exe`), 5)
println("=== the executable with the first image: the output ", first_output == reference_first ? "is that of the normal build" : "DIFFERS",
        "; a run takes ", round(t_first; digits = 3), " s")

const build_code = """
let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(CS).uuid)"), "CompilerServer")), code = CS.changes_main(ARGS)
    code == 0 ? exit(0) : ccall(:_exit, Cvoid, (Cint,), code)
end
"""

println("=== a file of changes for each edit")
for (k, edits) in enumerate(cases)
    what = join(edits, " + ")
    undo = [gen_apply_edit!(tree, edit) for edit in edits]
    folder = joinpath(work, "changes-$k")
    rm(folder; recursive = true, force = true)
    mkpath(folder)
    log = joinpath(folder, "process.log")
    cmd = setenv(`$julia --startup-file=no --sysimage=$base_image_link --threads=1 --gcthreads=1,0 -e $build_code $package $base $folder
                  $(check_reach ? ["--check-reach"] : String[]) $(check_stored ? ["--check-stored"] : String[])
                  $(check_record ? ["--check-record"] : String[])`,
                 environment("$tree:@stdlib", "changes-depot"))
    code = 0
    t_process = @elapsed open(log, "w") do io
        code = CS.executable_exit_code(run(pipeline(ignorestatus(cmd); stdout = io, stderr = io)))
    end
    answer = filter(l -> startswith(l, "CH "), readlines(log))
    status = code == 0 ? "written" : code == 10 ? "nothing" : code == 11 ? "whole image" : "FAILED ($code)"
    t_link = 0.0
    linked = ""
    if code == 0
        t_link = @elapsed linked = CS.changes_link(folder)
        CS.changes_put(folder, image)
    else
        rm(CS.changes_folder(image); recursive = true, force = true)
    end
    println("--- ", what, ": ", status, "; the process ", round(t_process; digits = 2), " s",
            code == 0 ? string(", the link ", round(t_link; digits = 3), " s, the file ",
                               filesize(linked), " bytes", endswith(linked, ".ji") ? " (no machine code, no library)" : "") : "")
    isempty(answer) || println("    ", last(answer))
    # What the trial of the apply compared, and what its copy ran in the interpreter.
    apply_lines = isfile(joinpath(folder, "apply.log")) ? readlines(joinpath(folder, "apply.log")) : String[]
    for line in apply_lines
        (startswith(line, "rc: replay: reach") || startswith(line, "rc: replay: record") ||
         startswith(line, "rc: replay: shown names: ") || occursin(" candidates, ", line)) &&
            println("    ", replace(line, "rc: replay: " => ""))
    end
    # An edit that takes a name out of an export line: the replay of the shown
    # names ran, a statement name left with the name of the line, and the
    # replay at the end of the trial settled the names.
    if !no_results && any(in(leaving), edits)
        any(line -> startswith(line, "rc: replay: shown names: ") && occursin(" leaves, no statement shows it", line), apply_lines) ||
            push!(failures, "$what: no statement name leaves by the replay of the shown names")
        any(line -> occursin("the program shows the same names after the replay", line), apply_lines) ||
            push!(failures, "$what: the replay at the end of the trial did not settle the shown names")
    end
    # What the check of the written pages found.
    for line in apply_lines
        startswith(line, "rc: pages: ") && println("    ", replace(line, "rc: pages: " => "the written pages: "))
    end
    misses = filter(line -> occursin("REACH MISS", line), apply_lines)
    isempty(misses) || push!(failures, "$what: the rule of the reach left out a candidate that differs:\n" * join(misses, '\n'))
    stored_misses = filter(line -> occursin("STORED MISS", line), apply_lines)
    isempty(stored_misses) || push!(failures, "$what: a result of the image is not the result in the process of the changes:\n" *
                                              join(stored_misses, '\n'))
    record_misses = filter(line -> occursin("RECORD MISS", line), apply_lines)
    isempty(record_misses) || push!(failures, "$what: the record of the image spared a candidate that differs:\n" *
                                              join(record_misses, '\n'))
    replay_log = joinpath(folder, "refusal.txt.replay.log")
    interpreted = isfile(replay_log) ? filter(line -> startswith(line, "rc: copy: interpreted "), readlines(replay_log)) : String[]
    isempty(interpreted) || println("    the copy of the trial: ", replace(first(interpreted), "rc: copy: " => ""))
    for (name, end_of_name) in (("the first replay of the shown names", ".shown"), ("the second replay of the shown names", ".shown.end"))
        shown_log = replay_log * end_of_name
        isfile(shown_log) || continue
        interpreted = filter(line -> startswith(line, "rc: copy: interpreted "), readlines(shown_log))
        isempty(interpreted) || println("    the copy of ", name, ": ", replace(first(interpreted), "rc: copy: " => ""))
    end
    if code in (0, 10)
        whole_reference = session("session-depot")
        reference = first_lines(whole_reference)
        whole_output = try
            read(`$exe`, String)
        catch
            "the executable failed"
        end
        output = whole_output == "the executable failed" ? whole_output : first_lines(whole_output)
        ok = output == reference
        # A run of the entry in a Julia process with the image and the file,
        # with a pipe as its output as the run of the executable has: the trace
        # has each function that the run compiles, and no file when it compiles
        # nothing.
        trace = joinpath(folder, "trace.txt")
        traced = `$julia --startup-file=no --sysimage=$image --trace-compile=$trace -e $(application * "." * description["application"]["entry"] * "()")`
        entry_output = try
            first_lines(read(pipeline(traced; stderr = joinpath(folder, "trace-run.log")), String))
        catch
            "the entry failed"
        end
        compiled = entry_output != output ? String["the run of the entry gives another output: " * entry_output] :
                   isfile(trace) ? filter(l -> any(name -> occursin(name * ".", l), packages), readlines(trace)) : String[]
        t_run = output == "the executable failed" ? NaN : fastest(() -> read(`$exe`), 5)
        println("    the output ", ok ? "is that of its sources" : "DIFFERS", ok && output == reference_first ? " (and that of the first build)" : "",
                "; functions of the project compiled at the run: ", length(compiled), "; a run takes ", round(t_run; digits = 3), " s")
        # For information: the gate does not fail on the stack trace.
        trace_line(whole_output) == trace_line(whole_reference) ||
            println("    the stack trace is not that of its sources:\n      ", first(trace_line(whole_output), 300), "\n      ",
                    first(trace_line(whole_reference), 300))
        ok || push!(failures, "$what: the output is\n$output\nand the reference is\n$reference")
        # The docstrings of the program with the image and the file are those
        # of a session from the edited sources.
        docs_reference = session_docs("session-depot")
        docs = try
            read(pipeline(`$julia --startup-file=no --sysimage=$image -e $docs_code`; stderr = joinpath(folder, "docs-run.log")), String)
        catch
            "the read of the docstrings failed"
        end
        if docs != docs_reference
            println("    the docstrings DIFFER from those of its sources")
            push!(failures, "$what: the docstrings are\n$docs\nand those of its sources are\n$docs_reference")
        end
        isempty(compiled) || push!(failures, "$what: the run compiles\n" * join(first(compiled, 5), '\n'))
        # The names of the program with the image and the file are those of a
        # session from the edited sources.
        names_reference = session_names("session-depot")
        names_now = try
            read(pipeline(`$julia --startup-file=no --sysimage=$image -e $names_code`; stderr = joinpath(folder, "names-run.log")), String)
        catch
            "the read of the names failed"
        end
        if names_now != names_reference
            println("    the names DIFFER from those of its sources")
            push!(failures, "$what: the names are\n$names_now\nand those of its sources are\n$names_reference")
        end
    elseif code != 11
        push!(failures, "$what: the process of the changes failed, see $log")
    elseif any(in(carried), edits)
        push!(failures, "$what: the answer is the whole image, and a file of changes must carry this edit")
    end
    for edit in edits
        haskey(refused, edit) || continue
        code == 11 && !isempty(answer) && occursin(refused[edit], last(answer)) ||
            push!(failures, "$what: the answer must be the whole image, with a reason that holds \"$(refused[edit])\"; it is: " *
                            (isempty(answer) ? "no answer" : last(answer)))
    end
    foreach(f -> f(), reverse(undo))
    rm(CS.changes_folder(image); recursive = true, force = true)
end
if isempty(failures)
    println("=== CHANGES GATE: each executable gives the output of its sources")
else
    foreach(println, failures)
    println("=== CHANGES GATE FAILED")
    exit(1)
end
