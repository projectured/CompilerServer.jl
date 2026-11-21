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

# The provider of a writer: its store, and whether the writer writes a system
# image, which can not call the code of another image.
struct ApartProvider
    store::String
    system_image::Bool
end

function (provider::ApartProvider)(codeinfos::Vector{Any})
    # The work of this function is no code of the package file: the writer
    # takes the code that its inference marks as new.
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), nothing)
    try
        t = @elapsed APART_TABLE[] = Base.invokelatest(apart_parts_for_writer, provider.store, codeinfos,
                                                       provider.system_image)
        # The work of the provider is garbage now, and the writer allocates its
        # own memory next, with no collection of the garbage before it.
        GC.gc(true)
        @debug "CompilerServer: the provider" seconds = t live_bytes = Base.gc_live_bytes() maxrss = Sys.maxrss()
        return APART_TABLE[]
    catch err
        # The writer compiles each function itself when it gets no table; the
        # writer can not show the error, so the provider shows it.
        print(stderr, "CompilerServer: the provider of the parts failed: ")
        showerror(stderr, err, catch_backtrace())
        println(stderr)
        APART_TABLE[] = nothing
        # The writer now compiles each function: give it the memory of the work.
        GC.gc(true)
        return nothing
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

"""
    create_sysimage_with_parts(packages, store::String; sysimage_build_args = ``, kwargs...)

Build a system image as `PackageCompiler.create_sysimage(packages; kwargs...)`
does, with the machine code of each function whose part of `store` holds in the
build process. A whole build, with no store, compiles each function of the image
as a part and writes the store. The build process loads CompilerServer before the
packages, so the image holds CompilerServer and the packages that it needs.
`kwargs` must give a `cpu_target` with one target: the parts have one.
"""
function create_sysimage_with_parts(packages, store::String; sysimage_build_args::Cmd = ``, kwargs...)
    prelude = tempname() * ".jl"
    server = Base.PkgId(CompilerServer)
    write(prelude, """
        let t = time_ns()
            pushfirst!(LOAD_PATH, $(repr(dirname(dirname(pathof(CompilerServer))))))
            server = Base.require(Base.PkgId(Base.UUID($(repr(string(server.uuid)))), $(repr(server.name))))
            popfirst!(LOAD_PATH)
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_set_provider), $(repr(abspath(store))), true)
            @debug "CompilerServer: the prelude" seconds = (time_ns() - t) / 1e9 _module = server
        end
        """)
    try
        return PackageCompiler.create_sysimage(packages; sysimage_build_args = `$sysimage_build_args -L $prelude`, kwargs...)
    finally
        rm(prelude; force = true)
    end
end

# In the process of the writer, before the package loads: the writer calls the
# provider of `store` when it chooses its code.
function apart_set_provider(store::String, system_image::Bool = false)
    APART_PROVIDER[] = ApartProvider(store, system_image)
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
    apart_parts_for_writer(store, codeinfos, system_image = false) -> svec

The table of the parts for the code `codeinfos` that the writer takes, for
`jl_set_code_parts`, and the new store in the folder `store`.

A part of the old store serves when its function is in `codeinfos` under the
same name, its record holds here, the code instance of `codeinfos` has the
edges of the record, and its slots resolve. Each other function of `codeinfos`
that has no code of another image compiles as a new part, from the code
instance and the source of the writer. So a whole build, with no old store,
compiles each function as a part, and the writer compiles none. For a system
image, the code of another image compiles as a part too: a system image can not
call the code of another image.

The new store holds the parts that served and the new ones. A call of a part to
a function that no part of the table defines names the code of this image for
it, the code of another image, or a call through `jl_invoke`. The table names
the file of the object of each part, which the writer reads when it writes the
image: no object stays in memory.
"""
function apart_parts_for_writer(store::String, codeinfos::Vector{Any}, system_image::Bool = false)
    C = Base.Compiler
    world = Base.get_world_counter()
    pairs = apart_pairs(codeinfos)
    # The code that the writer takes, by the name of its part, in the order of the
    # list: a method instance can have two code instances here, with other return
    # types, so other names and other functions. A name can stand for more than
    # one code instance of the list; they have the same function.
    taken = Dict{String, Any}()
    cis_of = Dict{String, Vector{Any}}()
    order = String[]
    t_names = @elapsed for p in pairs
        name = apart_part_name(p[1])
        if !haskey(taken, name)
            taken[name] = p
            push!(order, name)
        end
        push!(get!(Vector{Any}, cis_of, name), p[1])
    end
    t_read = @elapsed old = apart_read_index(store)
    settings = apart_settings()
    if old !== nothing && !all(k -> get(old.settings, k, nothing) == settings[k], keys(settings))
        old = nothing
    end
    reasons = Dict{Symbol, Int}()
    # The tables of the new store: the types of the parts that serve, recorded
    # again here, and of the new ones.
    reads = ApartReads()
    types = Dict{String, Vector{String}}()
    seen = IdDict{Core.TypeName, Nothing}()
    # The edges of the parts that serve name method instances, types and
    # bindings: their check needs no map of the constants, and an edge to a
    # constant object then has no key, so its part does not serve.
    no_globals = IdDict{Any, Tuple{Tuple, Symbol, Tuple}}()
    t_held = @elapsed held = old === nothing ? Any[] :
        apart_held_parts(store, old, taken, no_globals, reasons, types, seen)
    held_names = Set{String}(h.part.name for h in held)
    # The new parts: each function of the file with no part that serves, and no
    # code of another image, which the writer calls as it calls other images.
    new_names = String[name for name in order if !(name in held_names) && (system_image || !apart_from_image(taken[name][1]))]
    t_globals = @elapsed globals = isempty(new_names) ? no_globals : apart_globals()
    # The names of all code that a new part can call: the closure of inference.
    # Each callee of a system image is in the list of the writer.
    t_infer = @elapsed closure = isempty(new_names) || system_image ? Any[] :
        apart_pairs(C.typeinf_ext_toplevel(Any[unique(C.get_ci_mi(taken[n][1]) for n in new_names)...],
                                           UInt[world], C.TRIM_NO, false)[1])
    cis = Any[p[1] for p in pairs]
    append!(cis, Any[p[1] for p in closure])
    closure = nothing
    t_names += @elapsed names = Any[apart_part_name(ci) for ci in cis]
    t_table = time_ns()
    emit_pairs = Any[taken[n] for n in new_names]
    # Each new part goes to its files in the store as soon as it is made.
    changed = Ref(0)
    t_store = Ref(0.0)
    sink = function (part)
        t_store[] += @elapsed changed[] += apart_store_part!(store, part)
        return apart_part_summary(store, part)
    end
    r = apart_emit_parts(emit_pairs, Any[new_names...], cis, names, globals; reads, types, seen, sink)
    emit_pairs = nothing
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
    for h in held
        push!(candidates, h)
    end
    for (i, part) in enumerate(r.parts)
        push!(candidates, (part = part, mi = C.get_ci_mi(taken[new_names[i]][1]), slots = r.slot_objects[i]))
    end
    defined = Set{String}(c.part.name for c in candidates)
    # A part whose call reaches no method instance does not link, and the
    # names that it defines then need aliases too.
    linked = trues(length(candidates))
    again = true
    while again
        again = false
        for (i, c) in enumerate(candidates)
            linked[i] || continue
            all(((name, api),) -> name in defined || callee(name) isa Core.MethodInstance, c.part.calls) && continue
            linked[i] = false
            delete!(defined, c.part.name)
            again = true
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
        push!(objects, Core.svec(c.part.path, c.part.name, c.slots))
        # The table names each code instance of the list that the part serves.
        for e in c.part.entries, ci in cis_of[c.part.name]
            e.api == APART_INVOKE_CONST && continue
            push!(functions, Core.svec(ci, e.api, e.invoke, e.specptr))
        end
    end
    table = Core.svec(functions, objects, Any[values(aliases)...])
    t_table = (time_ns() - t_table) / 1e9 - r.emit_seconds - r.keys_seconds - r.reads_seconds - t_store[]
    t_existing = time_ns()
    # The new store. The records of the system image and of other images serve
    # the calls of a later build.
    existing = Any[]
    seen_names = Set{String}()
    for (ci, name) in zip(cis, names)
        !system_image && apart_from_image(ci) && C.get_ci_mi(ci).def isa Method && !(name in seen_names) || continue
        push!(seen_names, name)
        mi = C.get_ci_mi(ci)
        push!(existing, (name = name, types = mi.specTypes, sig = apart_method_ref(mi.def), rettype = ci.rettype))
    end
    for x in (old === nothing ? Any[] : old.existing)
        x.name in seen_names || (push!(existing, x); push!(seen_names, x.name))
    end
    t_existing = (time_ns() - t_existing) / 1e9
    t_check = @elapsed changed[] += apart_check_existing!(existing)
    t_write = @elapsed apart_write_index(store, (settings = settings, types = types, existing = existing,
                                                 names = String[c.part.name for c in candidates]))
    # The counts of this write: plain data, which a process can read with no
    # package of the store loaded.
    apart_write_file(apart_last_file(store),
                     apart_serialized((held = length(held), new = length(r.parts), linked = count(linked),
                                       emit_seconds = r.emit_seconds, reasons = reasons, round_trip_changes = changed[])))
    @debug "CompilerServer: the parts that the writer takes" functions = length(taken) held = length(held) new = length(r.parts) linked = count(linked) aliases = length(aliases) reasons = collect(reasons) held_seconds = t_held infer_seconds = t_infer emit_seconds = r.emit_seconds store_seconds = t_store[] check_seconds = t_check globals_seconds = t_globals read_seconds = t_read write_seconds = t_write names_seconds = t_names table_seconds = t_table existing_seconds = t_existing records_seconds = r.keys_seconds + r.reads_seconds
    return table
end

# Whether the code of `ci` comes from an image that this process loaded.
apart_from_image(ci::Core.CodeInstance) =
    getfield(ci, :flags, :acquire) & 0b0100 != 0 && getfield(ci, :invoke, :acquire) != C_NULL

# The parts of the old store `store` (with its index `index`) that serve for the
# code instances `taken` that the writer takes, by the names of their parts: each
# as (the summary of the part, its method instance, the Julia objects of its
# slots). The records are read one
# at a time, and the types of each part that serves go into `types`. `reasons`
# counts why the others do not serve.
function apart_held_parts(store::String, index::NamedTuple, taken::Dict{String, Any}, globals, reasons,
                          types::Dict{String, Vector{String}}, seen::IdDict{Core.TypeName, Nothing})
    memo = IdDict{Core.TypeName, Bool}()
    global_memo = Dict{Tuple{Tuple, Symbol}, Bool}()
    holds(read) = apart_global_holds(global_memo, read)
    refuse(reason) = (reasons[reason] = get(reasons, reason, 0) + 1; nothing)
    made = IdDict{Core.MethodInstance, Core.CodeInstance}()
    held = Any[]
    for name in index.names
        part = try
            apart_read_record(store, name)
        catch
            refuse(:unreadable)
            continue
        end
        isempty(part.entries) && continue
        e = part.entries[1]
        e.sig === nothing && continue
        apart_types_hold(index.types, memo, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges)) ||
            (refuse(:types); continue)
        all(key -> key === nothing || apart_types_hold(index.types, memo, key), part.keys) || (refuse(:slot_types); continue)
        all(holds, e.globals) || (refuse(:globals); continue)
        mi = apart_value(ApartKey(:mi, e.types, e.sig))
        mi isa Core.MethodInstance || (refuse(:method); continue)
        # The code instance that the writer takes must be the one that the
        # record describes: the same name, so the same method instance and the
        # same return type, and the same edges.
        pair = get(taken, name, nothing)
        pair === nothing && (refuse(:not_in_the_file); continue)
        ci = pair[1]::Core.CodeInstance
        Base.Compiler.get_ci_mi(ci) === mi || (refuse(:method); continue)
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
        isfile(apart_object_file(store, name)) || (refuse(:no_object); continue)
        resolved = Any[key === nothing ? nothing : apart_slot(key, made) for key in part.keys]
        any(i -> part.keys[i] === nothing || resolved[i] === nothing && part.keys[i].kind !== :value, eachindex(resolved)) &&
            (refuse(:slots); continue)
        apart_record_types!(types, seen, part.keys)
        for e in part.entries
            apart_record_types!(types, seen, (e.types, e.sig, e.rettype, e.exctype, e.const_key, e.edges))
        end
        summary = apart_part_summary(store, part; bytes = filesize(apart_object_file(store, name)))
        push!(held, (part = summary, mi = mi, slots = resolved))
    end
    return held
end

# The provider runs in the process of the writer with its code from the package
# file of this package: code that the writer process infers before the provider
# switches the tracking off would become code of the new file.
precompile(Tuple{ApartProvider, Vector{Any}})
precompile(apart_set_provider, (String, Bool))
precompile(apart_parts_for_writer, (String, Vector{Any}, Bool))
precompile(apart_held_parts, (String, NamedTuple, Dict{String, Any}, IdDict{Any, Tuple{Tuple, Symbol, Tuple}},
                              Dict{Symbol, Int}, Dict{String, Vector{String}}, IdDict{Core.TypeName, Nothing}))
precompile(apart_check_existing!, (Vector{Any},))
precompile(apart_globals, ())
precompile(apart_pairs, (Vector{Any},))
precompile(apart_types_hold, (Dict{String, Vector{String}}, IdDict{Core.TypeName, Bool}, Any))
precompile(apart_value, (ApartKey,))
precompile(apart_slot, (ApartKey, IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_same_edge, (Any, Any))
precompile(apart_key, (Any, IdDict{Any, Tuple{Tuple, Symbol, Tuple}}, IdDict{Any, Tuple{ApartMethod, Int}}))
precompile(apart_part_name, (Core.CodeInstance,))
precompile(apart_binding_print, (Module, Symbol))
