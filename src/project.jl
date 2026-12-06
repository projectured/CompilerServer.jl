# A process that starts with the image of a project has each package of the
# project, with the edits of the sources of the last build
# (`documentation/design/architecture.md`, 11.7).
#
#   project_application!   make the application of a project: a package whose
#                          dependencies are the packages of the project file
#   project_build          make that application and its image for the sources
#                          of now (`executable_build`), one build at a time
#   project_command        the command of a Julia process that starts with the
#                          image
#   project_run            the build, and then that process
#
# Julia registers each package of its system image as loaded when a process
# starts, so a `using` of a package of the project loads no package file and
# checks no source file. The `__init__` function of this package loads the
# file of changes of the image (`src/changes.jl`). So the process has the
# sources of the last build, and it keeps that state until it ends.
#
# The folder `store_dir` holds the application, the folder of its executable
# (`app`), the state of its builds (`app.build`) and the lock of a build.

# The name of the application of a project, and the namespace of its UUID.
const PROJECT_APPLICATION = "ProjectImageApplication"
const PROJECT_NAMESPACE = Base.UUID("6f1c0d2e-58a4-4b6e-9d3c-2a7e41b8c905")

# The folders and the files of the builds of a project in `store_dir`.
function project_places(store_dir::AbstractString)
    store = String(abspath(store_dir))
    return (store = store, package = joinpath(store, PROJECT_APPLICATION), app = joinpath(store, "app"),
            lock = joinpath(store, "build.lock"))
end

# Write `text` into `file` when the file does not hold it: a file that did not
# change keeps its time, and it is no changed input of a build.
function project_write(file::String, text::String)
    isfile(file) && read(file, String) == text && return false
    mkpath(dirname(file))
    write(file, text)
    return true
end

"""
    project_application!(project_dir, store_dir) -> String

Make the application of the project of `project_dir` in `store_dir`, and
answer its package folder. The application is a package that imports each
dependency of the project file, and the package of the project file itself
when it is one. Its manifest is the manifest of the project, with each path of
a package made absolute. So the image of the application holds each package
that a process with that project can load, and the builds track the sources of
each path package.

The project needs a manifest of the format 2: this function resolves and
installs nothing.
"""
function project_application!(project_dir::AbstractString, store_dir::AbstractString)
    project_dir = String(abspath(project_dir))
    project_file = Base.env_project_file(project_dir)
    project_file isa String || error("CompilerServer: the folder ", project_dir, " has no project file")
    manifest_file = Base.project_file_manifest_path(project_file)
    (manifest_file isa String && isfile(manifest_file)) ||
        error("CompilerServer: the project ", project_dir, " has no manifest; instantiate the project first")
    project = TOML.parsefile(project_file)
    manifest = TOML.parsefile(manifest_file)
    format = string(get(manifest, "manifest_format", "1.0"))
    startswith(format, "2") ||
        error("CompilerServer: the manifest ", manifest_file, " has the format ", format, "; the format 2 is needed")
    dependencies = Dict{String, Any}(String(name) => String(uuid) for (name, uuid) in get(project, "deps", Dict{String, Any}()))
    entries = Dict{String, Any}()
    for (name, list) in get(manifest, "deps", Dict{String, Any}())
        copies = Any[]
        for entry in list
            entry = copy(entry)
            path = get(entry, "path", nothing)
            path isa String && (entry["path"] = normpath(joinpath(dirname(manifest_file), path)))
            push!(copies, entry)
        end
        entries[name] = copies
    end
    name, uuid = get(project, "name", nothing), get(project, "uuid", nothing)
    if name isa String && uuid isa String
        # The project file is that of a package: the application loads the package too.
        entries[name] = Any[Dict{String, Any}("uuid" => uuid, "path" => project_dir, "version" => string(get(project, "version", "0.0.0")),
                                              "deps" => copy(dependencies))]
        dependencies[name] = uuid
    end
    isempty(dependencies) && error("CompilerServer: the project ", project_dir, " has no dependency: the image would hold no package")
    places = project_places(store_dir)
    application = Dict{String, Any}("name" => PROJECT_APPLICATION, "uuid" => string(Base.uuid5(PROJECT_NAMESPACE, project_dir)),
                                    "version" => "0.1.0", "deps" => dependencies)
    project_write(joinpath(places.package, "Project.toml"), sprint(io -> TOML.print(io, application; sorted = true)))
    locked = Dict{String, Any}("manifest_format" => format, "deps" => entries)
    haskey(manifest, "julia_version") && (locked["julia_version"] = manifest["julia_version"])
    project_write(joinpath(places.package, "Manifest.toml"), sprint(io -> TOML.print(io, locked; sorted = true)))
    source = IOBuffer()
    println(source, "# The application of the project ", project_dir, ": it loads each package of the project file.")
    println(source, "module ", PROJECT_APPLICATION)
    for dependency in sort!(collect(keys(dependencies)))
        println(source, "import ", dependency)
    end
    println(source, "julia_main()::Cint = 0")
    println(source, "end")
    project_write(joinpath(places.package, "src", PROJECT_APPLICATION * ".jl"), String(take!(source)))
    return places.package
end

# Run `work` while this process holds the lock of the file `file`. The system
# frees the lock when the process ends, in each way that it can end.
function project_locked(work, file::String)
    mkpath(dirname(file))
    io = open(file, "a")
    try
        while ccall(:flock, Cint, (RawFD, Cint), fd(io), 2) != 0
            Libc.errno() == Libc.EINTR || error("CompilerServer: no lock on ", file, ": ", Libc.strerror())
        end
        return work()
    finally
        close(io)
    end
end

"""
    project_build(project_dir, store_dir; io = stderr, keywords...) -> NamedTuple

Make the image of the project of `project_dir` for the sources of now, in the
fastest way that can carry what changed since the build before: the
application of the project (`project_application!`), and then
`executable_build`, which takes the keywords and gives the answer. One build
runs at a time for a store: a second call waits.
"""
function project_build(project_dir::AbstractString, store_dir::AbstractString; io::IO = stderr, keywords...)
    places = project_places(store_dir)
    return project_locked(places.lock) do
        package = project_application!(project_dir, store_dir)
        executable_build(package, places.app; io = io, keywords...)
    end
end

"""
    project_command(project_dir, store_dir, arguments = String[]) -> Cmd

The command of a Julia process that starts with the image of the project of
`project_dir` in `store_dir`, with that project as its active project and with
the arguments `arguments` of Julia. The process has the sources of the last
build.
"""
function project_command(project_dir::AbstractString, store_dir::AbstractString, arguments::Vector{String} = String[])
    image = executable_places(project_places(store_dir).app).image
    isfile(image) || error("CompilerServer: the store ", abspath(store_dir), " has no image; make a build first")
    return `$(Base.julia_cmd().exec[1]) --sysimage=$image --project=$(abspath(project_dir)) $arguments`
end

"""
    project_run(project_dir, store_dir, arguments = String[]; build = true, io = stderr, keywords...) -> Int

Make the build of the project of `project_dir` for the sources of now
(`project_build`, with the keywords), then run a Julia process that starts
with its image (`project_command`), and answer the exit code of that process.
The process takes the input and the outputs of this process, and the report of
the build goes to `io`. The standard output of this process holds the output
of that process alone: what a step of the build prints to the standard output
goes to the standard error. With `build = false`, the process has the sources
of the last build.
"""
function project_run(project_dir::AbstractString, store_dir::AbstractString, arguments::Vector{String} = String[];
                     build::Bool = true, io::IO = stderr, keywords...)
    build && redirect_stdout(stderr) do
        project_build(project_dir, store_dir; io = io, keywords...)
    end
    return executable_exit_code(run(ignorestatus(project_command(project_dir, store_dir, arguments))))
end
