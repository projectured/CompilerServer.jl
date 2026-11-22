# Compile apart from load (step B of the plan): the code of a batch of method
# instances as one object (`jl_emit_object` of the branch `pr-compile-apart`),
# kept with keys, and installed in another process (`jl_install_object`). A
# Julia that has no such function raises an error at the call.

using Serialization
using Libdl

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
    function enter(@nospecialize(v), path, name, fields)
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
# The signature comes first, but `Serialization` does not always read a
# signature back equal: on master, an inner constructor `S{T}(x) where T` has
# the type variable of `S` itself, and it reads back with a free `T`. So the
# place finds the method when the signature does not. The hash makes sure that
# the method is the definition that the code was compiled against: a method
# defined again with another body has the same signature and place.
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
        root = Base.moduleroot(m.module)
        (root === Core || root === Base) && rc_in_image(m) && return UInt(0)
        h = hash(:apart_method)
        for field in (:nargs, :isva, :nkw, :nospecialize, :constprop, :purity, :nospecializeinfer, :max_varargs)
            isdefined(m, field) && (h = apart_hash_node(getfield(m, field), h))
        end
        src = isdefined(m, :source) && m.source !== nothing ? (try
            Base.uncompressed_ir(m)
        catch
            nothing
        end) : nothing
        if src isa Core.CodeInfo
            for field in (:slotnames, :slotflags, :inlining, :constprop, :propagate_inbounds, :nospecializeinfer)
                isdefined(src, field) && (h = apart_hash_node(getfield(src, field), h))
            end
            for x in src.code
                h = apart_hash_node(x, h)
            end
        end
        if isdefined(m, :generator)
            g = m.generator
            gen = g isa Core.GeneratedFunctionStub ? g.gen : g
            for gm in methods(gen)
                h = hash(apart_source_hash(gm), h)
            end
        end
        h
    end
end

# The hash of a node of code into `h`, with no part that depends on the process.
function apart_hash_node(@nospecialize(x), h::UInt)
    if x isa Union{Symbol, String, Char, Bool, Nothing, Number}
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
            h = apart_hash_node(y, h)
        end
        return hash(length(x.args), h)
    elseif x isa Union{Vector, Tuple, Core.SimpleVector}
        for y in x
            h = apart_hash_node(y, h)
        end
        return hash(length(x), h)
    end
    T = typeof(x)
    h = hash(apart_type_string(T), h)
    (ismutable(x) || isdefined(T, :instance)) && return h
    for i in 1:nfields(x)
        h = isdefined(x, i) ? apart_hash_node(getfield(x, i), h) : hash(:undef, h)
    end
    return h
end
apart_method_place(m::Method) = (fullname(m.module), m.name, m.file, m.line, m.nargs, m.isva)
apart_method_ref(m::Method) = ApartMethod((m.sig, apart_method_place(m), apart_source_hash(m)))

# The methods by their place, for the world in which the index was made.
const APART_PLACES = Ref{Any}(nothing)

# The method of `ref`. The types `types` of a method instance, when given,
# choose between methods with one place: a struct has its inner and its outer
# constructor at the line of the struct.
function apart_method(ref::ApartMethod, @nospecialize(types = nothing))
    if !Base.has_free_typevars(ref.sig)
        match = Base._which(ref.sig; raise = false)
        match !== nothing && match.method.sig == ref.sig && apart_source_hash(match.method) == ref.source &&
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
    found = filter(m -> apart_method_place(m) == ref.place && apart_source_hash(m) == ref.source, found)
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
# or a loaded package of that name.
function apart_module(@nospecialize(path))
    root = path[1] === :Core ? Core : path[1] === :Base ? Base : path[1] === :Main ? Main : nothing
    if root === nothing
        for (id, mod) in Base.loaded_modules
            id.name == String(path[1]) && (root = mod; break)
        end
    end
    root === nothing && return nothing
    return foldl((mod, name) -> getfield(mod, name), path[2:end]; init = root)
end

# The object of this process for the key `key`, or `nothing` when it has none.
function apart_value(key::ApartKey)
    kind = key.kind
    if kind === :mi
        # The specialization of the method for exactly these types, with no
        # dispatch: a dispatch caches its answer, and the types of an edge can
        # be abstract.
        m = apart_method(key.b, key.a)
        m isa Method || return nothing
        ti, env = ccall(:jl_type_intersection_with_env, Any, (Any, Any), key.a, m.sig)::Core.SimpleVector
        ti === Union{} && return nothing
        mi = Base.specialize_method(m, key.a, env)
        return mi isa Core.MethodInstance ? mi : nothing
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
        ci === nothing && (ci = Base.Compiler.typeinf_ext(Base.Compiler.NativeInterpreter(world), mi,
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
# - the definition of each type that a key or a record names, and of each type
#   that such a definition uses: a struct defined again keeps its name, so a
#   key of a type finds the new definition.
# Each print is text that does not depend on the names that `Main` sees.

# The settings of a process that change its code.
function apart_settings()
    flags = Base.CacheFlags()
    return (julia = string(VERSION), commit = Base.GIT_VERSION_INFO.commit,
            system_image = Base.module_build_id(Base), cpu = Sys.CPU_NAME,
            features = ccall(:jl_get_cpu_features, Ref{String}, ()), debug_level = flags.debug_level,
            check_bounds = flags.check_bounds, inline = flags.inline, opt_level = flags.opt_level,
            coverage = flags.coverage)
end

# The text of a type by the full paths of its type names.
function apart_type_string(@nospecialize(t))
    if t isa DataType
        name = string(join(fullname(t.name.module), "."), ".", t.name.name)
        isempty(t.parameters) && return name
        return string(name, "{", join((apart_type_string(x) for x in t.parameters), ","), "}")
    elseif t isa UnionAll
        return string(apart_type_string(t.body), " where ", apart_typevar_string(t.var))
    elseif t isa Union
        return string("Union{", join((apart_type_string(x) for x in Base.uniontypes(t)), ","), "}")
    elseif t isa TypeVar
        return string(t.name)
    elseif t isa Core.TypeofVararg
        return string("Vararg{", isdefined(t, :T) ? apart_type_string(t.T) : "",
                      isdefined(t, :N) ? string(",", apart_type_string(t.N)) : "", "}")
    elseif t isa Type
        return string(t)
    end
    return apart_value_string(t)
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

# Call `f` for each type name that the key, the record or the type `x` names.
function apart_each_typename(f, @nospecialize(x))
    if x isa DataType
        f(x.name)
        foreach(p -> apart_each_typename(f, p), x.parameters)
    elseif x isa UnionAll
        apart_each_typename(f, x.var.lb)
        apart_each_typename(f, x.var.ub)
        apart_each_typename(f, x.body)
    elseif x isa Union
        apart_each_typename(f, x.a)
        apart_each_typename(f, x.b)
    elseif x isa TypeVar
        apart_each_typename(f, x.lb)
        apart_each_typename(f, x.ub)
    elseif x isa Core.TypeofVararg
        isdefined(x, :T) && apart_each_typename(f, x.T)
        isdefined(x, :N) && apart_each_typename(f, x.N)
    elseif x isa ApartKey
        apart_each_typename(f, x.a)
        apart_each_typename(f, x.b)
        apart_each_typename(f, x.c)
    elseif x isa ApartMethod
        apart_each_typename(f, x.sig)
    elseif x isa Union{Tuple, NamedTuple, Vector{Any}}
        foreach(y -> apart_each_typename(f, y), x)
    elseif !(x isa Union{Nothing, Symbol, String, Number, Module})
        apart_each_typename(f, typeof(x))
    end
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
    isdefined(w, :types) && foreach(t -> apart_each_typename(f, t), w.types)
end

# The text of the definition of a type: its parameters, its kind, its supertype
# and its fields.
function apart_typename_print(tn::Core.TypeName)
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

apart_typename_path(tn::Core.TypeName) = string(join(fullname(tn.module), "."), ".", tn.name)

# The definitions of the types that `x` names, and of the types that those
# definitions use, into `types` by the path of each type name.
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
# `memo` keeps the answer of each type name.
function apart_types_hold(types::Dict{String, Vector{String}}, memo::IdDict{Core.TypeName, Bool}, @nospecialize(x))
    function holds(tn::Core.TypeName)
        apart_fixed_typename(tn) && return true
        haskey(memo, tn) && return memo[tn]
        memo[tn] = true   # a type that uses itself
        answer = apart_typename_print(tn) in get(types, apart_typename_path(tn), String[])
        if answer
            apart_each_definition_typename(t -> (answer &= holds(t)), tn)
        end
        memo[tn] = answer
        return answer
    end
    answer = true
    apart_each_typename(tn -> (answer &= holds(tn)), x)
    return answer
end

# The name of the function of a code instance in a store of parts: by its
# method, its types and its return type, so that a part that calls the function
# links to the part of the same function from another compile, and a return
# type with another calling convention does not link.
function apart_part_name(ci::Core.CodeInstance)
    mi = Base.Compiler.get_ci_mi(ci)
    place = mi.def isa Method ? apart_method_place(mi.def) : (string(mi.def),)
    identity = (place, apart_type_string(mi.specTypes), apart_type_string(ci.rettype))
    return string("japart_", string(hash(identity); base = 16))
end

"""
    compile_apart(mis; file) -> NamedTuple

Infer each method instance of `mis` and the code that it calls, compile each
function into an object of its own (a part), and write the parts with their
records to the store folder `file`. A call of a part to another function of the
store is a symbol that the install links, as a direct call between the parts of
a stock image is. Answer the counts and the times.
"""
function compile_apart(mis::Vector{Core.MethodInstance}; file::String)
    C = Base.Compiler
    world = Base.get_world_counter()
    t_globals = @elapsed globals = apart_globals()
    t_infer = @elapsed codeinfos = C.typeinf_ext_toplevel(Any[mis...], UInt[world], C.TRIM_NO, false)[1]
    pairs = apart_pairs(codeinfos)
    cis = Any[p[1] for p in pairs]
    names = Any[apart_part_name(ci) for ci in cis]
    kept, existing = apart_choose_parts(pairs, names)
    # Each part goes to its files in the store as soon as it is made.
    changed = Ref(0)
    t_round_trip = Ref(0.0)
    sink = function (part)
        t_round_trip[] += @elapsed changed[] += apart_store_part!(file, part)
        return apart_part_summary(file, part)
    end
    r = apart_emit_parts(pairs[kept], names[kept], cis, names, globals; sink)
    t_round_trip[] += @elapsed changed[] += apart_check_existing!(existing)
    apart_write_index(file, (settings = apart_settings(), types = r.types, existing = existing,
                             names = String[p.name for p in r.parts]))
    return (parts = length(r.parts), in_system_image = length(existing), calls = sum(p -> length(p.calls), r.parts; init = 0),
            round_trip_changes = changed[], slots = sum(p -> p.slots, r.parts; init = 0),
            keyless = sum(p -> p.keyless, r.parts; init = 0),
            blocked = count(p -> p.keyless > 0, r.parts), keyless_types = r.keyless_types,
            root_keys = r.root_keys, bytes = sum(p -> p.bytes, r.parts; init = 0),
            globals_read = length(r.reads.globals), types_recorded = length(r.types),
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

# The indexes of the code instances that get a part, and the records of the
# functions of the system image. The list can hold two code instances of one
# method instance: one part serves both, and a call to either links to it. A
# function of the system image, which the settings of the store fix, gets no
# part: a call to it links to the code that each process has, by a short record.
function apart_choose_parts(pairs, names)
    C = Base.Compiler
    first_of = Dict{String, Int}()
    kept = Int[]
    existing = Any[]
    for k in eachindex(names)
        haskey(first_of, names[k]) && continue
        first_of[names[k]] = k
        ci = pairs[k][1]::Core.CodeInstance
        if apart_in_system_image(ci)
            mi = C.get_ci_mi(ci)
            push!(existing, (name = names[k], types = mi.specTypes, sig = apart_method_ref(mi.def), rettype = ci.rettype))
        else
            push!(kept, k)
        end
    end
    return kept, existing
end

"""
    apart_emit_parts(pairs, own, cis, names, globals; reads, types, seen, sink, batch)

Compile the code instance and source of each `pairs[k]` into an object of its
own with the name `own[k]`, with the names `names` of the code instances `cis`
for its calls, and make the record of each part, with the globals that its code
reads by value. `reads`, `types` and `seen` are the tables of the records, which
can already hold others. The work goes in batches of `batch` parts: the roots of
the definitions are looked up once for each batch. With a `sink`, each part goes
to `sink(part)` as soon as it is made, and the answer keeps what the sink answers
in place of the part, so no object stays in memory. The optimization and the
machine code of the objects run on `threads` threads (`apart_threads()` for 0),
for chunks of a few objects for each thread. Answer the parts, the Julia objects
of the slots of each part, the tables and the times.
"""
function apart_emit_parts(pairs, own, cis, names, globals; reads = ApartReads(),
                          types = Dict{String, Vector{String}}(), seen = IdDict{Core.TypeName, Nothing}(),
                          sink = nothing, batch::Int = 2000, threads::Int = 0)
    threads = threads > 0 ? threads : apart_threads()
    chunk = 4 * threads
    parts = Any[]
    slot_objects = Any[]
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
                key === nothing && (keyless_types[string(typeof(v))] = get(keyless_types, string(typeof(v)), 0) + 1)
            end
            entries = Any[]
            t_reads += @elapsed begin
                for f in functions
                    e = apart_entry(f, globals, roots, reads)
                    push!(entries, merge(e, (globals = Tuple{Tuple, Symbol, String}[reads.globals[i] for i in e.globals],)))
                end
                apart_record_types!(types, seen, keys)
                for e in entries
                    apart_record_types!(types, seen, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
                end
            end
            part = (name = own[k], object = Vector{UInt8}(object), keys = keys, entries = entries,
                    calls = Tuple{String, Int32}[(String(c[3]), Int32(c[2])) for c in calls])
            push!(parts, sink === nothing ? part : sink(part))
            push!(slot_objects, Any[slots...])
        end
    end
    return (parts = parts, slot_objects = slot_objects, reads = reads, types = types, seen = seen,
            keyless_types = keyless_types, root_keys = root_keys,
            emit_seconds = t_emit, keys_seconds = t_keys, reads_seconds = t_reads)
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
apart_holds_address(@nospecialize(T)) = T <: Union{Ptr, Cstring, Cwstring} ||
    T isa DataType && any(i -> apart_holds_address(fieldtype(T, i)), 1:fieldcount(T))

# `x` written to a stream and read back, as `Some`, or `nothing` when a stream
# can not hold `x` or `x` does not read back (a type of an anonymous module).
function apart_round_trip(@nospecialize(x))
    try
        io = IOBuffer()
        serialize(io, x)
        seekstart(io)
        return Some{Any}(deserialize(io))
    catch
        return nothing
    end
end

# Read the records of the code of other images back from a stream, and take out
# each one whose types do not read back: a call to that function does not link,
# and its caller compiles with the JIT. Answer the count of the records taken out.
function apart_check_existing!(existing)
    before = length(existing)
    back = apart_round_trip(existing)
    if back === nothing
        keepat!(existing, Bool[apart_round_trip(x) !== nothing for x in existing])
        back = apart_round_trip(existing)
    end
    back = something(back::Some{Any})
    keep = [apart_same(x.types, y.types) && apart_same(x.sig, y.sig) for (x, y) in zip(existing, back)]
    keepat!(existing, keep)
    return before - length(existing)
end

# Whether the part `y` of a key or a record, read back from a stream, is the
# part `x`. A method compares by its place; a type by type equality, so a type
# with a free type variable is never the same; a struct by its fields.
function apart_same(@nospecialize(x), @nospecialize(y))
    if x isa ApartMethod
        return y isa ApartMethod && x.place == y.place && x.source == y.source
    elseif x isa Type
        return y isa Type && x == y
    elseif typeof(x) !== typeof(y)
        return false
    elseif x isa Union{Tuple, ApartKey} || !(ismutable(x) || isbits(x) || x isa Union{Symbol, String})
        return all(i -> isdefined(x, i) == isdefined(y, i) &&
                        (!isdefined(x, i) || apart_same(getfield(x, i), getfield(y, i))), 1:nfields(x))
    end
    return isequal(x, y)
end

# Read the record of a part back from a stream, and take out what does not read
# back the same: such a key becomes no key, and such an entry goes, so its code
# instance compiles with the JIT. A key or an entry that a stream can not hold or
# read back goes first. Answer the count of the changes and the bytes of the
# record that a store holds.
function apart_check_record!(p)
    changed = 0
    back = apart_round_trip(p)
    if back === nothing
        for i in eachindex(p.keys)
            p.keys[i] === nothing || apart_round_trip(p.keys[i]) !== nothing || (p.keys[i] = nothing; changed += 1)
        end
        keep = Bool[apart_round_trip(e) !== nothing for e in p.entries]
        changed += count(!, keep)
        keepat!(p.entries, keep)
        back = apart_round_trip(p)
        back === nothing && error("the record of the part $(p.name) does not read back from a stream")
    end
    q = something(back::Some{Any})
    for i in eachindex(p.keys)
        p.keys[i] === nothing || apart_same(p.keys[i], q.keys[i]) || (p.keys[i] = nothing; changed += 1)
    end
    keep = trues(length(p.entries))
    for (j, (e, f)) in enumerate(zip(p.entries, q.entries))
        if !all(field -> apart_same(getfield(e, field), getfield(f, field)), (:types, :sig, :const_key))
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
                p.entries[j] = merge(p.entries[j], NamedTuple{(field,)}((Any,)))
                e = p.entries[j]
                changed += 1
            else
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
    return changed, apart_serialized(p)
end

# The record of a function of an object: the types of its method instance, the
# results of its inference with keys for the objects in them, and the names of
# its code in the object. A record holds no inferred source, so the code instance
# that an install makes from it has none, and inference does not inline it.
function apart_entry(f, globals, roots, reads::ApartReads)
    ci = f[1]::Core.CodeInstance
    has_const = isdefined(ci, :rettype_const)
    mi = Base.Compiler.get_ci_mi(ci)
    return (types = mi.specTypes, sig = mi.def isa Method ? apart_method_ref(mi.def) : nothing,
            rettype = ci.rettype, exctype = ci.exctype,
            const_flags = Int32(has_const ? 2 : 0) | Int32(f[2] == APART_INVOKE_CONST ? 1 : 0),
            const_key = has_const ? apart_key(ci.rettype_const, globals, roots) : nothing,
            effects = ci.ipo_purity_bits,
            edges = isdefined(ci, :edges) ? Any[apart_key(e, globals, roots) for e in ci.edges] : Any[],
            globals = apart_ci_globals!(reads, ci),
            api = Int32(f[2]), invoke = String(f[3]), specptr = String(f[4]))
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
    install_apart(file; explain = false) -> NamedTuple

Read the parts of `compile_apart`, and install in this process each part that
can link. For the function of each part, the method instance gets a code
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
function install_apart(file::String; explain::Bool = false)
    C = Base.Compiler
    R = C.ReinferUtils
    t_read = @elapsed begin
        store = apart_read_index(file)
        parts = store === nothing ? Any[] : Any[apart_read_record(file, name) for name in store.names]
    end
    world = Base.get_world_counter()
    counts = Dict(:linked => 0, :existing => 0, :not_linked => 0, :blocked => 0, :installed => 0,
                  :had_code => 0, :cached => 0, :made => 0, :valid => 0, :keyless => 0, :less_exact => 0,
                  :edge_keyless => 0, :changed_types => 0, :changed_globals => 0)
    store === nothing && return (; parts = 0, counts..., refused = [:no_store])
    # Code for another build, CPU or settings installs nowhere.
    settings = apart_settings()
    other_settings = [k for k in keys(settings) if get(store.settings, k, nothing) != settings[k]]
    if !isempty(other_settings)
        return (; parts = length(parts), counts..., refused = other_settings)
    end
    invalid = Any[]
    explanations = Any[]
    other_types = Any[]
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    memo = IdDict{Core.TypeName, Bool}()
    global_memo = Dict{Tuple{Tuple, Symbol}, Bool}()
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
            if !apart_types_hold(store.types, memo, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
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
        if !all(key -> key === nothing || apart_types_hold(store.types, memo, key), part.keys)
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
        records = Dict{String, Any}(x.name => x for x in store.existing)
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
            push!(objects, Core.svec(read(apart_object_file(file, part.name)), part.name, slots[k]))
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
