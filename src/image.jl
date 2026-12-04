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

# The work of the driver for the program of now: the pairs of the two passes,
# each as the pairs that stay followed by the new items. The walk of the compile
# pass does not enter a code instance that stays. Answer the pairs by pass
# (`true` for the latest world), the count of the pairs that stay, and the count
# of the selected items.
function image_driver_update(writer::ImageWriter, world::UInt, compiler_world::UInt)
    C = Base.Compiler
    selected = image_selection(world, writer.base_world)
    kept = writer.pairs
    params = C.InferenceParams(; force_enable_inference = false, cache_owner = nothing)
    later = C.CompilationQueue(; interp = C.NativeInterpreter(Base.get_world_counter(); inf_params = params))
    passes = compiler_world == 0 || compiler_world == world ? [(world, true)] : [(world, true), (compiler_world, false)]
    answer = Dict{Bool, Tuple{Vector{Any}, Vector{Any}}}()
    stay = 0
    for (pass_world, latest) in passes
        staying = Any[]
        queue = C.CompilationQueue(; interp = C.NativeInterpreter(pass_world; inf_params = params))
        if kept !== nothing
            old = latest ? kept.latest : kept.compiler
            for i in 1:2:length(old)
                ci = old[i]::Core.CodeInstance
                image_pair_stays(writer, ci, old[i + 1], pass_world, latest) || continue
                push!(staying, ci, old[i + 1])
                for q in (latest ? (queue, later) : (queue,))
                    C.markinspected!(q, ci)
                    C.markinspected!(q, C.get_ci_mi(ci))
                end
                stay += 1
            end
        end
        fresh = Any[]
        append!(queue, selected)
        C.compile!(fresh, queue; invokelatest_queue = later, external_linkage = false)
        answer[latest] = (staying, fresh)
    end
    last = Any[]
    C.compile!(last, later; invokelatest_queue = later, external_linkage = false)
    append!(answer[true][2], last)
    return answer, stay, length(selected)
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
    t_driver = @elapsed answer, stay, selected = image_driver_update(writer, world, compiler_world)
    memory_mark("prepare: the driver is done")
    latest = vcat(answer[true]...)
    compiler = haskey(answer, false) ? vcat(answer[false]...) : Any[]
    new_functions = count(x -> x isa Core.CodeInstance, answer[true][2]) +
                    (haskey(answer, false) ? count(x -> x isa Core.CodeInstance, answer[false][2]) : 0)
    codeinfos = vcat(latest, compiler)
    t_list = @elapsed cis = image_method_cache_list(codeinfos)
    t_table = @elapsed table = Base.invokelatest(apart_parts_for_writer, writer.store, codeinfos, true, writer.product,
                                                 writer.root; session = writer.session, image = writer.identity)
    served = Base.IdSet{Any}()
    for entry in table[1]
        push!(served, entry[1])
    end
    restored = image_restore_sources!(latest, served, world)
    isempty(compiler) || (restored += image_restore_sources!(compiler, served, compiler_world))
    if restored > 0
        codeinfos = vcat(latest, compiler)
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
    return (driver_seconds = t_driver, list_seconds = t_list, table_seconds = t_table, selected = selected,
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
function image_forget_process!()
    empty!(Core.ARGS)
    empty!(Base.ARGS)
    empty!(LOAD_PATH)
    empty!(DEPOT_PATH)
    empty!(Base.TOML_CACHE.d)
    Base.TOML.reinit!(Base.TOML_CACHE.p, "")
    Core.eval(Sys, :(BINDIR = ""; STDLIB = ""))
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
