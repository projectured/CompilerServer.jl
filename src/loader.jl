# The load of the tracked packages from the stored copies of their sources.
#
# A server, and the process of a check, hold the program of the last snapshot:
# each tracked package as the copies of its files give it, under the real
# paths of the files. The load is the one of Base for a package with no cache
# file (`__require_prelocked` in `base/loading.jl`): the module `__toplevel__`
# takes the UUID and the edition of the package, and its root file is
# included there. Here each top-level form gets a mark before it
# (`rc_marked_eval`), so each method has the place of the expression that
# defined it (D4). A package of the program that is not tracked loads from its
# cache file, through the `using` of the tracked code.

# The stored copy of each tracked file, by its real path. A file that is not
# here is read from its path.
const RC_COPY_OF = Ref(Dict{String, String}())

# The path of an `include` of `path` from the file that runs now, as Base
# resolves it.
function rc_include_path(path::AbstractString)
    previous = Base.source_path(nothing)
    return previous === nothing ? abspath(path) : normpath(joinpath(dirname(previous), path))
end

# The files that a load included and that have no stored copy, each with the
# print of its text: they are no tracked source, so a change of one of them is
# a change of an input, which a rebuild does not apply.
const RC_UNTRACKED_INCLUDES = Dict{String, String}()

rc_text_print(text::AbstractString) = string(hash(text); base = 16)

# The files of `RC_UNTRACKED_INCLUDES` whose text is not the text that the load
# read.
rc_changed_untracked_includes() =
    sort!(String[path for (path, print) in RC_UNTRACKED_INCLUDES
                 if !isfile(path) || rc_text_print(read(path, String)) != print])

# Include the file `path` into `mod` with marks: the text of its stored copy
# when it has one, under its real path. `mapexpr` takes each expression of the
# file before its evaluation, as for `include(mapexpr, path)`.
function rc_include_marked(mod::Module, path::AbstractString, mapexpr = identity)
    path = rc_include_path(path)
    copy = get(RC_COPY_OF[], path, nothing)
    text = read(something(copy, path), String)
    copy === nothing && (RC_UNTRACKED_INCLUDES[path] = rc_text_print(text))
    storage = task_local_storage()
    previous = get(storage, :SOURCE_PATH, nothing)
    storage[:SOURCE_PATH] = path
    try
        result = nothing
        file = Symbol(path)
        line = 1
        for e in Meta.parseall(text; filename = path).args
            if e isa LineNumberNode
                file = e.file === nothing ? Symbol(path) : e.file
                line = e.line
                continue
            end
            result = rc_marked_eval(mod, file, line, mapexpr(e); includes = true)
        end
        return result
    finally
        previous === nothing ? delete!(storage, :SOURCE_PATH) : (storage[:SOURCE_PATH] = previous)
    end
end

# Load the package `pkg` from the copies `copy_of`, as Base loads a package
# from its source, and answer its module.
function rc_load_package(pkg::Base.PkgId, copy_of::Dict{String, String})
    spec = Base.locate_package_load_spec(pkg)
    spec === nothing && error("CompilerServer: the package ", pkg.name, " is not in the environment")
    toplevel = Base.__toplevel__
    uuid = convert(NTuple{2, UInt64}, pkg.uuid::Base.UUID)
    old_uuid = ccall(:jl_module_uuid, NTuple{2, UInt64}, (Any,), toplevel)
    old_edition = Core.get_edition(toplevel)
    RC_COPY_OF[] = copy_of
    # The origin of the package, as a load of Base sets it: `pkgdir` and the
    # names of the source files relative to the package come from it.
    @lock Base.require_lock Base.set_pkgorigin_version_path(pkg, spec.path)
    ccall(:jl_set_module_uuid, Cvoid, (Any, NTuple{2, UInt64}), toplevel, uuid)
    Core.set_edition(toplevel, spec.julia_edition)
    try
        rc_include_marked(toplevel, spec.path)
    finally
        Core.set_edition(toplevel, old_edition)
        ccall(:jl_set_module_uuid, Cvoid, (Any, NTuple{2, UInt64}), toplevel, old_uuid)
        RC_COPY_OF[] = Dict{String, String}()
    end
    loaded = Base.maybe_root_module(pkg)
    loaded isa Module || error("CompilerServer: the load of ", pkg.name, " defined no module")
    # After a load, Base sets the triggers of the extensions and runs the
    # callbacks of the package, under its lock.
    @lock Base.require_lock begin
        Base.insert_extension_triggers(pkg)
        Base.run_package_callbacks(pkg)
    end
    return loaded
end

# The project file of the package with the root file `root`: it is beside the
# `src` folder of the package.
rc_project_file(root::String) = joinpath(dirname(dirname(root)), "Project.toml")

# The identity of the tracked package `name` with the root file `root`: its
# project file names its UUID. The name alone finds only a package that the
# active project names, and a tracked package can be a dependency of another
# package only.
function rc_tracked_id(name::String, root::String)
    project = rc_project_file(root)
    uuid = isfile(project) ? get(Base.parsed_toml(project), "uuid", nothing) : nothing
    uuid isa String || error("CompilerServer: the project file ", project, " names no UUID for the tracked package ", name)
    return Base.PkgId(Base.UUID(uuid), name)
end

# The identities of the tracked packages of the files `files` with their
# module paths `roots`, in an order in which each one comes after the tracked
# packages that it depends on: the root file of a package has the empty module
# path, and the project file of the package names its dependencies.
function rc_tracked_packages(files::Vector{String}, roots::Vector{Vector{Symbol}})
    root_of = Dict{String, String}()
    for (i, file) in enumerate(files)
        isempty(roots[i]) && (root_of[splitext(basename(file))[1]] = file)
    end
    order = String[]
    visiting = Set{String}()
    function visit(name)
        (name in order || name in visiting) && return
        push!(visiting, name)
        project = rc_project_file(root_of[name])
        if isfile(project)
            for dependency in keys(get(Base.parsed_toml(project), "deps", Dict{String, Any}()))
                haskey(root_of, dependency) && visit(dependency)
            end
        end
        push!(order, name)
    end
    foreach(visit, sort!(collect(keys(root_of))))
    return Base.PkgId[rc_tracked_id(name, root_of[name]) for name in order]
end

# Load each tracked package of the files `files`, with their module paths
# `roots` and their stored copies `copies`, after the tracked packages that it
# depends on: a package that a tracked package uses must load from its copies
# too, else its `using` loads it from its cache file, whose methods have no
# place. A package that is loaded already stays. With `stage`, a child process
# of a build reports each package as the work of that stage of the build
# (`progress_report`).
function rc_load_tracked(files::Vector{String}, roots::Vector{Vector{Symbol}}, copies::Vector{String}; stage::String = "")
    copy_of = Dict{String, String}(zip(files, copies))
    loaded = Module[]
    packages = rc_tracked_packages(files, roots)
    for (index, pkg) in enumerate(packages)
        if Base.root_module_exists(pkg)
            push!(loaded, Base.root_module(pkg))
            continue
        end
        isempty(stage) || progress_report(stage, index - 1, length(packages), pkg.name)
        push!(loaded, rc_load_package(pkg, copy_of))
    end
    isempty(stage) || progress_report(stage, length(packages), length(packages))
    return loaded
end
