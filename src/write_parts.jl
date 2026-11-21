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
        t = @elapsed APART_TABLE[] = Base.invokelatest(apart_parts_for_writer, provider.store, codeinfos)
        @debug "CompilerServer: the provider" seconds = t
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
        let t = time_ns(), server = Base.require(Base.PkgId(Base.UUID($(repr(string(Base.PkgId(CompilerServer).uuid)))), "CompilerServer"))
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_set_provider), $(repr(abspath(store))))
            @debug "CompilerServer: the prelude" seconds = (time_ns() - t) / 1e9 _module = server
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
    apart_parts_for_writer(store, codeinfos) -> svec

The table of the parts for the code `codeinfos` that the writer takes, for
`jl_set_code_parts`, and the new store in the file `store`.

A part of the old store serves when its function is in `codeinfos` under the
same name, its record holds here, the code instance of `codeinfos` has the
edges of the record, and its slots resolve. Each other function of `codeinfos`
that has no code of another image compiles as a new part, from the code
instance and the source of the writer. So a whole build, with no old store,
compiles each function as a part, and the writer compiles none.

The new store holds the parts that served and the new ones. A call of a part to
a function that no part of the table defines names the code of this image for
it, the code of another image, or a call through `jl_invoke`.
"""
function apart_parts_for_writer(file::String, codeinfos::Vector{Any})
    C = Base.Compiler
    world = Base.get_world_counter()
    pairs = apart_pairs(codeinfos)
    taken = IdDict{Core.MethodInstance, Any}()
    for p in pairs
        taken[C.get_ci_mi(p[1])] = p
    end
    t_read = @elapsed old = isfile(file) ? open(deserialize, file) : nothing
    settings = apart_settings()
    if old !== nothing && !all(k -> get(old.settings, k, nothing) == settings[k], keys(settings))
        old = nothing
    end
    reasons = Dict{Symbol, Int}()
    # The edges of the parts that serve name method instances, types and
    # bindings: their check needs no map of the constants, and an edge to a
    # constant object then has no key, so its part does not serve.
    no_globals = IdDict{Any, Tuple{Tuple, Symbol, Tuple}}()
    t_held = @elapsed held = old === nothing ? Any[] : apart_held_parts(old, taken, no_globals, reasons)
    held_mis = IdDict{Core.MethodInstance, Nothing}(mi => nothing for (_, mi, _) in held)
    # The new parts: each function of the file with no part that serves, and no
    # code of another image, which the writer calls as it calls other images.
    new_mis = Any[mi for mi in keys(taken) if !haskey(held_mis, mi) && !apart_from_image(taken[mi][1])]
    t_globals = @elapsed globals = isempty(new_mis) ? no_globals : apart_globals()
    # The names of all code that a new part can call: the closure of inference.
    t_infer = @elapsed closure = isempty(new_mis) ? Any[] :
        apart_pairs(C.typeinf_ext_toplevel(Any[new_mis...], UInt[world], C.TRIM_NO, false)[1])
    cis = Any[p[1] for p in pairs]
    append!(cis, Any[p[1] for p in closure])
    t_names = @elapsed names = Any[apart_part_name(ci) for ci in cis]
    # The tables of the new store: the parts that serve keep their records, with
    # the indexes of the new tables, and their types recorded again here.
    reads = ApartReads()
    types = Dict{String, Vector{String}}()
    seen = IdDict{Core.TypeName, Nothing}()
    stored = Any[]
    t_rebase = @elapsed for (k, _, _) in held
        part = old.parts[k]
        entries = Any[merge(e, (globals = Int[apart_global_index!(reads, old.globals[i]) for i in e.globals],))
                      for e in part.entries]
        apart_record_types!(types, seen, part.keys)
        for e in entries
            apart_record_types!(types, seen, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
        end
        push!(stored, merge(part, (entries = entries,)))
    end
    t_table = time_ns()
    emit_pairs = Any[taken[mi] for mi in new_mis]
    r = apart_emit_parts(emit_pairs, Any[apart_part_name(p[1]) for p in emit_pairs], cis, names, globals;
                         reads, types, seen)
    # The table of the writer: each part that serves and each new one.
    by_name = Dict{String, Any}()
    for (ci, name) in zip(cis, names)
        by_name[name] = ci
    end
    records = old === nothing ? Dict{String, Any}() : Dict{String, Any}(x.name => x for x in old.existing)
    function callee(name)
        ci = get(by_name, name, nothing)
        ci isa Core.CodeInstance && return C.get_ci_mi(ci)
        x = get(records, name, nothing)
        x === nothing && return nothing
        return apart_value(ApartKey(:mi, x.types, x.sig))
    end
    candidates = Any[]
    for (i, (k, mi, slots)) in enumerate(held)
        push!(candidates, (part = stored[i], mi = mi, slots = slots))
    end
    for (i, part) in enumerate(r.parts)
        push!(candidates, (part = part, mi = new_mis[i], slots = r.slot_objects[i]))
    end
    defined = Set{String}(c.part.name for c in candidates)
    # A part whose call reaches no method instance does not link, and the
    # names that it defines then need aliases too.
    linked = trues(length(candidates))
    changed = true
    while changed
        changed = false
        for (i, c) in enumerate(candidates)
            linked[i] || continue
            all(((name, api),) -> name in defined || callee(name) isa Core.MethodInstance, c.part.calls) && continue
            linked[i] = false
            delete!(defined, c.part.name)
            changed = true
        end
    end
    functions = Any[]
    objects = Any[]
    aliases = Dict{String, Any}()
    for (i, c) in enumerate(candidates)
        linked[i] || continue
        for (name, api) in c.part.calls
            name in defined && continue
            mi = callee(name)::Core.MethodInstance
            ci = apart_cached(mi, world)
            other = ci isa Core.CodeInstance && getfield(ci, :invoke, :acquire) != C_NULL ? ci : nothing
            aliases[name] = Core.svec(mi, api, name, other)
        end
        push!(objects, Core.svec(c.part.object, c.part.name, c.slots))
        for e in c.part.entries
            e.api == APART_INVOKE_CONST && continue
            push!(functions, Core.svec(c.mi, e.api, e.invoke, e.specptr))
        end
    end
    table = Core.svec(functions, objects, Any[values(aliases)...])
    t_table = (time_ns() - t_table) / 1e9 - r.emit_seconds - r.keys_seconds - r.reads_seconds
    t_existing = time_ns()
    # The new store. The records of the system image and of other images serve
    # the calls of a later build.
    existing = Any[]
    seen_names = Set{String}()
    for (ci, name) in zip(cis, names)
        apart_from_image(ci) && C.get_ci_mi(ci).def isa Method && !(name in seen_names) || continue
        push!(seen_names, name)
        mi = C.get_ci_mi(ci)
        push!(existing, (name = name, types = mi.specTypes, sig = apart_method_ref(mi.def), rettype = ci.rettype))
    end
    for x in (old === nothing ? Any[] : old.existing)
        x.name in seen_names || (push!(existing, x); push!(seen_names, x.name))
    end
    t_existing = (time_ns() - t_existing) / 1e9
    t_check = @elapsed apart_check_store!(r.parts, existing)
    t_write = @elapsed apart_write_store(file, (settings = settings, globals = reads.globals, types = types,
                                                parts = vcat(stored, r.parts), existing = existing))
    # The counts of this write, beside the store: plain data, which a process
    # can read with no package of the store loaded.
    apart_write_store(file * ".last", (held = length(held), new = length(r.parts), linked = count(linked),
                                       emit_seconds = r.emit_seconds, reasons = reasons))
    @debug "CompilerServer: the parts that the writer takes" functions = length(taken) held = length(held) new = length(r.parts) linked = count(linked) aliases = length(aliases) reasons = collect(reasons) held_seconds = t_held infer_seconds = t_infer emit_seconds = r.emit_seconds check_seconds = t_check globals_seconds = t_globals read_seconds = t_read write_seconds = t_write names_seconds = t_names rebase_seconds = t_rebase table_seconds = t_table existing_seconds = t_existing records_seconds = r.keys_seconds + r.reads_seconds
    return table
end

# Whether the code of `ci` comes from an image that this process loaded.
apart_from_image(ci::Core.CodeInstance) =
    getfield(ci, :flags, :acquire) & 0b0100 != 0 && getfield(ci, :invoke, :acquire) != C_NULL

# The index of the global `(path, name, print)` in the table of `reads`.
function apart_global_index!(reads::ApartReads, read::Tuple)
    path, name, print = read
    return get!(reads.index, (path, name)) do
        push!(reads.globals, (path, name, print))
        length(reads.globals)
    end
end

# The parts of the old store `store` that serve for the code instances `taken`
# that the writer takes: each as (index, method instance, Julia objects of its
# slots). `reasons` counts why the others do not serve.
function apart_held_parts(@nospecialize(store), taken::IdDict{Core.MethodInstance, Any}, globals, reasons)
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
    refuse(reason) = (reasons[reason] = get(reasons, reason, 0) + 1; nothing)
    made = IdDict{Core.MethodInstance, Core.CodeInstance}()
    held = Any[]
    for (k, part) in enumerate(store.parts)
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
        # record describes: the same name, so the same return type, and the
        # same edges.
        pair = get(taken, mi, nothing)
        pair === nothing && (refuse(:not_in_the_file); continue)
        ci = pair[1]::Core.CodeInstance
        apart_part_name(ci) == part.name || (refuse(:return_type); continue)
        edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
        if !(length(edges) == length(e.edges) && all(i -> apart_same_edge(e.edges[i], apart_key(edges[i], globals)), eachindex(edges)))
            if get(reasons, :edges, 0) < 4
                first_other = findfirst(i -> i > length(edges) || i > length(e.edges) ||
                                             !apart_same_edge(e.edges[i], apart_key(edges[i], globals)), 1:max(length(edges), length(e.edges)))
                @debug "CompilerServer: other edges in the writer" mi length(edges) length(e.edges) first_other record = get(e.edges, first_other, nothing) writer = (first_other <= length(edges) ? edges[first_other] : nothing)
            end
            refuse(:edges)
            continue
        end
        resolved = Any[key === nothing ? nothing : apart_slot(key, made) for key in part.keys]
        any(i -> part.keys[i] === nothing || resolved[i] === nothing && part.keys[i].kind !== :value, eachindex(resolved)) &&
            (refuse(:slots); continue)
        push!(held, (k, mi, resolved))
    end
    return held
end

# The provider runs in the process of the writer with its code from the package
# file of this package: code that the writer process infers before the provider
# switches the tracking off would become code of the new file.
precompile(Tuple{ApartProvider, Vector{Any}})
precompile(apart_set_provider, (String,))
precompile(apart_parts_for_writer, (String, Vector{Any}))
precompile(apart_held_parts, (Any, IdDict{Core.MethodInstance, Any}, IdDict{Any, Tuple{Tuple, Symbol, Tuple}}, Dict{Symbol, Int}))
precompile(apart_check_store!, (Vector{Any}, Vector{Any}))
precompile(apart_globals, ())
precompile(apart_pairs, (Vector{Any},))
precompile(apart_types_hold, (Dict{String, Vector{String}}, IdDict{Core.TypeName, Bool}, Any))
precompile(apart_value, (ApartKey,))
precompile(apart_slot, (ApartKey, IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_same_edge, (Any, Any))
precompile(apart_key, (Any, IdDict{Any, Tuple{Tuple, Symbol, Tuple}}, IdDict{Any, Tuple{ApartMethod, Int}}))
precompile(apart_part_name, (Core.CodeInstance,))
precompile(apart_binding_print, (Module, Symbol))
