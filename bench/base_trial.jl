# The trial base of the outside packages (R35; the plan
# `plan/pending/a-trial-base-shows-what-the-outside-packages-cost.md`): the functions of the image
# of an application that a base of its outside packages would hold, and a project of those
# packages whose first build holds them.
#
#   julia --sysimage=IMAGE bench/base_trial.jl list MANIFEST OUT
#   julia bench/base_trial.jl project MANIFEST OUT
#
# A package of the owner is a package that the manifest MANIFEST of the application names by a
# path and that no other package needs. Each other package of the manifest is an outside package:
# a package of a registry, a standard library, and a package of a path that an outside package
# needs, such as a stand-in of a library that a build tool puts in place. The module `Main` counts
# as a package of the owner: the application and this script define its methods, and the project of
# the outside packages has none of them.
#
# `list` runs in a process that starts from the image IMAGE of the application. It walks the
# method tables, and it puts a function in the list when it has machine code in the image, its
# method is not of a package of the owner, and no type of a package of the owner is in its
# argument types. The list also holds the functions of `Base` for outside types: a build gives no
# part to a function of the system image of Julia. It writes `OUT/statements.jl` (one
# `precompile` statement for each function) and `OUT/counts.txt` (the count of each group).
#
# `project` writes the project of the outside packages into the folder OUT: `Project.toml`, whose
# dependencies are the outside packages, and `Manifest.toml`, the manifest MANIFEST without the
# packages of the owner. Its first build:
#
#   julia --project=<CompilerServer.jl> -m CompilerServer run STORE --project=OUT \
#       --statements=LIST/statements.jl -- --startup-file=no -e 0
using TOML

# The names that an entry of a manifest depends on.
entry_dependencies(entry) = (deps = get(entry, "deps", String[]); deps isa AbstractDict ? collect(keys(deps)) : deps)

# The names of the packages of the owner: the packages that the manifest names by a path, less
# each package that a package of no path needs, directly or through others.
function owner_names(manifest::Dict)
    entries = Dict{String, Any}(name => only(list) for (name, list) in manifest["deps"])
    needed = Set{String}()
    pending = String[name for (name, entry) in entries if !haskey(entry, "path")]
    while !isempty(pending)
        name = pop!(pending)
        name in needed && continue
        push!(needed, name)
        append!(pending, entry_dependencies(entries[name]))
    end
    return Set{Symbol}(Symbol(name) for (name, entry) in entries if haskey(entry, "path") && !(name in needed))
end

# The package of a module: the name of its root module.
package_of(m::Module) = nameof(Base.moduleroot(m))

# Whether the type `T` names a type of a package of the owner, in itself or in a parameter.
function names_owner_type(T, owners::Set{Symbol}, seen::IdDict{Any, Nothing} = IdDict{Any, Nothing}())
    haskey(seen, T) && return false
    seen[T] = nothing
    if T isa Union
        return names_owner_type(T.a, owners, seen) || names_owner_type(T.b, owners, seen)
    elseif T isa UnionAll
        return names_owner_type(T.var, owners, seen) || names_owner_type(T.body, owners, seen)
    elseif T isa TypeVar
        return names_owner_type(T.lb, owners, seen) || names_owner_type(T.ub, owners, seen)
    elseif T isa Core.TypeofVararg
        return isdefined(T, :T) && names_owner_type(T.T, owners, seen)
    elseif T isa DataType
        package_of(T.name.module) in owners && return true
        return any(parameter -> names_owner_type(parameter, owners, seen), T.parameters)
    elseif T isa Symbol || T isa Number || T isa Char || T isa Bool || T === nothing
        return false
    else
        # A value as a parameter: an instance of a type of the owner, or a tuple of values.
        T isa Tuple && return any(value -> names_owner_type(value, owners, seen), T)
        return names_owner_type(typeof(T), owners, seen)
    end
end

# Whether the method instance `mi` has machine code that holds in the newest world.
function has_machine_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        if ci.owner === nothing && ci.max_world == typemax(UInt) && getfield(ci, :invoke, :monotonic) != C_NULL
            return true
        end
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

function write_list(manifest_file::String, out::String)
    owners = push!(owner_names(TOML.parsefile(manifest_file)), :Main)
    mkpath(out)
    counts = Dict{String, Int}()
    by_package = Dict{Symbol, Int}()
    statements = String[]
    count!(group) = (counts[group] = get(counts, group, 0) + 1)
    methods = Method[]
    Base.visit(m -> push!(methods, m), Core.methodtable)
    for m in methods
        owner_method = package_of(m.module) in owners
        for mi in Base.specializations(m)
            has_machine_code(mi) || continue
            if owner_method
                count!("a method of a package of the owner")
            elseif names_owner_type(mi.specTypes, owners)
                count!("a method of an outside package, for a type of the owner")
            else
                count!("a method of an outside package, for outside types only")
                package = package_of(m.module)
                by_package[package] = get(by_package, package, 0) + 1
                push!(statements, string("precompile(", repr(mi.specTypes), ")"))
            end
        end
    end
    sort!(statements)
    write(joinpath(out, "statements.jl"), join(string.(statements, '\n')))
    open(joinpath(out, "counts.txt"), "w") do io
        println(io, "the packages of the owner: ", join(sort!(String.(collect(owners))), ", "))
        println(io, "the functions with machine code, by group:")
        for (group, count) in sort!(collect(counts); by = last, rev = true)
            println(io, "  ", count, "\t", group)
        end
        println(io, "the functions of the list, by the package of the method:")
        for (package, count) in sort!(collect(by_package); by = last, rev = true)
            println(io, "  ", count, "\t", package)
        end
    end
    print(read(joinpath(out, "counts.txt"), String))
    return nothing
end


function write_project(manifest_file::String, out::String)
    manifest = TOML.parsefile(manifest_file)
    owners = String.(collect(owner_names(manifest)))
    outside = Dict{String, Any}(name => entries for (name, entries) in manifest["deps"] if !(name in owners))
    for (name, entries) in outside, entry in entries, dependency in entry_dependencies(entry)
        dependency in owners && error("the outside package $name depends on the package $dependency of the owner")
    end
    dependencies = Dict{String, Any}()
    for (name, entries) in outside
        length(entries) == 1 || error("the manifest has $(length(entries)) packages of the name $name")
        dependencies[name] = only(entries)["uuid"]
    end
    mkpath(out)
    open(io -> TOML.print(io, Dict{String, Any}("deps" => dependencies); sorted = true), joinpath(out, "Project.toml"), "w")
    # A relative path of the manifest names a folder from the folder of the manifest.
    for entries in values(outside), entry in entries
        haskey(entry, "path") && (entry["path"] = normpath(joinpath(dirname(abspath(manifest_file)), entry["path"])))
    end
    trial = Dict{String, Any}(key => value for (key, value) in manifest if key != "deps")
    trial["deps"] = outside
    open(io -> TOML.print(io, trial; sorted = true), joinpath(out, "Manifest.toml"), "w")
    println("the project of ", length(dependencies), " outside packages: ", out)
    return nothing
end

function main(arguments)
    length(arguments) == 3 && arguments[1] in ("list", "project") ||
        error("usage: base_trial.jl list MANIFEST OUT | base_trial.jl project MANIFEST OUT")
    verb, manifest_file, out = arguments
    verb == "list" ? write_list(manifest_file, abspath(out)) : write_project(manifest_file, abspath(out))
    return nothing
end

main(ARGS)
