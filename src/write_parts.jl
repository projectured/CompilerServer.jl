# The writer of package files takes code from parts (step C of the plan): the
# writer compiles only the functions whose part does not hold in its process,
# and takes the machine code of each other one from its part of a store
# (`jl_set_code_parts` of the branch `pr-code-from-parts`).
#
# The parts reach the writer by a hook at the exit of the process that writes
# the package file: Julia runs the hooks of `atexit` before it writes its
# output, and at that time the package is loaded, so its method instances
# exist. A hook in the compiler itself can not serve: the writer calls it in
# the world of the compiler, where a method of this package does not exist.

# The table of the parts that the writer takes; it must live until the output
# is written.
const APART_TABLE = Ref{Any}(nothing)

"""
    compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)

Write the package file of `pkg` as `Base.compilecache` does, with the machine
code of each function whose part of `store` holds in the process of the
writer. The process of the writer loads CompilerServer, so `JULIA_LOAD_PATH`
must name an environment that has it. Answer the answer of `Base.compilecache`.
"""
function compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)
    prelude = tempname() * ".jl"
    # `Main` of the writer is closed: the prelude makes no global in it.
    write(prelude, """
        let server = Base.require(Base.PkgId(Base.UUID($(repr(string(Base.PkgId(CompilerServer).uuid)))), "CompilerServer"))
            # No closure: its type would be a new global of `Main`.
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_parts_at_exit), $(repr(abspath(store))))
        end
        """)
    try
        return Base.compilecache(pkg; flags = `-L $prelude`, kwargs...)
    finally
        rm(prelude; force = true)
    end
end

# In the process of the writer: give the writer the parts of `store` at exit.
apart_parts_at_exit(store::String) = atexit(() -> apart_set_parts(store))

function apart_set_parts(store::String)
    # The work of the hook is no code of the package file.
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), nothing)
    try
        table = Base.invokelatest(apart_parts_table, store)
        APART_TABLE[] = table
        table === nothing || ccall(apart_codegen(:jl_set_code_parts), Cvoid, (Any,), table)
    finally
        ccall(:jl_set_newly_inferred, Cvoid, (Any,), Base.newly_inferred)
    end
    return nothing
end

"""
    apart_parts_table(store) -> svec or nothing

The table of the parts of `store` that hold in this process, for
`jl_set_code_parts`. A part holds when its record holds here, the code
instance of this process for its function has a return type that fits, the
edges of that code instance are the edges of the record, and its slots
resolve. A call of a part to a function whose part does not hold names the
code of this image for it, the code of another image, or a call through
`jl_invoke`. Answer `nothing` for a store of another build, CPU or settings.
"""
function apart_parts_table(file::String)
    store = open(deserialize, file)
    settings = apart_settings()
    all(k -> get(store.settings, k, nothing) == settings[k], keys(settings)) || return nothing
    parts = store.parts
    world = Base.get_world_counter()
    globals = apart_globals()
    memo = IdDict{Core.TypeName, Bool}()
    global_holds = Vector{Union{Nothing, Bool}}(nothing, length(store.globals))
    function holds(i)
        if global_holds[i] === nothing
            path, name, print = store.globals[i]
            mod = apart_module(path)
            global_holds[i] = mod isa Module && apart_binding_print(mod, name) == print
        end
        return global_holds[i]::Bool
    end
    made = IdDict{Core.MethodInstance, Core.CodeInstance}()
    mis = Vector{Any}(nothing, length(parts))
    slots = Vector{Any}(nothing, length(parts))
    reasons = Dict{Symbol, Int}()
    refuse(reason) = (reasons[reason] = get(reasons, reason, 0) + 1; nothing)
    for (k, part) in enumerate(parts)
        isempty(part.entries) && continue
        e = part.entries[1]
        e.sig === nothing && continue
        apart_types_hold(store.types, memo, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges)) ||
            (refuse(:types); continue)
        all(key -> key === nothing || apart_types_hold(store.types, memo, key), part.keys) || (refuse(:slot_types); continue)
        all(holds, e.globals) || (refuse(:globals); continue)
        mi = apart_value(ApartKey(:mi, e.types, e.sig))
        mi isa Core.MethodInstance || (refuse(:method); continue)
        # The code instance of this process must be the one that the record
        # describes: the same return type, and the same edges.
        ci = apart_cached(mi, world)
        # A `precompile` statement only marks a method instance; the writer
        # infers it later in this world. The same inference now gives the code
        # instance that the record must describe, and the writer then finds it.
        ci === nothing && (ci = Base.Compiler.typeinf_ext(Base.Compiler.NativeInterpreter(world), mi,
                                                          Base.Compiler.SOURCE_MODE_NOT_REQUIRED))
        ci isa Core.CodeInstance || (refuse(:no_code_instance); continue)
        apart_same_return(ci.rettype, e.rettype) || (refuse(:return_type); continue)
        edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
        length(edges) == length(e.edges) &&
            all(i -> e.edges[i] !== nothing && apart_same(e.edges[i], apart_key(edges[i], globals)), eachindex(edges)) ||
            (refuse(:edges); continue)
        resolved = Any[key === nothing ? nothing : apart_slot(key, made) for key in part.keys]
        any(i -> part.keys[i] === nothing || resolved[i] === nothing && part.keys[i].kind !== :value, eachindex(resolved)) &&
            (refuse(:slots); continue)
        mis[k] = mi
        slots[k] = resolved
    end
    # The callees that no part of the table defines.
    index = Dict{String, Int}(part.name => k for (k, part) in enumerate(parts))
    records = Dict{String, Any}(x.name => x for x in store.existing)
    function callee(name)
        j = get(index, name, 0)
        if j != 0
            mis[j] isa Core.MethodInstance && return mis[j]
            e = isempty(parts[j].entries) ? nothing : parts[j].entries[1]
            (e === nothing || e.sig === nothing) && return nothing
            return apart_value(ApartKey(:mi, e.types, e.sig))
        end
        x = get(records, name, nothing)
        x === nothing && return nothing
        return apart_value(ApartKey(:mi, x.types, x.sig))
    end
    # A part links when each name that it calls is a part that links, or a
    # method instance of this process, which an alias serves.
    linked = Bool[mis[k] isa Core.MethodInstance for k in eachindex(parts)]
    found = Dict{String, Any}()
    target(name) = get!(() -> callee(name), found, name)
    changed = true
    while changed
        changed = false
        for k in eachindex(parts)
            linked[k] || continue
            for (name, api) in parts[k].calls
                j = get(index, name, 0)
                (j != 0 && linked[j] || target(name) isa Core.MethodInstance) && continue
                linked[k] = false
                changed = true
                break
            end
        end
    end
    functions = Any[]
    objects = Any[]
    aliases = Dict{String, Any}()
    for (k, part) in enumerate(parts)
        linked[k] || continue
        for (name, api) in part.calls
            j = get(index, name, 0)
            j != 0 && linked[j] && continue
            mi = target(name)::Core.MethodInstance
            ci = apart_cached(mi, world)
            other = ci isa Core.CodeInstance && getfield(ci, :invoke, :acquire) != C_NULL ? ci : nothing
            aliases[name] = Core.svec(mi, api, name, other)
        end
        push!(objects, Core.svec(part.object, part.name, slots[k]))
        for e in part.entries
            e.api == APART_INVOKE_CONST && continue
            push!(functions, Core.svec(mis[k], e.api, e.invoke, e.specptr))
        end
    end
    @debug "CompilerServer: the parts that the writer takes" parts = length(parts) functions = length(functions) objects = length(objects) aliases = length(aliases) reasons = collect(reasons)
    return Core.svec(functions, objects, Any[values(aliases)...])
end
