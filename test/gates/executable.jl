# The gate of the one command for the executable (`src/executable.jl`): a
# chain of edits of the generated test project of `bench/`, and after each one
# a call of `CompilerServer.executable_build` in a process of its own. The
# command must take the expected way, and the executable must give the output
# of a session from the sources of now.
#
#   julia --project=<CompilerServer.jl> test/gates/executable.jl <work dir> [medium]
#
# The chain: the first build; no edit; an edit that a file of changes carries;
# a second one on top of it; the sources of the first build again; then edits
# that a file can not carry, each followed by an edit that it carries: a new
# global variable, another value of it, a new module, and a new function with
# a `using` of its name and a call in another package (four whole images, each
# from the image of before), an edit that the apply refuses (the
# sources load again), a base folder with no state (the process of the changes
# and the process from the image fail), a changed workload (an input of the
# build). An `export` and a `using` of a module are edits that a file carries.
# The docstrings of the project in a process with the image are compared too,
# and for each new image the digest of its program with that of a load of its
# sources (`oracle_lines`). The test project gets a constant that asks for the
# mode of the process: the trial of a process that writes an image must find no
# difference there. The gate takes the names of the packages, of the files and of
# the functions from the description of the project.
# It needs Linux and the Julia of this package.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const server = dirname(dirname(@__DIR__))
const bench = joinpath(server, "bench")
include(joinpath(bench, "edits.jl"))
const project_size = "medium" in ARGS ? "medium" : "small"
const description = gen_model_description(; seed = 1, size = Symbol(project_size))
const packages = gen_package_names(description)
const low, middle, application = gen_role_name(description, "low"), gen_role_name(description, "middle"), gen_application_name(description)
# A part package: it imports the middle package and does not use it.
const part = gen_role_name(description, "part")
const entry_code = gen_entry_code(description)
const julia = Base.julia_cmd().exec[1]
const tree, app = joinpath(work, "tree"), joinpath(work, "app")
const package = joinpath(tree, application)
const places = CS.executable_places(app)
const exe = joinpath(app, "bin", application)
first_lines(text) = join(first(split(text, '\n'), 2), '\n')
function environment(load_path, depot_name)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = join([joinpath(work, depot_name), DEPOT_PATH...], ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    return env
end
session(code) = read(setenv(`$julia --startup-file=no -e $code`, environment("$tree:@stdlib", "session-depot")), String)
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
# One call of the command, in a process of its own: the way and the reason.
const build_code = """
using CompilerServer
r = CompilerServer.executable_build(ARGS[1], ARGS[2]; workload = ARGS[3], statements = [ARGS[4]], check_reach = true,
                                    check_stored = true, check_record = true)
println("WAY ", r.way, '\\t', r.reason, '\\t', join((string(name, " ", round(value; digits = 2)) for (name, value) in r.steps), ", "),
        '\\t', r.from_image)
"""
# The digest of the program of a process with the image of the application, for the packages of the arguments: the
# lines of the methods and of the globals, then the counts.
const image_digest_code = """
let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(CS).uuid)"), "CompilerServer"))
    lines, info = CS.oracle_lines(CS.chain_modules(String.(ARGS)))
    foreach(println, lines)
    foreach(println, info)
end
"""
# The digest of a process that loads the sources of now of the application of the first argument.
const sources_digest_code = """
using CompilerServer
const CS = CompilerServer
tracked = CS.chain_tracked(ARGS[1])
files = String[abspath(file) for (file, _) in tracked]
roots = String[root for (_, root) in tracked]
CS.rc_load_tracked(files, CS.rc_root_paths(roots), files)
lines, _ = CS.oracle_lines(CS.chain_modules(String.(ARGS[2:end])))
foreach(println, lines)
"""
package_names() = sort(packages)
# A line of the digest with the words of the value of a global in a fixed order: a table by object identity prints
# its entries in the order of their addresses, which each process gives differently.
function digest_line(line)
    startswith(line, "global ") || return String(line)
    name, value = split(line, " = "; limit = 2)
    return string(name, " = ", join(sort!(split(value, r"[(), ]+"; keepempty = false)), ' '))
end
function image_digest()
    cmd = `$julia --startup-file=no --sysimage=$(places.image) -e $image_digest_code $(package_names())`
    lines = try
        readlines(pipeline(setenv(cmd, environment("$tree:@stdlib", "session-depot")); stderr = devnull))
    catch
        return String["the digest of the image failed"], String[]
    end
    return String[digest_line(line) for line in lines if !startswith(line, "info ") && !occursin(mode_constant, line)],
           filter(line -> startswith(line, "info "), lines)
end
sources_digest() = try
    String[digest_line(line) for line in
           readlines(pipeline(setenv(`$julia --startup-file=no -e $sources_digest_code $package $(package_names())`,
                                     environment("$tree:$server:@stdlib", "session-depot")); stderr = devnull))
           if !occursin(mode_constant, line)]
catch
    String["the digest of the sources failed"]
end
function build()
    cmd = `$julia --startup-file=no --project=$server -e $build_code $package $app $(joinpath(tree, "workload.jl")) $(joinpath(tree, "statements.jl"))`
    log = joinpath(work, "build.log")
    seconds = @elapsed code = open(log, "w") do io
        CS.executable_exit_code(run(pipeline(ignorestatus(setenv(cmd, environment("$server:@stdlib", "build-depot"))); stdout = io,
                                             stderr = io)))
    end
    lines = filter(line -> startswith(line, "WAY "), readlines(log))
    (code == 0 && !isempty(lines)) || return (way = "FAILED", reason = "see $log", steps = "", seconds = seconds, from_image = false)
    way, reason, steps, from_image = split(chopprefix(last(lines), "WAY "), '\t')
    return (way = String(way), reason = String(reason), steps = String(steps), seconds = seconds, from_image = from_image == "true")
end

# Write `rule(text)` into the file `file` of the worktree.
edit!(file, rule) = (path = joinpath(tree, file); text = read(path, String); new = rule(text);
                     new == text && error("the edit changes nothing in ", file); write(path, new); nothing)
# A leaf function of the low package, and its file: the edits of the gate go there.
const leaf_target = gen_target(description, "leaf")
const low_file = leaf_target.file
# A function of the low package that no line exports.
const unexported = gen_target(description, "deep_top").name
const leaf = (low_file, text -> replace(text, Regex("($(leaf_target.name)\\(x\\) = x \\* \\d+) \\+ (\\d+)") => m -> begin
    found = match(r"^(.*) \+ (\d+)$", m)
    string(found[1], " + ", parse(Int, found[2]) + 1)
end; count = 1))

failures = String[]
rm(work; recursive = true, force = true)
mkpath(work)
run(pipeline(`$julia --startup-file=no $(joinpath(bench, "generate.jl")) $tree 1 $project_size`; stdout = devnull))
# A constant that asks for the mode of the process through a function of the project, at the end of the last
# package: a trial compares a constant whose initializer names the program, and only what comes after an edit in the
# load order. The load of the sources for an image evaluates it in the output mode, and the results of an image come
# from a process outside that mode: the trial of a process from the image must find no difference there. A load for
# a digest runs outside the output mode, so a digest leaves the constant out.
const mode_constant = "gate_wrote_image"
edit!(gen_module_file(application),
      text -> replace(text, r"\nend\s*$" => "\ngate_asks_mode() = ccall(:jl_generating_output, Cint, ()) == 1\n" *
                                             "const $mode_constant = gate_asks_mode()\nend\n"))
first_tree = joinpath(work, "tree-first")
cp(tree, first_tree)

# One step of the chain: the edit, the build, and the checks. `probe` is code
# for a process with the image, and `answer` what it must print. `from_image`
# says which process must write a whole image: one that started from the image
# of before, or one that loaded the sources.
function step(what, expected, edit; reason = "", probe = "", answer = "", from_image = false)
    edit()
    r = build()
    println("--- ", what, ": ", r.way, r.way == "whole" ? (r.from_image ? " from the image of before" : " from the sources") : "", ", ",
            round(r.seconds; digits = 1), " s", isempty(r.reason) ? "" : string("; ", r.reason))
    isempty(r.steps) || println("    ", r.steps)
    r.way == expected || push!(failures, "$what: the way is $(r.way) ($(r.reason)), and it must be $expected")
    occursin(reason, r.reason) || push!(failures, "$what: the reason is `$(r.reason)`, and it must hold `$reason`")
    r.way == "FAILED" && return nothing
    r.from_image == from_image ||
        push!(failures, "$what: the image is " * (r.from_image ? "from the image of before" : "from the sources") * ", and it must not be")
    # The trial of each apply of the build compared each candidate: none that differs is one that a rule left out.
    # The process from the image of before applies the edit too.
    for apply_log in (joinpath(places.changes, "apply.log"), joinpath(places.next, "apply.log"))
        # The log of an earlier build stays in the folder of a process that this build did not start.
        isfile(apply_log) && (r.from_image || apply_log != joinpath(places.next, "apply.log")) || continue
        lines = readlines(apply_log)
        misses = filter(line -> occursin("REACH MISS", line), lines)
        isempty(misses) || push!(failures, "$what: the rule of the reach left out a candidate that differs:\n" * join(misses, '\n'))
        stored_misses = filter(line -> occursin("STORED MISS", line), lines)
        isempty(stored_misses) || push!(failures, "$what: a result of the image is not the result in the process of the apply:\n" *
                                                  join(stored_misses, '\n'))
        record_misses = filter(line -> occursin("RECORD MISS", line), lines)
        isempty(record_misses) || push!(failures, "$what: the record of the image spared a candidate that differs:\n" *
                                                  join(record_misses, '\n'))
        moded = filter(line -> startswith(line, "rc: change ") && occursin(mode_constant, line), lines)
        isempty(moded) || push!(failures, "$what: the apply evaluates the constant that asks for the mode of the process again, " *
                                          "and no edit changed it:\n" * join(moded, '\n'))
    end
    if r.from_image
        lines = CS.executable_lines(joinpath(places.next, "process.log"), "EP ")
        for line in lines
            println("    ", first(line, 600))
        end
        # The manifest of the store is that of the image of before, so the process takes the parts of the image by it.
        taken = isempty(lines) ? nothing : match(r" held \d+ \((\d+) by the manifest of the image\)", last(lines))
        taken !== nothing && parse(Int, taken[1]) > 0 ||
            push!(failures, "$what: the process from the image of before took no part by the manifest of its image")
    end
    # The program of each new image is the program of a load of its sources: the methods with their places and
    # their code, and the globals.
    if r.way in ("first", "whole")
        digest, info = image_digest()
        reference = sources_digest()
        differ = symdiff(digest, reference)
        if !isempty(differ)
            # What two loads of the same sources give differently is no difference of the image.
            noise = Set{String}(symdiff(reference, sources_digest()))
            filter!(line -> !(line in noise), differ)
        end
        isempty(differ) || push!(failures, "$what: the digest of the program of the image differs from that of its sources in " *
                                           "$(length(differ)) lines:\n" * join(first(sort!(differ), 12), '\n'))
        println("    the digest: ", length(digest), " lines, ", isempty(differ) ? "those of a load of its sources" : "DIFFERS", "; ",
                join((chopprefix(line, "info ") for line in info if startswith(line, "info shadowed") || startswith(line, "info dead")), "; "))
    end
    # Each first image has its results: the trial of the next edit takes them.
    r.way in ("first", "whole") && !isfile(joinpath(places.base, CS.CHANGES_RESULTS)) &&
        push!(failures, "$what: the base folder has no results of the image")
    r.way in ("first", "whole") && CS.rc_has_use_record() && !isfile(joinpath(places.base, CS.CHANGES_RECORD)) &&
        push!(failures, "$what: the base folder has no record of the forms of the image")
    reference = first_lines(session(entry_code))
    output = try
        first_lines(read(`$exe`, String))
    catch
        "the executable failed"
    end
    output == reference || push!(failures, "$what: the output is\n$output\nand that of its sources is\n$reference")
    docs = try
        read(pipeline(`$julia --startup-file=no --sysimage=$(places.image) -e $docs_code`; stderr = devnull), String)
    catch
        "the read of the docstrings failed"
    end
    docs_reference = session("using $application\n" * docs_code)
    docs == docs_reference || push!(failures, "$what: the docstrings are\n$docs\nand those of its sources are\n$docs_reference")
    if !isempty(probe)
        printed = try
            read(pipeline(`$julia --startup-file=no --sysimage=$(places.image) -e $probe`; stderr = devnull), String)
        catch
            "the probe failed"
        end
        printed == answer || push!(failures, "$what: the program prints `$printed` for `$probe`, and it must print `$answer`")
    end
    println("    the output ", output == reference ? "is that of its sources" : "DIFFERS", "; the docstrings ",
            docs == docs_reference ? "are those of its sources" : "DIFFER")
    return nothing
end

println("=== the chain of builds of the ", project_size, " project")
step("the first build", "first", () -> nothing; reason = "no first build")
if !isempty(failures)
    # Each later step would make the first build again.
    foreach(println, failures)
    println("=== EXECUTABLE GATE FAILED")
    exit(1)
end
step("no edit", "nothing", () -> nothing)
step("the body of a leaf function", "changes", () -> edit!(leaf...))
step("a new function on top of it", "changes", () -> edit!(low_file, text -> text * "\nadded_function(x) = 2x\n");
     probe = "print($application.$low.added_function(4))", answer = "8")
step("the sources of the first build again", "nothing", () -> (rm(tree; recursive = true); cp(first_tree, tree); nothing))
step("a new global variable", "whole",
     () -> edit!(low_file, text -> text * "\nadded_global = 41\nread_added_global() = added_global\nleaves_later() = 7\n");
     reason = "a change that a file of changes does not carry: C2",
     probe = "print($application.$low.read_added_global(), $application.$mode_constant)", answer = "41true", from_image = true)
step("the body of a leaf function, after the whole image", "changes", () -> edit!(leaf...);
     probe = "print($application.$low.read_added_global())", answer = "41")
step("another value of the global variable, on top of the file of changes", "whole",
     () -> edit!(low_file, text -> replace(text, "added_global = 41" => "added_global = 42"));
     probe = "print($application.$low.read_added_global())", answer = "42", from_image = true)
# The process from the image of before deletes the method of the function that leaves, so the new image holds a
# method that dispatch does not find. The file of changes of the next step must not delete it again.
const after_module = "print($application.$low.AddedModule.added_in_module(1), $application.$low.read_added_global(), " *
                     "isdefined($application.$low, :leaves_later))"
step("a new module and a function that leaves, on top of the whole image", "whole",
     () -> edit!(low_file, text -> replace(text, "leaves_later() = 7\n" => "") *
                                                "\nmodule AddedModule\nadded_in_module(x) = x + 1\nend\n");
     probe = after_module, answer = "242false", from_image = true)
step("the body of a leaf function, after three whole images", "changes", () -> edit!(leaf...); probe = after_module, answer = "242false")
# The evaluation of the new function gives a name that the `using` line and the method of the other package name, and
# both are in the queue of the apply already: the copy for the trial must find them there. It finds an item by its
# object id, so the ids of the process must hold in the copy.
step("a new function, a using of its name in another package and a call there, with another value of the global variable", "whole",
     () -> (edit!(low_file, text -> replace(text, "added_global = 42" => "added_global = 43") * "\ngate_added_two(x) = x + 2\n");
            edit!(gen_module_file(middle), text -> replace(text, "import $low\n" => "import $low\nusing $low: gate_added_two\n"; count = 1));
            edit!(gen_target(description, "leaf"; package = middle).file, text -> text * "\ngate_reads_two(x) = gate_added_two(x)\n"));
     probe = "print($application.$middle.gate_reads_two(1), $application.$low.read_added_global())", answer = "343", from_image = true)
step("the body of a leaf function, after four whole images", "changes", () -> edit!(leaf...);
     probe = "print($application.$middle.gate_reads_two(1), $application.$low.read_added_global())", answer = "343")
step("an export", "changes", () -> edit!(gen_module_file(low), text -> replace(text, r"\nend\s*$" => "\nexport $unexported\nend\n"));
     probe = "print(Base.isexported($application.$low, :$unexported))", answer = "true")
step("a using of a module, on top of the export", "changes",
     () -> edit!(gen_module_file(part), text -> replace(text, "import $middle\n" => "import $middle\nusing $middle\n"; count = 1));
     probe = "print(Base.isexported($application.$low, :$unexported), any(m -> m === $application.$middle, ccall(:jl_module_usings, Any, (Any,), $application.$part)))",
     answer = "truetrue")
step("the body of a leaf function, after the export and the using", "changes", () -> edit!(leaf...))
step("an edit that the apply refuses (the signature of a C entry)", "whole",
     () -> (c_entry = description["application"]["c_entry"];
            edit!(gen_module_file(application), text -> replace(text, "function $c_entry()::Cint\n    return Cint(length($application.report()))" =>
                                                                "function $c_entry(x::Cint)::Cint\n    return Cint(length($application.report())) + x")));
     reason = "the apply refused the edit")
step("the body of a leaf function, after the refused edit", "changes", () -> edit!(leaf...))
step("a base folder with no state", "whole", () -> (rm(joinpath(places.base, "base.toml")); edit!(leaf...));
     reason = "the process from the image of before wrote no image")
step("a changed workload", "first",
     () -> (path = joinpath(tree, "workload.jl"); write(path, read(path, String) * "# A comment of the gate.\n"); nothing);
     reason = "an input of the build changed: the workload")
step("the body of a leaf function, after the first build", "changes", () -> edit!(leaf...))
println("    the record of the builds:")
for line in readlines(joinpath(places.state, "builds.txt"))
    println("      ", join(first(split(line, '\t'), 4), "  "))
end
if isempty(failures)
    println("=== EXECUTABLE GATE: each build takes the expected way, and each executable gives the output of its sources")
else
    foreach(println, failures)
    println("=== EXECUTABLE GATE FAILED")
    exit(1)
end
