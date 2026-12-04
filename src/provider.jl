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

# The function that the writer calls, with its store. The writer roots the
# table that it answers until it has saved the image
# (`jl_get_llvm_code_parts`), so nothing of this package keeps the table: a
# system image saves each object that a global or the storage of the root task
# reaches.
const APART_PROVIDER = Ref{Any}(nothing)

"""
    ApartSession()

What a process that stays keeps between two calls of its provider: for each
code instance that the last call served, its part, with the method instance and
the Julia objects of its slots. A call with a session reads and checks the
record of a part only for a code instance that the session does not have under
the same name. A writer process calls its provider once and has no session.

A process that started from an image of its product has the same knowledge of
the code of that image, when the manifest of the product is the manifest that
the writer of the image wrote (`image_resume!`): `image_versions` holds the
version of each part of that manifest, by its name. A call takes that version
for a code instance of the image with no check of its code
(`apart_image_part`), and `taken_by_image` counts the parts that the last call
took in this way.
"""
mutable struct ApartSession
    parts::IdDict{Any, Any}
    image_versions::Dict{String, String}
    taken_by_image::Int
    ApartSession() = new(IdDict{Any, Any}(), Dict{String, String}(), 0)
end

# The heap of a writer above which the provider collects its garbage at its end.
const APART_COLLECT_ABOVE = 2^30

# The provider of a writer: its store, whether the writer writes a system image,
# which can not call the code of another image, the name of the product in the
# store, and the root folder of the product (`nothing` for none).
struct ApartProvider
    store::String
    system_image::Bool
    product::String
    root::Union{String, Nothing}
end

# The writer calls the provider between `jl_parts_provider_enter` and
# `jl_parts_provider_leave`, so its work is no code of the package file and leaves
# no root and no fixed object id in it.
function (provider::ApartProvider)(codeinfos::Vector{Any})
    # The provider is done after this call: the writer holds the table, and the
    # image holds no global of the provider that the call filled.
    APART_PROVIDER[] = nothing
    try
        memory_mark("writer: the provider starts")
        t = @elapsed table = Base.invokelatest(apart_parts_for_writer, provider.store, codeinfos,
                                               provider.system_image, provider.product, provider.root)
        apart_forget_caches!()
        memory_mark("writer: the provider made its table"; collect = false)
        # The work of the provider is garbage now, and the writer allocates its
        # own memory next, with no collection of the garbage before it. A full
        # collection costs a small writer more time than it gives back memory.
        t_gc = @elapsed Base.gc_live_bytes() > APART_COLLECT_ABOVE && GC.gc(true)
        @debug "CompilerServer: the provider" seconds = t gc_seconds = t_gc live_bytes = Base.gc_live_bytes() maxrss = Sys.maxrss()
        memory_mark("writer: the provider ends, after its collection"; collect = false)
        return table
    catch err
        # The writer compiles each function itself when it gets no table; the
        # writer can not show the error, so the provider shows it.
        print(stderr, "CompilerServer: the provider of the parts failed: ")
        showerror(stderr, err, catch_backtrace())
        println(stderr)
        apart_forget_caches!()
        # The writer now compiles each function: give it the memory of the work.
        GC.gc(true)
        return nothing
    end
end

# The provider by name of a writer of a package file (`compilecache_with_parts`):
# the writer loads this package only when it calls this function with the
# arguments `(store, product, root)`, after the package that it writes is done.
# So the package file requires no module of this package, and the code of the
# package took nothing from the images of this package and of its dependencies.
function apart_provide(args::Tuple, codeinfos::Vector{Any})
    store, product, root = args
    return ApartProvider(store, false, product, root)(codeinfos)
end

# The provider of a writer of a system image (`apart_image_prelude`): the writer
# includes the files of this package only when it calls this function with the
# arguments `(store, product, root)`, after it has selected the code of the image.
function apart_provide_image(args::Tuple, codeinfos::Vector{Any})
    store, product, root = args
    return ApartProvider(store, true, product, root)(codeinfos)
end

# In the process of the writer, before the package loads: the writer calls the
# provider of `store` when it chooses its code, and the provider writes the
# manifest of `product` with its root `root`. The writer of a system image takes
# this form; the writer of a package file takes the provider by name
# (`apart_provide`).
function apart_set_provider(store::String, system_image::Bool = false,
                            product::String = system_image ? "sysimage" : "package",
                            root::Union{String, Nothing} = nothing)
    APART_PROVIDER[] = ApartProvider(store, system_image, product, root)
    ccall(apart_codegen(:jl_set_code_parts), Cvoid, (Any,), APART_PROVIDER[])
    return nothing
end

# Whether two keys of edges name the same dependency. An edge to a code
# instance and an edge to its method instance are the same: the check of the
# loader and the backedges take the method instance of a code instance edge.
function apart_same_edge(@nospecialize(x), @nospecialize(y))
    (x === nothing || y === nothing) && return false
    if x isa ApartKey && y isa ApartKey && x.kind in (:ci, :mi) && y.kind in (:ci, :mi)
        # The method by its place: the source of the callee enters through the
        # identity of the code of the record (`apart_code_identity`).
        return apart_same(x.a, y.a) && x.b isa ApartMethod && y.b isa ApartMethod && x.b.place == y.b.place
    end
    return apart_same(x, y)
end

# The method instance of the callee record `x` of the name `name`, whose code
# instance in this process has that name: a callee of another body keeps the
# name when its interface stays, and the call links to its new code.
function apart_callee_mi(@nospecialize(x), name::String, world::UInt)
    mi = apart_mi(x.types, x.sig; source = false)
    mi isa Core.MethodInstance || return nothing
    ci = apart_cached(mi, world)
    return ci isa Core.CodeInstance && apart_part_name(ci) == name ? mi : nothing
end

"""
    ApartTable

The work of a provider that makes the table of the parts for a writer
(`jl_set_code_parts`) from the code of the writer in groups:
`apart_table_start`, then `apart_table_add!` for each group, then
`apart_table_finish!`. A group is a list of pairs of a code instance and its
source. Each function of a group gets its decision in the call of the group: a
part of the pool serves it, or a new part is made from its source, or the
writer compiles it. So the caller needs the source of a function that a part
serves only until the call of its group ends. `apart_parts_for_writer` gives
all the code of a writer as one group.
"""
mutable struct ApartTable
    store::String
    system_image::Bool
    product::String
    root::Union{String, Nothing}
    session::Union{ApartSession, Nothing}
    image::String
    world::UInt
    settings::Any
    # Whether each call writes its steps into the memory log: for a caller with
    # one group.
    marks::Bool
    # By the name of a part: the pair `[code instance, source]` that the part is
    # checked for and made from (its source goes when its group is done), and
    # each code instance that the part serves. Then the names in the order of
    # the code.
    taken::Dict{String, Any}
    cis_of::Dict{String, Vector{Any}}
    order::Vector{String}
    # Each code instance of the groups, with the name of its part: the names of
    # the functions that a new part can call.
    cis::Vector{Any}
    names::Vector{Any}
    known::Base.IdSet{Any}
    known_names::Set{String}
    # The parts that serve, by name, and of them the parts of the pool, in the
    # order of the code.
    by_part::Dict{String, Any}
    held::Vector{Any}
    made_new::Int
    # The functions whose newest version serves no build, and the names whose
    # newest version does not hold, with the reason.
    writer_names::Set{String}
    again_names::Vector{Tuple{String, Symbol}}
    reasons::Dict{Symbol, Int}
    new_reasons::Dict{Symbol, Int}
    reads::ApartReads
    # The edges of the parts that serve name method instances, types and
    # bindings: their check needs no map of the constants, and an edge to a
    # constant object then has no key, so its part does not serve.
    no_globals::IdDict{Any, Tuple{Tuple, Symbol, Tuple}}
    # The map of the constants of the process, for the keys of a new part: made
    # for the first new part.
    globals::Union{IdDict{Any, Tuple{Tuple, Symbol, Tuple}}, Nothing}
    global_memo::ApartGlobalPrints
    made::IdDict{Core.MethodInstance, Core.CodeInstance}
    # The new functions that call a function with no name yet: their parts are
    # made at the end, when each function of the writer has its name.
    waiting::Vector{String}
    changed::Int
    seconds::Dict{Symbol, Float64}
end

"""
    apart_table_start(store, system_image, product, root, session, image) -> ApartTable

Start the table of the parts for a writer that gives its code in groups, with
the new parts and the manifest of `product` in the store folder `store`. The
arguments are those of `apart_parts_for_writer`.
"""
function apart_table_start(store::String, system_image::Bool, product::String, root::Union{String, Nothing},
                           session::Union{ApartSession, Nothing}, image::String)
    world = Base.get_world_counter()
    apart_for_image!(system_image)
    # Also the code that the writer compiles itself names the files of the
    # packages relative to them, with parts held or new alike.
    apart_set_source_names()
    session === nothing || (session.taken_by_image = 0)
    return ApartTable(store, system_image, product, root, session, image, world, apart_settings(), false,
                      Dict{String, Any}(), Dict{String, Vector{Any}}(), String[], Any[], Any[], Base.IdSet{Any}(),
                      Set{String}(), Dict{String, Any}(), Any[], 0, Set{String}(), Tuple{String, Symbol}[],
                      Dict{Symbol, Int}(), Dict{Symbol, Int}(), ApartReads(),
                      IdDict{Any, Tuple{Tuple, Symbol, Tuple}}(), nothing, ApartGlobalPrints(),
                      IdDict{Core.MethodInstance, Core.CodeInstance}(), String[], 0, Dict{Symbol, Float64}())
end

# Add `seconds` to the time of the step `step` of the table `t`.
apart_table_time!(t::ApartTable, step::Symbol, seconds::Float64) =
    (t.seconds[step] = get(t.seconds, step, 0.0) + seconds; nothing)

# Take back the decision of the name `name`: another function takes the name.
function apart_table_forget!(t::ApartTable, name::String)
    delete!(t.by_part, name)
    delete!(t.writer_names, name)
    filter!(h -> h.part.name::String != name, t.held)
    filter!(!=(name), t.waiting)
    return nothing
end

# Whether the table of a writer names code of the part `part` for its function: the
# part has an entry that is no constant answer. The writer makes a function with
# a constant answer itself, from its source.
function apart_part_has_code(@nospecialize(part))
    for e in part.entries::Vector{Any}
        e.api == APART_INVOKE_CONST || return true
    end
    return false
end

# Whether each function that the source `source` calls by an `:invoke` of a code
# instance has its name in the table `t`. The object of a part calls such a
# function by the name of its part, when the table of the names has it.
function apart_calls_have_names(t::ApartTable, @nospecialize(source))
    source isa Core.CodeInfo || return true
    for statement in source.code
        statement isa Expr && statement.head === :(=) && (statement = statement.args[2])
        statement isa Expr && (statement.head === :invoke || statement.head === :invoke_modify) || continue
        callee = statement.args[1]
        callee isa Core.CodeInstance || continue
        callee in t.known && continue
        apart_part_name(callee) in t.known_names || return false
    end
    return true
end

# Make the new parts of the functions `names` of the table `t` from their pairs
# `pairs`, write them into the pool, and take each one that serves.
#
# A new part serves this build as it serves a later build of the same code: by
# the check of its record, read from the store. So the function of a new part
# that serves no build compiles in the writer in this build also.
function apart_table_emit!(t::ApartTable, names::Vector{String}, pairs::Vector{Any})
    isempty(names) && return nothing
    if t.globals === nothing
        t_globals = @elapsed t.globals = apart_globals()
        apart_table_time!(t, :globals, t_globals)
    end
    # Each new part goes to its files in the pool as soon as it is made.
    t_store = Ref(0.0)
    sink = function (part)
        started = time_ns()
        c, version = apart_store_part!(t.store, part)
        t.changed += c
        t_store[] += (time_ns() - started) / 1e9
        return apart_part_summary(t.store, part, version)
    end
    t.marks && memory_mark("provider: before the emission of the new parts")
    r = apart_emit_parts(pairs, collect(Any, names), t.cis, t.names, t.globals; reads = t.reads, sink)
    t.marks && memory_mark("provider: after the emission of the new parts")
    t.made_new += length(r.parts)
    t_check = @elapsed for (i, part) in enumerate(r.parts)
        name = names[i]
        got = apart_version_holds(t.store, name, part.version::String, t.taken[name][1]::Core.CodeInstance, t.no_globals,
                                  t.global_memo, t.world, t.made, t.new_reasons)
        if got isa Symbol
            t.new_reasons[got] = get(t.new_reasons, got, 0) + 1
            @debug "CompilerServer: a new part does not serve" name reason = got mi = Base.Compiler.get_ci_mi(t.taken[name][1])
        else
            t.by_part[name] = got
        end
    end
    t.marks && memory_mark("provider: the new parts are checked")
    apart_table_time!(t, :emit, r.emit_seconds)
    apart_table_time!(t, :records, r.keys_seconds + r.reads_seconds)
    apart_table_time!(t, :store, t_store[])
    apart_table_time!(t, :check, t_check)
    return nothing
end

"""
    apart_table_add!(t::ApartTable, codeinfos::Vector{Any}) -> IdSet

Take the group `codeinfos` of the code of the writer into the table `t`: the
list that a driver of an image build makes, with a code instance and then its
source for each function.

A part of the pool serves when its function is in the group under the same
name, the record of one of its versions holds here, the code instance has the
edges of the record, and its slots resolve. Each other function of the group
that has no code of another image compiles as a new part, from its code
instance and its source. For a system image, the code of another image compiles
as a part too: a system image can not call the code of another image.

A new part serves by the same check as a part of the pool: the check of its
record, read from the store. So a build that makes a part and a later build of
the same code take the same parts, and the writer compiles the same functions
in both: the function of a new part that does not serve compiles in the writer
(the count `new_reasons` of the manifest, by the reason). The images of the two
builds then have the same code.

The object of a new part calls another function of the writer by the name of
its part. So the part of a function that calls a function with no name yet (a
function of a later group) is made in `apart_table_finish!`.

Answer the code instances of the group that a part serves now: the writer needs
their sources no more. `apart_table_finish!` can take a part out again, when a
function that it calls is gone; the writer then needs the source of its
function again.
"""
function apart_table_add!(t::ApartTable, codeinfos::Vector{Any})
    C = Base.Compiler
    world = t.world
    pairs = apart_pairs(codeinfos)
    # The code that the writer takes, by the name of its part, in the order of the
    # list: a method instance can have two code instances here, with other return
    # types, so other names and other functions. A name can stand for more than
    # one code instance of the list; they have the same function, so the same
    # method instance.
    #
    # A process that defined a method again holds two methods with the same place
    # and the same types: the method that dispatch finds, and the one that it
    # replaced, whose code instances Julia keeps. Their functions have one name
    # and other code. The part serves the function of the method that dispatch
    # finds; the writer compiles the other one itself.
    arrived = String[]
    pair_names = Vector{String}(undef, length(pairs))
    t_names = @elapsed for (k, p) in enumerate(pairs)
        name = pair_names[k] = apart_part_name(p[1])
        push!(t.cis, p[1])
        push!(t.names, name)
        push!(t.known, p[1])
        push!(t.known_names, name)
        first = get(t.taken, name, nothing)
        if first === nothing
            t.taken[name] = p
            push!(t.order, name)
            push!(arrived, name)
        elseif C.get_ci_mi(first[1]) !== C.get_ci_mi(p[1])
            apart_dispatch_finds(C.get_ci_mi(p[1]), world) && !apart_dispatch_finds(C.get_ci_mi(first[1]), world) || continue
            t.taken[name] = p
            empty!(t.cis_of[name])
            apart_table_forget!(t, name)
            name in arrived || push!(arrived, name)
        end
        apart_push_once!(get!(Vector{Any}, t.cis_of, name), p[1])
    end
    apart_table_time!(t, :names, t_names)
    # The functions that a part can serve: each function of the group, and no
    # code of another image, which the writer calls as it calls other images.
    wanted = String[name for name in arrived if t.system_image || !apart_from_image(t.taken[name][1])]
    made_again = Tuple{String, Symbol}[]
    t_held = @elapsed held = apart_held_parts(t.store, wanted, t.taken, t.no_globals, t.reasons, made_again, t.session,
                                              t.global_memo, t.made)
    apart_table_time!(t, :held, t_held)
    t.marks && memory_mark("provider: the held parts are read")
    # The code of this function runs in the writer with what its package file
    # compiled: it has loops, and no closure over a part, whose type would
    # follow the type of the part and compile in the writer.
    held_names = Set{String}()
    for h in held
        push!(held_names, h.part.name::String)
        t.by_part[h.part.name::String] = h
        push!(t.held, h)
    end
    # The functions whose newest version serves no build: the writer compiles
    # them. So a build makes a part only from code that the pool does not have,
    # and a build of the code of the pool makes none.
    for x in made_again
        x[2] === :writer ? push!(t.writer_names, x[1]) : push!(t.again_names, x)
    end
    # A function with no source gets no part: its code instance comes from the
    # image of the process (`image_resume!`), and no part of the pool holds for
    # it. The writer infers and compiles it, and the next build makes its part.
    new_names = String[name for name in wanted
                       if !(name in held_names) && !(name in t.writer_names) && t.taken[name][2] !== nothing]
    if !isempty(new_names)
        # The names of all code that a new part can call: the closure of inference.
        # Each callee of a system image is in the list of the writer. (The edges of
        # the code instances do not name each code instance that the code calls:
        # with them, 91 functions of the test project lost their parts.)
        t_infer = @elapsed if !t.system_image
            new_mis = Any[]
            seen_mis = IdDict{Any, Nothing}()
            for n in new_names
                mi = C.get_ci_mi(t.taken[n][1])
                haskey(seen_mis, mi) || (seen_mis[mi] = nothing; push!(new_mis, mi))
            end
            for p in apart_pairs(C.typeinf_ext_toplevel(new_mis, UInt[world], C.TRIM_NO, false)[1])
                name = apart_part_name(p[1])
                push!(t.cis, p[1])
                push!(t.names, name)
                push!(t.known, p[1])
                push!(t.known_names, name)
            end
        end
        apart_table_time!(t, :infer, t_infer)
        ready = String[]
        for name in new_names
            push!(apart_calls_have_names(t, t.taken[name][2]) ? ready : t.waiting, name)
        end
        apart_table_emit!(t, ready, Any[t.taken[name] for name in ready])
    end
    # The code instances that a part serves now, and the end of the sources of
    # the group, but of the functions that wait.
    served = Base.IdSet{Any}()
    for (k, p) in enumerate(pairs)
        c = get(t.by_part, pair_names[k], nothing)
        c === nothing && continue
        apart_part_has_code(c.part) || continue
        for ci in t.cis_of[pair_names[k]]
            ci === p[1] && (push!(served, ci); break)
        end
    end
    for name in arrived
        name in t.waiting || (t.taken[name][2] = nothing)
    end
    return served
end

"""
    apart_table_finish!(t::ApartTable) -> svec

The table of the parts for the code of the groups of `t`, for
`jl_set_code_parts`, and the manifest of the product in the store.

The manifest names the parts that the table takes, and the root, the folder
whose removal ends the product. A call of a part to a function that no part of
the table defines names the code of this image for it, the code of another
image, or a call through `jl_invoke`. The table names the file of the object of
each part, which the writer reads when it writes the image: no object stays in
memory.
"""
function apart_table_finish!(t::ApartTable)
    C = Base.Compiler
    world = t.world
    store = t.store
    session = t.session
    started = time_ns()
    # The parts of the functions that waited for a name.
    waited = String[name for name in t.waiting if !haskey(t.by_part, name) && t.taken[name][2] !== nothing]
    apart_table_emit!(t, waited, Any[t.taken[name] for name in waited])
    for name in waited
        t.taken[name][2] = nothing
    end
    empty!(t.waiting)
    # The table of the writer: each part that serves and each new one.
    by_name = Dict{String, Any}()
    for (ci, name) in zip(t.cis, t.names)
        by_name[name] = ci
    end
    for (name, p) in t.taken
        by_name[name] = p[1]
    end
    # The callees of the parts that serve: the functions that this build does
    # not have in its list.
    records = Dict{String, Any}()
    for h in t.held
        for x in h.part.callees
            records[x.name::String] = x
        end
    end
    function callee(name)
        ci = get(by_name, name, nothing)
        ci isa Core.CodeInstance && return C.get_ci_mi(ci)
        x = get(records, name, nothing)
        x === nothing && return nothing
        return apart_callee_mi(x, name, world)
    end
    # The parts in the order of the code of the writer, the held ones and the new
    # ones alike: so a rebuild lays out its image as a whole build does.
    candidates = Any[]
    for name in t.order
        c = get(t.by_part, name, nothing)
        c === nothing || push!(candidates, c)
    end
    if session !== nothing
        # What the next call of this process takes with no check: the part of
        # each code instance that this call served.
        empty!(session.parts)
        for c in candidates
            name = c.part.name::String
            for ci in t.cis_of[name]
                session.parts[ci] = c
            end
        end
    end
    defined = Set{String}()
    for c in candidates
        push!(defined, c.part.name::String)
    end
    # A part whose call reaches no method instance does not link, and the
    # names that it defines then need aliases too.
    linked = trues(length(candidates))
    again = true
    while again
        again = false
        for i in eachindex(candidates)
            linked[i] || continue
            part = candidates[i].part
            reaches = true
            for (name, api) in part.calls::Vector{Tuple{String, Int32}}
                name in defined || callee(name) isa Core.MethodInstance || (reaches = false; break)
            end
            reaches && continue
            linked[i] = false
            delete!(defined, part.name::String)
            again = true
        end
    end
    functions = Any[]
    objects = Any[]
    aliases = Dict{String, Any}()
    taken_parts = Tuple{String, String}[]
    for i in eachindex(candidates)
        linked[i] || continue
        c = candidates[i]
        push!(taken_parts, (c.part.name::String, c.part.version::String))
        for (name, api) in c.part.calls::Vector{Tuple{String, Int32}}
            name in defined && continue
            mi = callee(name)::Core.MethodInstance
            ci = apart_cached(mi, world)
            other = ci isa Core.CodeInstance && getfield(ci, :invoke, :acquire) != C_NULL ? ci : nothing
            aliases[name] = Core.svec(mi, api, name, other)
        end
        push!(objects, Core.svec(c.part.path, c.part.name, c.slots))
        # The table names each code instance of the list that the part serves.
        for e in c.part.entries::Vector{Any}
            e.api == APART_INVOKE_CONST && continue
            for ci in t.cis_of[c.part.name::String]
                push!(functions, Core.svec(ci, e.api, e.invoke, e.specptr))
            end
        end
    end
    table = Core.svec(functions, objects, collect(Any, values(aliases)))
    seconds = t.seconds
    t_table = (time_ns() - started) / 1e9
    # The manifest: plain data, which a process can read with no package of the
    # store loaded.
    counts = (held = length(t.held), new = t.made_new, linked = count(linked), emit_seconds = get(seconds, :emit, 0.0),
              reasons = t.reasons, new_reasons = t.new_reasons, round_trip_changes = t.changed, again = t.again_names,
              writer = length(t.writer_names), by_image = session === nothing ? 0 : session.taken_by_image)
    t_write = @elapsed apart_write_manifest(store, t.product; settings = t.settings, root = t.root, counts,
                                            parts = taken_parts, image = t.image)
    @debug "CompilerServer: the parts that the writer takes" functions = length(t.taken) held = length(t.held) new = t.made_new linked = count(linked) aliases = length(aliases) reasons = collect(t.reasons) held_seconds = get(seconds, :held, 0.0) infer_seconds = get(seconds, :infer, 0.0) emit_seconds = get(seconds, :emit, 0.0) check_seconds = get(seconds, :check, 0.0) store_seconds = get(seconds, :store, 0.0) globals_seconds = get(seconds, :globals, 0.0) write_seconds = t_write names_seconds = get(seconds, :names, 0.0) table_seconds = t_table records_seconds = get(seconds, :records, 0.0)
    return table
end

"""
    apart_parts_for_writer(store, codeinfos, system_image = false, product, root) -> svec

The table of the parts for the code `codeinfos` that the writer takes, for
`jl_set_code_parts`, with the new parts and the manifest of `product` in the
store folder `store`: the table of an `ApartTable` that takes `codeinfos` as
one group (`apart_table_add!`, `apart_table_finish!`). So a whole build, with an
empty pool, makes a part of each function.

`session` is the session of a process that stays, and `image` the identity of
the image that the writer writes, which the manifest then names.
"""
function apart_parts_for_writer(store::String, codeinfos::Vector{Any}, system_image::Bool = false,
                                product::String = system_image ? "sysimage" : "package",
                                root::Union{String, Nothing} = nothing;
                                session::Union{ApartSession, Nothing} = nothing, image::String = "")
    t = apart_table_start(store, system_image, product, root, session, image)
    t.marks = true
    apart_table_add!(t, codeinfos)
    return apart_table_finish!(t)
end

# Whether the method of `mi` is the method that dispatch finds for its signature
# in `world`: not a method that the process deleted or defined again.
function apart_dispatch_finds(mi::Core.MethodInstance, world::UInt)
    m = mi.def
    m isa Method || return true
    match = Base._which(m.sig; world, raise = false)
    return match !== nothing && match.method === m
end

# Push `x` into `v` unless `v` has that very object: the list of the writer can
# name a code instance more than once.
function apart_push_once!(v::Vector{Any}, @nospecialize(x))
    for y in v
        y === x && return v
    end
    return push!(v, x)
end

# Whether the code of `ci` comes from an image that this process loaded.
apart_from_image(ci::Core.CodeInstance) =
    getfield(ci, :flags, :acquire) & 0b0100 != 0 && getfield(ci, :invoke, :acquire) != C_NULL

# Whether `x` is an object of an image that this process loaded: the image
# holds it, and the process did not make it. A function with a constant answer
# has no code, so its code instance of an image is such an object and has no
# code from the image (`apart_from_image`).
apart_object_of_image(@nospecialize(x)) = ccall(:jl_object_in_image, UInt8, (Any,), x) != 0

# The parts of the pool of `store` that serve for the code instances `taken`
# that the writer takes, by the names `wanted` of their parts: each as (the
# summary of the part, its method instance, the Julia objects of its slots). For
# each name, the versions are read one at a time, the newest first, and the first
# one that holds serves. `reasons` counts why the newest version of each other
# name does not serve, and `again` gets each such name that the pool has a
# version of, with that reason. A caller with more than one call gives each call
# the same `global_memo`, the prints of the globals of this process, and the same
# `made`. With a session, the caller sets its count `taken_by_image` to 0 first.
function apart_held_parts(store::String, wanted::Vector{String}, taken::Dict{String, Any}, globals,
                          reasons::Dict{Symbol, Int}, again::Vector{Tuple{String, Symbol}},
                          session::Union{ApartSession, Nothing} = nothing,
                          global_memo::ApartGlobalPrints = ApartGlobalPrints(),
                          made::IdDict{Core.MethodInstance, Core.CodeInstance} = IdDict{Core.MethodInstance, Core.CodeInstance}())
    world = Base.get_world_counter()
    held = Any[]
    for name in wanted
        if session !== nothing
            # The part that an earlier call of this process served for this very
            # code instance, under this name: Julia makes a new code instance for
            # a function whose code an edit made invalid, so the code of this one
            # is the code that the part was checked for.
            known = get(session.parts, taken[name][1], nothing)
            if known !== nothing && known.part.name::String == name
                push!(held, known)
                continue
            end
            # The part that the image of this process holds for this very code
            # instance, by the manifest of that image.
            version = get(session.image_versions, name, nothing)
            if version !== nothing
                got = apart_image_part(store, name, version, taken[name][1]::Core.CodeInstance, made)
                if got !== nothing
                    push!(held, got)
                    session.taken_by_image += 1
                    continue
                end
            end
        end
        versions = apart_versions(store, name)
        if isempty(versions)
            reasons[:absent] = get(reasons, :absent, 0) + 1
            @debug "CompilerServer: the pool has no part of a function" name mi = Base.Compiler.get_ci_mi(taken[name][1]::Core.CodeInstance)
            continue
        end
        pair = taken[name]
        reason = :absent
        for (i, version) in enumerate(versions)
            got = apart_version_holds(store, name, version, pair[1]::Core.CodeInstance, globals, global_memo,
                                      world, made, reasons)
            if got isa Symbol
                i == 1 && (reason = got)
                continue
            end
            apart_touch(store, name, version)
            push!(held, got)
            reason = :held
            break
        end
        reason === :held && continue
        reasons[reason] = get(reasons, reason, 0) + 1
        reason === :absent && continue
        push!(again, (name, reason))
        @debug "CompilerServer: a part of the pool does not serve" name reason mi = Base.Compiler.get_ci_mi(pair[1]::Core.CodeInstance)
    end
    return held
end

# The part of the version `version` of `name` for the code instance `ci`, as
# (the summary, the method instance, the Julia objects of the slots), or the
# reason why it does not serve. The reason `:writer` is of a version that was
# made from the code of `ci` and that serves no build: its record has no entry,
# or a slot or an edge of it has no key, or a key of it names no object. A part
# that this build makes from that code is that version again, so the writer
# compiles the function itself. It is also the reason of a version whose
# function has an interface that the format of a store does not hold (a type of
# a module with no path): the name of a part fixes its interface.
function apart_version_holds(store::String, name::String, version::String, ci::Core.CodeInstance, globals,
                             global_memo::ApartGlobalPrints, world::UInt,
                             made::IdDict{Core.MethodInstance, Core.CodeInstance}, reasons::Dict{Symbol, Int})
    part = apart_read_record(store, name, version)
    part === nothing && return :unreadable
    return apart_record_holds(store, name, version, part, ci, globals, global_memo, world, made, reasons)
end

# The check of `apart_version_holds` for the record `part`. It takes the record
# as `Any`, and has loops and no closure over the record: so it compiles once,
# in the package file of this package, for each record.
function apart_record_holds(store::String, name::String, version::String, @nospecialize(part),
                            ci::Core.CodeInstance, globals, global_memo::ApartGlobalPrints,
                            world::UInt,
                            made::IdDict{Core.MethodInstance, Core.CodeInstance}, reasons::Dict{Symbol, Int})
    entries, keys, types, calls = part.entries, part.keys, part.types, part.calls
    entries isa Vector{Any} && keys isa Vector{Any} && types isa Dict{String, Vector{String}} &&
        calls isa Vector{Tuple{String, Int32}} || return :unreadable
    # The code of the callees in depth: a callee that the code inlined can have
    # other code with the same source, when its own callees changed; a callee
    # that the code calls by its name must keep its interface.
    call_names = Set{String}()
    for (n, _) in calls
        push!(call_names, n)
    end
    if isempty(entries)
        # The format does not hold the interface of the function: no part of
        # this name has an entry.
        part.interface === false && return :writer
        identity = part.identity
        identity isa UInt64 || return :unreadable
        return identity == apart_code_identity(ci, call_names, world) ? :writer : :no_entries
    end
    e = entries[1]
    e.sig === nothing && return :no_method
    record_edges, record_globals = e.edges, e.globals
    record_edges isa Vector{Any} && record_globals isa Vector{Tuple{Tuple, Symbol, String}} || return :unreadable
    memo = IdDict{Core.TypeName, Bool}()
    apart_types_hold(types, memo, (e.types, e.sig, e.rettype, e.exctype, e.const_key, record_edges)) || return :types
    for key in keys
        key === nothing || apart_types_hold(types, memo, key) || return :slot_types
    end
    for read in record_globals
        apart_global_holds(global_memo, read) || return :globals
    end
    # The code instance that the writer takes must be the one that the record
    # describes: the same name, so the same method instance and the same return
    # type, and the same edges. The method instance of the record is the one of
    # the code instance when the record has its method and its types.
    mi = Base.Compiler.get_ci_mi(ci)
    def = mi.def
    def isa Method && e.types == mi.specTypes && apart_same(e.sig, apart_method_ref(def)) || return :method
    edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
    length(edges) == length(record_edges) || return :edges
    same_code = e.deep == apart_code_identity(ci, call_names, world)
    for i in eachindex(edges)
        key = apart_key(edges[i], globals)
        apart_same_edge(record_edges[i], key) && continue
        # An edge with no key is the same as no edge: for the same code, a part
        # that this build makes has that edge again.
        same_code && (record_edges[i] === nothing || key === nothing) && return :writer
        if get(reasons, :edges, 0) < 4
            @debug "CompilerServer: other edges in the writer" mi i record = record_edges[i] writer = edges[i]
        end
        return :edges
    end
    same_code || return :deep
    object = apart_object_file(store, name, version)
    isfile(object) || return :no_object
    resolved = Vector{Any}(undef, length(keys))
    for i in eachindex(keys)
        key = keys[i]
        # A slot with no key, or with a key that names no object of this
        # process: for the same code, a part that this build makes has that
        # slot again.
        key === nothing && return :writer
        resolved[i] = apart_slot(key::ApartKey, made)
        if resolved[i] === nothing && key.kind !== :value
            @debug "CompilerServer: the key of a slot names no object of the writer" mi key
            return :writer
        end
    end
    summary = apart_part_summary(store, part, version; bytes = filesize(object))
    return (part = summary, mi = mi, slots = resolved)
end

# The part of the version `version` of `name` for the code instance `ci`, as
# `apart_version_holds` answers it, when `ci` is a code instance of the image
# that this process started from (an object of that image) and the manifest of
# that image names the version; else `nothing`, and the caller checks the
# versions of the pool. The writer of the image served `ci` with that version,
# so the image holds the code of the version for `ci`, or its constant answer.
# The list of a writer holds a code instance that is
# valid for its pass, and Julia makes a code instance invalid when an edit
# changes what its code depends on. So the code of the record needs no check
# against the code of `ci`: its types, its globals, its edges and the identity
# of its code in depth.
#
# The check that stays ties the record to the method and the types of `ci`: a
# method and the one that replaced it have one place and one signature, so one
# name. The object file must be there, and each slot must resolve, as for each
# part that serves.
function apart_image_part(store::String, name::String, version::String, ci::Core.CodeInstance,
                          made::IdDict{Core.MethodInstance, Core.CodeInstance})
    apart_object_of_image(ci) || return nothing
    part = apart_read_record(store, name, version)
    part === nothing && return nothing
    return apart_image_record_serves(store, name, version, part, ci, made)
end

# The check of `apart_image_part` for the record `part`. It takes the record as
# `Any`, and has loops and no closure over the record, as `apart_record_holds`.
function apart_image_record_serves(store::String, name::String, version::String, @nospecialize(part),
                                   ci::Core.CodeInstance, made::IdDict{Core.MethodInstance, Core.CodeInstance})
    entries, keys, calls = part.entries, part.keys, part.calls
    entries isa Vector{Any} && keys isa Vector{Any} && calls isa Vector{Tuple{String, Int32}} || return nothing
    isempty(entries) && return nothing
    e = entries[1]
    e.sig === nothing && return nothing
    mi = Base.Compiler.get_ci_mi(ci)
    def = mi.def
    def isa Method && e.types == mi.specTypes && apart_same(e.sig, apart_method_ref(def)) || return nothing
    object = apart_object_file(store, name, version)
    isfile(object) || return nothing
    resolved = Vector{Any}(undef, length(keys))
    for i in eachindex(keys)
        key = keys[i]
        key === nothing && return nothing
        resolved[i] = apart_slot(key::ApartKey, made)
        resolved[i] === nothing && key.kind !== :value && return nothing
    end
    summary = apart_part_summary(store, part, version; bytes = filesize(object))
    return (part = summary, mi = mi, slots = resolved)
end

# The provider runs in the process of the writer with its code from the package
# file of this package: code that the writer process infers before the provider
# switches the tracking off would become code of the new file.
precompile(Tuple{ApartProvider, Vector{Any}})
precompile(apart_set_provider, (String, Bool, String, String))
precompile(apart_set_provider, (String, Bool, String, Nothing))
precompile(apart_provide, (Tuple{String, String, String}, Vector{Any}))
precompile(apart_set_source_names, ())
precompile(apart_parts_for_writer, (String, Vector{Any}, Bool, String, String))
precompile(apart_parts_for_writer, (String, Vector{Any}, Bool, String, Nothing))
precompile(apart_table_start, (String, Bool, String, String, Nothing, String))
precompile(apart_table_start, (String, Bool, String, Nothing, Nothing, String))
precompile(apart_table_start, (String, Bool, String, String, ApartSession, String))
precompile(apart_table_start, (String, Bool, String, Nothing, ApartSession, String))
precompile(apart_table_add!, (ApartTable, Vector{Any}))
precompile(apart_table_emit!, (ApartTable, Vector{String}, Vector{Any}))
precompile(apart_table_finish!, (ApartTable,))
precompile(apart_table_forget!, (ApartTable, String))
precompile(apart_calls_have_names, (ApartTable, Any))
precompile(apart_part_has_code, (Any,))
precompile(apart_held_parts, (String, Vector{String}, Dict{String, Any}, IdDict{Any, Tuple{Tuple, Symbol, Tuple}},
                              Dict{Symbol, Int}, Vector{Tuple{String, Symbol}}, Nothing, ApartGlobalPrints,
                              IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_version_holds, (String, String, String, Core.CodeInstance, IdDict{Any, Tuple{Tuple, Symbol, Tuple}},
                                 ApartGlobalPrints, UInt, IdDict{Core.MethodInstance, Core.CodeInstance},
                                 Dict{Symbol, Int}))
precompile(apart_record_holds, (String, String, String, Any, Core.CodeInstance, IdDict{Any, Tuple{Tuple, Symbol, Tuple}},
                                ApartGlobalPrints, UInt, IdDict{Core.MethodInstance, Core.CodeInstance},
                                Dict{Symbol, Int}))
precompile(apart_held_parts, (String, Vector{String}, Dict{String, Any}, IdDict{Any, Tuple{Tuple, Symbol, Tuple}},
                              Dict{Symbol, Int}, Vector{Tuple{String, Symbol}}, ApartSession, ApartGlobalPrints,
                              IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_image_part, (String, String, String, Core.CodeInstance, IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_image_record_serves, (String, String, String, Any, Core.CodeInstance,
                                       IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_code_identity, (Core.CodeInstance, Set{String}, UInt))
precompile(apart_push_once!, (Vector{Any}, Any))
precompile(apart_callee_mi, (Any, String, UInt))
precompile(apart_versions, (String, String))
precompile(apart_read_record, (String, String, String))
precompile(apart_check_callees!, (Vector{Any},))
precompile(apart_globals, ())
precompile(apart_pairs, (Vector{Any},))
precompile(apart_types_hold, (Dict{String, Vector{String}}, IdDict{Core.TypeName, Bool}, Any))
precompile(apart_value, (ApartKey,))
precompile(apart_slot, (ApartKey, IdDict{Core.MethodInstance, Core.CodeInstance}))
precompile(apart_same_edge, (Any, Any))
precompile(apart_key, (Any, IdDict{Any, Tuple{Tuple, Symbol, Tuple}}, IdDict{Any, Tuple{ApartMethod, Int}}))
precompile(apart_part_name, (Core.CodeInstance,))
precompile(apart_binding_print, (Module, Symbol))
