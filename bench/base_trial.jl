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
# part to a function of the system image of Julia. It writes `OUT/statements.jl` and
# `OUT/counts.txt` (the count of each group), and `OUT/unread.jl`, the statements that do not read
# back. A statement names the method and the signature,
# `precompile(<signature>, which(<signature of the method>))`, so it compiles the same
# specialization for an abstract signature too. The list keeps a statement only when it reads back
# to that specialization in a module that names the outside packages, as the module of the
# statements of a build does. A statement that `repr` prints and that does not read back is
# printed again with no `show` method of a package (`print_plain`).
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
    elseif T isa Core.TypeEq || T isa Core.TypeEgal
        # `Type{X}` and `Core.TypeEgal{X}` are kinds of their own, not data types.
        return names_owner_type(Base.type_parameter(T), owners, seen)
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

# A module that names each loaded outside package, as the module of the statements of a build
# names each loaded package.
function outside_area(owners::Set{Symbol})
    area = Module(:Statements)
    named = union(owners, (:Core, :Base, :Main))
    for (pkg, mod) in collect(Base.loaded_modules)
        name = Symbol(pkg.name)
        name in named && continue
        push!(named, name)
        Core.eval(area, :(const $name = $mod))
    end
    return area
end

# Print the type or the value `x` of a type parameter with no `show` method of a package: a value
# that is not a symbol, a tuple or a number of `Base` prints as a call of its constructor, such as
# `Unitful.Dimension{:Length}(2//1)`. A type with a type variable prints as `repr` prints it.
function print_plain(io::IO, @nospecialize(x))
    if x isa Union{Symbol, Bool, Char, Nothing, String} || (x isa Number && parentmodule(typeof(x)) in (Base, Core))
        print(io, repr(x))
    elseif x isa Tuple
        print(io, "(")
        for (i, value) in enumerate(x)
            i > 1 && print(io, ", ")
            print_plain(io, value)
        end
        print(io, length(x) == 1 ? ",)" : ")")
    elseif x === Union{}
        print(io, "Union{}")
    elseif x isa Union
        print_parameters(io, "Union", Base.uniontypes(x))
    elseif x isa Core.TypeEq
        print_parameters(io, "Type", (Base.type_parameter(x),))
    elseif x isa Core.TypeEgal
        print_parameters(io, "Core.TypeEgal", (Base.type_parameter(x),))
    elseif x isa Core.TypeofVararg
        print_parameters(io, "Vararg", isdefined(x, :N) ? (x.T, x.N) : isdefined(x, :T) ? (x.T,) : ())
    elseif x isa DataType
        isempty(x.parameters) && return print(io, repr(x))
        print_parameters(io, sprint(Base.show_type_name, x.name), x.parameters)
    elseif x isa Type || x isa TypeVar
        print(io, repr(x))
    else
        print_plain(io, typeof(x))
        print_parameters(io, "", ntuple(i -> getfield(x, i), nfields(x)); open = "(", close = ")")
    end
    return nothing
end

function print_parameters(io::IO, head::String, parameters; open = "{", close = "}")
    print(io, head, open)
    for (i, parameter) in enumerate(parameters)
        i > 1 && print(io, ", ")
        print_plain(io, parameter)
    end
    print(io, close)
    return nothing
end

# The statement that compiles the specialization `mi` of the method `m`, with the types printed
# by `print`. The system image binds the module `Compiler` as `Base.Compiler`, and the printers
# name its types `Compiler.X`.
function make_statement(m::Method, mi::Core.MethodInstance, print::Function = repr)
    statement = string("precompile(", print(mi.specTypes), ", which(", print(m.sig), "))")
    return replace(statement, r"(?<![\w.])Compiler\." => "Base.Compiler.")
end

# Whether the statement reads back to the specialization `mi` in the module `area`.
function reads_back(statement::String, mi::Core.MethodInstance, area::Module)
    try
        expr = Meta.parse(statement)
        argt = Core.eval(area, expr.args[2])
        method = Core.eval(area, expr.args[3])
        atype, sparams = Base.typeintersect_env(argt, method.sig)
        return Base.Compiler.specialize_method(method, atype, sparams) === mi
    catch
        return false
    end
end

function write_list(manifest_file::String, out::String)
    owners = push!(owner_names(TOML.parsefile(manifest_file)), :Main)
    area = outside_area(owners)
    mkpath(out)
    counts = Dict{String, Int}()
    by_package = Dict{Symbol, Int}()
    unread = Dict{Symbol, Int}()
    statements = String[]
    unread_statements = String[]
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
                package = package_of(m.module)
                statement = make_statement(m, mi)
                reads_back(statement, mi, area) || (statement = make_statement(m, mi, x -> sprint(print_plain, x)))
                if reads_back(statement, mi, area)
                    count!("a method of an outside package, for outside types only")
                    by_package[package] = get(by_package, package, 0) + 1
                    push!(statements, statement)
                else
                    count!("a method of an outside package, for outside types only, whose statement does not read back")
                    unread[package] = get(unread, package, 0) + 1
                    push!(unread_statements, statement)
                end
            end
        end
    end
    sort!(statements)
    write(joinpath(out, "statements.jl"), join(string.(statements, '\n')))
    write(joinpath(out, "unread.jl"), join(string.(sort!(unread_statements), '\n')))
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
        println(io, "the functions whose statement does not read back, by the package of the method:")
        for (package, count) in sort!(collect(unread); by = last, rev = true)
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
