# Compile apart from load (step B of the plan): the code of a batch of method
# instances as one object (`jl_emit_object` of the branch `pr-compile-apart`),
# kept with keys, and installed in another process (`jl_install_object`). A
# Julia that has no such function raises an error at the call.

# The library functions of Base itself: the provider also loads at the exit of a
# build process whose load path is empty, where no package can be found by name.
import Base.Libc.Libdl

# The address of a function of the code generator of Julia, by its name. In
# code from a package file, a `ccall` of a `jl_` name with no library looks in
# `libjulia-internal`, which holds only the fallback of such a function; the
# name lives in `libjulia`, which the process has loaded.
const APART_LIBJULIA = Ref{Ptr{Cvoid}}(C_NULL)

function apart_codegen(name::Symbol)
    if APART_LIBJULIA[] == C_NULL
        path = Libdl.dllist()[findfirst(p -> occursin(r"^libjulia(-debug)?\.(so|dylib|dll)", basename(p)), Libdl.dllist())]
        APART_LIBJULIA[] = Libdl.dlopen(path)
    end
    return Libdl.dlsym(APART_LIBJULIA[], name)
end

# The constants of the loaded modules that are not plain bits, and the parts of
# them that can not change, by the object: the module path, the name, and the
# names of the fields from the constant to the object (none for the constant
# itself). A slot of such an object has the path as its key, because a copy
# would have another identity. The walk enters each field of an immutable
# object, each `const` field of a mutable object, and the memory of an array,
# to a depth of `depth`.
function apart_globals(; depth::Int = 3)
    found = IdDict{Any, Tuple{Tuple, Symbol, Tuple}}()
    seen = Set{Module}()
    # The arguments are not specialized: the paths and the field lists have many
    # tuple types, and each would compile.
    function enter(@nospecialize(v), @nospecialize(path), name::Symbol, @nospecialize(fields))
        (isbits(v) || v isa Union{Module, Type, Symbol, Core.TypeName, Method}) && return
        haskey(found, v) && return
        found[v] = (path, name, fields)
        length(fields) >= depth && return
        if v isa Array
            enter(v.ref.mem, path, name, (fields..., :ref, :mem))
        elseif !(v isa Union{String, GenericMemory, Function})
            T = typeof(v)
            for i in 1:nfields(v)
                ismutable(v) && !isconst(T, i) && continue
                isdefined(v, i) && enter(getfield(v, i), path, name, (fields..., fieldname(T, i)))
            end
        end
    end
    function visit(mod::Module)
        mod in seen && return
        push!(seen, mod)
        for name in names(mod; all = true, imported = false)
            isdefined(mod, name) && isconst(mod, name) || continue
            v = getglobal(mod, name)
            if v isa Module
                v !== mod && parentmodule(v) === mod && visit(v)
                continue
            end
            enter(v, fullname(mod), name, ())
        end
    end
    visit(Core)
    visit(Base)
    for mod in collect(values(Base.loaded_modules))
        visit(mod)
    end
    return found
end

# Whether the source of the definition of `m` holds the object `v`. A root of
# the definition has the same index in the roots of the method in each process,
# because the definition adds its roots before any compile adds more.
function apart_in_source(m::Method, @nospecialize(v))
    src = try
        Base.uncompressed_ir(m)
    catch
        return false
    end
    holds(@nospecialize(x)) = x === v || (x isa Expr && any(holds, x.args)) ||
                              (x isa QuoteNode && x.value === v)
    return any(holds, src.code)
end

# The roots of the method definitions that are objects of `targets`: for each
# such object, the key of the method and the index of the root.
function apart_roots(targets::IdDict{Any, Nothing})
    found = IdDict{Any, Tuple{ApartMethod, Int}}()
    isempty(targets) && return found
    rc_visit_entries(Core.methodtable.defs) do entry
        m = entry.func
        m isa Method && isdefined(m, :roots) && m.roots !== nothing || return
        for (i, r) in enumerate(m.roots)
            haskey(targets, r) && !haskey(found, r) && apart_in_source(m, r) && (found[r] = (apart_method_ref(m), i))
        end
    end
    return found
end

# The key of the Julia object of a slot: its kind and up to three parts. A key is
# a named tuple, a type of Base, so that a store reads the same in each process,
# whichever module loaded this code; all keys have this one concrete type, so
# their resolution compiles once.
const ApartKey = NamedTuple{(:kind, :a, :b, :c), Tuple{Symbol, Any, Any, Any}}
apart_keyof(kind::Symbol, a = nothing, b = nothing, c = nothing) = ApartKey((kind, a, b, c))

# The key of a method: its signature, its place (module path, name, file, line,
# number of arguments), and the hash of the compressed source of its definition.
# The signature comes first. The place finds the method when the signature has a
# free type variable, or when a lookup by the signature gives no method with an
# equal signature and the same hash. The hash makes sure that the method is the
# definition that the code was compiled against: a method defined again with
# another body has the same signature and place.
const ApartMethod = NamedTuple{(:sig, :place, :source), Tuple{Any, Tuple, Union{UInt, Nothing}}}
# The hash of the definition of a method, the same in each process that defines
# it from the same text. It reads the uncompressed source: the compressed source
# refers to its roots by the build id of its cache file, which has a random part,
# and it holds a literal string only as the index of a root. A literal value
# enters with its type, a mutable object (a `Box` of a `let` block) only with
# its type, and the flags of the method that change inference enter too. A
# generated function adds the sources of its generator. A method of Core or
# Base in the system image has the hash 0: the settings of the store fix it.
const APART_SOURCE_HASHES = IdDict{Method, UInt}()

function apart_source_hash(m::Method)
    return get!(APART_SOURCE_HASHES, m) do
        top = Base.moduleroot(m.module)
        (top === Core || top === Base) && rc_in_image(m) && return UInt(0)
        root = apart_package_root(m.module)
        h = hash(:apart_method)
        for field in (:nargs, :isva, :nkw, :nospecialize, :constprop, :purity, :nospecializeinfer, :max_varargs)
            isdefined(m, field) && (h = apart_hash_node(getfield(m, field), h, root))
        end
        src = isdefined(m, :source) && m.source !== nothing ? (try
            Base.uncompressed_ir(m)
        catch
            nothing
        end) : nothing
        if src isa Core.CodeInfo
            for field in (:slotnames, :slotflags, :inlining, :constprop, :propagate_inbounds, :nospecializeinfer)
                isdefined(src, field) && (h = apart_hash_node(getfield(src, field), h, root))
            end
            for x in src.code
                h = apart_hash_node(x, h, root)
            end
        end
        if isdefined(m, :generator)
            for gm in methods(something(rc_generator_function(m), m.generator))
                h = hash(apart_source_hash(gm), h)
            end
        end
        h
    end
end

# The values whose `hash` is code of Base alone. The `hash` of each other
# number type is a method of its package, and it can call a library that a
# process of a build did not load, because a process that writes an image runs
# no `__init__` function. So a number of another type enters by its fields,
# or by its bytes when its type is primitive.
const ApartHashedValue = Union{Symbol, String, Char, Bool, Nothing, Int8, Int16, Int32, Int64, Int128, UInt8, UInt16, UInt32,
                               UInt64, UInt128, Float16, Float32, Float64, BigInt, BigFloat}

# The hash of a node of code into `h`, with no part that depends on the process.
# The file of a line node (the generator of a generated function holds the line
# of its method for the code that it makes) enters relative to `root`, the root
# of the package of the method, so that each worktree of the package gives the
# same hash.
function apart_hash_node(@nospecialize(x), h::UInt, root::Union{String, Nothing} = nothing)
    if x isa LineNumberNode
        file = x.file isa Symbol ? apart_relative_file(x.file, root) : x.file
        return hash((x.line, file), hash(:LineNumberNode, h))
    elseif x isa ApartHashedValue
        return hash(x, hash(apart_type_string(typeof(x)), h))
    elseif x isa Type
        return hash(apart_type_string(x), h)
    elseif x isa Module
        return hash(fullname(x), h)
    elseif x isa GlobalRef
        return hash((fullname(x.mod), x.name), h)
    elseif x isa Expr
        h = hash(x.head, h)
        for y in x.args
            h = apart_hash_node(y, h, root)
        end
        return hash(length(x.args), h)
    elseif x isa Union{Vector, Tuple, Core.SimpleVector}
        for y in x
            h = apart_hash_node(y, h, root)
        end
        return hash(length(x), h)
    end
    T = typeof(x)
    h = hash(apart_type_string(T), h)
    (ismutable(x) || isdefined(T, :instance)) && return h
    x isa Number && isprimitivetype(T) && return apart_hash_bytes(x, h)
    for i in 1:nfields(x)
        h = isdefined(x, i) ? apart_hash_node(getfield(x, i), h, root) : hash(:undef, h)
    end
    return h
end

# The hash of the bytes of the value `x` of a primitive type into `h`.
function apart_hash_bytes(@nospecialize(x), h::UInt)
    box = Ref{typeof(x)}(x)
    GC.@preserve box begin
        bytes = Ptr{UInt8}(Base.unsafe_convert(Ptr{typeof(x)}, box))
        for i in 1:sizeof(x)
            h = hash(unsafe_load(bytes, i), h)
        end
    end
    return h
end
# The place of a method: its module path, its name, its file, its line and its
# arguments. The file of a method of a package is relative to the root of the
# package (`@src/x.jl`), so each worktree of a package gives its methods the same
# places.
apart_method_place(m::Method) = (fullname(m.module), m.name, apart_method_file(m), m.line, m.nargs, m.isva)

# The root folder of the package of each top module, with a slash at its end, or
# `nothing` for a module of no package (Core, Base, an anonymous module).
const APART_PACKAGE_ROOTS = IdDict{Module, Union{String, Nothing}}()

function apart_package_root(mod::Module)
    top = Base.moduleroot(mod)
    return get!(APART_PACKAGE_ROOTS, top) do
        # The origins of the packages, read with no lock: the writer calls the
        # provider at its exit.
        origin = get(Base.pkgorigins, Base.PkgId(top), nothing)
        path = origin === nothing ? nothing : origin.path
        path === nothing ? nothing : string(dirname(dirname(path)), "/")
    end
end

apart_method_file(m::Method) = apart_relative_file(m.file, apart_package_root(m.module))

# The names of the source files of the packages in the debug info of the code
# that this process compiles for an image: a file of a package is named by its
# path in the package after `@<name>/<uuid>/` (`jl_set_image_source_paths`). So
# the object of a part does not name the folder of the worktree that compiled
# it, and the lookup of a frame maps the name to the folder of the package in
# the process that runs the code (`Base.fixup_package_path`). The origins of the
# packages are read with no lock, as in `apart_package_root`.
function apart_set_source_names()
    pairs = Tuple{String, String}[]
    for (pkg, origin) in Base.pkgorigins
        (pkg.uuid === nothing || origin.path === nothing) && continue
        push!(pairs, (string(dirname(dirname(origin.path)), "/"), string("@", pkg.name, "/", pkg.uuid, "/")))
    end
    # The longest folder first: a package can lie in the folder of another.
    sort!(pairs; by = p -> (-ncodeunits(p[1]), p[1]))
    map = Core.svec(Iterators.flatten(pairs)...)
    ccall(apart_codegen(:jl_set_image_source_paths), Cvoid, (Any,), map)
    return length(pairs)
end

# The file `file` relative to the root folder `root` (`@src/x.jl`), or `file`
# when it is not in that folder.
function apart_relative_file(file::Symbol, root::Union{String, Nothing})
    root === nothing && return file
    text = String(file)
    return startswith(text, root) ? Symbol("@", SubString(text, ncodeunits(root) + 1)) : file
end
apart_method_ref(m::Method) = ApartMethod((m.sig, apart_method_place(m), apart_source_hash(m)))

# The methods by their place, for the world in which the index was made.
const APART_PLACES = Ref{Any}(nothing)

# The method of `ref`. The types `types` of a method instance, when given,
# choose between methods with one place: a struct has its inner and its outer
# constructor at the line of the struct.
function apart_method(ref::ApartMethod, @nospecialize(types = nothing); source::Bool = true)
    if !Base.has_free_typevars(ref.sig)
        match = Base._which(ref.sig; raise = false)
        match !== nothing && match.method.sig == ref.sig && (!source || apart_source_hash(match.method) == ref.source) &&
            return match.method
    end
    index = APART_PLACES[]
    world = Base.get_world_counter()
    if index === nothing || index[1] != world
        # By the hash of the place: one key type, so the index compiles once.
        places = Dict{UInt, Vector{Method}}()
        rc_visit_entries(Core.methodtable.defs) do entry
            m = entry.func
            m isa Method && entry.max_world == typemax(UInt) &&
                push!(get!(() -> Method[], places, hash(apart_method_place(m))), m)
        end
        index = APART_PLACES[] = (world, places)
    end
    found = get(index[2], hash(ref.place), nothing)
    found === nothing && return nothing
    found = filter(m -> apart_method_place(m) == ref.place && (!source || apart_source_hash(m) == ref.source), found)
    length(found) == 1 && return found[1]
    same = filter(m -> m.sig == ref.sig, found)
    length(same) == 1 && return same[1]
    types === nothing && return nothing
    fits = filter(m -> types <: m.sig, found)
    return length(fits) == 1 ? fits[1] : nothing
end

# The key of the Julia object of a slot, which another process resolves to its
# own object (`apart_value`), or `nothing` for an object that has no key.
# `globals` comes from `apart_globals`, and `roots` from `apart_roots`.
function apart_key(@nospecialize(v), globals = IdDict{Any, Tuple{Tuple, Symbol, Tuple}}(),
                   roots = IdDict{Any, Tuple{ApartMethod, Int}}())
    if v isa Core.MethodInstance
        def = v.def
        def isa Method || return nothing
        return apart_keyof(:mi, v.specTypes, apart_method_ref(def))
    elseif v isa Core.CodeInstance
        mi = Base.Compiler.get_ci_mi(v)
        v.owner === nothing && mi.def isa Method || return nothing
        return apart_keyof(:ci, mi.specTypes, apart_method_ref(mi.def))
    elseif v isa Method
        return apart_keyof(:method, apart_method_ref(v))
    elseif v isa Core.TypeName
        return apart_keyof(:typename, v.wrapper)
    elseif v isa Core.Binding
        ref = v.globalref
        return apart_keyof(:binding, fullname(ref.mod), ref.name, apart_binding_print(ref.mod, ref.name))
    elseif v isa Module
        return apart_keyof(:module, fullname(v))
    elseif v isa Union{Symbol, String, Type} || isbits(v) && !apart_holds_address(typeof(v))
        return apart_keyof(:value, v)
    elseif v isa Function && isdefined(typeof(v), :instance)
        return apart_keyof(:value, v)
    elseif v === Core.methodtable
        # The method table of the edges of a dynamic call: the key that the map
        # of the constants gives, also with no map.
        return apart_keyof(:global, (:Core,), :methodtable, ())
    elseif haskey(globals, v)
        return apart_keyof(:global, globals[v]...)
    elseif haskey(roots, v)
        return apart_keyof(:root, roots[v]..., typeof(v))
    elseif v isa GenericMemory && length(v) == 0
        # The empty memory of a type is one instance of that type.
        return apart_keyof(:empty, typeof(v))
    elseif v isa Union{Regex, Expr}
        # A literal of code: a copy serves it.
        return apart_keyof(:value, v)
    elseif !ismutable(v) && all(i -> !isdefined(v, i) || apart_key(getfield(v, i), globals, roots) !== nothing, 1:nfields(v))
        return apart_keyof(:value, v)
    end
    return nothing
end

# The module of the path `path` (`fullname`): its root is `Core`, `Base`, `Main`
# or a loaded package of that name. `APART_ROOT_MODULES` keeps each root that a
# lookup found: a loaded package stays loaded.
const APART_ROOT_MODULES = Dict{Symbol, Module}(:Core => Core, :Base => Base, :Main => Main)

function apart_module(@nospecialize(path))
    root = get(APART_ROOT_MODULES, path[1], nothing)
    if root === nothing
        for (id, mod) in Base.loaded_modules
            id.name == String(path[1]) && (root = APART_ROOT_MODULES[path[1]] = mod; break)
        end
    end
    root === nothing && return nothing
    mod = root
    for i in 2:length(path)
        # A module that no binding holds (an anonymous module) has no path.
        name = path[i]
        name isa Symbol && isdefined(mod, name) || return nothing
        mod = getfield(mod, name)
        mod isa Module || return nothing
    end
    return mod
end

# The specialization of the method `ref` for exactly the types `types`, with no
# dispatch: a dispatch caches its answer, and the types of an edge can be
# abstract. With `source = false`, the method can have another body.
function apart_mi(@nospecialize(types), ref::ApartMethod; source::Bool = true)
    m = apart_method(ref, types; source)
    m isa Method || return nothing
    ti, env = ccall(:jl_type_intersection_with_env, Any, (Any, Any), types, m.sig)::Core.SimpleVector
    ti === Union{} && return nothing
    mi = Base.specialize_method(m, types, env)
    return mi isa Core.MethodInstance ? mi : nothing
end

# The object of this process for the key `key`, or `nothing` when it has none.
function apart_value(key::ApartKey)
    kind = key.kind
    if kind === :mi
        return apart_mi(key.a, key.b)
    elseif kind === :binding
        mod = apart_module(key.a)
        mod isa Module || return nothing
        # The binding must hold what it held at the compile.
        key.c === nothing || apart_binding_print(mod, key.b) == key.c || return nothing
        return ccall(:jl_get_module_binding, Ref{Core.Binding}, (Any, Any, Cint), mod, key.b, true)
    elseif kind === :module
        return apart_module(key.a)
    elseif kind === :method
        return apart_method(key.a)
    elseif kind === :typename
        return key.a isa UnionAll || key.a isa DataType ? Base.unwrap_unionall(key.a).name : nothing
    elseif kind === :global
        mod = apart_module(key.a)
        mod isa Module && isdefined(mod, key.b) || return nothing
        v = getglobal(mod, key.b)
        for field in key.c
            isdefined(v, field) || return nothing
            v = getfield(v, field)
        end
        return v
    elseif kind === :root
        m = apart_method(key.a)
        m isa Method && isdefined(m, :roots) && m.roots !== nothing && key.b <= length(m.roots) || return nothing
        v = m.roots[key.b]
        return typeof(v) === key.c ? v : nothing
    elseif kind === :empty
        v = key.a(undef, 0)
        return v === key.a(undef, 0) ? v : nothing
    elseif kind === :ci
        mi = apart_value(apart_keyof(:mi, key.a, key.b))
        mi isa Core.MethodInstance || return nothing
        world = Base.get_world_counter()
        ci = apart_cached(mi, world)
        ci === nothing && (ci = Base.invoke_in_typeinf_world(Base.Compiler.typeinf_ext, Base.Compiler.NativeInterpreter(world), mi,
                                                                       Base.Compiler.SOURCE_MODE_NOT_REQUIRED))
        return ci isa Core.CodeInstance ? ci : nothing
    end
    return key.a
end


# The record of what compiled code reads beside its edges.
#
# The check of the loader assumes that a cache file and the package that loads
# come from the same sources, because a cache file holds the checksums of its
# source files. The store has no such tie: the compile and the install can see
# other sources. So the record holds what the code took from its sources and
# from the build:
# - the settings of the store: the build of Julia, the CPU and its features
#   (the code is for the target of the JIT of the compile), and the flags that
#   change code;
# - for each function, each global that the source of its method reads, and
#   that the sources of the methods of its edges read: inference folds a
#   constant into the code, and an inlined callee brings its globals with it;
#   a global of Core or Base is fixed by the system image of the settings;
# - the definition of each type that a key or a record names, and of each type
#   that such a definition uses: a struct defined again keeps its name, so a
#   key of a type finds the new definition. A type of Core or Base is fixed.
# Each print is text that does not depend on the names that `Main` sees.

# The settings of a process that change its code.
# Whether the parts that this process names now are those of a system image
# (`apart_for_image!`).
const APART_FOR_IMAGE = Ref(false)

"""
    apart_for_image!(system_image::Bool)

Say for which kind of product this process names its parts from now on: a
system image, or a package file and a running process. The kind is one of the
settings of a store, so a part serves only the kind of product whose writer
made it.

The reason is a fault that is open: a part that a package writer makes can call
a function under a name with a suffix (`japart_<hash>.2`), which the package
writer resolves by an alias and which a system image does not define, so an
image that takes such a part does not load.
"""
function apart_for_image!(system_image::Bool)
    APART_FOR_IMAGE[] == system_image && return nothing
    APART_FOR_IMAGE[] = system_image
    APART_SETTINGS_HASH[] = nothing
    empty!(APART_PART_NAMES)
    return nothing
end

# The system image that the settings of this process name; `nothing` for the
# system image of the process. A function of that system image has its code in
# each process of the store, and each other function has a part. A process that
# starts from an image of a product is no process of the stock system image, so
# it names the system image that the parts of the product were made with
# (`image_resume!`): each function then keeps the name of its part.
const APART_SYSTEM_IMAGE = Ref{Union{UInt128, Nothing}}(nothing)

function apart_settings()
    flags = Base.CacheFlags()
    system_image = APART_SYSTEM_IMAGE[]
    # The name of the processor comes from the runtime, not from `Sys.CPU_NAME`:
    # a process that writes an image empties that global before it calls the
    # provider (`Sys.__uninit_build`), and a process that forks for the write
    # does not.
    return (julia = string(VERSION), commit = Base.GIT_VERSION_INFO.commit,
            system_image = system_image === nothing ? Base.module_build_id(Base) : system_image,
            cpu = ccall(:jl_get_cpu_name, Ref{String}, ()),
            features = ccall(:jl_get_cpu_features, Ref{String}, ()), debug_level = flags.debug_level,
            check_bounds = flags.check_bounds, inline = flags.inline, opt_level = flags.opt_level,
            coverage = flags.coverage,
            # the debug info names a source file of a package relative to it
            # (`apart_set_source_names`)
            source_names = :package,
            # the kind of product of the parts (`apart_for_image!`)
            image = APART_FOR_IMAGE[])
end

# The text of a type by the full paths of its type names. `APART_TYPE_STRINGS`
# keeps the text of each type object: the names of the parts take the text of
# each type many times.
const APART_TYPE_STRINGS = IdDict{Any, String}()

# The kind of `Type{T}` on Julia master (`Core.TypeEgal`, with the field `T`); on
# a Julia with no such kind, `Type{T}` is a `DataType`.
const APART_TYPE_EGAL = isdefined(Core, :TypeEgal) ? getfield(Core, :TypeEgal) : Union{}

function apart_type_string(@nospecialize(t))
    t isa Type || return apart_value_string(t)
    text = get(APART_TYPE_STRINGS, t, nothing)
    text === nothing || return text
    return APART_TYPE_STRINGS[t] = apart_type_text(t)
end

function apart_type_text(@nospecialize(t))
    if t isa DataType
        name = string(join(fullname(t.name.module), "."), ".", t.name.name)
        isempty(t.parameters) && return name
        return string(name, "{", apart_join_types(t.parameters), "}")
    elseif t isa UnionAll
        return string(apart_type_string(t.body), " where ", apart_typevar_string(t.var))
    elseif t isa Union
        return string("Union{", apart_join_types(Base.uniontypes(t)), "}")
    elseif t isa TypeVar
        return string(t.name)
    elseif t isa Core.TypeofVararg
        return string("Vararg{", isdefined(t, :T) ? apart_type_string(t.T) : "",
                      isdefined(t, :N) ? string(",", apart_type_string(t.N)) : "", "}")
    elseif t === Union{}
        return "Union{}"
    elseif t isa APART_TYPE_EGAL
        return string("Core.Type{", apart_type_string(getfield(t, :T)), "}")
    end
    return string(t)
end
# The texts of the types `ts`, with a comma between them.
function apart_join_types(ts)
    io = IOBuffer()
    for (i, x) in enumerate(ts)
        i > 1 && print(io, ",")
        print(io, apart_type_string(x))
    end
    return String(take!(io))
end

apart_typevar_string(v::TypeVar) = string(apart_type_string(v.lb), "<:", v.name, "<:", apart_type_string(v.ub))

# The text of a value, as far as inference can fold it: each field of an
# immutable value, and each `const` field of a mutable value.
function apart_value_string(@nospecialize(v), depth::Int = 0)
    v isa Type && return apart_type_string(v)
    v isa Module && return string("module ", join(fullname(v), "."))
    v isa Union{Symbol, String, Bool, Char, Nothing, Base.BitInteger, Base.IEEEFloat} &&
        return string(apart_type_string(typeof(v)), "(", repr(v), ")")
    T = typeof(v)
    text = apart_type_string(T)
    (isdefined(T, :instance) || v isa Union{Array, GenericMemory}) && return text
    depth >= 4 && return string(text, "(...)")
    fields = String[]
    for i in 1:nfields(v)
        ismutable(v) && !isconst(T, i) && continue
        push!(fields, isdefined(v, i) ? apart_value_string(getfield(v, i), depth + 1) : "#undef")
    end
    return string(ismutable(v) ? "mutable " : "", text, "(", join(fields, ","), ")")
end

# The text of the binding of `name` in `mod`: its owner, and the value of a
# constant or the declared type of a global.
function apart_binding_print(mod::Module, name::Symbol)
    isdefinedglobal(mod, name) || return "undefined"
    # An implicit import that more than one module offers has no owner.
    owner = try
        join(fullname(Base.binding_module(mod, name)), ".")
    catch
        return "ambiguous"
    end
    isconst(mod, name) && return string(owner, " const ", apart_value_string(getglobal(mod, name)))
    return string(owner, " global ", apart_type_string(Core.get_binding_type(mod, name)))
end

# The globals that the sources of methods read, each once in a table of a part.
struct ApartReads
    by_method::IdDict{Method, Vector{Int}}
    index::Dict{Tuple{Tuple, Symbol}, Int}
    globals::Vector{Tuple{Tuple, Symbol, String}}
end
ApartReads() = ApartReads(IdDict{Method, Vector{Int}}(), Dict{Tuple{Tuple, Symbol}, Int}(), Tuple{Tuple, Symbol, String}[])

# The indexes in the table of `reads` of the globals that the source of `m` reads.
function apart_method_globals!(reads::ApartReads, m::Method)
    return get!(reads.by_method, m) do
        found = Int[]
        src = try
            Base.uncompressed_ir(m)
        catch
            nothing
        end
        src isa Core.CodeInfo || return found
        function visit(@nospecialize(x))
            if x isa GlobalRef
                # A global of Core or Base is fixed by the system image of the
                # settings, which the name of each part holds.
                apart_fixed_module(x.mod) && return
                key = (fullname(x.mod), x.name)
                i = get!(reads.index, key) do
                    push!(reads.globals, (key..., apart_binding_print(x.mod, x.name)))
                    length(reads.globals)
                end
                i in found || push!(found, i)
            elseif x isa Expr
                foreach(visit, x.args)
            elseif x isa Union{Core.ReturnNode, Core.GotoIfNot, Core.PiNode, Core.UpsilonNode, Core.EnterNode}
                for i in 1:nfields(x)
                    isdefined(x, i) && visit(getfield(x, i))
                end
            elseif x isa Union{Core.PhiNode, Core.PhiCNode}
                foreach(i -> isassigned(x.values, i) && visit(x.values[i]), eachindex(x.values))
            end
        end
        foreach(visit, src.code)
        found
    end
end

# The globals of the function of the code instance `ci`: those of its method and
# those of the methods of its edges.
function apart_ci_globals!(reads::ApartReads, ci::Core.CodeInstance)
    mi = Base.Compiler.get_ci_mi(ci)
    found = mi.def isa Method ? copy(apart_method_globals!(reads, mi.def)) : Int[]
    isdefined(ci, :edges) || return found
    for e in ci.edges
        e isa Core.CodeInstance && (e = Base.Compiler.get_ci_mi(e))
        e isa Core.MethodInstance && e.def isa Method || continue
        for i in apart_method_globals!(reads, e.def)
            i in found || push!(found, i)
        end
    end
    return found
end

# Whether a type name is fixed by the build of Julia.
apart_fixed_typename(tn::Core.TypeName) = tn.module === Core || tn.module === Base

# Whether the globals of a module are fixed by the system image: a module of Core
# or of Base.
apart_fixed_module(m::Module) = (root = Base.moduleroot(m); root === Core || root === Base)

# Call `f` for each type name that the key, the record or the type `x` names, but
# those of Core and Base.
function apart_each_typename(f, @nospecialize(x))
    if x isa Union{Type, TypeVar, Core.TypeofVararg}
        for tn in apart_typenames_of(x)
            f(tn)
        end
    elseif x isa ApartKey
        apart_each_typename(f, x.a)
        apart_each_typename(f, x.b)
        apart_each_typename(f, x.c)
    elseif x isa ApartMethod
        apart_each_typename(f, x.sig)
    elseif x isa Union{Tuple, NamedTuple, Vector{Any}}
        for y in x
            apart_each_typename(f, y)
        end
    elseif !(x isa Union{Nothing, Symbol, String, Number, Module})
        apart_each_typename(f, typeof(x))
    end
end

# The type names that the type `t` names, but those of Core and Base, each once.
# `APART_TYPE_TYPENAMES` keeps them for each type object of the process: the
# records of the parts name the same types many times.
const APART_TYPE_TYPENAMES = IdDict{Any, Vector{Core.TypeName}}()

function apart_typenames_of(@nospecialize(t))
    found = get(APART_TYPE_TYPENAMES, t, nothing)
    found === nothing || return found
    found = Core.TypeName[]
    stack = Any[t]
    while !isempty(stack)
        x = pop!(stack)
        if x isa DataType
            apart_fixed_typename(x.name) || x.name in found || push!(found, x.name)
            for p in x.parameters
                push!(stack, p)
            end
        elseif x isa UnionAll
            push!(stack, x.var)
            push!(stack, x.body)
        elseif x isa Union
            push!(stack, x.a)
            push!(stack, x.b)
        elseif x isa TypeVar
            push!(stack, x.lb)
            push!(stack, x.ub)
        elseif x isa Core.TypeofVararg
            isdefined(x, :T) && push!(stack, x.T)
            isdefined(x, :N) && push!(stack, x.N)
        elseif x isa APART_TYPE_EGAL
            push!(stack, getfield(x, :T))
        elseif !(x isa Union{Type, Nothing, Symbol, String, Number, Module})
            # A value as a parameter of a type: the types of its own.
            push!(stack, typeof(x))
        end
    end
    APART_TYPE_TYPENAMES[t] = found
    return found
end

# Call `f` for each type name that the definition of `tn` uses: the bounds of
# its parameters, its supertype and the types of its fields.
function apart_each_definition_typename(f, tn::Core.TypeName)
    w = tn.wrapper
    while w isa UnionAll
        apart_each_typename(f, w.var.lb)
        apart_each_typename(f, w.var.ub)
        w = w.body
    end
    w isa DataType || return
    apart_each_typename(f, w.super)
    if isdefined(w, :types)
        for t in w.types
            apart_each_typename(f, t)
        end
    end
end

# The text of the definition of a type: its parameters, its kind, its supertype
# and its fields. A definition does not change, so `APART_TYPE_PRINTS` keeps the
# text of each complete one: each record names the types that it uses again.
const APART_TYPE_PRINTS = IdDict{Core.TypeName, String}()

function apart_typename_print(tn::Core.TypeName)
    print = get(APART_TYPE_PRINTS, tn, nothing)
    print === nothing || return print
    print = apart_typename_text(tn)
    w = Base.unwrap_unionall(tn.wrapper)
    (w isa DataType && !isdefined(w, :types)) || (APART_TYPE_PRINTS[tn] = print)
    return print
end

function apart_typename_text(tn::Core.TypeName)
    w = tn.wrapper
    vars = String[]
    while w isa UnionAll
        push!(vars, apart_typevar_string(w.var))
        w = w.body
    end
    w isa DataType || return apart_type_string(tn.wrapper)
    kind = ismutabletype(w) ? "mutable" : isabstracttype(w) ? "abstract" :
           isprimitivetype(w) ? string("primitive ", sizeof(w)) : "struct"
    fields = String[]
    if isdefined(w, :types)
        for i in 1:length(w.types)
            name = i <= length(tn.names) ? tn.names[i] : Symbol(i)
            push!(fields, string(name, ismutabletype(w) && isconst(w, i) ? " const" : "", "::",
                                 apart_type_string(w.types[i])))
        end
    end
    return string(join(vars, ","), "|", kind, "|", apart_type_string(w.super), "|", join(fields, ";"))
end

# The path of a type name, kept for each type name of the process.
const APART_TYPENAME_PATHS = IdDict{Core.TypeName, String}()
apart_typename_path(tn::Core.TypeName) =
    get!(() -> string(join(fullname(tn.module), "."), ".", tn.name), APART_TYPENAME_PATHS, tn)

# The type names that the definition of `tn` uses, once for each, kept for each
# complete definition of the process.
const APART_DEFINITION_TYPENAMES = IdDict{Core.TypeName, Vector{Core.TypeName}}()

function apart_definition_typenames(tn::Core.TypeName)
    found = get(APART_DEFINITION_TYPENAMES, tn, nothing)
    found === nothing || return found
    found = Core.TypeName[]
    apart_each_definition_typename(t -> (t in found || push!(found, t)), tn)
    w = Base.unwrap_unionall(tn.wrapper)
    (w isa DataType && !isdefined(w, :types)) || (APART_DEFINITION_TYPENAMES[tn] = found)
    return found
end

# The definitions of the types that `x` names, and of the types that those
# definitions use, into `types` by the path of each type name. Each record has
# its own `types` and `seen`, so that a record is checked alone.
function apart_record_types!(types::Dict{String, Vector{String}}, seen::IdDict{Core.TypeName, Nothing}, @nospecialize(x))
    function enter(tn::Core.TypeName)
        (apart_fixed_typename(tn) || haskey(seen, tn)) && return
        seen[tn] = nothing
        prints = get!(() -> String[], types, apart_typename_path(tn))
        print = apart_typename_print(tn)
        print in prints || push!(prints, print)
        apart_each_definition_typename(enter, tn)
    end
    apart_each_typename(enter, x)
end

# Whether the definition of each type that `x` names, in this process, is one of
# those that the compile recorded, with the types that the definition uses.
# `memo` keeps the answer of each type name for the one record of `types`.
function apart_types_hold(types::Dict{String, Vector{String}}, memo::IdDict{Core.TypeName, Bool}, @nospecialize(x))
    function holds(tn::Core.TypeName)
        apart_fixed_typename(tn) && return true
        haskey(memo, tn) && return memo[tn]
        memo[tn] = true   # a type that uses itself
        prints = get(types, apart_typename_path(tn), nothing)
        answer = prints !== nothing && apart_typename_print(tn) in prints
        if answer
            for t in apart_definition_typenames(tn)
                answer &= holds(t)
            end
        end
        memo[tn] = answer
        return answer
    end
    answer = true
    apart_each_typename(tn -> (answer &= holds(tn)), x)
    return answer
end

# The name of the function of a code instance in a store of parts: its interface,
# by the settings of the process, the place of its method, its types and its
# return type. So a part that calls the function links to the part of the same
# function from another compile, also of another body, a return type with another
# calling convention does not link, each worktree of the same code names the part
# the same, and parts of other settings never share a name. The versions of a
# name keep its bodies apart. `APART_PART_NAMES` keeps the name of each code
# instance of the process.
const APART_PART_NAMES = IdDict{Core.CodeInstance, String}()

function apart_part_name(ci::Core.CodeInstance)
    name = get(APART_PART_NAMES, ci, nothing)
    name === nothing || return name
    mi = Base.Compiler.get_ci_mi(ci)
    def = mi.def
    place = def isa Method ? apart_method_place(def) : (string(def),)
    identity = (apart_settings_hash(), place, apart_type_string(mi.specTypes), apart_type_string(ci.rettype))
    return APART_PART_NAMES[ci] = string("japart_", string(hash(identity); base = 16))
end

# The hash of the settings of this process, which do not change while it runs.
# It belongs to one process: the workload that runs when this package compiles
# empties it at its end, so that the package file holds no hash of the settings
# of the process that compiled it.
const APART_SETTINGS_HASH = Ref{Union{UInt, Nothing}}(nothing)

# Empty the caches of the code of this file. A system image saves each object
# that a global reaches, so the writer of an image empties them when the
# provider is done, and the image holds none of them.
function apart_forget_caches!()
    foreach(empty!, (APART_SOURCE_HASHES, APART_PACKAGE_ROOTS, APART_TYPE_STRINGS, APART_TYPE_TYPENAMES,
                     APART_TYPE_PRINTS, APART_TYPENAME_PATHS, APART_DEFINITION_TYPENAMES, APART_PART_NAMES))
    APART_PLACES[] = nothing
    return nothing
end

function apart_settings_hash()
    h = APART_SETTINGS_HASH[]
    h === nothing || return h
    return APART_SETTINGS_HASH[] = hash(apart_settings())
end

"""
    compile_apart(mis; file, product = "apart") -> NamedTuple

Infer each method instance of `mis` and the code that it calls, compile each
function into an object of its own (a part), and write the parts with their
records to the store folder `file`, with the manifest of `product`. A call of a
part to another function of the store is a symbol that the install links, as a
direct call between the parts of a stock image is. Answer the counts and the
times.
"""
function compile_apart(mis::Vector{Core.MethodInstance}; file::String, product::String = "apart")
    C = Base.Compiler
    world = Base.get_world_counter()
    t_globals = @elapsed globals = apart_globals()
    t_infer = @elapsed codeinfos = C.typeinf_ext_toplevel(collect(Any, mis), UInt[world], C.TRIM_NO, false)[1]
    pairs = apart_pairs(codeinfos)
    cis = Any[p[1] for p in pairs]
    names = Any[apart_part_name(ci) for ci in cis]
    kept, in_system_image = apart_choose_parts(pairs, names)
    # Each part goes to its files in the store as soon as it is made.
    changed = Ref(0)
    t_round_trip = Ref(0.0)
    sink = function (part)
        t = time_ns()
        c, version = apart_store_part!(file, part)
        changed[] += c
        t_round_trip[] += (time_ns() - t) / 1e9
        return apart_part_summary(file, part, version)
    end
    r = apart_emit_parts(pairs[kept], names[kept], cis, names, globals; sink)
    apart_write_manifest(file, product; settings = apart_settings(), root = nothing,
                         parts = [(p.name, p.version) for p in r.parts],
                         counts = (held = 0, new = length(r.parts), round_trip_changes = changed[]))
    return (parts = length(r.parts), in_system_image = in_system_image, calls = sum(p -> length(p.calls), r.parts; init = 0),
            round_trip_changes = changed[], slots = sum(p -> p.slots, r.parts; init = 0),
            keyless = sum(p -> p.keyless, r.parts; init = 0),
            blocked = count(p -> p.keyless > 0, r.parts), keyless_types = r.keyless_types,
            root_keys = r.root_keys, bytes = sum(p -> p.bytes, r.parts; init = 0),
            globals_read = length(r.reads.globals),
            infer_seconds = t_infer, emit_seconds = r.emit_seconds, globals_seconds = t_globals,
            keys_seconds = r.keys_seconds, reads_seconds = r.reads_seconds, round_trip_seconds = t_round_trip[])
end

# The code instances of a list of code (as the bridge of the compiler answers
# it), each with its source. The list can also hold the aliases of C-callable
# functions, as one item each, which a part does not take.
function apart_pairs(codeinfos::Vector{Any})
    pairs = Any[]
    i = 1
    while i <= length(codeinfos)
        if codeinfos[i] isa Core.CodeInstance
            push!(pairs, Any[codeinfos[i], codeinfos[i + 1]])
            i += 2
        else
            i += 1
        end
    end
    return pairs
end

# The indexes of the code instances that get a part, and the count of the
# functions of the system image. The list can hold two code instances of one
# method instance: one part serves both, and a call to either links to it. A
# function of the system image, which the settings of the store fix, gets no
# part: a call to it links to the code that each process has, by the record of
# the callee in the record of its caller.
function apart_choose_parts(pairs, names)
    first_of = Dict{String, Int}()
    kept = Int[]
    existing = 0
    for k in eachindex(names)
        haskey(first_of, names[k]) && continue
        first_of[names[k]] = k
        ci = pairs[k][1]::Core.CodeInstance
        if apart_in_system_image(ci)
            existing += 1
        else
            push!(kept, k)
        end
    end
    return kept, existing
end

"""
    apart_emit_parts(pairs, own, cis, names, globals; reads, sink, batch, threads)

Compile the code instance and source of each `pairs[k]` into an object of its
own with the name `own[k]`, with the names `names` of the code instances `cis`
for its calls, and make the record of each part, with the globals that its code
reads by value, the records of the functions that it calls, and the definitions
of the types that it names. `reads` is the table of the globals that the records
read, which can already hold others. The work goes in batches of `batch` parts: the roots of
the definitions are looked up once for each batch. With a `sink`, each part goes
to `sink(part)` as soon as it is made, and the answer keeps what the sink answers
in place of the part, so no object stays in memory. The optimization and the
machine code of the objects run on `threads` threads (`apart_threads()` for 0),
in groups of 32 objects for each thread: a call makes the code of its group on
the thread of the caller, then the threads compile it, so a larger group keeps
the threads busy for longer and holds more modules at the same time. Answer the
parts, the tables and the times.
"""
function apart_emit_parts(pairs, own, cis, names, globals; reads = ApartReads(),
                          sink = nothing, batch::Int = 2000, threads::Int = 0)
    threads = threads > 0 ? threads : apart_threads()
    apart_set_source_names()
    # The code instance of each name, for the records of the callees.
    ci_of = Dict{String, Any}()
    for (ci, name) in zip(cis, names)
        haskey(ci_of, name) || (ci_of[name] = ci)
    end
    chunk = 32 * threads
    world = Base.get_world_counter()
    parts = Any[]
    keyless_types = Dict{String, Int}()
    root_keys = 0
    t_emit = t_keys = t_reads = 0.0
    for range in Iterators.partition(eachindex(pairs), batch)
        emitted = Vector{Any}(undef, length(range))
        t_emit += @elapsed for js in Iterators.partition(eachindex(range), chunk)
            items = Any[Core.svec(pairs[range[j]], Core.svec(own[range[j]], cis, names)) for j in js]
            objects = ccall(apart_codegen(:jl_emit_objects), Any, (Any, Int32), items, Int32(threads))
            for (i, j) in enumerate(js)
                emitted[j] = objects[i]
            end
        end
        # The objects with no key of a global look for a root of a definition.
        t_keys += @elapsed begin
            targets = IdDict{Any, Nothing}()
            for o in emitted, v in o[2]
                apart_key(v, globals) === nothing && (targets[v] = nothing)
            end
            roots = apart_roots(targets)
        end
        root_keys += length(roots)
        for (j, k) in enumerate(range)
            object, slots, functions, calls = emitted[j]
            emitted[j] = nothing
            keys = Any[apart_key(v, globals, roots) for v in slots]
            for (key, v) in zip(keys, slots)
                key === nothing || continue
                keyless_types[string(typeof(v))] = get(keyless_types, string(typeof(v)), 0) + 1
                @debug "CompilerServer: an object of a slot has no key" part = own[k] type = typeof(v) object = first(repr(v), 300)
            end
            entries = Any[]
            types = Dict{String, Vector{String}}()
            part_calls = Tuple{String, Int32}[(String(c[3]), Int32(c[2])) for c in calls]
            call_names = Set{String}(first(c) for c in part_calls)
            t_reads += @elapsed begin
                for f in functions
                    e = apart_entry(f, globals, roots, reads, call_names, world)
                    push!(entries, apart_entry_of(merge(e, (globals = Tuple{Tuple, Symbol, String}[reads.globals[i] for i in e.globals],))))
                end
                seen = IdDict{Core.TypeName, Nothing}()
                apart_record_types!(types, seen, keys)
                for e in entries
                    apart_record_types!(types, seen, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
                end
            end
            # The identity of the code of the function of the part: the one of
            # its entry, which the check of the record can take out.
            own_ci = pairs[k][1]::Core.CodeInstance
            identity = nothing
            for (f, e) in zip(functions, entries)
                f[1] === own_ci && (identity = e.deep; break)
            end
            identity === nothing && (identity = UInt64(apart_code_identity(own_ci, call_names, world)))
            part = (name = own[k], object = Vector{UInt8}(object), keys = keys, entries = entries,
                    calls = part_calls, callees = apart_callees(part_calls, ci_of), types = types,
                    identity = identity::UInt64)
            push!(parts, sink === nothing ? part : sink(part))
        end
    end
    return (parts = parts, reads = reads,
            keyless_types = keyless_types, root_keys = root_keys,
            emit_seconds = t_emit, keys_seconds = t_keys, reads_seconds = t_reads)
end

# The records of the functions that a part calls, for the link of a later build
# that does not compile them: the name, the method instance by its types and its
# method, and the return type of each one with a method.
function apart_callees(calls, ci_of::Dict{String, Any})
    callees = Any[]
    for (name, _) in calls
        ci = get(ci_of, name, nothing)
        ci isa Core.CodeInstance || continue
        mi = Base.Compiler.get_ci_mi(ci)
        mi.def isa Method || continue
        push!(callees, ApartCallee((name, mi.specTypes, apart_method_ref(mi.def), ci.rettype)))
    end
    return callees
end

# The count of the threads that this process can run at the same time: the
# processors that it may use.
function apart_threads()
    n = try
        Int(ccall(:uv_available_parallelism, Cuint, ()))
    catch
        Sys.CPU_THREADS
    end
    return max(1, n)
end

# Whether a value of the plain bits type `T` holds an address: an address is one
# of a process, so a value with one has no key.
function apart_holds_address(@nospecialize(T))
    T <: Union{Ptr, Cstring, Cwstring} && return true
    T isa DataType || return false
    for i in 1:fieldcount(T)
        apart_holds_address(fieldtype(T, i)) && return true
    end
    return false
end

# `x` in the format of a store and read back, as `Some`, or `nothing` when the
# format can not hold `x` or `x` does not read back (a type of an anonymous
# module).
function apart_round_trip(@nospecialize(x))
    try
        return Some{Any}(apart_decode(apart_encode(x)))
    catch
        return nothing
    end
end

# Read the records of the callees of a part back from a stream, and take out
# each one whose types do not read back: a call to that function then links only
# to a part of the same build, else the part does not link. Answer the count of
# the records taken out.
function apart_check_callees!(callees)
    before = length(callees)
    back = apart_round_trip(callees)
    if back === nothing
        keepat!(callees, Bool[apart_round_trip(x) !== nothing for x in callees])
        back = apart_round_trip(callees)
    end
    back = something(back::Some{Any})
    keep = [apart_same(x.types, y.types) && apart_same(x.sig, y.sig) for (x, y) in zip(callees, back)]
    keepat!(callees, keep)
    return before - length(callees)
end

# Whether the part `y` of a key or a record, read back from a stream, is the
# part `x`. A method compares by its place; a type by type equality, so a type
# with a free type variable is never the same; a struct by its fields; an
# array by its elements. A value of a bits type that is no value of Base
# (`ApartHashedValue`) compares by its bits: its `isequal` is a method of its
# package, which can call a library that a process of a build did not load.
function apart_same(@nospecialize(x), @nospecialize(y))
    if x isa ApartMethod
        return y isa ApartMethod && x.place == y.place && x.source == y.source
    elseif x isa Type
        return y isa Type && x == y
    elseif typeof(x) !== typeof(y)
        return false
    elseif x isa Union{Tuple, ApartKey} || !(ismutable(x) || isbits(x) || x isa Union{Symbol, String})
        # A loop, not a closure: a closure over `x` would compile for each type.
        for i in 1:nfields(x)
            isdefined(x, i) == isdefined(y, i) || return false
            isdefined(x, i) && !apart_same(getfield(x, i), getfield(y, i)) && return false
        end
        return true
    elseif x isa ApartHashedValue
        return isequal(x, y)
    elseif isbits(x)
        return x === y
    elseif x isa Array
        size(x) == size(y) || return false
        for i in eachindex(x)
            isassigned(x, i) == isassigned(y, i) || return false
            isassigned(x, i) && !apart_same(x[i], y[i]) && return false
        end
        return true
    end
    return isequal(x, y)
end

# Read the record of a part back from a stream, and take out what does not read
# back the same: such a key becomes no key, such an entry goes, so its code
# instance compiles with the JIT, and such a callee goes. A key or an entry that a stream can not hold or
# read back goes first. Answer the count of the changes and the bytes of the
# record that a store holds, which has one more field: `interface`, whether the
# format holds the interface of the function of the record.
function apart_check_record!(p)
    changed = apart_check_callees!(p.callees)
    own = isempty(p.entries) ? nothing : p.entries[1]
    changed += apart_check_fields!(p)
    # A record whose entry of its function went: whether the format holds the
    # interface of that function.
    interface = own === nothing || (!isempty(p.entries) && p.entries[1] === own) || apart_interface_reads_back(own)
    return changed, apart_serialized(merge(p, (interface = interface,)))
end

# Whether the format of a store holds the interface of the function of the entry
# `e`: its types, the signature of its method and its return type. The name of a
# part fixes them, so each part of that name has the answer of this one.
function apart_interface_reads_back(e)
    back = apart_round_trip((e.types, e.sig, e.rettype))
    back === nothing && return false
    types, sig, rettype = something(back::Some{Any})
    return apart_same(e.types, types) && apart_same(e.sig, sig) && (apart_same(e.rettype, rettype) || apart_boxed(e.rettype))
end

function apart_check_fields!(p)
    changed = 0
    back = apart_round_trip(p)
    if back === nothing
        for i in eachindex(p.keys)
            (p.keys[i] === nothing || apart_round_trip(p.keys[i]) !== nothing) && continue
            @debug "CompilerServer: the format of a store can not hold a key of a slot" part = p.name key = p.keys[i]
            p.keys[i] = nothing
            changed += 1
        end
        keep = Bool[apart_round_trip(e) !== nothing for e in p.entries]
        for (e, k) in zip(p.entries, keep)
            k || @debug "CompilerServer: the format of a store can not hold an entry" part = p.name types = e.types
        end
        changed += count(!, keep)
        keepat!(p.entries, keep)
        back = apart_round_trip(p)
        back === nothing && error("the record of the part $(p.name) does not read back from a stream")
    end
    q = something(back::Some{Any})
    for i in eachindex(p.keys)
        (p.keys[i] === nothing || apart_same(p.keys[i], q.keys[i])) && continue
        @debug "CompilerServer: a key of a slot does not read back" part = p.name key = p.keys[i]
        p.keys[i] = nothing
        changed += 1
    end
    keep = trues(length(p.entries))
    for (j, (e, f)) in enumerate(zip(p.entries, q.entries))
        if !all(field -> apart_same(getfield(e, field), getfield(f, field)), (:types, :sig, :const_key))
            @debug "CompilerServer: an entry does not read back" part = p.name types = e.types sig = e.sig const_key = e.const_key
            keep[j] = false
            changed += 1
            continue
        end
        # A return type that returns a box widens to `Any`: the code returns a
        # box either way, and the inference of a caller is only less exact.
        # Inference can give a type with a free type variable, which never
        # reads back equal.
        for field in (:rettype, :exctype)
            apart_same(getfield(e, field), getfield(f, field)) && continue
            if apart_boxed(getfield(e, field)) && e.const_flags == 0
                p.entries[j] = apart_entry_of(merge(p.entries[j], NamedTuple{(field,)}((Any,))))
                e = p.entries[j]
                changed += 1
            else
                @debug "CompilerServer: a type of an entry does not read back" part = p.name types = e.types field type = getfield(e, field)
                keep[j] = false
                changed += 1
            end
        end
        keep[j] || continue
        for i in eachindex(e.edges)
            e.edges[i] === nothing || apart_same(e.edges[i], f.edges[i]) || (e.edges[i] = nothing; changed += 1)
        end
    end
    keepat!(p.entries, keep)
    return changed
end

# The record of a function, and the record of a callee: each with one concrete
# type, so that the code that reads them compiles once, in the package file of
# this package.
const ApartEntry = NamedTuple{(:types, :sig, :rettype, :exctype, :const_flags, :const_key, :effects, :edges,
                               :globals, :api, :invoke, :specptr, :deep),
                              Tuple{Any, Any, Any, Any, Int32, Any, UInt32, Vector{Any}, Any, Int32, String, String,
                                    UInt64}}
apart_entry_of(@nospecialize(e::NamedTuple)) =
    ApartEntry((e.types, e.sig, e.rettype, e.exctype, e.const_flags, e.const_key, e.effects, e.edges, e.globals,
                e.api, e.invoke, e.specptr, e.deep))

"""
    apart_code_identity(ci, calls, world) -> UInt

The identity of the machine code of the code instance `ci`, whose code calls
the names `calls`: the name of its part, the hash of the source of its method,
and for each edge to a code instance:

- the interface of a callee that the code calls by its name and does not inline:
  its name (which holds its return type), its effects and its exception type;
- else the identity of the callee in depth, by the same rule: the code inlined
  the callee or took a result of it, and the code of the callee can change with
  its own callees while its source stays the same.

The callees that the code inlined are the frames of its debug information. The
code of Core and Base for types of Core and Base is fixed by the system image of
the settings. The back edge of a cycle takes the name and the source alone. The
callee of an edge to a method instance is its code instance of the world `world`.
"""
function apart_code_identity(ci::Core.CodeInstance, calls::Set{String}, world::UInt)
    return apart_deep_identity(ci, calls, apart_inlined(ci), IdDict{Core.CodeInstance, UInt}(), world)
end

function apart_deep_identity(ci::Core.CodeInstance, calls::Set{String}, inlined::IdDict{Core.MethodInstance, Nothing},
                             memo::IdDict{Core.CodeInstance, UInt}, world::UInt)
    h = get(memo, ci, nothing)
    h === nothing || return h
    mi = Base.Compiler.get_ci_mi(ci)
    def = mi.def
    base = hash((apart_part_name(ci), def isa Method ? apart_source_hash(def) : UInt(0)))
    memo[ci] = base
    def isa Method && apart_fixed_module(def.module) && isempty(apart_typenames_of(mi.specTypes)) && return base
    isdefined(ci, :edges) || return base
    h = base
    for e in ci.edges
        e isa Core.MethodInstance && (e = apart_cached(e, world))
        e isa Core.CodeInstance || continue
        name = apart_part_name(e)
        if name in calls && !haskey(inlined, Base.Compiler.get_ci_mi(e))
            h = hash((name, e.ipo_purity_bits, apart_type_string(e.exctype)), h)
        else
            h = hash(apart_deep_identity(e, calls, inlined, memo, world), h)
        end
    end
    memo[ci] = h
    return h
end

# The method instances that the code of `ci` inlined: the frames of its debug
# information below its own.
function apart_inlined(ci::Core.CodeInstance)
    found = IdDict{Core.MethodInstance, Nothing}()
    isdefined(ci, :debuginfo) || return found
    stack = Any[ci.debuginfo]
    while !isempty(stack)
        di = pop!(stack)
        di isa Core.DebugInfo || continue
        for e in di.edges
            e isa Core.DebugInfo || continue
            def = e.def
            def isa Core.CodeInstance && (def = Base.Compiler.get_ci_mi(def))
            def isa Core.MethodInstance && (found[def] = nothing)
            push!(stack, e)
        end
    end
    return found
end
const ApartCallee = NamedTuple{(:name, :types, :sig, :rettype), Tuple{String, Any, Any, Any}}

# The record of a function of an object: the types of its method instance, the
# results of its inference with keys for the objects in them, and the names of
# its code in the object. A record holds no inferred source, so the code instance
# that an install makes from it has none, and inference does not inline it.
function apart_entry(f, globals, roots, reads::ApartReads, calls::Set{String}, world::UInt)
    ci = f[1]::Core.CodeInstance
    has_const = isdefined(ci, :rettype_const)
    mi = Base.Compiler.get_ci_mi(ci)
    return ApartEntry((mi.specTypes, mi.def isa Method ? apart_method_ref(mi.def) : nothing,
                       ci.rettype, ci.exctype,
                       Int32(has_const ? 2 : 0) | Int32(f[2] == APART_INVOKE_CONST ? 1 : 0),
                       has_const ? apart_key(ci.rettype_const, globals, roots) : nothing,
                       ci.ipo_purity_bits,
                       isdefined(ci, :edges) ? Any[apart_key(e, globals, roots) for e in ci.edges] : Any[],
                       apart_ci_globals!(reads, ci),
                       Int32(f[2]), String(f[3]), String(f[4]), UInt64(apart_code_identity(ci, calls, world))))
end

# The calling convention of a function that returns a constant (`JL_INVOKE_CONST`
# of `src/julia_internal.h`): it has no code in the object.
const APART_INVOKE_CONST = 2

# The code instance of `mi` in the world `world` that inference made for the
# native compiler, or `nothing`.
function apart_cached(mi::Core.MethodInstance, world::UInt)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while ci isa Core.CodeInstance
        ci.owner === nothing && ci.min_world <= world <= ci.max_world && return ci
        ci = isdefined(ci, :next) ? ci.next : nothing
    end
    return nothing
end

# Whether the code of a function with the return type `b` fits a code instance
# with the return type `a`: the same type, or two types that both return a box.
# Inference can give a type with a free type variable, which no other type equals.
apart_same_return(@nospecialize(a), @nospecialize(b)) = a == b || (apart_boxed(a) && apart_boxed(b))
apart_boxed(@nospecialize(t)) = t !== Union{} && !(t isa DataType && isconcretetype(t)) &&
                                !(t isa Union && Base.isbitsunion(t))

# Whether `ci` has code from the system image: a method of Core or Base whose
# code instance came from an image with its code.
function apart_in_system_image(ci::Core.CodeInstance)
    getfield(ci, :flags, :acquire) & 0b0100 != 0 && getfield(ci, :invoke, :acquire) != C_NULL || return false
    def = Base.Compiler.get_ci_mi(ci).def
    def isa Method || return false
    root = Base.moduleroot(def.module)
    return root === Core || root === Base
end

# The calling convention `JL_INVOKE_SPECSIG` of `src/julia_internal.h`.
const APART_INVOKE_SPECSIG = 5

# The address of the code that this process has for `ci` in the calling
# convention `api`, or `nothing` when it has no such code or the return type of
# `ci` does not fit `rettype`, the return type of the record.
function apart_existing_address(ci::Core.CodeInstance, api::Int32, @nospecialize(rettype))
    apart_same_return(ci.rettype, rettype) || return nothing
    # The flags of `jl_publish_compiled_ci`: 0b10 for complete code, 0b01 for a
    # `specptr` with a specialized signature. `jl_invoke_api` knows only the
    # trampolines of the runtime, so it tells the other conventions.
    flags = getfield(ci, :flags, :acquire)
    flags & 0b10 == 0 && return nothing
    if api == APART_INVOKE_SPECSIG
        flags & 0b01 == 0 && return nothing
    else
        flags & 0b01 == 0 && ccall(:jl_invoke_api, Cint, (Any,), ci) == api || return nothing
    end
    specptr = getfield(ci, :specptr, :acquire)
    return specptr == C_NULL ? nothing : specptr
end

"""
    install_apart(file; product = "apart", explain = false) -> NamedTuple

Read the parts of `compile_apart` that the manifest of `product` names in the
store folder `file`, and install in this process each part that can link. For the function of each part, the method instance gets a code
instance from the record of the compile, with no inference. The edges of the
new code instances go through the check of the loader (`scan_new_code!`),
which sets their worlds and their backedges.

A part can link when its record holds here, its code instance is valid, its
slots resolve, and each function that it calls is a part that can link or code
that this process has with the same calling convention. A function that has
code here keeps it, and its part does not link: a call to it links to that
code. The objects of the parts that can link link together, and each of their
code instances gets its code; any other code instance compiles with the JIT
when it runs.

With `explain`, the answer also holds each edge key that did not resolve, and
the record of invalidations of the check.
"""
function install_apart(file::String; product::String = "apart", explain::Bool = false)
    t_read = @elapsed begin
        store = apart_read_manifest(file, product)
        versions = store === nothing ? Tuple{String, String}[] :
            filter(((name, version),) -> isfile(apart_object_file(file, name, version)), store.parts)
        parts = Any[apart_read_record(file, name, version) for (name, version) in versions]
        keepat!(versions, Bool[p !== nothing for p in parts])
        filter!(!isnothing, parts)
    end
    store === nothing && return (; parts = 0, apart_install_counts()..., refused = [:no_store])
    # Code for another build, CPU or settings installs nowhere.
    settings = apart_settings()
    other_settings = [k for k in keys(settings) if get(store.settings, k, nothing) != settings[k]]
    if !isempty(other_settings)
        return (; parts = length(parts), apart_install_counts()..., refused = other_settings)
    end
    return apart_install_parts(file, versions, parts; explain, read_seconds = t_read)
end

# The counts of an install, each at zero.
apart_install_counts() =
    Dict(:linked => 0, :existing => 0, :not_linked => 0, :blocked => 0, :installed => 0,
         :had_code => 0, :cached => 0, :made => 0, :valid => 0, :keyless => 0, :less_exact => 0,
         :edge_keyless => 0, :changed_types => 0, :changed_globals => 0)

"""
    apart_install_parts(file, versions, parts; explain = false, read_seconds = 0.0) -> NamedTuple

Install in this process each part of `parts` that can link, as `install_apart`
says. `parts` holds the records of the parts, and `versions` the name and the
version of each one in the store folder `file`. A call of a part to a function
that is not in `parts` links to the code that this process has for it.
"""
function apart_install_parts(file::String, versions, parts::Vector{Any}; explain::Bool = false,
                             read_seconds::Float64 = 0.0)
    C = Base.Compiler
    R = C.ReinferUtils
    t_read = read_seconds
    world = Base.get_world_counter()
    counts = apart_install_counts()
    invalid = Any[]
    explanations = Any[]
    other_types = Any[]
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    global_memo = ApartGlobalPrints()
    holds(read) = apart_global_holds(global_memo, read)
    made = IdDict{Core.MethodInstance, Core.CodeInstance}()
    # For each part: the code instance that gets its code, or the code instance
    # whose code a call to the part links to.
    own = Vector{Any}(nothing, length(parts))
    existing = Vector{Any}(nothing, length(parts))
    t_make = @elapsed begin
        for (k, part) in enumerate(parts)
            isempty(part.entries) && continue
            e = part.entries[1]
            e.sig === nothing && continue
            if !apart_types_hold(part.types, IdDict{Core.TypeName, Bool}(), (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
                counts[:changed_types] += 1
                continue
            end
            if !all(holds, e.globals)
                counts[:changed_globals] += 1
                continue
            end
            mi = apart_value(apart_keyof(:mi, e.types, e.sig))
            mi isa Core.MethodInstance || continue
            ci = apart_cached(mi, world)
            if ci !== nothing
                if getfield(ci, :invoke, :acquire) != C_NULL
                    counts[:had_code] += 1
                    existing[k] = ci
                elseif !apart_same_return(ci.rettype, e.rettype)
                    push!(other_types, (e.types, e.rettype, ci.rettype))
                else
                    counts[:cached] += 1
                    own[k] = ci
                end
                continue
            end
            # `nothing` from a key of a value is the value; from any other key, no object.
            const_flags = e.const_flags
            value = const_flags & 2 != 0 && e.const_key !== nothing ? apart_value(e.const_key) : nothing
            if const_flags & 2 != 0 && (e.const_key === nothing || value === nothing && e.const_key.kind !== :value)
                # A function that returns the constant needs it. Else the
                # constant only makes the inference of a caller more exact.
                if const_flags & 1 != 0
                    counts[:keyless] += 1
                    continue
                end
                const_flags = Int32(0)
                counts[:less_exact] += 1
            end
            ci = Core.CodeInstance(mi, nothing, e.rettype, e.exctype, value, nothing, const_flags,
                                   world, R.WORLD_AGE_REVALIDATION_SENTINEL, e.effects, nothing, nothing,
                                   Core.svec())
            setfield!(ci, :flags, convert(fieldtype(Core.CodeInstance, :flags), R.CI_FLAGS_NATIVE_CACHE_VALID),
                      :monotonic)
            made[mi] = ci
            counts[:made] += 1
            own[k] = ci
        end
        # The edges of the new code instances, which can name each other.
        for (k, ci) in enumerate(own)
            ci isa Core.CodeInstance && ci.max_world == R.WORLD_AGE_REVALIDATION_SENTINEL || continue
            e = parts[k].entries[1]
            edges = Any[key === nothing ? nothing : apart_edge(key, made, world) for key in e.edges]
            if any(isnothing, edges)
                setfield!(ci, :max_world, UInt(0), :monotonic)
                counts[:edge_keyless] += 1
                explain && for (key, x) in zip(e.edges, edges)
                    x === nothing && push!(explanations, ("no edge", e.types, key))
                end
            else
                setfield!(ci, :edges, Core.svec(edges...), :release)
            end
        end
    end
    explain && R.debug_method_invalidation(true)
    t_check = @elapsed R.scan_new_code!(Any[ci for ci in values(made)], R.VerifyMethodWorkspace())
    if explain
        record = R._jl_debug_method_invalidation[]
        R.debug_method_invalidation(false)
        append!(explanations, record)
    end
    # A part whose own code instance is valid, with the Julia object of each slot.
    slots = Vector{Any}(nothing, length(parts))
    t_resolve = @elapsed for (k, part) in enumerate(parts)
        ci = own[k]
        ci isa Core.CodeInstance || continue
        if ci.max_world != typemax(UInt)
            push!(invalid, part.entries[1].types)
            own[k] = nothing
            continue
        end
        haskey(made, C.get_ci_mi(ci)) && (counts[:valid] += 1)
        memo = IdDict{Core.TypeName, Bool}()
        if !all(key -> key === nothing || apart_types_hold(part.types, memo, key), part.keys)
            counts[:changed_types] += 1
            own[k] = nothing
            continue
        end
        resolved = Any[key === nothing ? nothing : apart_slot(key, made) for key in part.keys]
        if any(i -> part.keys[i] === nothing || resolved[i] === nothing && part.keys[i].kind !== :value, eachindex(resolved))
            counts[:blocked] += 1
            own[k] = nothing
            continue
        end
        slots[k] = resolved
    end
    # The parts that can link: each call must reach a part that links, or code
    # that this process has. A part that can not link takes its callers along.
    t_link = @elapsed begin
        index = Dict{String, Int}(part.name => k for (k, part) in enumerate(parts))
        records = Dict{String, Any}(x.name => x for part in parts for x in part.callees)
        found = Dict{String, Any}()
        # The code that this process has for the function of the name `name`.
        function existing_ci(name)
            return get!(found, name) do
                j = get(index, name, 0)
                j != 0 && return existing[j]
                x = get(records, name, nothing)
                x === nothing && return nothing
                mi = apart_value(apart_keyof(:mi, x.types, x.sig))
                mi isa Core.MethodInstance || return nothing
                ci = apart_cached(mi, world)
                return ci isa Core.CodeInstance && getfield(ci, :invoke, :acquire) != C_NULL ? ci : nothing
            end
        end
        function address(name, api)
            ci = existing_ci(name)
            ci isa Core.CodeInstance || return nothing
            j = get(index, name, 0)
            return apart_existing_address(ci, api, j != 0 ? parts[j].entries[1].rettype : records[name].rettype)
        end
        links = Bool[own[k] isa Core.CodeInstance for k in eachindex(parts)]
        changed = true
        while changed
            changed = false
            for k in eachindex(parts)
                links[k] || continue
                for (name, api) in parts[k].calls
                    j = get(index, name, 0)
                    (j != 0 && links[j] || address(name, api) !== nothing) && continue
                    links[k] = false
                    changed = true
                    break
                end
            end
        end
        objects = Any[]
        functions = Any[]
        externals = Dict{String, Ptr{Cvoid}}()
        for k in eachindex(parts)
            if !links[k]
                own[k] isa Core.CodeInstance && (counts[:not_linked] += 1)
                continue
            end
            part = parts[k]
            push!(objects, Core.svec(read(apart_object_file(file, part.name, versions[k][2])), part.name, slots[k]))
            counts[:linked] += 1
            for (name, api) in part.calls
                j = get(index, name, 0)
                j != 0 && links[j] || (externals[name] = address(name, api))
            end
            for e in part.entries
                e.api == APART_INVOKE_CONST && continue
                push!(functions, Core.svec(own[k], e.api, e.invoke, e.specptr))
            end
        end
        counts[:existing] = length(externals)
    end
    t_install = @elapsed n = isempty(objects) ? 0 :
        ccall(apart_codegen(:jl_install_objects), Cint, (Any, Any, Any), objects, functions,
              Any[Core.svec(name, addr) for (name, addr) in externals])
    n > 0 && (counts[:installed] = n)
    compile_seconds = (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e9
    return (; parts = length(parts), counts..., refused = Symbol[], other_types = other_types, invalid = invalid,
            explanations = explanations, compile_seconds = compile_seconds, read_seconds = t_read,
            make_seconds = t_make, check_seconds = t_check, resolve_seconds = t_resolve, link_seconds = t_link,
            install_seconds = t_install)
end

# The object of an edge of a new code instance. An edge to a code instance names
# the new one of the install, or a valid one of this process, or else its method
# instance: the check and the backedges use only the method instance of such an edge.
function apart_edge(k::ApartKey, made::IdDict{Core.MethodInstance, Core.CodeInstance}, world::UInt)
    k.kind === :ci || return apart_value(k)
    mi = apart_value(apart_keyof(:mi, k.a, k.b))
    mi isa Core.MethodInstance || return nothing
    ci = get(made, mi, nothing)
    ci === nothing || return ci
    cached = apart_cached(mi, world)
    return cached === nothing ? mi : cached
end

# The object of a slot: a code instance of the install first, else the object
# of the key in this process.
function apart_slot(k::ApartKey, made::IdDict{Core.MethodInstance, Core.CodeInstance})
    if k.kind === :ci
        mi = apart_value(apart_keyof(:mi, k.a, k.b))
        mi isa Core.MethodInstance && haskey(made, mi) && return made[mi]
    end
    return apart_value(k)
end
