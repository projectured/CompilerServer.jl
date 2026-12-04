# Check each named edit of `edits.jl` alone: the edit applies to a new copy of the
# project, the edited project passes `check_project.jl` in a process of its own, and
# the function that `gen_apply_edit!` answers gives the files of before again.
#
#   julia bench/check_edits.jl WORK_FOLDER [small|medium] [TASKS] [NAME...]
#
# WORK_FOLDER must not exist. TASKS is the count of projects that are checked at the
# same time (2 with no argument). With no NAME, each edit is checked.

include(joinpath(@__DIR__, "generate.jl"))
include(joinpath(@__DIR__, "edits.jl"))

function check_edit(work::String, base::String, number::Int, name::String)
    folder = joinpath(work, "edit-$number")
    cp(base, folder)
    files = gen_read_files(folder)
    undo = try
        gen_apply_edit!(folder, name)
    catch error
        return "FAILED  the edit does not apply: " * first(sprint(showerror, error), 300)
    end
    changed = count(path -> get(files, path, nothing) != get(gen_read_files(folder), path, nothing), union(keys(files), keys(gen_read_files(folder))))
    environment = copy(ENV)
    environment["JULIA_LOAD_PATH"] = string(folder, ":@stdlib")
    environment["JULIA_DEPOT_PATH"] = string(joinpath(work, "depot-$number"), ":")
    log = joinpath(work, "edit-$number.log")
    command = `$(Base.julia_cmd()) --startup-file=no --pkgimages=no $(joinpath(@__DIR__, "check_project.jl")) $folder`
    passed = success(pipeline(setenv(command, environment); stdout = log, stderr = log))
    undo()
    same = gen_read_files(folder) == files
    rm(joinpath(work, "depot-$number"); recursive = true, force = true)
    passed && same && rm(folder; recursive = true)
    # A method that a second definition overwrites, or a package that does not
    # precompile: Julia loads the package from its sources then, and the tests can
    # pass.
    text = read(log, String)
    clean = !occursin(r"WARNING: Method definition .* overwritten|Method overwriting is not permitted|Failed to precompile", text)
    passed = passed && clean
    summary = filter(line -> startswith(line, "checked "), readlines(log))
    clean || push!(summary, "a method is overwritten or a package does not precompile, see $log")
    return string(passed ? "ok      " : "FAILED  ", changed, " files changed; ", isempty(summary) ? "see $log" : join(summary, "; "),
                  same ? "" : "; the files of before did not come back")
end

function check_edits(arguments::Vector{String})
    work = abspath(arguments[1])
    size = length(arguments) >= 2 ? Symbol(arguments[2]) : :small
    tasks = length(arguments) >= 3 ? parse(Int, arguments[3]) : 2
    edits = gen_all_edits()
    names = length(arguments) >= 4 ? arguments[4:end] : [name for (name, _) in edits]
    ispath(work) && error("$work exists")
    base = joinpath(mkpath(work), "base")
    generate(base; seed = 1, size)
    results = asyncmap(number -> check_edit(work, base, number, names[number]), 1:length(names); ntasks = tasks)
    kinds = Dict(name => kind for (name, (kind, _)) in edits)
    for (name, result) in zip(names, results)
        println(rpad(name, 74), rpad(kinds[name], 36), result)
    end
    println(count(startswith("ok"), results), " of ", length(names), " edits pass")
    return all(startswith("ok"), results) ? 0 : 1
end

exit(check_edits(ARGS))
