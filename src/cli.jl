# The command line of a store: `julia -m CompilerServer <verb> <app_dir>
# [options]`, the verbs `build`, `status`, `stop` and `watch`. It comes from
# the command line of the driver of the reactive compiler in the PackageCompiler
# fork, with no option that serves the image of the fork. The verb `run` is
# that of a project (`src/project.jl`): it has a store of its own form.
const CLI_USAGE = """
usage: julia -m CompilerServer <verb> <app_dir> [options]
  build <app_dir>     make the store when <app_dir> holds none, else rebuild
  status <app_dir>    print the store: the snapshots, the server, the builds
  stop <app_dir>      stop the compiler server of the store
  watch <app_dir>     build once, then rebuild on every change of a tracked
                      file until Ctrl-C, which stops the watch and the server
  run <store_dir> --project=<dir> [options of run] [-- <arguments of julia>]
                      build the image of the project for the sources of now,
                      then start Julia with that image and the arguments: the
                      process has each package of the project with no load
options of run:
  --project=<dir>     the project whose packages the image holds (needed)
  --workload=<file>   a script that a first build runs: the image holds the
                      code that it compiles
  --statements=<file> a file of precompile statements for a first build; it
                      can come more than once
  --no-build          start the process with the image of the last build
options:
  --found             make the store again now: a whole build
  --package=<dir>     the package to build (needed without a store)
  --tracked=<file>=<Module>,...   the tracked files, instead of the includes
                      of the package's root file
  --track-dependencies   track the sources of the path packages too
  --workload=<file>   the script that the whole build traces
  --executable=<name>=<main>   the launcher and its entry point (default:
                      the package's name and julia_main)
  --optimization=<n>, --debug-info=<n>, --cpu-target=<target>
                      the image: -O (default 3), -g (default 1), the processor
                      (default native)
"""

struct CliError <: Exception
    message::String
end

# The verb, the app directory and the options of a command line.
function parse_cli(args::Vector{String})
    isempty(args) && throw(CliError("no verb"))
    verb = args[1]
    verb in ("build", "status", "stop", "watch") || throw(CliError("unknown verb `$verb`"))
    length(args) >= 2 || throw(CliError("`$verb` needs the app directory"))
    app_dir = abspath(args[2])
    options = Dict{String, Any}("found" => false, "package" => nothing, "tracked" => nothing,
                                "track_dependencies" => false, "workload" => nothing,
                                "executable" => nothing, "optimization" => 3, "debug_info" => 1,
                                "cpu_target" => "native")
    value(argument, name) = argument[length(name) + 2:end]
    for argument in args[3:end]
        if argument == "--found"
            options["found"] = true
        elseif argument == "--track-dependencies"
            options["track_dependencies"] = true
        elseif startswith(argument, "--package=")
            options["package"] = abspath(value(argument, "--package"))
        elseif startswith(argument, "--tracked=")
            tracked = Pair{String, String}[]
            for entry in split(value(argument, "--tracked"), ',')
                parts = split(entry, '='; limit = 2)
                length(parts) == 2 || throw(CliError("--tracked takes <file>=<Module>,..."))
                push!(tracked, abspath(String(parts[1])) => String(parts[2]))
            end
            options["tracked"] = tracked
        elseif startswith(argument, "--workload=")
            options["workload"] = abspath(value(argument, "--workload"))
        elseif startswith(argument, "--executable=")
            parts = split(value(argument, "--executable"), '='; limit = 2)
            length(parts) == 2 || throw(CliError("--executable takes <name>=<main>"))
            options["executable"] = String(parts[1]) => String(parts[2])
        elseif startswith(argument, "--optimization=")
            n = tryparse(Int, value(argument, "--optimization"))
            n !== nothing && 0 <= n <= 3 || throw(CliError("--optimization takes 0 to 3"))
            options["optimization"] = n
        elseif startswith(argument, "--debug-info=")
            n = tryparse(Int, value(argument, "--debug-info"))
            n !== nothing && 0 <= n <= 2 || throw(CliError("--debug-info takes 0 to 2"))
            options["debug_info"] = n
        elseif startswith(argument, "--cpu-target=")
            options["cpu_target"] = value(argument, "--cpu-target")
        else
            throw(CliError("unknown option `$argument`"))
        end
    end
    return verb, app_dir, options
end

# The build of `build` and of `watch`: a whole build or a rebuild.
function cli_build(app_dir::String, options::Dict{String, Any})
    store = _reactive_store_dir(app_dir)
    rebuild = isfile(joinpath(store, REACTIVE_STORE_FILE))
    package_dir = options["package"]
    if package_dir === nothing
        rebuild || throw(CliError("$app_dir holds no store: a whole build needs --package=<dir>"))
        package_dir = String(TOML.parsefile(joinpath(store, REACTIVE_STORE_FILE))["config"]["package_dir"])
    end
    tracked = something(options["tracked"], Pair{String, String}[])
    if rebuild && !options["found"]
        return build(package_dir, app_dir; tracked, track_dependencies = options["track_dependencies"])
    end
    executable = options["executable"]
    if executable === nothing
        name = get(TOML.parsefile(joinpath(package_dir, "Project.toml")), "name", basename(package_dir))
        executable = String(name) => "julia_main"
    end
    return build(package_dir, app_dir; tracked, found = options["found"],
                 track_dependencies = options["track_dependencies"], workload = options["workload"],
                 executables = [executable], include_lazy_artifacts = true,
                 cpu_target = options["cpu_target"],
                 sysimage_build_args = `-O$(options["optimization"]) -g$(options["debug_info"])`)
end

# The store, the options and the arguments of Julia of the verb `run`, from
# the arguments after the verb.
function parse_cli_run(args::Vector{String})
    isempty(args) && throw(CliError("`run` needs the store directory"))
    store_dir = abspath(args[1])
    options = Dict{String, Any}("project" => nothing, "workload" => nothing, "statements" => String[], "build" => true)
    split_at = findfirst(==("--"), args)
    arguments = split_at === nothing ? String[] : args[split_at + 1:end]
    value(argument, name) = argument[length(name) + 2:end]
    for argument in args[2:something(split_at, length(args) + 1) - 1]
        if argument == "--no-build"
            options["build"] = false
        elseif startswith(argument, "--project=")
            options["project"] = abspath(value(argument, "--project"))
        elseif startswith(argument, "--workload=")
            options["workload"] = abspath(value(argument, "--workload"))
        elseif startswith(argument, "--statements=")
            push!(options["statements"], abspath(value(argument, "--statements")))
        else
            throw(CliError("unknown option `$argument` of `run`"))
        end
    end
    options["project"] === nothing && throw(CliError("`run` needs --project=<dir>"))
    return store_dir, options, arguments
end

# The verb `run`: the exit code of the Julia process.
function cli_run(args::Vector{String})::Cint
    store_dir, options, arguments = parse_cli_run(args)
    return project_run(options["project"], store_dir, arguments; build = options["build"], workload = options["workload"],
                       statements = options["statements"])
end

# The command line: the exit code.
function cli(args::Vector{String})::Cint
    if !isempty(args) && args[1] == "run"
        try
            return cli_run(args[2:end])
        catch error
            error isa CliError || rethrow()
            println(stderr, "CompilerServer: ", error.message)
            println(stderr)
            print(stderr, CLI_USAGE)
            return 2
        end
    end
    verb, app_dir, options = try
        parse_cli(args)
    catch error
        error isa CliError || rethrow()
        println(stderr, "CompilerServer: ", error.message)
        println(stderr)
        print(stderr, CLI_USAGE)
        return 2
    end
    try
        if verb == "status"
            return print_store_status(stdout, app_dir) ? 0 : 1
        elseif verb == "stop"
            stopped = stop_server(app_dir)
            println(stopped ? "the compiler server of $app_dir was stopped" : "no compiler server runs for $app_dir")
            return 0
        elseif verb == "build"
            cli_build(app_dir, options)
            return 0
        elseif verb == "watch"
            cli_build(app_dir, options)
            options["found"] = false
            watch_app(app_dir, () -> cli_build(app_dir, options))
            return 0
        end
    catch error
        error isa CliError || rethrow()
        println(stderr, "CompilerServer: ", error.message)
        return 2
    end
    return 0
end

function (@main)(args::Vector{String})::Cint
    return cli(args)
end
