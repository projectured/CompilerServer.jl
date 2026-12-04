# Check each commit of a history of the generated project: the files of the commit
# pass `check_project.jl` in a process of its own.
#
#   julia bench/check_history.jl WORK_FOLDER REPOSITORY [TASKS]
#
# WORK_FOLDER must not exist. TASKS is the count of commits that are checked at the
# same time (2 with no argument).

function check_commit(work::String, repository::String, number::Int, commit::String)
    folder = mkpath(joinpath(work, "commit-$number"))
    run(pipeline(Cmd(`git archive $commit`; dir = repository), Cmd(`tar -x -C $folder`)))
    environment = copy(ENV)
    environment["JULIA_LOAD_PATH"] = string(folder, ":@stdlib")
    environment["JULIA_DEPOT_PATH"] = string(joinpath(work, "depot-$number"), ":")
    log = joinpath(work, "commit-$number.log")
    command = `$(Base.julia_cmd()) --startup-file=no --pkgimages=no $(joinpath(@__DIR__, "check_project.jl")) $folder`
    passed = success(pipeline(setenv(command, environment); stdout = log, stderr = log))
    rm(joinpath(work, "depot-$number"); recursive = true, force = true)
    passed && rm(folder; recursive = true)
    # A method that a second definition overwrites, or a package that does not
    # precompile: Julia loads the package from its sources then, and the tests can
    # pass.
    text = read(log, String)
    clean = !occursin(r"WARNING: Method definition .* overwritten|Method overwriting is not permitted|Failed to precompile", text)
    passed = passed && clean
    summary = filter(line -> startswith(line, "checked "), readlines(log))
    clean || push!(summary, "a method is overwritten or a package does not precompile, see $log")
    return string(passed ? "ok      " : "FAILED  ", isempty(summary) ? "see $log" : join(summary, "; "))
end

function check_history(arguments::Vector{String})
    work, repository = abspath(arguments[1]), abspath(arguments[2])
    tasks = length(arguments) >= 3 ? parse(Int, arguments[3]) : 2
    ispath(work) && error("$work exists")
    mkpath(work)
    commits = split(read(Cmd(`git rev-list --reverse main`; dir = repository), String))
    subjects = split(read(Cmd(`git log --reverse --format=%s main`; dir = repository), String), '\n'; keepempty = false)
    results = asyncmap(number -> check_commit(work, repository, number - 1, String(commits[number])), 1:length(commits); ntasks = tasks)
    for (number, (subject, result)) in enumerate(zip(subjects, results))
        println(rpad(number - 1, 5), result, "   ", first(subject, 150))
    end
    println(count(startswith("ok"), results), " of ", length(commits), " commits pass")
    return all(startswith("ok"), results) ? 0 : 1
end

exit(check_history(ARGS))
