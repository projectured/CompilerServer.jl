# One command for the executable of an application: `executable_build`. It
# joins the builders of this package behind one front, and it refuses no edit:
# when a fast way can not carry an edit, the command takes the next way by
# itself, and it says which way it took.
#
#   the first build    the app folder of the application with no image
#                      (`executable_app_folder!`), and then the first image: a
#                      loaded process loads the tracked packages from a copy of
#                      their sources, infers the program one time, takes or
#                      makes the part of each function, and writes the image
#                      (`src/image.jl`). The image holds the program and this
#                      package.
#   a file of changes  a process from the first image applies the sources of
#                      now, and it writes a small file beside the image
#                      (`src/changes.jl`).
#   nothing            the sources are those of the first image: the file of a
#                      build before goes.
#   the whole image    when the process of the changes answers that a file can
#                      not carry the edit, or when it fails. A process from the
#                      image of before applies the sources of now, and
#                      writes the image (`executable_next_image!`). When
#                      the apply refuses the edit, or when that process fails,
#                      the first image is made again from the sources of now.
#
# After a change of an input of the build (the manifest of the application, its
# preferences files, a project file of a tracked package, the workload, an
# option, Julia, this package), the command makes the first build again.
#
# The folder `<app_dir>.build` holds the state of the builds of an application:
# the store of the parts, the base folder of the image, the work folders, the
# prints of the inputs, the record of the builds (`builds.txt`, one line for
# each build with its way and its reason), and the details of the builds since
# the last first build (`build.log`).
#
# While a build works, the console shows its stages and one line that changes
# each second (`src/progress.jl`). What the console does not show goes to the
# details file: the lists of the bundle, and the log file of each process.

const EXECUTABLE_INPUTS_FILE = "inputs.toml"
const EXECUTABLE_DETAILS_FILE = "build.log"

# The folders and the files of the builds of the application in `app_dir`.
function executable_places(app_dir::AbstractString)
    app = String(abspath(app_dir))
    state = app * ".build"
    base = joinpath(state, "base")
    return (app = app, state = state, store = joinpath(state, "store"), base = base, out = joinpath(state, "image"),
            next = joinpath(state, "next-image"), changes = joinpath(state, "changes"), image = _reactive_sysimage(app),
            link = joinpath(base, "sys." * Libdl.dlext), inputs = joinpath(state, EXECUTABLE_INPUTS_FILE))
end

executable_file_print(file) = isfile(file) ? rc_text_print(read(file, String)) : "absent"

# The count of the processor threads that this process can use: the image
# writers of a build emit code with that many threads. It follows the
# processors that the process is bound to, which can be fewer than those of
# the machine.
executable_threads() = max(1, Int(ccall(:jl_effective_threads, Cint, ())))

# The prints of the inputs of a build that the process of the changes does not
# check, by a name for the report. The first image holds the code of this
# package, so the sources of this package are an input too.
function executable_inputs(package_dir::String, workload, statements::Vector{String}, options::String)
    inputs = Dict{String, String}()
    project = Base.env_project_file(package_dir)
    manifest = project isa String ? Base.project_file_manifest_path(project) : nothing
    inputs["the manifest of the application"] = manifest === nothing ? "absent" : executable_file_print(manifest)
    # A package of the first image reads its preferences when it loads, and
    # the app folder gets a copy of them. No later build reads them again.
    if project isa String
        for name in Base.preferences_names
            inputs[string("the preferences file ", name)] = executable_file_print(joinpath(dirname(project), name))
        end
    end
    workload === nothing || (inputs[string("the workload ", workload)] = executable_file_print(workload))
    for file in statements
        inputs[string("the statements ", file)] = executable_file_print(file)
    end
    inputs["the options of the build"] = options
    inputs["Julia"] = string(VERSION, " ", Base.GIT_VERSION_INFO.commit)
    source = @__DIR__
    inputs["CompilerServer.jl"] = rc_text_print(join((read(joinpath(source, file), String)
                                                      for file in sort!(readdir(source)) if endswith(file, ".jl")), '\0'))
    return inputs
end

# The environment of a child process of a build with the options `options`:
# the project of the application first, then this package, then the standard
# libraries. The process writes its marks into the memory log of the build,
# and it reports its stages to the build (`progress_report`).
function executable_environment(options)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(["@", dirname(@__DIR__), "@stdlib"], ':')
    env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["JULIA_IMAGE_THREADS"] = string(options.threads)
    env[PROGRESS_VARIABLE] = "1"
    isempty(options.memory_log) || (env[MEMORY_LOG_VARIABLE] = options.memory_log)
    delete!(env, "JULIA_PROJECT")
    return env
end

# Run `cmd` with its output in the file `log`, and answer its exit code. With
# `progress`, the progress of a build, the build takes the reports that the
# process writes into its log while it runs (`progress_watch`).
function executable_run(cmd::Cmd, log::String, progress = nothing)
    return open(log, "w") do io
        progress_watch(progress, log) do
            executable_exit_code(run(pipeline(ignorestatus(cmd); stdout = io, stderr = io)))
        end
    end
end

# The exit code of a process that ended. A process that a signal ended has the
# exit code 0 in Julia: it answers 128 and the number of the signal, as a shell
# does, so that no caller takes it for a process that did its work.
executable_exit_code(process::Base.Process) = process.termsignal == 0 ? process.exitcode : 128 + process.termsignal

# Link the archive of an image into the shared library `linked`, with the
# command and the linker of Julia for a system image (`Base.Linking`), as the
# build of Julia links its own image. The linker maps each object of the
# archive from its file, and it refuses an image that names a function that no
# object defines. Its output goes to the file `log`. Answer the empty string,
# or the reason why the link wrote no library.
function executable_link_image(archive::String, linked::String, log::String)
    mkpath(dirname(linked))
    code = executable_run(Base.Linking.link_image_cmd(archive, linked; is_sysimage = true), log)
    return code == 0 && isfile(linked) ? "" : string("the link of the image failed with the exit code ", code, ", see ", log)
end

# The lines of the file `log` that start with `prefix`, without it.
executable_lines(log::String, prefix::String) =
    isfile(log) ? String[String(chopprefix(line, prefix)) for line in eachline(log) if startswith(line, prefix)] : String[]

# Why a process that writes an image wrote none: the last reason that it said
# (a line `EN ` of its log `log`), or its exit code.
function executable_writer_failure(log::String, exit_code::Int)
    said = executable_lines(log, "EN ")
    return isempty(said) ? string("exit code ", exit_code, ", see ", log) : last(said)
end

# Print to `io` the count of the statements that compiled no code in the
# process with the log `log`: its line `ES ` holds the count of the statements
# and the count of those (`executable_cover`).
function executable_report_statements(io::IO, log::String)
    for line in executable_lines(log, "ES ")
        counts = split(line, '\t')
        length(counts) == 2 || continue
        statements, failed = parse(Int, counts[1]), parse(Int, counts[2])
        failed > 0 && println(io, "CompilerServer: ", failed, " of the ", statements,
                              " statements of the statements files compiled no code")
    end
    return nothing
end

# Show the line of `executable_report_statements` for the log `log` on the
# console of the build.
function executable_show_statements!(progress::BuildProgress, log::String)
    text = chomp(sprint(executable_report_statements, log))
    isempty(text) || progress_message!(progress, text)
    return nothing
end

"""
    executable_build(package_dir, app_dir; workload = nothing, statements = String[], executables = nothing,
                     sysimage_build_args = ``, cpu_target = "native", include_lazy_artifacts = false,
                     threads = executable_threads(),
                     first = false, whole = false, check_reach = false, check_stored = false,
                     check_record = false, memory_log = nothing,
                     io = stdout) -> NamedTuple

Make the executable of the application of `package_dir` in `app_dir` for the
sources of now, in the fastest way that can carry what changed since the build
before. The command refuses no edit. Answer the way that it took (`way`), the
reason of a slower way (`reason`), the time (`seconds`) and the times of its
steps (`steps`):

- `:first`: the first build. No first image is there, or an input of the build
  changed, or `first = true`.
- `:changes`: a file of changes beside the first image.
- `:nothing`: the sources are those of the first image.
- `:whole`: the whole image of the sources of now. A file of changes can not
  carry the edit, or its process failed, or `whole = true`. `from_image` says
  how: a process that started from the image of before wrote it (`true`), or
  the sources were loaded again (`false`: the apply refuses the edit, or the
  process from the image failed).

`workload` is a script that runs the application, and `statements` are files
of `precompile` statements: the image holds the code that they compile.
`executables` are `name => entry` pairs, the name of the package and
`julia_main` when not given; with an empty list the command makes no
executable, and the caller links its own launcher. With
`include_lazy_artifacts`, the app folder also gets the lazy artifacts of the
packages. `threads` is the count of the threads with which
an image writer emits code; the memory of a writer grows with it. With
`check_reach`, the trial of an apply compares each candidate
(`RC_REACH_CHECK`). With `check_stored`, it computes each result that it takes
from the results of the image, and it reports each one that differs
(`RC_STORED_CHECK`). With `check_record`, it evaluates each candidate that the
record of the image spares, and it reports each one that differs
(`RC_RECORD_CHECK`). With a file `memory_log`, each process of the build writes
the memory that it holds at each of its steps into that file (`memory_mark`);
without it, a build writes the log that the environment of the command names,
or none.
"""
function executable_build(package_dir::AbstractString, app_dir::AbstractString;
                          workload::Union{Nothing, AbstractString} = nothing, statements::Vector{String} = String[],
                          executables::Union{Nothing, Vector{Pair{String, String}}} = nothing,
                          sysimage_build_args::Cmd = ``, cpu_target::String = "native", include_lazy_artifacts::Bool = false,
                          threads::Int = executable_threads(),
                          first::Bool = false, whole::Bool = false, check_reach::Bool = false, check_stored::Bool = false,
                          check_record::Bool = false, memory_log::Union{Nothing, AbstractString} = nothing, io::IO = stdout)
    package_dir = String(abspath(package_dir))
    places = executable_places(app_dir)
    name = String(TOML.parsefile(joinpath(package_dir, "Project.toml"))["name"])
    executables === nothing && (executables = [name => "julia_main"])
    workload === nothing || (workload = String(abspath(workload)))
    statements = String[abspath(file) for file in statements]
    options = (name = name, workload = workload, statements = statements, executables = executables,
               sysimage_build_args = sysimage_build_args, cpu_target = cpu_target,
               include_lazy_artifacts = include_lazy_artifacts, threads = threads, check_reach = check_reach,
               check_stored = check_stored, check_record = check_record,
               memory_log = memory_log === nothing ? memory_log_file() : String(abspath(memory_log)), io = io,
               progress = BuildProgress(io))
    progress = options.progress
    inputs = executable_inputs(package_dir, workload, statements,
                               string(executables, " ", sysimage_build_args.exec, " ", cpu_target,
                                      include_lazy_artifacts ? " with the lazy artifacts" : ""))
    started = time()
    steps = Pair{String, Float64}[]
    way, reason = :changes, ""
    recorded = isfile(places.inputs) ? TOML.parsefile(places.inputs) : nothing
    if first
        way, reason = :first, "asked"
    elseif recorded === nothing || !isfile(places.image)
        way, reason = :first, "no first build"
    else
        changed = sort!(String[key for key in union(keys(inputs), keys(recorded)) if get(inputs, key, "") != get(recorded, key, "")])
        if !isempty(changed)
            way, reason = :first, string("an input of the build changed: ", join(changed, ", "))
        elseif whole
            way, reason = :whole, "asked"
        end
    end
    # A first build starts the details file, and each other build adds to it.
    mkpath(places.state)
    details = joinpath(places.state, EXECUTABLE_DETAILS_FILE)
    progress.details = open(details, way === :first ? "w" : "a")
    progress_details!(progress, string("--- ", Libc.strftime("%Y-%m-%d %H:%M:%S", time())))
    from_image = false
    try
        executable_show_way!(progress, places, name, way, reason)
        progress_start!(progress)
        if way === :changes
            way, reason = executable_changes!(places, package_dir, options, steps)
            progress_stage!(progress, "")
            way === :first || way === :whole ? executable_show_way!(progress, places, name, way, reason; tried = true) : nothing
        end
        if way === :first
            # The prints go only after the build: a first build that fails is no first build.
            rm(places.inputs; force = true)
            executable_app_folder!(places, package_dir, options, steps)
            executable_first_image!(places, package_dir, options, steps)
            open(io -> TOML.print(io, inputs), places.inputs, "w")
        elseif way === :whole
            # An edit that the apply refuses needs a load of the sources, and so
            # does a base folder with no image.
            if isfile(places.link) && !startswith(reason, CHANGES_REFUSED)
                failure = executable_next_image!(places, package_dir, options, steps)
                from_image = isempty(failure)
                if !from_image
                    reason = string(reason, "; the process from the image of before wrote no image: ", failure)
                    progress_stage!(progress, "")
                    progress_message!(progress, string("The process from the image of before wrote no image (", failure,
                                                       "). The build loads the sources."))
                end
            end
            from_image || executable_first_image!(places, package_dir, options, steps)
        end
        progress_stage!(progress, "")
        seconds = time() - started
        memory_mark("command: the build is done"; file = options.memory_log)
        text = executable_way_text(way, from_image)
        # The count of the forms of kind other of the program of a new image (`changes_results`).
        other_file = joinpath(places.base, CHANGES_OTHER_FORMS)
        other = (way === :first || way === :whole) && isfile(other_file) ? ("other_forms" => countlines(other_file),) : ()
        _reactive_record!(places.state, String(way), "seconds" => round(seconds; digits = 2), "reason" => reason,
                          "form" => text, other..., (name => round(value; digits = 2) for (name, value) in steps)...)
        progress_message!(progress, string("Built ", executable_place_text(places.app), " in ", progress_time_text(seconds), ": ",
                                           text, "."))
        # A build that wrote an image has details that the console did not show.
        (way === :first || way === :whole) && println(io, "Details: ", executable_place_text(details))
        return (way = way, reason = reason, seconds = seconds, steps = steps, from_image = from_image)
    finally
        progress_close!(progress)
    end
end

# The folder `path` for a reader: from the working folder when it is in it.
function executable_place_text(path::String)
    relative = relpath(path)
    return startswith(relative, "..") ? path : relative
end

# Print the line that names the way `way` of the build of the application
# `name`, with the reason of a slower way and the time of the last build of
# that way. The lines of the stages then show the times of that build. With
# `tried`, the build tried a file of changes first.
function executable_show_way!(progress::BuildProgress, places, name::String, way::Symbol, reason::String; tried::Bool = false)
    last = progress_last_times(places.state, String(way))
    @lock progress.lock progress.last = last
    took = haskey(last, "seconds") ? string(" The last one took ", progress_time_text(last["seconds"]), ".") : ""
    text = way === :first ? "the first build" : way === :whole ? "the whole image" : "a file of changes"
    if tried
        progress_message!(progress, string("A file of changes can not carry the edit (", reason, "). The build makes ", text, ".", took))
    else
        why = isempty(reason) || reason == "no first build" ? "" : reason == "asked" ? ", as asked" : string(", because ", reason)
        progress_message!(progress, string("Building ", name, ": ", text, why, ".", took))
    end
    return nothing
end

executable_way_text(way::Symbol, from_image::Bool = false) =
    way === :first ? "the first build" : way === :changes ? "a file of changes" : way === :nothing ? "nothing changed" :
    from_image ? "the whole image, from the image of before" : "the whole image, from the sources"

"""
    executable_app_folder!(places, package_dir, options, steps)

Make the app folder of the application new, with all that an application of
PackageCompiler has but its image: the libraries of Julia and of the standard
libraries, the artifacts, the project with its preferences, the certificates,
and the executables. They come from the functions with which PackageCompiler
makes them in `create_app`, in its order. The image comes from the loaded
process (`executable_first_image!`), so no process of PackageCompiler loads
the program.
"""
function executable_app_folder!(places, package_dir::String, options, steps)
    mkpath(places.state)
    progress_stage!(options.progress, "app_folder")
    seconds = @elapsed Base.invokelatest(executable_bundle!, package_compiler(), package_dir, places.app, options)
    push!(steps, "app_folder" => seconds)
    memory_mark("command: the app folder is done"; file = options.memory_log)
    return nothing
end

# The work of `executable_app_folder!` with the module `PC` of PackageCompiler:
# the steps of `PackageCompiler.create_app` before and after its image. The
# lists of the libraries and of the artifacts go to the details file of the
# build.
function executable_bundle!(PC::Module, package_dir::String, app_dir::String, options)
    # An error now, and not after the work, when the system has no C compiler.
    PC.get_compiler_cmd()
    ctx = PC.create_pkg_context(package_dir)
    ctx.env.pkg === nothing && error("CompilerServer: the package of ", package_dir, " needs a name and a UUID")
    PC.Pkg.instantiate(ctx; verbose = true, allow_autoprecomp = false)
    PC.try_rm_dir(app_dir; force = true)
    stdlibs = unique(vcat(PC.gather_stdlibs_project(ctx), map(pkg -> pkg.name, PC.stdlibs_in_default_sysimage())))
    library_info = PC.bundle_julia_libraries(app_dir, stdlibs; quiet = true)
    artifact_info = PC.bundle_artifacts(ctx, app_dir; include_lazy_artifacts = options.include_lazy_artifacts, quiet = true)
    PC.bundle_julia_libexec(ctx, app_dir)
    PC.bundle_julia_executable(app_dir)
    PC.bundle_project(ctx, app_dir)
    PC.bundle_preferences(ctx, app_dir)
    PC.bundle_cert(app_dir)
    # The lists of the bundle are details of the build, and not for the console.
    details = options.progress.details
    details === nothing || PC.print_bundle_info(details, library_info, artifact_info)
    for (name, entry) in options.executables
        PC.create_executable_from_sysimg(joinpath(app_dir, "bin", name), String(PC.DEFAULT_EMBEDDING_WRAPPER),
                                         string(ctx.env.pkg.name, ".", entry))
    end
    return nothing
end

# The packages of the manifest of the application that are no path packages,
# as `(name, uuid)` pairs: the build tracks the sources of the path packages,
# and each other package comes from its package file. An extension of such a
# package is a pair too, when each package that triggers it is in the manifest
# and is no path package: Julia loads the extension when its triggers are
# loaded. With no package file, the loaded process evaluates the sources of the
# extension, and then the precompile workload of the extension runs in the
# process that writes the image. The workload of the extension `REPLExt` of
# Pkg leaves a temporary project active, and each later import of that process
# then finds no dependency.
function executable_untracked_packages(package_dir::String)
    found = Tuple{String, String}[]
    project = Base.env_project_file(package_dir)
    manifest = project isa String ? Base.project_file_manifest_path(project) : nothing
    manifest !== nothing && isfile(manifest) || return found
    packages = get(TOML.parsefile(manifest), "deps", Dict{String, Any}())
    is_untracked(name) = haskey(packages, name) && !any(entry -> haskey(entry, "path"), packages[name])
    for (name, entries) in packages, entry in entries
        haskey(entry, "path") && continue
        uuid = get(entry, "uuid", nothing)
        uuid isa String || continue
        push!(found, (name, uuid))
        for (extension, triggers) in get(entry, "extensions", Dict{String, Any}())
            all(is_untracked, triggers isa String ? (triggers,) : triggers) || continue
            push!(found, (String(extension), string(Base.uuid5(Base.UUID(uuid), String(extension)))))
        end
    end
    return sort!(found)
end

# The package files of the packages that are not tracked, made in a process
# with the flags of the loaded process, which gets them as arguments (a name
# and a UUID for each). A process in the output mode of an image loads a
# package from its package file when one holds for its flags, and else from
# its source, with no call of `__init__`. A package that fails is printed, and
# the loaded process then loads it from its source. The process reports each
# package to the build, as `progress_report` does.
const EXECUTABLE_PACKAGES_CODE = """
let made = 0
    for i in 1:2:length(ARGS)
        println("$(PROGRESS_PREFIX)package_files\\t", i ÷ 2, "\\t", length(ARGS) ÷ 2, "\\t", ARGS[i])
        flush(stdout)
        pkg = Base.PkgId(Base.UUID(ARGS[i + 1]), ARGS[i])
        (Base.in_sysimage(pkg) || Base.locate_package(pkg) === nothing || Base.isprecompiled(pkg)) && continue
        try
            Base.compilecache(pkg)
            made += 1
        catch e
            println("EP FAILED ", ARGS[i], ": ", first(sprint(showerror, e), 400))
        end
    end
    println("EP ", made)
end
"""

# The flags of a process that writes an image of the application, which starts
# from the system image `sysimage`. The settings of the store hold the flags of
# the code, so each such process of an application has the same ones. With
# `deterministic_ids`, each object that the process makes has a fixed id, so
# two loads of the same sources fill each table of the image in the same
# order. A process whose copies leave the output mode has ids from addresses
# (`rc_leave_output_mode!`).
executable_writer_flags(package_dir::String, options, sysimage::String; deterministic_ids::Bool = true) =
    `--startup-file=no --project=$package_dir --pkgimages=no --cpu-target=$(options.cpu_target)
     --deterministic-object-ids=$(deterministic_ids ? "yes" : "no") --sysimage=$sysimage $(options.sysimage_build_args)`

# Put the new image `linked` of the application in the place of its image, and
# make the image of the base folder, which is that image by another name: a
# process of the changes starts from a name with no file of changes beside it,
# and Julia names its image by the real path. One rename gives the image its
# place, so a process that starts takes the image of before or the new one. A
# file of changes of the image before stays in its folder: a program takes
# only the file of its own image, and the next file of changes removes it.
function executable_place_image!(places, linked::String)
    draft = places.image * ".draft"
    cp(linked, draft; force = true)
    Base.rename(draft, places.image)
    rm(places.link; force = true)
    mkpath(places.base)
    try
        hardlink(places.image, places.link)
    catch
        # The two folders are on two file systems: a copy has a name of its own too.
        cp(places.image, places.link)
    end
    return nothing
end

"""
    executable_first_image!(places, package_dir, options, steps)

Make the image of the application by a load of the sources of now, and put it
in the place of the image of the application: the package files of the
packages that are not tracked, the loaded process, which writes the archive
of the image (`executable_loaded_main`), the link, and the results of the image
(`executable_results!`). The base folder holds the sources of the image, the
image by another name for the processes that start from it, and the results.
The app folder must be there (`executable_app_folder!`).
"""
function executable_first_image!(places, package_dir::String, options, steps)
    isdir(dirname(places.image)) ||
        error("CompilerServer: the application ", places.app, " has no app folder: the first build makes it")
    out = places.out
    rm(out; recursive = true, force = true)
    mkpath(out)
    rm(places.base; recursive = true, force = true)
    julia = Base.julia_cmd().exec[1]
    flags = executable_writer_flags(package_dir, options, unsafe_string(Base.JLOptions().image_file))
    env = executable_environment(options)
    untracked = executable_untracked_packages(package_dir)
    if !isempty(untracked)
        log = joinpath(out, "packages.log")
        arguments = String[text for pair in untracked for text in pair]
        progress_stage!(options.progress, "package_files")
        seconds = @elapsed code = executable_run(setenv(`$julia $flags -e $EXECUTABLE_PACKAGES_CODE $arguments`, env), log,
                                                 options.progress)
        code == 0 || error("CompilerServer: the package files of the packages that are not tracked failed, see ", log)
        push!(steps, "package_files" => seconds)
    end
    log = joinpath(out, "loaded.log")
    archive = joinpath(out, "image.o.a")
    loaded = `$julia $flags --output-o=$(joinpath(out, "unused.o.a")) --threads=1 --gcthreads=1,0
              -e 'using CompilerServer; CompilerServer.executable_loaded_main(ARGS)'
              $package_dir $(places.app) $(places.store) $out $(places.base) $(options.name) $(something(options.workload, ""))
              $(options.statements)`
    progress_stage!(options.progress, "load")
    seconds = @elapsed code = executable_run(setenv(loaded, env), log, options.progress)
    if code != 0 || !isfile(archive)
        failure = executable_writer_failure(log, code)
        error("CompilerServer: the loaded process wrote no image: ", failure, occursin(log, failure) ? "" : string(", see ", log))
    end
    push!(steps, "loaded_process" => seconds)
    for line in executable_lines(log, "EL ")
        parts = split(line, '\t')
        length(parts) == 2 && push!(steps, String(parts[1]) => parse(Float64, parts[2]))
    end
    executable_show_statements!(options.progress, log)
    linked = joinpath(out, "sys." * Libdl.dlext)
    progress_stage!(options.progress, "link")
    seconds = @elapsed failure = executable_link_image(archive, linked, joinpath(out, "link.log"))
    isempty(failure) || error("CompilerServer: ", failure)
    push!(steps, "link" => seconds)
    memory_mark("command: the link of the image is done"; file = options.memory_log)
    executable_place_image!(places, linked)
    for file in (archive, linked, joinpath(out, "unused.o.a"))
        rm(file; force = true)
    end
    executable_results!(places, package_dir, options, steps, out)
    return nothing
end

"""
    executable_next_image!(places, package_dir, options, steps) -> String

Make the image of the application for the sources of now from its image of
before, with no load of the sources: a process that starts from the image of
the base folder applies the sources of now and writes the whole image
(`executable_next_main`), then the link, the base folder of the new image, and
its results (`executable_results!`). The parts of the store serve each function
that the edit did not change.

Answer the empty string, or the reason why no image is written: the image of
the application and its base folder are then as before, and the caller makes
the image from the sources. The base folder of before goes in an order that
fails safe: its image goes first, so a command that stops after it leaves a
base folder with no image, and the next build loads the sources.
"""
function executable_next_image!(places, package_dir::String, options, steps)
    out = places.next
    rm(out; recursive = true, force = true)
    mkpath(out)
    base = joinpath(out, "base")
    log = joinpath(out, "process.log")
    archive = joinpath(out, "image.o.a")
    linked = joinpath(out, "sys." * Libdl.dlext)
    julia = Base.julia_cmd().exec[1]
    code = """
        let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(@__MODULE__).uuid)"), "CompilerServer"))
            CS.executable_next_main(ARGS)
        end
        """
    checks = String[flag for (flag, on) in ("--check-reach" => options.check_reach, "--check-stored" => options.check_stored,
                                           "--check-record" => options.check_record) if on]
    cmd = `$julia $(executable_writer_flags(package_dir, options, places.link; deterministic_ids = false))
           --output-o=$(joinpath(out, "unused.o.a"))
           --threads=1 --gcthreads=1,0 -e $code
           $package_dir $(places.app) $(places.store) $out $(places.base) $base $(something(options.workload, ""))
           $(options.statements) $checks`
    progress_stage!(options.progress, "apply")
    seconds = @elapsed exit_code = executable_run(setenv(cmd, executable_environment(options)), log, options.progress)
    push!(steps, "next_process" => seconds)
    for line in executable_lines(log, "EL ")
        parts = split(line, '\t')
        length(parts) == 2 && push!(steps, String(parts[1]) => parse(Float64, parts[2]))
    end
    exit_code == 0 && isfile(archive) || return executable_writer_failure(log, exit_code)
    executable_show_statements!(options.progress, log)
    progress_stage!(options.progress, "link")
    seconds = @elapsed failure = executable_link_image(archive, linked, joinpath(out, "link.log"))
    isempty(failure) || return failure
    push!(steps, "link" => seconds)
    rm(places.link; force = true)
    rm(places.base; recursive = true, force = true)
    mv(base, places.base)
    executable_place_image!(places, linked)
    for file in (archive, linked, joinpath(out, "unused.o.a"))
        rm(file; force = true)
    end
    executable_results!(places, package_dir, options, steps, out)
    return ""
end

"""
    executable_next_main(args::Vector{String})

The work of the process of `executable_next_image!`, which started from the
image of the base folder in the output mode of an image build (`--output-o`)
with one Julia thread and with object ids from addresses: the copies of the
process for the trial leave the output mode. The arguments: the package folder of the application,
its app folder, the store, the work folder, the base folder of the image, the
folder for the base folder of the next image, the workload file (empty for
none), the statements files, and the options of the checks of the trial
(`changes_main`).

It takes the pairs of the image writer from the image and the store
(`image_resume!`, with the identity of the image, so that the parts of the
manifest of the image serve with no check of their code), applies the sources
of now (`changes_next_base!`), runs the
workload and the statements again, and writes the archive of the image into
the work folder itself (`image_write`): it ends after the save, so it needs no
fork for it. It reports the start of each step to the build
(`progress_report`). It prints a line `EL <step><tab><seconds>` for each step,
a line `EN <reason>` when it writes no image, and it ends the process.
"""
function executable_next_main(args::Vector{String})
    package_dir, app_dir, store, out, base, next, workload = args[1:7]
    statements = String[arg for arg in args[8:end] if !startswith(arg, "--")]
    step(what, seconds) = (println("EL ", what, '\t', round(seconds; digits = 2)); flush(stdout))
    status = 1
    try
        RC_REACH_CHECK[] = "--check-reach" in args
        RC_STORED_CHECK[] = "--check-stored" in args
        RC_RECORD_CHECK[] = "--check-record" in args
        progress_report("apply")
        writer = image_writer_for_app(store, app_dir)
        # The identity of the image of this process, then that of the image that it writes.
        pairs = image_resume!(writer; identity = CHANGES_IMAGE[])
        applied = pairs === nothing ? (status = :failed, reason = "the store has no manifest of the product") :
                  changes_next_base!(package_dir, base, next, out)
        # The image holds no option of the process that wrote it.
        RC_REACH_CHECK[] = RC_STORED_CHECK[] = RC_RECORD_CHECK[] = false
        if applied.status === :applied
            writer.identity = CHANGES_IMAGE[]
            step("apply", applied.apply)
            step("compile_again", applied.again)
            memory_mark("next process: the apply is done")
            isempty(workload) && isempty(statements) || progress_report("workload")
            seconds = @elapsed covered = executable_cover(workload, statements)
            step("workload", seconds)
            println("ES ", covered.statements, '\t', covered.failed)
            memory_mark("next process: the workload is done")
            progress_report("prepare")
            seconds = @elapsed prepared = Base.invokelatest(image_prepare!, writer)
            step("prepare", seconds)
            memory_mark("next process: before the save"; collect = false)
            println("EP parts ", pairs.parts, " pairs ", pairs.latest, " and ", pairs.compiler, " of ", pairs.with_code,
                    " functions with code; compiled again ", applied.compiled, "; selected ", prepared.selected, " stay ",
                    prepared.pairs_that_stay, " new ", prepared.new_functions, " restored ", prepared.sources_restored, " served ",
                    prepared.served, " held ", prepared.held,
                    pairs.of_image ? string(" (", prepared.by_image, " by the manifest of the image)") :
                                     " (the manifest of the store is not that of the image)",
                    " new parts ", prepared.new, " reasons ", prepared.reasons,
                    "; driver ", round(prepared.driver_seconds; digits = 2), " s, table ", round(prepared.table_seconds; digits = 2),
                    " s; resident ", rc_resident_kb() ÷ 1024, " MiB")
            progress_report("save")
            saved = Base.invokelatest(image_write, writer, joinpath(out, "image.o.a"))
            step("save", saved.seconds)
            memory_mark("next process: after the save"; collect = false)
            status = saved.status
            status == 0 || println("EN the image writer wrote no archive")
        else
            println("EN ", applied.reason)
        end
    catch e
        println("EN the process failed: ", first(sprint(showerror, e), 400))
        println(sprint(showerror, e, catch_backtrace()))
    end
    flush(stdout)
    # This process is in the output mode: a normal exit would write its image.
    ccall(:_exit, Cvoid, (Cint,), status)
end

"""
    executable_results!(places, package_dir, options, steps, out)

Write the results of the new image into its base folder, by a process from
that image (`changes_results_main`): the trial of each later process that
starts from the image takes them in place of an evaluation of each top-level
expression in the program of before the edit. A failure stops no build: with
no results, each trial computes them itself. `steps` gets the times, and the
work folder `out` the logs.
"""
function executable_results!(places, package_dir::String, options, steps, out::String)
    code = """
        let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(@__MODULE__).uuid)"), "CompilerServer"))
            ccall(:_exit, Cvoid, (Cint,), CS.changes_results_main(ARGS))
        end
        """
    julia = Base.julia_cmd().exec[1]
    cmd = `$julia --startup-file=no --project=$package_dir --sysimage=$(places.link) --threads=1 --gcthreads=1,0 -e $code
           $(places.base) $out`
    log = joinpath(out, "results-process.log")
    progress_stage!(options.progress, "results_process")
    seconds = @elapsed exit_code = executable_run(setenv(cmd, executable_environment(options)), log, options.progress)
    push!(steps, "results_process" => seconds)
    exit_code == 0 || progress_message!(options.progress, string("CompilerServer: the results of the image are not written (exit code ",
                                                                 exit_code, ", see ", log, "); each trial computes them itself"))
    return exit_code == 0
end

"""
    executable_loaded_main(args::Vector{String})

The work of the loaded process of a first image, in the output mode of an image
build (`--output-o`) with one Julia thread. The arguments: the package folder
of the application, its app folder, the store, the work folder, the base
folder, the name of the package, the workload file (empty for none), and the
statements files. It loads the tracked packages from a copy of their sources
(`changes_base!`), compiles what the workload and the statements need, and
writes the archive of the image into the work folder itself (`image_write`):
it ends after the save, so it needs no fork for it. It reports the start of
each step to the build (`progress_report`). It prints a line
`EL <step><tab><seconds>` for each step, a line `EN <reason>` when it writes
no image, and it ends the process.
"""
function executable_loaded_main(args::Vector{String})
    package_dir, app_dir, store, out, base, name, workload = args[1:7]
    statements = args[8:end]
    step(what, seconds) = (println("EL ", what, '\t', round(seconds; digits = 2)); flush(stdout))
    status = 1
    try
        progress_report("load")
        writer = image_writer_for_app(store, app_dir)
        _, seconds = changes_base!(package_dir, base)
        writer.identity = CHANGES_IMAGE[]
        step("load", seconds)
        memory_mark("loaded process: the load is done")
        # The launcher of the application calls the entry of the package through the main module.
        Core.eval(Main, Expr(:import, Expr(:., Symbol(name))))
        isempty(workload) && isempty(statements) || progress_report("workload")
        seconds = @elapsed covered = executable_cover(workload, statements)
        step("workload", seconds)
        println("ES ", covered.statements, '\t', covered.failed)
        memory_mark("loaded process: the workload is done")
        progress_report("prepare")
        step("prepare", @elapsed Base.invokelatest(image_prepare!, writer))
        memory_mark("loaded process: before the save"; collect = false)
        progress_report("save")
        saved = Base.invokelatest(image_write, writer, joinpath(out, "image.o.a"))
        step("save", saved.seconds)
        memory_mark("loaded process: after the save"; collect = false)
        status = saved.status
        status == 0 || println("EN the image writer wrote no archive")
    catch e
        println("EN the process failed: ", first(sprint(showerror, e), 400))
        println(sprint(showerror, e, catch_backtrace()))
    end
    flush(stdout)
    # This process is in the output mode: a normal exit would write its image.
    ccall(:_exit, Cvoid, (Cint,), status)
end

# A module in which each package that this process loaded has its name. A
# statement of a statements file names a function and the types of its
# arguments through the names of their packages, and the main module has the
# name of the application only.
function executable_statements_module()
    area = Module(:Statements)
    loaded = @lock Base.require_lock collect(Base.loaded_modules)
    named = Set{Symbol}((:Core, :Base, :Main))
    for (pkg, mod) in loaded
        name = Symbol(pkg.name)
        name in named && continue
        push!(named, name)
        Core.eval(area, :(const $name = $mod))
    end
    return area
end

# Compile what the executable needs, as a build of PackageCompiler does: the
# workload runs, and each statement of the statements files is evaluated in a
# module that names each loaded package (`executable_statements_module`).
# Answer the count of the statements, and the count of those that compiled no
# code: an error, or an answer that is not `true`. A statements file of another
# build can name a function that this program does not have, so such a
# statement stops no build. A line with no expression is no statement.
function executable_cover(workload::String, statements::Vector{String})
    isempty(workload) || Base.include(Module(:Workload), workload)
    area = executable_statements_module()
    count = failed = 0
    for file in statements, line in eachline(file)
        compiled = try
            statement = Meta.parse(line)
            statement === nothing && continue
            Core.eval(area, statement) === true
        catch
            false
        end
        count += 1
        compiled || (failed += 1)
    end
    return (statements = count, failed = failed)
end

# The process of the changes, and what follows its answer: the link of its file
# and the place beside the image, or the end of a file of before. Answer the
# way of the build and the reason of a slower way.
function executable_changes!(places, package_dir::String, options, steps)
    work = places.changes
    rm(work; recursive = true, force = true)
    mkpath(work)
    isfile(places.link) || return (:whole, "the base folder has no image")
    code = """
        let CS = Base.root_module(Base.PkgId(Base.UUID("$(Base.PkgId(@__MODULE__).uuid)"), "CompilerServer")), code = CS.changes_main(ARGS)
            code == 0 ? exit(0) : ccall(:_exit, Cvoid, (Cint,), code)
        end
        """
    julia = Base.julia_cmd().exec[1]
    cmd = `$julia --startup-file=no --project=$package_dir --sysimage=$(places.link) --threads=1 --gcthreads=1,0 -e $code
           $package_dir $(places.base) $work $(options.check_reach ? ["--check-reach"] : String[])
           $(options.check_stored ? ["--check-stored"] : String[]) $(options.check_record ? ["--check-record"] : String[])`
    log = joinpath(work, "process.log")
    progress_stage!(options.progress, "changes_process")
    seconds = @elapsed exit_code = executable_run(setenv(cmd, executable_environment(options)), log, options.progress)
    push!(steps, "changes_process" => seconds)
    answer = executable_lines(log, "CH ")
    if exit_code == 0
        seconds = @elapsed begin
            changes_link(work)
            changes_put(work, places.image)
        end
        push!(steps, "changes_link" => seconds)
        return (:changes, "")
    elseif exit_code == 10
        changes_drop!(places.image, changes_base_identity(places.base))
        return (:nothing, "")
    elseif exit_code == 11 && !isempty(answer)
        found = match(r" reason: (.*)$", last(answer))
        reason = found === nothing ? "the process of the changes gave no reason" : String(found[1])
        return (startswith(reason, "an input of the build changed") ? :first : :whole, reason)
    end
    return (:whole, string("the process of the changes failed with the exit code ", exit_code, ", see ", log))
end
