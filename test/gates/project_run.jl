# The gate of a process that starts with the image of a project
# (`src/project.jl`): a chain of edits of the generated test project of
# `bench/`, and after each one a call of the command line `run` in a process
# of its own. The Julia process that the command starts must print what a
# session from the sources of now prints, and the build must take the expected
# way.
#
#   julia --project=<CompilerServer.jl> test/gates/project_run.jl <work dir>
#
# The project is an environment whose manifest names the packages of the test
# project by relative paths. The gate takes the names of the packages, of the
# files and of the functions from the description of the project. The chain: the first build; no edit; an
# edit that a file of changes carries; a second one on top of it; an edit that
# needs the whole image; an edit after it, whose file removes the files of the
# image before; and a process with no build, which has the sources of the last
# build. Then processes that start while builds put new files of changes: each
# one has the state of a build, and none fails. Then two commands at the same
# time, for one build at a time. A package that is not in the image loads two
# times, before the edits and after them: the process names it, and a value
# that the load of the package computes is that of the sources of now.
# It needs Linux and the Julia of this package.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const server = dirname(dirname(@__DIR__))
const bench = joinpath(server, "bench")
const julia = Base.julia_cmd().exec[1]
const tree, store = joinpath(work, "tree"), joinpath(work, "store")
const project = joinpath(tree, "environment")
const outside = joinpath(work, "outside")
const places = CS.executable_places(CS.project_places(store).app)
include(joinpath(bench, "description.jl"))

function environment(load_path, depot_name)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = join([joinpath(work, depot_name), DEPOT_PATH...], ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    return env
end
# A session from the sources of now: the packages load from their folders.
session(code; more = "") =
    read(setenv(`$julia --startup-file=no -e $code`, environment("$tree:$more@stdlib", "session-depot")), String)
# The output, the report and the exit code of a command.
function outcome(cmd::Cmd)
    out, err = IOBuffer(), IOBuffer()
    process = run(pipeline(ignorestatus(cmd); stdout = out, stderr = err))
    return (output = String(take!(out)), report = String(take!(err)), code = CS.executable_exit_code(process))
end
# The command line `run`, in a process of its own: a Julia process with the image of the project that evaluates `code`.
function command(code; build = true, more = "")
    cmd = `$julia --startup-file=no --project=$server -m CompilerServer run $store --project=$project
           --workload=$(joinpath(tree, "workload.jl")) --statements=$(joinpath(tree, "statements.jl"))
           $(build ? String[] : ["--no-build"]) -- --startup-file=no -e $code`
    return setenv(cmd, environment("@:$more$server:@stdlib", "build-depot"))
end
# A Julia process with the image of the last build, with no build.
direct(code) = setenv(CS.project_command(project, store, ["--startup-file=no", "-e", code]), environment("@:@stdlib", "build-depot"))
# The way of the build that a report of the command names.
const ways = Dict("the first build" => "first", "a file of changes" => "changes", "nothing changed" => "nothing",
                  "the whole image, from the image of before" => "whole from the image",
                  "the whole image, from the sources" => "whole from the sources")
function way_of(report)
    found = match(Regex("CompilerServer: the executable in [^\\n]*?: (" * join(keys(ways), '|') * "), "), report)
    return found === nothing ? "no build" : ways[found[1]]
end

edit!(file, rule) = (path = joinpath(tree, file); text = read(path, String); new = rule(text);
                     new == text && error("the edit changes nothing in ", file); write(path, new); nothing)
first_lines(text) = join(first(split(text, '\n'), 2), '\n')

failures = String[]
rm(work; recursive = true, force = true)
mkpath(work)
run(pipeline(`$julia --startup-file=no $(joinpath(bench, "generate.jl")) $tree 1 small`; stdout = devnull))
const description = gen_read_description(tree)
const packages = gen_package_names(description)
const low = gen_role_name(description, "low")
const application = gen_application_name(description)
# A leaf function of the low package, and its file: the edits of the gate go there.
const leaf_target = gen_target(description, "leaf")
const leaf = (leaf_target.file, text -> replace(text, Regex("($(leaf_target.name)\\(x\\) = x \\* \\d+) \\+ (\\d+)") => m -> begin
    found = match(r"^(.*) \+ (\d+)$", m)
    string(found[1], " + ", parse(Int, found[2]) + 1)
end; count = 1))
# The program of a step: a value of the lowest package, and the report of the application, whose first lines hold
# no time.
const program = "using $application, $low; print($low.$(leaf_target.name)(3), ' '); $(gen_entry_code(description))"
const leaf_value = "using $low; print($low.$(leaf_target.name)(3))"
# The environment of the project: the packages, by paths relative to its manifest.
let uuid = Dict(name => CS.TOML.parsefile(joinpath(tree, name, "Project.toml"))["uuid"] for name in packages)
    mkpath(project)
    write(joinpath(project, "Project.toml"), "[deps]\n" * join(("$name = \"$(uuid[name])\"\n" for name in packages)))
    text = "manifest_format = \"2.0\"\n"
    for name in packages
        text *= "\n[[deps.$name]]\npath = \"../$name\"\nuuid = \"$(uuid[name])\"\nversion = \"0.1.0\"\n"
        deps = gen_deps_of(description, name)
        isempty(deps) || (text *= "deps = [" * join(("\"$dep\"" for dep in deps), ", ") * "]\n")
    end
    write(joinpath(project, "Manifest.toml"), text)
end

# One step of the chain: the edit, the command with its build, and the checks. `probe` is more code for the
# process, and `answer` what it must print.
function step(what, expected, edit; probe = "", answer = "")
    edit()
    seconds = @elapsed r = outcome(command(program))
    way = way_of(r.report)
    println("--- ", what, ": ", way, ", ", round(seconds; digits = 1), " s, exit code ", r.code)
    way == expected || push!(failures, "$what: the way is $way, and it must be $expected:\n" * last(r.report, 600))
    r.code == 0 || push!(failures, "$what: the process ended with the exit code $(r.code):\n" * last(r.report, 600))
    reference = first_lines(session(program))
    output = first_lines(r.output)
    output == reference || push!(failures, "$what: the process prints\n$output\nand a session of its sources prints\n$reference")
    if !isempty(probe)
        printed = outcome(direct(probe))
        printed.output == answer ||
            push!(failures, "$what: the process prints `$(printed.output)` for `$probe`, and it must print `$answer`:\n" *
                            last(printed.report, 400))
    end
    println("    the output ", output == reference ? "is that of its sources" : "DIFFERS")
    return nothing
end
# A package that is not in the image, which uses a package of the image. The load of the package computes `AT_LOAD`,
# so a package file from before an edit would give the value of before.
let package = joinpath(outside, "GenOutside")
    mkpath(joinpath(package, "src"))
    uuid = CS.TOML.parsefile(joinpath(tree, low, "Project.toml"))["uuid"]
    leaf_call = "$low.$(leaf_target.name)(3)"
    write(joinpath(package, "Project.toml"),
          "name = \"GenOutside\"\nuuid = \"5d0c8f2a-3b1e-4c7d-9a6f-0e2b4d6c8a10\"\nversion = \"0.1.0\"\n\n[deps]\n$low = \"$uuid\"\n")
    write(joinpath(package, "src", "GenOutside.jl"),
          "module GenOutside\nimport $low\nconst AT_LOAD = $leaf_call\ntwice() = 2 * $leaf_call\nend\n")
end
# A process that loads that package: it must print what a session of the sources of now prints, and it must name the
# package.
function outside_step(what)
    code = "using GenOutside; print(GenOutside.AT_LOAD, ' ', GenOutside.twice())"
    reference = session(code; more = "$outside:")
    seconds = @elapsed r = outcome(command(code; more = "$outside:"))
    named = occursin("the package GenOutside is not in the image of this process", r.report)
    println("--- ", what, ": exit code ", r.code, ", prints ", r.output, ", ", round(seconds; digits = 1), " s; the sources give ",
            reference, "; ", named ? "the process names it" : "the process does NOT name it")
    (r.code == 0 && r.output == reference) ||
        push!(failures, "$what: exit code $(r.code), prints `$(first(r.output, 80))`, and the sources give `$reference`:\n" *
                        last(r.report, 800))
    named || push!(failures, "$what: the process does not name it:\n" * last(r.report, 800))
    return nothing
end
function stop_if_failed()
    isempty(failures) && return nothing
    foreach(println, failures)
    println("=== PROJECT RUN GATE FAILED")
    exit(1)
end

println("=== the chain of builds of the project, with a process in place of the executable")
step("the first build", "first", () -> nothing)
# Each later step would make the first build again.
stop_if_failed()
const application_folder = CS.project_places(store).package
tracked = sort!(String[name for (name, entries) in CS.TOML.parsefile(joinpath(application_folder, "Manifest.toml"))["deps"]
                       if haskey(only(entries), "path")])
tracked == sort(packages) || push!(failures, "the application names the path packages $tracked, and it must name $packages")
step("no edit", "nothing", () -> nothing)
outside_step("a package that is not in the image, before the edits")
step("the body of a leaf function", "changes", () -> edit!(leaf...))
step("a new function on top of it", "changes", () -> edit!(leaf_target.file, text -> text * "\nadded_function(x) = 2x\n");
     probe = "using $low; print($low.added_function(4))", answer = "8")
const identity_before = CS.changes_base_identity(places.base)
step("a new global variable", "whole from the image",
     () -> edit!(leaf_target.file, text -> text * "\nadded_global = 41\nread_added_global() = added_global\n");
     probe = "using $low; print($low.read_added_global(), $low.added_function(4))", answer = "418")
const identity = CS.changes_base_identity(places.base)
identity != identity_before && !isempty(identity) || push!(failures, "the whole image has the identity of the image before it")
# The file of the image before stays until the first file of the new image: a program that started with the image of
# before reads it.
CS.changes_current(places.image, identity_before) === nothing &&
    push!(failures, "the whole image: the file of changes of the image before is gone before a new file took its place")
CS.changes_current(places.image, identity) === nothing || push!(failures, "the whole image has a file of changes")
step("the body of a leaf function, after the whole image", "changes", () -> edit!(leaf...);
     probe = "using $low; print($low.read_added_global())", answer = "41")
let entries = sort!(readdir(CS.changes_folder(places.image)))
    entries == [identity, identity * ".1"] ||
        push!(failures, "after the first file of the new image, the folder of the files holds $entries")
end

# A process with no build has the sources of the last build.
let before = session(leaf_value)
    edit!(leaf...)
    r = outcome(command(leaf_value; build = false))
    println("--- a process with no build, after an edit: prints ", r.output, "; the sources of the last build give ", before,
            ", those of now ", session(leaf_value))
    way_of(r.report) == "no build" || push!(failures, "a process with no build: the command made a build")
    r.output == before || push!(failures, "a process with no build prints `$(r.output)`, and the last build gives `$before`")
end
step("the build of that edit", "changes", () -> nothing)

# Processes that start while builds put new files of changes: each one has the state of a build.
let allowed = String[session(leaf_value)], results = [], done = Ref(false)
    starter = @async begin
        tasks = Task[]
        while !done[]
            push!(tasks, @async outcome(direct(leaf_value)))
            sleep(0.25)
        end
        foreach(task -> push!(results, fetch(task)), tasks)
    end
    builds = String[]
    for _ in 1:3
        edit!(leaf...)
        r = outcome(command(leaf_value))
        push!(builds, way_of(r.report))
        push!(allowed, session(leaf_value))
        r.output == last(allowed) || push!(failures, "a build while processes start: the process prints `$(r.output)`")
    end
    done[] = true
    wait(starter)
    wrong = [r for r in results if r.code != 0 || !(r.output in allowed)]
    println("--- ", length(results), " processes started while 3 builds ran (", join(builds, ", "), "): ", length(wrong),
            " with a wrong state; the states: ", join(sort!(unique!(String[r.output for r in results])), ", "))
    all(==("changes"), builds) || push!(failures, "the builds while processes start took the ways $builds")
    length(results) >= 3 || push!(failures, "only $(length(results)) processes started while the builds ran")
    for r in first(wrong, 3)
        push!(failures, "a process that started while a build ran: exit code $(r.code), prints `$(first(r.output, 80))`, " *
                        "and the builds give $allowed:\n" * last(r.report, 400))
    end
end

# Two commands at the same time: one build at a time, and each process has the sources of now.
let
    edit!(leaf...)
    reference = session(leaf_value)
    both = [@async(outcome(command(leaf_value))) for _ in 1:2]
    results = fetch.(both)
    println("--- two commands at the same time: ", join((string(way_of(r.report), ", exit code ", r.code) for r in results), "; "))
    for r in results
        (r.code == 0 && r.output == reference) ||
            push!(failures, "two commands at the same time: exit code $(r.code), prints `$(first(r.output, 80))`, and the " *
                            "sources give `$reference`:\n" * last(r.report, 600))
    end
end

outside_step("a package that is not in the image, after the edits")

println("    the record of the builds:")
for line in readlines(joinpath(places.state, "builds.txt"))
    println("      ", join(first(split(line, '\t'), 4), "  "))
end
if isempty(failures)
    println("=== PROJECT RUN GATE: each build takes the expected way, and each process has the sources of its build")
else
    foreach(println, failures)
    println("=== PROJECT RUN GATE FAILED")
    exit(1)
end
