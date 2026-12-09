# The system image of a program, written by the process that holds the program.
#
# A writer process of an image starts, loads the program, infers its code, takes
# the machine code from the store, and writes. A loaded process holds the
# program already. For a save it forks, and the fork calls the image writer of
# Julia (`jl_write_compiler_output`): no new process loads the program. The
# loaded process stays as it is, applies the next edit, and saves again
# (`image_save`).
#
# The image writer of Julia runs a full collection, which writes a mark into
# each object: so a fork gets its own copy of nearly each page of its parent.
# A process that ends after the save has no use of a fork. It calls the image
# writer itself (`image_write`), and the build holds the program one time.
#
# The image writer of Julia calls two functions before it writes: the driver of
# the build, which selects the code of the image and infers each function of it
# (`Compiler.compile_and_emit_native`), and then the provider of the store with
# the result (`jl_set_code_parts`). In a fork both would do their whole work
# again at each save. So the loaded process does that work (`image_prepare!`)
# and keeps the two answers, and the fork gets them with no work: a fork has the
# memory of its parent, so the answers hold in it as they are, with the same
# code instances and the same objects of the slots.
#
# After an apply, the loaded process does that work only for new code. Julia
# makes a new code instance for a function whose code an edit made invalid, so a
# code instance of the last prepare that is still valid has its source and its
# part as before.
#
# Stock Julia lets a process put its own function in place of the driver
# (`jl_set_compile_and_emit_func`). The writer calls the driver in the world of
# the compiler, in which a new method does not exist, so the function is an
# opaque closure: it runs in the world that made it.
#
# The process must run in the output mode of an image build, with one Julia
# thread and one thread of the collector (a fork has no other thread, and the
# image writer collects garbage):
#
#   julia --output-o=<any path> --pkgimages=no --threads=1 --gcthreads=1,0 ...
#
# The image of a fork holds what the process holds: also the code that the
# process itself needs (this package), and the methods that an edit replaced.

# The pairs (code instance, source or `nothing`) of the last prepare, by the pass
# of the driver that made them: the pass of the latest world, and the pass of
# the world of the compiler. A pair with no source is of a function that the
# table of the provider serves.
mutable struct ImagePairs
    latest::Vector{Any}
    compiler::Vector{Any}
end

"""
    ImageWriter(store, product, root)

The state of a loaded process that writes the system image of its program with
the parts of `store`, as the product `product` with the root folder `root`
(`image_writer_for_app` gives the names of an application). One process has
one image writer: the driver of an image build is a function of the process.
"""
mutable struct ImageWriter
    store::String
    product::String
    root::Union{String, Nothing}
    # The parts that the provider served in its last call, by code instance.
    session::ApartSession
    pairs::Union{ImagePairs, Nothing}
    # The prepared answers: `svec(codeinfos, cis)` of the driver, and the table of
    # the provider; `nothing` when the program changed since the last prepare.
    ready::Any
    table::Any
    # The names of the parts of the image that this process started from, for a
    # writer that took its pairs from that image (`image_resume!`), and the
    # world of the process at that time: each method of a later world is new
    # since the image. The world is 0 for a writer that took no pairs.
    stored::Union{Set{String}, Nothing}
    base_world::UInt
    # The identity of the image that this writer writes, which the image holds
    # and which the manifest of the product names; empty for a writer whose
    # image has none. A process that starts from that image knows by it that
    # the manifest is the manifest of its image.
    identity::String
    ImageWriter(store::String, product::String, root::Union{String, Nothing}) =
        new(abspath(store), product, root, ApartSession(), nothing, nothing, nothing, nothing, UInt(0), "")
end

# The image writer of this process, the stock driver, and the two functions that
# the image writer of Julia calls. The globals keep the functions alive: Julia
# holds each of them in a place that its collector does not see.
const IMAGE_WRITER = Ref{Union{ImageWriter, Nothing}}(nothing)
const IMAGE_STOCK_DRIVER = Ref{Any}(nothing)
const IMAGE_DRIVER = Ref{Any}(nothing)
const IMAGE_PROVIDER = Ref{Any}(nothing)

"""
    image_writer_for_app(store, app_dir) -> ImageWriter

The image writer of the application in the folder `app_dir`, with the product
name and the root that `create_app_with_parts` gives it, so that both share the
parts of the application in `store`.
"""
function image_writer_for_app(store::String, app_dir::String)
    root = abspath(app_dir)
    return ImageWriter(store, string("app-", string(hash(root); base = 16)), root)
end

# Put the driver of this package in place of the stock driver. In the fork that
# writes the image, the driver answers the prepared answer and takes it, with
# the other state of the image writer, out of the globals: the image saves what
# a global reaches, and that state is no part of the program. The loaded process
# keeps its own copy of each global.
function image_install_driver!(writer::ImageWriter)
    IMAGE_WRITER[] = writer
    IMAGE_STOCK_DRIVER[] === nothing && (IMAGE_STOCK_DRIVER[] = unsafe_load(cglobal(:jl_compile_and_emit_func, Any)))
    IMAGE_DRIVER[] = Base.Experimental.@opaque (worlds, trim, external, newmodules, mod_array, all, init_order, foreign) -> begin
        w = IMAGE_WRITER[]
        ready = w === nothing ? nothing : w.ready
        if w !== nothing
            # The table stays for the provider, which the writer calls next.
            w.ready = nothing
            w.pairs = nothing
            w.stored = nothing
            w.base_world = UInt(0)
            w.identity = ""
            empty!(w.session.parts)
            empty!(w.session.image_versions)
        end
        apart_forget_caches!()
        # A process that starts from the image names its own system image.
        APART_SYSTEM_IMAGE[] = nothing
        APART_SETTINGS_HASH[] = nothing
        ready === nothing && return IMAGE_STOCK_DRIVER[](worlds, trim, external, newmodules, mod_array, all, init_order, foreign)
        # The driver of Julia is a root of the image. The image must hold the
        # stock driver: the machine code of this one is in the memory of this
        # process only, and a process that starts from the image and writes a
        # product of its own would call it.
        ccall(:jl_set_compile_and_emit_func, Cvoid, (Any,), IMAGE_STOCK_DRIVER[])
        IMAGE_DRIVER[] = nothing
        ready
    end
    ccall(:jl_set_compile_and_emit_func, Cvoid, (Any,), IMAGE_DRIVER[])
    return nothing
end

# ── the work of the driver, only for new code ───────────────────────────────

# The selection of the code of a system image, as the stock driver does it
# (the steps 1 to 3 of `Compiler.compile_and_emit_native`): the method instances
# that are worth compiling and the aliases of the C-callable entries, in the
# order of a build.
#
# One step of the stock driver asks for the code of each method by its declared
# signature (`Compiler.infer_all_method_defs!`). What it gives is a
# specialization of the method with a mark, and the next step selects each
# specialization with a mark or with code. An image holds the specializations
# of its methods with their marks and their code. So a process that started
# from an image (`base_world` is not 0) asks only for the methods of a later
# world. One such question reads each method of the function, so the step takes
# minutes for a program that has functions with a thousand methods.
function image_selection(world::UInt, base_world::UInt)
    C = Base.Compiler
    for mod in Base.loaded_modules_order
        isdefined(mod, :__init__) || continue
        precompile(Tuple{Core.Typeof(getglobal(mod, :__init__))})
    end
    methods = C.collect_all_method_defs(nothing, nothing)
    worklist = []
    C.infer_all_method_defs!(false, base_world == 0 ? methods : Any[m for m in methods if (m::Method).primary_world > base_world],
                             world, worklist)
    C.enqueue_specializations!(false, methods, worklist)
    selected = []
    for item in worklist
        if item isa Core.MethodInstance
            mi = C.process_method_instance_for_compilation(item, world)
            mi === nothing || push!(selected, mi)
        else
            push!(selected, item::Core.SimpleVector)
        end
    end
    order = Tuple{Tuple{Int, UInt, Int, UInt}, Int}[(C.compilation_order_key(selected[i]), i) for i in 1:length(selected)]
    sort!(order)
    return Any[selected[pair[2]] for pair in order]
end

# Whether a pair of the last prepare stays for the pass of the world `world`:
# its code instance is valid there (for the latest world: valid from now on),
# and it has its source, or its part of the session under the name of now. A
# pair that a writer took from the image of its process (`image_resume!`) has no
# part of a session: it stays when the image has a part under its name of now.
function image_pair_stays(writer::ImageWriter, ci::Core.CodeInstance, @nospecialize(source), world::UInt, latest::Bool)
    (latest ? ci.max_world == typemax(UInt) : ci.min_world <= world <= ci.max_world) || return false
    source === nothing || return true
    part = get(writer.session.parts, ci, nothing)
    part === nothing || return part.part.name::String == apart_part_name(ci)
    stored = writer.stored
    return stored !== nothing && apart_part_name(ci) in stored
end

"""
    image_resume!(writer::ImageWriter; identity::String = "") -> NamedTuple, or nothing

Give the image writer of a process that started from an image of its product
the pairs of the writer of that image. The image holds nothing of its writer,
so the pairs come from the image and from the manifest of the product in the
store: each code instance with machine code of the image whose part the
manifest names is a pair with no source. The settings of the process name the
system image of the manifest from now on, so that each function has the name
that its part has (`APART_SYSTEM_IMAGE`).

`identity` is the identity that the image of this process holds. When the
manifest names that identity, the writer of the image wrote the manifest: the
image holds, for each code instance that it served, the code of the version
that the manifest names. The next prepare then takes that version for each
such code instance with no check of its code (`apart_image_part`).

Without that identity the manifest is a hint. The next prepare checks the
record of each part against the code of this process, as each build does: a
manifest that is not that of the image costs time, and it gives no wrong code.
Each function with no pair gets its source from inference again.

Call it before the first `image_prepare!` of the process. Answer the counts
(`of_image` says whether the manifest names the identity), or `nothing` when
the store has no manifest of the product.
"""
function image_resume!(writer::ImageWriter; identity::String = "")
    manifest = apart_read_manifest(writer.store, writer.product)
    manifest === nothing && return nothing
    system_image = manifest.settings.system_image
    system_image isa UInt128 || return nothing
    apart_forget_caches!()
    apart_for_image!(true)
    APART_SYSTEM_IMAGE[] = system_image
    APART_SETTINGS_HASH[] = nothing
    stored = Set{String}()
    for part in manifest.parts
        push!(stored, part[1])
    end
    of_image = !isempty(identity) && get(manifest, :image, "") == identity
    empty!(writer.session.image_versions)
    if of_image
        for (name, version) in manifest.parts
            writer.session.image_versions[name] = version
        end
    end
    world = Base.get_world_counter()
    compiler_world = unsafe_load(cglobal(:jl_typeinf_world, UInt))
    two_passes = compiler_world != 0 && compiler_world != world
    latest, compiler = Any[], Any[]
    with_code = Ref(0)
    Base.visit(Core.methodtable) do m
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            while true
                if ci.owner === nothing && apart_from_image(ci)
                    with_code[] += 1
                    if apart_part_name(ci) in stored
                        ci.max_world == typemax(UInt) && push!(latest, ci, nothing)
                        two_passes && ci.min_world <= compiler_world <= ci.max_world && push!(compiler, ci, nothing)
                    end
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
        end
    end
    writer.stored = stored
    writer.base_world = world
    writer.pairs = ImagePairs(latest, compiler)
    return (parts = length(stored), with_code = with_code[], latest = length(latest) ÷ 2, compiler = length(compiler) ÷ 2,
            of_image = of_image)
end

# The count of the selected items that go to the compile queue at one time, and
# the count of the new functions after which the provider takes a group.
const IMAGE_GROUP_ROOTS = 16
const IMAGE_GROUP_FUNCTIONS = 1000
# The roots of a compile pass between two reports to the build: a multiple of
# `IMAGE_GROUP_ROOTS`.
const IMAGE_REPORT_ROOTS = 64

# The world from which the code of the selected item `item` holds: that of its
# code instance of `world`, else that of its method. The code of a function
# holds from the newest definition that it needs, so the functions that a
# function calls have its world or an older one.
function image_root_world(@nospecialize(item), world::UInt)
    item isa Core.MethodInstance || return typemax(UInt)
    ci = apart_cached(item, world)
    ci isa Core.CodeInstance && return UInt(ci.min_world)
    def = item.def
    return def isa Method ? UInt(def.primary_world) : typemax(UInt)
end

# The selected items in the order of the work of the driver: by the world from
# which their code holds, the oldest first, and then in the order of the
# selection. So most of the functions that a function calls come before it, and
# the inference of one item makes typed code for few functions that are new.
function image_root_order(selected::Vector{Any}, world::UInt)
    order = Tuple{UInt, Int}[(image_root_world(selected[i], world), i) for i in 1:length(selected)]
    sort!(order)
    return Any[selected[pair[2]] for pair in order]
end

# A compile queue of the world `pass_world` with a new interpreter and the
# marks `inspected`. An interpreter holds the typed code of each function that
# it inferred. A new one for each group lets the typed code of the group before
# go.
function image_group_queue(pass_world::UInt, inspected, params)
    C = Base.Compiler
    queue = C.CompilationQueue(; interp = C.NativeInterpreter(pass_world; inf_params = params))
    union!(queue.inspected, inspected)
    return queue
end

# The compile pass of the world `pass_world` for the items `roots`, in groups:
# the pairs go to the end of `items`, and `take_group!(items, from, marks)` gets
# each group, the pairs from the index `from`, with the marks of the queue. A
# group has the functions that some of the roots need and that no group before
# has. Answer the marks of the pass. With `report`, a child process of a build
# reports the roots of the pass as the work of the stage `prepare`
# (`progress_report`): one report for each `IMAGE_REPORT_ROOTS` roots.
function image_compile_groups!(take_group!, items::Vector{Any}, roots::Vector{Any}, pass_world::UInt, inspected, later, params;
                               report::Bool = false)
    C = Base.Compiler
    queue = image_group_queue(pass_world, inspected, params)
    next, taken = 1, length(items)
    while next <= length(roots)
        report && (next - 1) % IMAGE_REPORT_ROOTS == 0 && progress_report("prepare", next - 1, length(roots))
        last = min(next + IMAGE_GROUP_ROOTS - 1, length(roots))
        # The queue gives its last item first.
        for i in last:-1:next
            push!(queue, roots[i])
        end
        next = last + 1
        C.compile!(items, queue; invokelatest_queue = later, external_linkage = false)
        length(items) - taken >= 2 * IMAGE_GROUP_FUNCTIONS || next > length(roots) || continue
        inspected = queue.inspected
        take_group!(items, taken + 1, inspected)
        taken = length(items)
        next > length(roots) || (queue = image_group_queue(pass_world, inspected, params))
    end
    report && progress_report("prepare", length(roots), length(roots))
    return inspected
end

# Give the provider the group of the pairs of `items` from the index `from`,
# and let the typed code of each function go that a part serves now: its source
# in `items`, and the typed code that Julia keeps in the code instance for the
# emission of an image. Mark each code instance of the group and its method
# instance in `inspected`: no later group infers the function again for a source
# that is gone.
#
# With `other`, the marks of the pass of the world of the compiler: a code
# instance that holds in that world also gets its mark there and its pair in
# `mirrored`, as a pair of that pass. Answer the time of the provider.
function image_take_group!(table::ApartTable, items::Vector{Any}, from::Int, inspected, other, compiler_world::UInt,
                           mirrored::Vector{Any})
    from > length(items) && return 0.0
    C = Base.Compiler
    seconds = @elapsed served = Base.invokelatest(apart_table_add!, table, items[from:end])::Base.IdSet{Any}
    i = from
    while i <= length(items)
        item = items[i]
        if item isa Core.CodeInstance
            if item in served
                items[i + 1] = nothing
                (@atomic :monotonic item.inferred) isa Core.CodeInfo && (@atomic item.inferred = nothing)
            end
            mi = C.get_ci_mi(item)
            push!(inspected, item)
            push!(inspected, mi)
            if other !== nothing && item.min_world <= compiler_world <= item.max_world
                push!(other, item)
                push!(other, mi)
                push!(mirrored, item, items[i + 1])
            end
            i += 2
        else
            i += 1
        end
    end
    memory_mark("prepare: a group of the driver is done")
    return seconds
end

# The work of the driver for the program of now, with the provider `table`: the
# pairs of the two passes, each as the pairs that stay followed by the new
# items. The walk of the compile pass does not enter a code instance that stays.
#
# The driver works in groups (`image_compile_groups!`), and the provider takes
# each group when it is made (`image_take_group!`): so the process holds the
# typed code of one group, and not that of the program.
#
# Answer the pairs by pass (`true` for the latest world), the count of the pairs
# that stay, the count of the selected items, the count of the new functions,
# and the time of the provider.
function image_driver_update(writer::ImageWriter, world::UInt, compiler_world::UInt, table::ApartTable)
    C = Base.Compiler
    roots = image_root_order(image_selection(world, writer.base_world), world)
    kept = writer.pairs
    params = C.InferenceParams(; force_enable_inference = false, cache_owner = nothing)
    # The queue of the functions that code calls in the latest world: the passes
    # fill it, and its items compile after them.
    later = C.CompilationQueue(; interp = C.NativeInterpreter(world; inf_params = params))
    passes = compiler_world == 0 || compiler_world == world ? [(world, true)] : [(world, true), (compiler_world, false)]
    answer = Dict{Bool, Tuple{Vector{Any}, Vector{Any}}}()
    marks = Dict{Bool, Any}()
    stay = 0
    for (pass_world, latest) in passes
        staying = Any[]
        inspected = Base.IdSet{C.QueueItems}()
        if kept !== nothing
            old = latest ? kept.latest : kept.compiler
            for i in 1:2:length(old)
                ci = old[i]::Core.CodeInstance
                image_pair_stays(writer, ci, old[i + 1], pass_world, latest) || continue
                push!(staying, ci, old[i + 1])
                push!(inspected, ci)
                push!(inspected, C.get_ci_mi(ci))
                stay += 1
            end
        end
        answer[latest] = (staying, Any[])
        marks[latest] = inspected
    end
    provider_seconds = Ref(0.0)
    mirrored = Any[]
    new_functions = 0
    # The work that the build shows is the first pass. That pass gives the pass
    # of the world of the compiler the mark of each code instance that holds in
    # both worlds (`image_take_group!`), so the second pass is short.
    for (index, (pass_world, latest)) in enumerate(passes)
        staying, fresh = answer[latest]
        isempty(staying) || (provider_seconds[] += @elapsed Base.invokelatest(apart_table_add!, table, staying))
        other = latest && haskey(marks, false) ? marks[false] : nothing
        take_group! = (items, from, inspected) ->
            (provider_seconds[] += image_take_group!(table, items, from, inspected, other, compiler_world, mirrored); nothing)
        marks[latest] = image_compile_groups!(take_group!, fresh, roots, pass_world, marks[latest], later, params;
                                              report = index == 1)
        new_functions += count(x -> x isa Core.CodeInstance, fresh)
    end
    last = Any[]
    compiler_marks = get(marks, false, nothing)
    take_last! = (items, from, inspected) ->
        (provider_seconds[] += image_take_group!(table, items, from, inspected, compiler_marks, compiler_world, mirrored);
         nothing)
    while !isempty(later)
        pending = reverse!(Any[item for item in later.tocompile])
        empty!(later.tocompile)
        marks[true] = image_compile_groups!(take_last!, last, pending, world, marks[true], later, params)
    end
    new_functions += count(x -> x isa Core.CodeInstance, last)
    append!(answer[true][2], last)
    haskey(answer, false) && append!(answer[false][2], mirrored)
    return answer, stay, length(roots), new_functions, provider_seconds[]
end

# The code instances of the method caches of the image, as the stock driver
# makes the list: each code instance of the pairs once, then each code instance
# that their edges reach, and of them those that a method cache holds.
function image_method_cache_list(codeinfos::Vector{Any})
    C = Base.Compiler
    cis = Any[]
    seen = Base.IdSet{Core.CodeInstance}()
    for item in codeinfos
        item isa Core.CodeInstance && !(item in seen) || continue
        push!(seen, item)
        push!(cis, item)
    end
    i = 1
    while i <= length(cis)
        ci = cis[i]::Core.CodeInstance
        if isdefined(ci, :edges)
            edges = ci.edges
            for j in 1:length(edges)
                isassigned(edges, j) || continue
                edge = edges[j]
                edge isa Core.CodeInstance && !(edge in seen) || continue
                push!(seen, edge)
                push!(cis, edge)
            end
        end
        i += 1
    end
    filter!(cis) do ci
        !iszero(ccall(:jl_mi_cache_has_ci, Cint, (Any, Any), C.get_ci_mi(ci), ci)) ||
            ccall(:jl_get_ci_equiv, Any, (Any, UInt), ci, 0x0) !== ci
    end
    return cis
end

# The pairs of `items` with no source for a code instance of `served`; with
# `aliases`, the other items of the list stay in their places.
function image_slim_pairs(items::Vector{Any}, served, aliases::Bool)
    slim = Any[]
    i = 1
    while i <= length(items)
        item = items[i]
        if item isa Core.CodeInstance
            push!(slim, item, item in served ? nothing : items[i + 1])
            i += 2
        else
            aliases && push!(slim, item)
            i += 1
        end
    end
    return slim
end

# Give each pair of `pairs` that has no source and that the table does not serve
# its source again: the writer compiles such a function itself. A part that
# served a function in the last prepare can stop to serve it, when a function
# that it calls is gone. Answer the count of such pairs.
function image_restore_sources!(pairs::Vector{Any}, served, pass_world::UInt)
    C = Base.Compiler
    wanted = Any[]
    for i in 1:length(pairs)
        item = pairs[i]
        item isa Core.CodeInstance && pairs[i + 1] === nothing && !(item in served) && push!(wanted, item)
    end
    isempty(wanted) && return 0
    params = C.InferenceParams(; force_enable_inference = false, cache_owner = nothing)
    queue = C.CompilationQueue(; interp = C.NativeInterpreter(pass_world; inf_params = params))
    lost = Base.IdSet{Any}(wanted)
    for item in pairs
        item isa Core.CodeInstance && !(item in lost) || continue
        C.markinspected!(queue, item)
        C.markinspected!(queue, C.get_ci_mi(item))
    end
    for ci in wanted
        push!(queue, C.get_ci_mi(ci))
    end
    fresh = Any[]
    C.compile!(fresh, queue; invokelatest_queue = nothing, external_linkage = false)
    # The pairs with no source go out, and the pairs of the new pass come in.
    kept = Any[]
    i = 1
    while i <= length(pairs)
        item = pairs[i]
        if item isa Core.CodeInstance
            item in lost || push!(kept, item, pairs[i + 1])
            i += 2
        else
            push!(kept, item)
            i += 1
        end
    end
    append!(empty!(pairs), kept)
    append!(pairs, fresh)
    return length(wanted)
end

# The list of the writer from the pairs of the two passes: the pairs of the world
# of the compiler first, then the pairs of the latest world.
#
# A method instance can have a code instance in each world, with other code: a
# function of Base that takes a type of the program finds no method of the
# program in the world of the compiler, so its code there can throw a
# `MethodError` where its code of the latest world calls the method. Both have
# the same name, by their types and their return type. A part calls a function
# by its name. When no part defines the name, Julia takes for it the code
# instance of the method instance that the image compiles, and of two of them
# the last one of the list (`jl_create_native`). The code of the program runs in
# the latest world, so the code instance of the latest world is the last one.
image_writer_list(latest::Vector{Any}, compiler::Vector{Any}) = vcat(compiler, latest)

"""
    image_prepare!(writer::ImageWriter) -> NamedTuple

Do in this process the work of the driver and of the provider of an image build
for the program of now, and keep the answers for the saves until the program
changes. The first call does the whole work. A later call does it only for
code that is new since the call before. Call it after each apply, when the
workload of the program ran again. Answer the times and the counts.
"""
function image_prepare!(writer::ImageWriter)
    Base.generating_output() || error("CompilerServer: a process writes an image only in the output mode of an image build (--output-o)")
    IMAGE_WRITER[] === writer && IMAGE_DRIVER[] !== nothing || image_install_driver!(writer)
    writer.ready = writer.table = nothing
    apart_forget_caches!()
    apart_for_image!(true)
    world = Base.get_world_counter()
    compiler_world = unsafe_load(cglobal(:jl_typeinf_world, UInt))
    parts = Base.invokelatest(apart_table_start, writer.store, true, writer.product, writer.root, writer.session,
                              writer.identity)::ApartTable
    t_driver = @elapsed answer, stay, selected, new_functions, t_groups = image_driver_update(writer, world, compiler_world, parts)
    memory_mark("prepare: the driver is done")
    latest = vcat(answer[true]...)
    compiler = haskey(answer, false) ? vcat(answer[false]...) : Any[]
    codeinfos = image_writer_list(latest, compiler)
    t_list = @elapsed cis = image_method_cache_list(codeinfos)
    t_table = @elapsed table = Base.invokelatest(apart_table_finish!, parts)
    served = Base.IdSet{Any}()
    for entry in table[1]
        push!(served, entry[1])
    end
    restored = image_restore_sources!(latest, served, world)
    isempty(compiler) || (restored += image_restore_sources!(compiler, served, compiler_world))
    if restored > 0
        codeinfos = image_writer_list(latest, compiler)
        cis = image_method_cache_list(codeinfos)
    end
    writer.pairs = ImagePairs(image_slim_pairs(latest, served, false), image_slim_pairs(compiler, served, false))
    writer.ready = Core.svec(image_slim_pairs(codeinfos, served, true), cis)
    writer.table = table
    # The provider of the fork answers the table and takes it out of the writer.
    IMAGE_PROVIDER[] = function (codeinfos)
        w = IMAGE_WRITER[]
        w === nothing && return nothing
        table = w.table
        w.table = nothing
        IMAGE_WRITER[] = nothing
        return table
    end
    counts = apart_read_last(writer.store, writer.product)
    memory_mark("prepare: the table is ready"; collect = false)
    return (driver_seconds = t_driver - t_groups, list_seconds = t_list, table_seconds = t_table + t_groups, selected = selected,
            pairs_that_stay = stay, new_functions = new_functions, sources_restored = restored,
            code_instances = length(cis), served = length(served), held = counts.held, new = counts.new,
            by_image = counts.by_image, reasons = counts.reasons)
end

# ── the save ────────────────────────────────────────────────────────────────

# Give the image writer of this process another output file.
function image_set_output!(path::String)
    i = findfirst(==(:outputo), fieldnames(Base.JLOptions))
    buffer = Ptr{UInt8}(Libc.malloc(sizeof(path) + 1))
    unsafe_copyto!(buffer, pointer(path), sizeof(path))
    unsafe_store!(buffer + sizeof(path), 0x00)
    unsafe_store!(Ptr{Ptr{UInt8}}(cglobal(:jl_options) + fieldoffset(Base.JLOptions, i)), buffer)
    return nothing
end

# The end of the script of the image process of PackageCompiler: the image keeps
# no path and no argument of the process that wrote it.
#
# The image keeps no storage of the root task of that process either. Julia
# saves the storage of the root task into a system image, and the load of the
# program can leave values in it: a note of a function that ran at the load, or
# a value that a package keeps once for each task (`OncePerTask`). A raw pointer
# in a saved value comes back as zero, so the root task of a process of the
# image would use a value that no call made. A start of the program finds the
# storage of its task empty.
function image_forget_process!()
    empty!(Core.ARGS)
    empty!(Base.ARGS)
    empty!(LOAD_PATH)
    empty!(DEPOT_PATH)
    empty!(Base.TOML_CACHE.d)
    Base.TOML.reinit!(Base.TOML_CACHE.p, "")
    Core.eval(Sys, :(BINDIR = ""; STDLIB = ""))
    Base.roottask.storage = nothing
    return nothing
end

"""
    image_save(writer::ImageWriter, archive::String; before = image_forget_process!) -> NamedTuple

Write the system image of the program of now into the object archive `archive`:
a fork of this process calls `before()` and then the image writer of Julia, and
this process stays as it is. The answers of `image_prepare!` must be ready. The
archive links into a system image as PackageCompiler links its own. What the
fork prints goes to `archive * ".log"`. Answer the time and the exit code of
the fork (`image_exit_code`: 0 for a written archive). A fork that the system
refuses is an error, with the reason of the system. The fork ends when this
process ends before it: no process waits for its archive then.
"""
function image_save(writer::ImageWriter, archive::String; before = image_forget_process!)
    writer.ready === nothing && error("CompilerServer: the image writer has no prepared answer: call image_prepare! after the last apply")
    handle = rc_fork_handle()
    handle >= 0 || error("CompilerServer: this process can not fork: it needs Linux and one Julia thread (--threads=1)")
    ccall(:jl_set_code_parts, Cvoid, (Any,), IMAGE_PROVIDER[])
    flush(stdout)
    flush(stderr)
    started = time()
    parent = ccall(:getpid, Cint, ())
    pid = ccall(:fork, Cint, ())
    # The reason of a fork that fails, before another call changes it.
    reason = pid < 0 ? Libc.errno() : 0
    if pid == 0
        rc_own_jit_memory!(handle)
        rc_end_with_parent!(parent)
        memory_mark("fork: start"; collect = false)
        status = 1
        try
            log = open(archive * ".log", "w")
            redirect_stdout(log)
            redirect_stderr(log)
            try
                before()
                image_set_output!(archive)
                ccall(:jl_write_compiler_output, Cvoid, ())
                memory_mark("fork: the image is written"; collect = false)
                status = 0
            catch e
                showerror(log, e, catch_backtrace())
            finally
                flush(log)
            end
        catch
        end
        ccall(:_exit, Cvoid, (Cint,), status)
    end
    # With no fork there is no process to wait for, and no status that says so.
    pid < 0 && error("CompilerServer: the process can not fork for the write of the image: ", Libc.strerror(reason))
    status = Ref{Cint}(0)
    # A signal to this process can end the wait before the fork ends.
    while ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0) < 0
        Libc.errno() == Libc.EINTR || error("CompilerServer: no status of the fork that writes the image: ", Libc.strerror())
    end
    return (seconds = time() - started, status = image_exit_code(status[]), bytes = isfile(archive) ? filesize(archive) : 0)
end

"""
    image_write(writer::ImageWriter, archive::String; before = image_forget_process!) -> NamedTuple

Write the system image of the program of now into the object archive `archive`
in this process: call `before()` and then the image writer of Julia. The answers
of `image_prepare!` must be ready. After the call this process is no process of
the program: `before` took its paths, and the image writer took the prepared
answers. So the caller ends the process after it. A process that stays saves
with a fork (`image_save`). Answer the time, the status (0 for a written
archive) and the bytes of the archive. An error of the image writer is an error
of the call.
"""
function image_write(writer::ImageWriter, archive::String; before = image_forget_process!)
    writer.ready === nothing && error("CompilerServer: the image writer has no prepared answer: call image_prepare! after the last apply")
    ccall(:jl_set_code_parts, Cvoid, (Any,), IMAGE_PROVIDER[])
    flush(stdout)
    flush(stderr)
    started = time()
    before()
    image_set_output!(archive)
    ccall(:jl_write_compiler_output, Cvoid, ())
    written = isfile(archive)
    return (seconds = time() - started, status = written ? 0 : 1, bytes = written ? filesize(archive) : 0)
end

# The exit code of a process from the status that `waitpid` gave for it: its
# exit code, or 128 and the number of the signal that ended it, as a shell
# answers. So a process that ends with this code says what its fork said.
image_exit_code(status::Integer) = (status & 0x7f) == 0 ? Int((status >> 8) & 0xff) : 128 + Int(status & 0x7f)
