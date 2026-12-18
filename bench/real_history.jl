# The run of a real history of commits through the builds of the omnet IDE (R35; the plan
# `plan/pending/the-way-of-each-real-edit-is-measured.md`). A worktree of projectured-julia and a
# worktree of omnet-julia go through the commits of both repositories in the order of their time,
# and each step builds the IDE from the build state of the step before, as a worktree that
# follows `main` does. The build tool stays the one of the base commits: after the checkout of a
# commit, the files of the build tool come back from the base commit, so only the sources follow
# the history.
#
#   julia bench/real_history.jl WORK_FOLDER PROJECTURED OMNET PROJECTURED_BASE OMNET_BASE [options]
#
#   --count N               the count of projectured commits (50)
#   --app-manifest FILE     the manifest of the app folder of the IDE before step 0
#   --julia-worktree PATH   the command `julia-worktree` (the one on PATH)
#   --steps A:B             build only the steps A to B of the list, from the state after step A-1
#   --compiler-server PATH  the builds take CompilerServer.jl from the folder PATH (see below)
#   --list                  print the steps and build nothing
#
# The steps: the last N commits up to PROJECTURED_BASE that change a file under `source/` or
# `package/`, and each commit up to OMNET_BASE that changes such a file at or after the time of
# the first of them. The commits are those of the first-parent line, the states that a worktree
# that follows `main` sees: a merge is one step, with each change of its branch, compared with its
# first parent. Step 0 builds the state before them: projectured at the parent of its first
# commit, omnet at the parent of its first commit (or at OMNET_BASE when no omnet commit is a step).
# The parent of a commit is its first parent.
#
# Each build runs in the sandbox of `julia-worktree run OMNET --with PROJECTURED`, so the omnet
# worktree finds the projectured worktree as its sibling, and with no JULIA_LOAD_PATH, as a build
# of the owner. The omnet worktree must hold the ignored manifest of
# `environment/build-compiler-server`: it names the compiler server of the builds. With
# `--compiler-server PATH`, the project of that environment names CompilerServer.jl by the path
# PATH after each checkout, in place of its URL, so that its resolve needs no network; the
# manifest must then name the same path.
#
# The build tool keeps the manifest of its app folder from build to build. With no manifest, the
# resolve takes the newest versions of the outside packages, and the sandbox has no network to
# fetch them. `--app-manifest` gives the versions: the manifest of the app folder of a main
# checkout. Both series of a comparison take the same manifest.
#
# WORK_FOLDER is made new. It holds `rows.tsv` (one row for each step), `summary.tsv` (one row
# for each way), and the log of each build. The words of a row:
#   step        the number of the step; 0 for the state before the history
#   repository  projectured or omnet; start for the start state (step 0, or A-1 with --steps)
#   commit      the commit of the step
#   time        the committer date of the commit, in UTC
#   way         the way of the line of `builds.txt` (first, whole, changes, nothing), or
#               `failed` when the build wrote no line
#   seconds     the time of the line of `builds.txt`: the build command of CompilerServer.jl
#   wall        the wall time of `bin/build_omnet_ide`, with the start of its process, the
#               resolve of the environments, the bundle and the start check of the binary
#   peak        the largest resident size of one process of the build, in MiB (`/usr/bin/time`)
#   exit        the exit code of `bin/build_omnet_ide`
#   subject     the first line of the message of the commit
#   reason      the reason of the line of `builds.txt`

using Dates
using Printf

const SOURCE_PATHS = ["source", "package"]

# The files of the build tool of each repository. `ProjecturedPrecompile` is a package of the IDE,
# so it follows the commits.
const TOOL_PATHS = Dict(
    "projectured" => ["package/ProjecturedBuilder", "source/tool/builder", "tool/build-binary.jl",
                      "environment/build-compiler-server/Project.toml"],
    "omnet" => ["bin", "source/tool", "source/build", "package/OmnetBuilder",
                "environment/build-compiler-server/Project.toml"],
)

const ROW_WORDS = ["step", "repository", "commit", "time", "way", "seconds", "wall", "peak", "exit",
                   "subject", "reason"]

struct Step
    repository::String
    commit::String
    time::Int
    subject::String
end

read_git(folder, arguments...) = readchomp(`git -C $folder $arguments`)

function read_commits(folder, base, paths...; count = nothing)
    limit = count === nothing ? String[] : ["-n", string(count)]
    text = read_git(folder, "log", "--first-parent", limit..., "--format=%H%x09%ct%x09%s", base,
                    "--", paths...)
    steps = Step[]
    for line in split(text, '\n'; keepempty = false)
        commit, time, subject = split(line, '\t'; limit = 3)
        push!(steps, Step("", commit, parse(Int, time), subject))
    end
    return reverse(steps)
end

with_repository(steps, repository) = [Step(repository, s.commit, s.time, s.subject) for s in steps]

# The two lists keep their own order; between them the time of a commit decides.
function merge_steps(first_steps, second_steps)
    merged = Step[]
    i, j = 1, 1
    while i <= length(first_steps) || j <= length(second_steps)
        if j > length(second_steps) || (i <= length(first_steps) && first_steps[i].time <= second_steps[j].time)
            push!(merged, first_steps[i]); i += 1
        else
            push!(merged, second_steps[j]); j += 1
        end
    end
    return merged
end

function find_steps(projectured, omnet, projectured_base, omnet_base, count)
    projectured_steps = with_repository(read_commits(projectured, projectured_base, SOURCE_PATHS...; count), "projectured")
    isempty(projectured_steps) && error("no projectured commit changes a source up to $projectured_base")
    start_time = projectured_steps[1].time
    omnet_steps = filter(s -> s.time >= start_time,
                         with_repository(read_commits(omnet, omnet_base, SOURCE_PATHS...), "omnet"))
    projectured_start = read_git(projectured, "rev-parse", projectured_steps[1].commit * "^")
    omnet_start = isempty(omnet_steps) ? read_git(omnet, "rev-parse", omnet_base) :
                  read_git(omnet, "rev-parse", omnet_steps[1].commit * "^")
    return (projectured_start = projectured_start, omnet_start = omnet_start,
            steps = merge_steps(projectured_steps, omnet_steps))
end

has_path(folder, commit, path) = success(`git -C $folder cat-file -e $commit:$path`)

# The project of the build environment of the omnet worktree names CompilerServer.jl by `path`.
function use_compiler_server!(omnet, path)
    file = joinpath(omnet, "environment", "build-compiler-server", "Project.toml")
    lines = readlines(file)
    found = findall(line -> startswith(line, "CompilerServer = {"), lines)
    length(found) == 1 || error("the project $file names no source of CompilerServer")
    lines[only(found)] = string("CompilerServer = {path = \"", path, "\"}")
    write(file, join(lines, '\n') * '\n')
    return nothing
end

# The worktree holds the commit, and the files of the build tool of the base commit.
function checkout_step!(folder, repository, commit, base)
    run(`git -C $folder checkout -q -f --detach $commit`)
    for path in TOOL_PATHS[repository]
        if has_path(folder, base, path)
            run(`git -C $folder restore --source=$base --staged --worktree -- $path`)
        else
            run(`git -C $folder rm -r -q --ignore-unmatch -- $path`)
        end
    end
    return nothing
end

function read_record_lines(omnet)
    file = joinpath(omnet, "build", "omnet_ide.build", "builds.txt")
    return isfile(file) ? readlines(file) : String[]
end

function parse_record_line(line)
    words = split(line, '\t')
    fields = Dict{String, String}("way" => words[2])
    for word in words[3:end]
        name, value = split(word, '='; limit = 2)
        fields[name] = value
    end
    return fields
end

function run_build(work, number, projectured, omnet, julia_worktree)
    log = joinpath(work, @sprintf("step-%03d.log", number))
    usage = joinpath(work, @sprintf("step-%03d.time", number))
    before = length(read_record_lines(omnet))
    build = `env -u JULIA_LOAD_PATH bin/build_omnet_ide`
    command = Cmd(`/usr/bin/time -f "%M %e" -o $usage $julia_worktree run $omnet --with $projectured -- $build`;
                  dir = omnet)
    started = time()
    process = open(log, "w") do io
        run(pipeline(ignorestatus(command); stdout = io, stderr = io))
    end
    wall = time() - started
    lines = read_record_lines(omnet)
    fields = length(lines) > before ? parse_record_line(lines[end]) : Dict("way" => "failed")
    # GNU time writes a line about a status that is not zero before the line of the format.
    usage_words = isfile(usage) ? split(last(split(readchomp(usage), '\n'))) : String[]
    peak = isempty(usage_words) ? 0 : something(tryparse(Int, usage_words[1]), 0) ÷ 1024
    return (fields = fields, wall = wall, peak = peak, exit = process.exitcode)
end

clean_word(value) = replace(string(value), r"[\t\r\n]+" => " ")

function write_row(io, values)
    println(io, join(clean_word.(values), '\t'))
    flush(io)
end

function write_summary(work, rows)
    ways = unique(row["way"] for row in rows)
    open(joinpath(work, "summary.tsv"), "w") do io
        println(io, join(["way", "builds", "seconds", "least", "most", "wall"], '\t'))
        for way in ways
            chosen = [row for row in rows if row["way"] == way]
            seconds = [something(tryparse(Float64, row["seconds"]), 0.0) for row in chosen]
            wall = sum(row["wall"] for row in chosen)
            println(io, join([way, length(chosen), round(sum(seconds); digits = 1), round(minimum(seconds); digits = 1),
                              round(maximum(seconds); digits = 1), round(wall; digits = 1)], '\t'))
        end
    end
    print(read(joinpath(work, "summary.tsv"), String))
end

function main(arguments)
    positional = String[]
    count = 50
    julia_worktree = Sys.which("julia-worktree")
    list_only = false
    app_manifest = nothing
    selected = nothing
    compiler_server = nothing
    i = 1
    while i <= length(arguments)
        argument = arguments[i]
        if argument == "--count"
            count = parse(Int, arguments[i + 1]); i += 2
        elseif argument == "--julia-worktree"
            julia_worktree = arguments[i + 1]; i += 2
        elseif argument == "--app-manifest"
            app_manifest = abspath(arguments[i + 1]); i += 2
        elseif argument == "--compiler-server"
            compiler_server = abspath(arguments[i + 1]); i += 2
        elseif argument == "--steps"
            bounds = parse.(Int, split(arguments[i + 1], ':'))
            selected = bounds[1]:bounds[2]; i += 2
        elseif argument == "--list"
            list_only = true; i += 1
        else
            push!(positional, argument); i += 1
        end
    end
    length(positional) == 5 || error("usage: real_history.jl WORK_FOLDER PROJECTURED OMNET PROJECTURED_BASE OMNET_BASE [options]")
    work, projectured, omnet, projectured_base, omnet_base = positional
    projectured, omnet = abspath(projectured), abspath(omnet)
    history = find_steps(projectured, omnet, projectured_base, omnet_base, count)
    println("step 0: projectured ", history.projectured_start[1:9], ", omnet ", history.omnet_start[1:9])
    for (number, step) in enumerate(history.steps)
        println("step ", number, ": ", step.repository, " ", step.commit[1:9], " ",
                Dates.format(unix2datetime(step.time), "yyyy-mm-dd HH:MM"), " ", first(step.subject, 80))
    end
    list_only && return

    # The steps to build, and the start state: with --steps, each repository at its commit of the
    # last step before them, or at its start. A row keeps the number of its step in the list.
    selected === nothing && (selected = 1:length(history.steps))
    projectured_start, omnet_start = history.projectured_start, history.omnet_start
    for step in history.steps[1:first(selected) - 1]
        step.repository == "projectured" ? (projectured_start = step.commit) : (omnet_start = step.commit)
    end
    first(selected) > 1 && println("the start state: projectured ", projectured_start[1:9], ", omnet ", omnet_start[1:9])
    julia_worktree === nothing && error("no julia-worktree on PATH: name it with --julia-worktree")
    isfile(joinpath(omnet, "environment", "build-compiler-server", "Manifest.toml")) ||
        error("the omnet worktree has no manifest of environment/build-compiler-server")
    ispath(work) && error("the work folder exists: $work")
    mkpath(work)
    if app_manifest !== nothing
        app = joinpath(omnet, "build", "app", "omnet_ide")
        mkpath(app)
        cp(app_manifest, joinpath(app, "Manifest.toml"); force = true)
        cp(app_manifest, joinpath(work, "app-manifest.toml"))
    end
    rows = Dict{String, Any}[]
    open(joinpath(work, "rows.tsv"), "w") do io
        write_row(io, ROW_WORDS)
        starts = [Step("start", projectured_start, 0, "the state before the history")]
        for (number, step) in zip(vcat(first(selected) - 1, collect(selected)), vcat(starts, history.steps[selected]))
            if step.repository == "start"
                checkout_step!(projectured, "projectured", projectured_start, projectured_base)
                checkout_step!(omnet, "omnet", omnet_start, omnet_base)
                compiler_server === nothing || use_compiler_server!(omnet, compiler_server)
            elseif step.repository == "projectured"
                checkout_step!(projectured, "projectured", step.commit, projectured_base)
            else
                checkout_step!(omnet, "omnet", step.commit, omnet_base)
                compiler_server === nothing || use_compiler_server!(omnet, compiler_server)
            end
            result = run_build(work, number, projectured, omnet, julia_worktree)
            fields = result.fields
            time_text = step.time == 0 ? "" : Dates.format(unix2datetime(step.time), "yyyy-mm-dd HH:MM:SS")
            row = Dict{String, Any}("step" => number, "repository" => step.repository, "commit" => step.commit[1:9],
                                    "time" => time_text, "way" => fields["way"], "seconds" => get(fields, "seconds", ""),
                                    "wall" => round(result.wall; digits = 1), "peak" => result.peak, "exit" => result.exit,
                                    "subject" => step.subject, "reason" => get(fields, "reason", ""))
            push!(rows, row)
            write_row(io, [row[word] for word in ROW_WORDS])
            @printf("%s step %d of %d, %s %s: %s, %s s; wall %.1f s, peak %d MiB, exit %d\n",
                    Dates.format(now(), "HH:MM:SS"), number, length(history.steps), step.repository,
                    step.commit[1:9], fields["way"], get(fields, "seconds", "-"), result.wall, result.peak, result.exit)
        end
    end
    write_summary(work, rows)
    return nothing
end

main(ARGS)
