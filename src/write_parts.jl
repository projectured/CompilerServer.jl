# The writer of package files takes code from parts (step C of the plan): the
# writer compiles only the functions whose part does not hold in its process,
# and takes the machine code of each other one from its part of a store
# (`jl_set_code_parts` of the branch `pr-code-from-parts`).
#
# The writer calls a function of this package after the bridge of the compiler
# has chosen the code of the package file, in the latest world: the function
# gets that list, checks each part against the code instance of the list, and
# answers the table of the parts. A wrap of the bridge itself can not serve:
# the writer calls the bridge in the world of the compiler, where no method of
# this package exists.

# The function that the writer calls, with its store, and the table that it
# answers: both must live until the output is written, because the writer
# reads the Julia objects of the slots of the table then.
const APART_PROVIDER = Ref{Any}(nothing)
const APART_TABLE = Ref{Any}(nothing)

struct ApartProvider
    store::String
end

function (provider::ApartProvider)(codeinfos::Vector{Any})
    # The work of this function is no code of the package file: the writer
    # takes the code that its inference marks as new.
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), nothing)
    try
        APART_TABLE[] = Base.invokelatest(apart_parts_table, provider.store, codeinfos)
        return APART_TABLE[]
    finally
        ccall(:jl_set_newly_inferred, Cvoid, (Any,), Base.newly_inferred)
    end
end

"""
    compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)

Write the package file of `pkg` as `Base.compilecache` does, with the machine
code of each function whose part of `store` holds in the process of the
writer. The process of the writer loads CompilerServer, so `JULIA_LOAD_PATH`
must name an environment that has it. Answer the answer of `Base.compilecache`.
"""
function compilecache_with_parts(pkg::Base.PkgId, store::String; kwargs...)
    prelude = tempname() * ".jl"
    # `Main` of the writer is closed: the prelude makes no global in it, and no
    # closure, whose type would be a global.
    write(prelude, """
        let server = Base.require(Base.PkgId(Base.UUID($(repr(string(Base.PkgId(CompilerServer).uuid)))), "CompilerServer"))
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_set_provider), $(repr(abspath(store))))
        end
        """)
    try
        return Base.compilecache(pkg; flags = `-L $prelude`, kwargs...)
    finally
        rm(prelude; force = true)
    end
end

# In the process of the writer, before the package loads: the writer calls the
# provider of `store` when it chooses its code.
function apart_set_provider(store::String)
    APART_PROVIDER[] = ApartProvider(store)
    ccall(apart_codegen(:jl_set_code_parts), Cvoid, (Any,), APART_PROVIDER[])
    return nothing
end

# Whether two keys of edges name the same dependency. An edge to a code
# instance and an edge to its method instance are the same: the check of the
# loader and the backedges take the method instance of a code instance edge.
function apart_same_edge(@nospecialize(x), @nospecialize(y))
    (x === nothing || y === nothing) && return false
    if x isa ApartKey && y isa ApartKey && x.kind in (:ci, :mi) && y.kind in (:ci, :mi)
        return apart_same(x.a, y.a) && apart_same(x.b, y.b)
    end
    return apart_same(x, y)
end

"""
    apart_parts_table(store, codeinfos) -> svec or nothing

The table of the parts of `store` for the code `codeinfos` that the writer
takes, for `jl_set_code_parts`. A part holds when its function is in
`codeinfos`, its record holds here, the code instance of `codeinfos` has a
return type that fits and the edges of the record, and its slots resolve. A
call of a part to a function whose part does not hold names the code of this
image for it, the code of another image, or a call through `jl_invoke`. Answer
`nothing` for a store of another build, CPU or settings.
"""
function apart_parts_table(file::String, codeinfos::Vector{Any})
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
    # The code instances that the writer takes, by method instance.
    taken = IdDict{Core.MethodInstance, Core.CodeInstance}()
    for item in codeinfos
        item isa Core.CodeInstance && (taken[Base.Compiler.get_ci_mi(item)] = item)
    end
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
        # The code instance that the writer takes must be the one that the
        # record describes: the same return type, and the same edges.
        ci = get(taken, mi, nothing)
        ci isa Core.CodeInstance || (refuse(:not_in_the_file); continue)
        apart_same_return(ci.rettype, e.rettype) || (refuse(:return_type); continue)
        edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
        if !(length(edges) == length(e.edges) &&
             all(i -> apart_same_edge(e.edges[i], apart_key(edges[i], globals)), eachindex(edges)))
            first_other = findfirst(i -> i > length(edges) || i > length(e.edges) ||
                                         !apart_same_edge(e.edges[i], apart_key(edges[i], globals)), 1:max(length(edges), length(e.edges)))
            @debug "CompilerServer: other edges in the writer" mi length(edges) length(e.edges) first_other record = get(e.edges, first_other, nothing) writer = (first_other !== nothing && first_other <= length(edges) ? edges[first_other] : nothing)
            refuse(:edges)
            continue
        end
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

# The provider runs in the process of the writer with its code from the package
# file of this package: code that the writer process infers before the provider
# switches the tracking off would become code of the new file.
precompile(Tuple{ApartProvider, Vector{Any}})
precompile(apart_set_provider, (String,))
