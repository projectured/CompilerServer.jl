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

# Include the file `path` into `mod` with marks: the text of its stored copy
# when it has one, under its real path.
function rc_include_marked(mod::Module, path::AbstractString)
    path = rc_include_path(path)
    text = read(get(RC_COPY_OF[], path, path), String)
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
            result = rc_marked_eval(mod, file, line, e; includes = true)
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

# Load each tracked package of the files `files`, with their module paths
# `roots` and their stored copies `copies`: the root file of a package has the
# empty module path, and its name is the name of the package. A package that
# is loaded already stays.
function rc_load_tracked(files::Vector{String}, roots::Vector{Vector{Symbol}}, copies::Vector{String})
    copy_of = Dict{String, String}(zip(files, copies))
    loaded = Module[]
    for (i, file) in enumerate(files)
        isempty(roots[i]) || continue
        name = splitext(basename(file))[1]
        pkg = Base.identify_package(name)
        pkg === nothing && error("CompilerServer: no package ", name, " in the environment for ", file)
        if Base.root_module_exists(pkg)
            push!(loaded, Base.root_module(pkg))
            continue
        end
        push!(loaded, rc_load_package(pkg, copy_of))
    end
    return loaded
end
