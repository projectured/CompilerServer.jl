# Compile apart from load (step B of the plan): the code of a batch of method
# instances as one object (`jl_emit_object` of the branch `pr-compile-apart`),
# kept with keys, and installed in another process (`jl_install_object`). A
# Julia that has no such function raises an error at the call.

using Serialization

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

# The key of the Julia object of a slot: its kind and up to three parts. All
# keys have this one concrete type, so their resolution compiles once.
struct ApartKey
    kind::Symbol
    a::Any
    b::Any
    c::Any
end
ApartKey(kind::Symbol, a = nothing, b = nothing) = ApartKey(kind, a, b, nothing)

# The key of a method: its signature, its place (module path, name, file, line,
# number of arguments), and the hash of the compressed source of its definition.
# The signature comes first, but `Serialization` does not always read a
# signature back equal: on master, an inner constructor `S{T}(x) where T` has
# the type variable of `S` itself, and it reads back with a free `T`. So the
# place finds the method when the signature does not. The hash makes sure that
# the method is the definition that the code was compiled against: a method
# defined again with another body has the same signature and place.
struct ApartMethod
    sig::Any
    place::Tuple
    source::Union{UInt, Nothing}
end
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
apart_method_ref(m::Method) = ApartMethod(m.sig, apart_method_place(m), apart_source_hash(m))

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
        return ApartKey(:mi, v.specTypes, apart_method_ref(def))
    elseif v isa Core.CodeInstance
        mi = Base.Compiler.get_ci_mi(v)
        v.owner === nothing && mi.def isa Method || return nothing
        return ApartKey(:ci, mi.specTypes, apart_method_ref(mi.def))
    elseif v isa Method
        return ApartKey(:method, apart_method_ref(v))
    elseif v isa Core.TypeName
        return ApartKey(:typename, v.wrapper)
    elseif v isa Core.Binding
        ref = v.globalref
        return ApartKey(:binding, fullname(ref.mod), ref.name, apart_binding_print(ref.mod, ref.name))
    elseif v isa Module
        return ApartKey(:module, fullname(v))
    elseif v isa Union{Symbol, String, Type} || isbits(v)
        return ApartKey(:value, v)
    elseif v isa Function && isdefined(typeof(v), :instance)
        return ApartKey(:value, v)
    elseif haskey(globals, v)
        return ApartKey(:global, globals[v]...)
    elseif haskey(roots, v)
        return ApartKey(:root, roots[v]..., typeof(v))
    elseif v isa GenericMemory && length(v) == 0
        # The empty memory of a type is one instance of that type.
        return ApartKey(:empty, typeof(v))
    elseif v isa Union{Regex, Expr}
        # A literal of code: a copy serves it.
        return ApartKey(:value, v)
    elseif !ismutable(v) && all(i -> !isdefined(v, i) || apart_key(getfield(v, i), globals, roots) !== nothing, 1:nfields(v))
        return ApartKey(:value, v)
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
        mi = apart_value(ApartKey(:mi, key.a, key.b))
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
    owner = join(fullname(Base.binding_module(mod, name)), ".")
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

"""
    compile_apart(mis; file, split = false) -> NamedTuple

Infer each method instance of `mis` and the code that it calls, compile the code
into one object, and write the object and its tables by keys to `file`. With
`split`, each method instance gets an object of its own with its callees, so a
slot with no key blocks only the objects that need it. Answer the counts and
the times.
"""
function compile_apart(mis::Vector{Core.MethodInstance}; file::String, split::Bool = false)
    C = Base.Compiler
    world = Base.get_world_counter()
    t_globals = @elapsed globals = apart_globals()
    emitted = Any[]
    t_infer = 0.0
    t_emit = 0.0
    for batch in (split ? [[mi] for mi in mis] : [mis])
        t_infer += @elapsed codeinfos = C.typeinf_ext_toplevel(Any[batch...], UInt[world], C.TRIM_NO, false)[1]
        isempty(codeinfos) && continue
        t_emit += @elapsed (object, slots, functions) = ccall(:jl_emit_object, Any, (Any,), codeinfos)
        push!(emitted, (batch, object, slots, functions))
    end
    # The objects with no key of a global look for a root of a definition.
    t_keys = @elapsed begin
        targets = IdDict{Any, Nothing}()
        for (_, _, slots, _) in emitted, v in slots
            apart_key(v, globals) === nothing && (targets[v] = nothing)
        end
        roots = apart_roots(targets)
    end
    parts = Any[]
    keyless_types = Dict{String, Int}()
    t_reads = 0.0
    for (batch, object, slots, functions) in emitted
        keys = Any[apart_key(v, globals, roots) for v in slots]
        for (k, v) in zip(keys, slots)
            k === nothing && (keyless_types[string(typeof(v))] = get(keyless_types, string(typeof(v)), 0) + 1)
        end
        reads = ApartReads()
        entries = Any[]
        types = Dict{String, Vector{String}}()
        t_reads += @elapsed begin
            entries = Any[apart_entry(f, globals, roots, reads) for f in functions]
            seen = IdDict{Core.TypeName, Nothing}()
            apart_record_types!(types, seen, keys)
            for e in entries
                apart_record_types!(types, seen, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
            end
        end
        push!(parts, (roots = [mi.specTypes for mi in batch], object = Vector{UInt8}(object), keys = keys,
                      entries = entries, globals = reads.globals, types = types))
    end
    t_round_trip = @elapsed changed = apart_check_round_trip!(parts)
    open(io -> serialize(io, (settings = apart_settings(), parts = parts)), file, "w")
    return (objects = length(parts), round_trip_changes = changed, round_trip_seconds = t_round_trip, functions = sum(p -> length(p.entries), parts; init = 0),
            slots = sum(p -> length(p.keys), parts; init = 0),
            keyless = sum(p -> count(isnothing, p.keys), parts; init = 0),
            blocked = count(p -> any(isnothing, p.keys), parts), keyless_types = keyless_types,
            root_keys = length(roots), bytes = sum(p -> length(p.object), parts; init = 0),
            globals_read = sum(p -> length(p.globals), parts; init = 0),
            types_recorded = sum(p -> length(p.types), parts; init = 0),
            infer_seconds = t_infer, emit_seconds = t_emit, globals_seconds = t_globals, keys_seconds = t_keys,
            reads_seconds = t_reads)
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

# Read the parts back from a stream, and take out what does not read back the
# same: such a key becomes no key, and such a record goes, so its code instance
# compiles with the JIT. Answer the count of changes.
function apart_check_round_trip!(parts)
    io = IOBuffer()
    serialize(io, parts)
    seekstart(io)
    back = deserialize(io)
    changed = 0
    for (p, q) in zip(parts, back)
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
    end
    return changed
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

"""
    install_apart(file) -> NamedTuple

Read the objects of `compile_apart`, and install each one in this process.
For each function of an object, the method instance gets a code instance from
the record of the compile, with no inference. The edges of the new code
instances go through the check of the loader (`scan_new_code!`), which sets
their worlds and their backedges. Then the object links, and each valid code
instance gets its code.

A code instance that has code keeps it. A valid code instance with no code
serves as it is, if its return type fits. A record with a key that does not
resolve makes no code instance. An object with a slot that does not resolve is
not installed: its code instances compile with the JIT when they run.

With `explain`, the answer also holds each edge key that did not resolve, and
the record of invalidations of the check.
"""
function install_apart(file::String; explain::Bool = false)
    C = Base.Compiler
    R = C.ReinferUtils
    t_read = @elapsed store = open(deserialize, file)
    parts = store.parts
    world = Base.get_world_counter()
    counts = Dict(:installed => 0, :blocked => 0, :had_code => 0, :cached => 0, :made => 0,
                  :valid => 0, :keyless => 0, :less_exact => 0, :edge_keyless => 0,
                  :changed_types => 0, :changed_globals => 0)
    # Code for another build, CPU or settings installs nowhere.
    settings = apart_settings()
    other_settings = [k for k in keys(settings) if get(store.settings, k, nothing) != settings[k]]
    if !isempty(other_settings)
        return (; objects = length(parts), counts..., refused = other_settings)
    end
    invalid = Any[]
    explanations = Any[]
    other_types = Any[]
    t_make = 0.0
    t_check = 0.0
    t_resolve = 0.0
    t_install = 0.0
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    for part in parts
        made = IdDict{Core.MethodInstance, Core.CodeInstance}()
        use = Any[]
        memo = IdDict{Core.TypeName, Bool}()
        global_holds = Vector{Union{Nothing, Bool}}(nothing, length(part.globals))
        function holds(i)
            if global_holds[i] === nothing
                path, name, print = part.globals[i]
                mod = apart_module(path)
                global_holds[i] = mod isa Module && apart_binding_print(mod, name) == print
            end
            return global_holds[i]::Bool
        end
        # A slot of a type that has another definition here blocks the object
        # before it makes any code instance.
        if !all(k -> k === nothing || apart_types_hold(part.types, memo, k), part.keys)
            counts[:blocked] += 1
            counts[:changed_types] += 1
            continue
        end
        t_make += @elapsed begin
            for e in part.entries
                e.sig === nothing && continue
                if !apart_types_hold(part.types, memo, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
                    counts[:changed_types] += 1
                    continue
                end
                if !all(holds, e.globals)
                    counts[:changed_globals] += 1
                    continue
                end
                mi = apart_value(ApartKey(:mi, e.types, e.sig))
                mi isa Core.MethodInstance || continue
                ci = apart_cached(mi, world)
                if ci !== nothing
                    if getfield(ci, :invoke, :acquire) != C_NULL
                        counts[:had_code] += 1
                    elseif !apart_same_return(ci.rettype, e.rettype)
                        push!(other_types, (e.types, e.rettype, ci.rettype))
                    else
                        counts[:cached] += 1
                        push!(use, (ci, e, false))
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
                push!(use, (ci, e, true))
            end
            # The edges of the new code instances, which can name each other.
            for (ci, e, _) in use
                ci.max_world == R.WORLD_AGE_REVALIDATION_SENTINEL || continue
                edges = Any[k === nothing ? nothing : apart_edge(k, made, world) for k in e.edges]
                if any(isnothing, edges)
                    setfield!(ci, :max_world, UInt(0), :monotonic)
                    counts[:edge_keyless] += 1
                    explain && for (k, x) in zip(e.edges, edges)
                        x === nothing && push!(explanations, ("no edge", e.types, k))
                    end
                else
                    setfield!(ci, :edges, Core.svec(edges...), :release)
                end
            end
        end
        explain && R.debug_method_invalidation(true)
        t_check += @elapsed R.scan_new_code!(Any[ci for ci in values(made)], R.VerifyMethodWorkspace())
        if explain
            record = R._jl_debug_method_invalidation[]
            R.debug_method_invalidation(false)
            append!(explanations, record)
        end
        t_resolve += @elapsed slots = Any[k === nothing ? nothing : apart_slot(k, made) for k in part.keys]
        if any(i -> part.keys[i] === nothing || slots[i] === nothing && part.keys[i].kind !== :value, eachindex(slots))
            counts[:blocked] += 1
            continue
        end
        functions = Any[]
        for (ci, e, new) in use
            if ci.max_world != typemax(UInt)
                push!(invalid, e.types)
                continue
            end
            new && (counts[:valid] += 1)
            e.api == APART_INVOKE_CONST && continue
            push!(functions, Core.svec(ci, e.api, e.invoke, e.specptr))
        end
        t_install += @elapsed n = ccall(:jl_install_object, Cint, (Any, Any, Any), part.object, slots, functions)
        n > 0 && (counts[:installed] += n)
    end
    compile_seconds = (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e9
    return (; objects = length(parts), counts..., refused = Symbol[], other_types = other_types, invalid = invalid, explanations = explanations, compile_seconds = compile_seconds,
            read_seconds = t_read, make_seconds = t_make, check_seconds = t_check,
            resolve_seconds = t_resolve, install_seconds = t_install)
end

# The object of an edge of a new code instance. An edge to a code instance names
# the new one of the install, or a valid one of this process, or else its method
# instance: the check and the backedges use only the method instance of such an edge.
function apart_edge(k::ApartKey, made::IdDict{Core.MethodInstance, Core.CodeInstance}, world::UInt)
    k.kind === :ci || return apart_value(k)
    mi = apart_value(ApartKey(:mi, k.a, k.b))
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
        mi = apart_value(ApartKey(:mi, k.a, k.b))
        mi isa Core.MethodInstance && haskey(made, mi) && return made[mi]
    end
    return apart_value(k)
end
