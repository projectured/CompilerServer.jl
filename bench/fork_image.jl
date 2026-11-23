# A first measure of an image write from the loaded process (Step S6 of the plan
# test-project-builds.md). The loaded process runs in the output mode of the
# image process of PackageCompiler, with the provider of the store. For a save
# it forks, and the fork calls the image writer of Julia: no new process loads
# the project. The process stays, applies an edit, and saves again.
#
# The app folder and the store come from a build of the executable in the
# normal way (`bench/run.jl app parts <worktree> <app> <store>`). Then, with the
# prelude of that build (`<store>/preludes/<hash>.jl`):
#
#   JULIA_LOAD_PATH=<worktree>:<CompilerServer.jl>:@stdlib JULIA_IMAGE_THREADS=8 \
#       julia --startup-file=no --pkgimages=no --cpu-target=native \
#             --deterministic-object-ids=yes -L <prelude> --sysimage=<the base image> \
#             --output-o=<out>/unused.o.a --threads=1 --gcthreads=1,0 \
#             bench/fork_image.jl <worktree> <store> <depot> <out> [<edit>]
#
# It writes `<out>/image-<k>.o.a`: image 1 with no edit, where the fork does
# the whole work of an image build; image 2 with no edit, where the loaded
# process prepared the answers of the build (`prepare!`); image 3 after the
# edit of the body of a leaf function, which stays in the worktree. Each archive
# links into a system image as PackageCompiler links its own
# (`PackageCompiler.create_sysimg_from_object_file`), and the executable of the
# app folder runs with it.
#
# One Julia thread and one thread of the collector: the fork has no other
# thread, and the image writer collects garbage.
include(joinpath(@__DIR__, "reactive.jl"))
const out = abspath(ARGS[4])
mkpath(out)
# The edit of the measure: a name of `edits.jl`.
const edit = length(ARGS) >= 5 ? ARGS[5] : "the body of a leaf function"

# Give the image writer of this process another output file.
function set_output!(path::String)
    i = findfirst(==(:outputo), fieldnames(Base.JLOptions))
    buffer = Ptr{UInt8}(Libc.malloc(sizeof(path) + 1))
    unsafe_copyto!(buffer, pointer(path), sizeof(path))
    unsafe_store!(buffer + sizeof(path), 0x00)
    unsafe_store!(Ptr{Ptr{UInt8}}(cglobal(:jl_options) + fieldoffset(Base.JLOptions, i)), buffer)
    return nothing
end

# Write the image of the program of now: a fork does the end of the script of the
# image process and calls the image writer of Julia; this process stays as it is.
function save(archive::String)
    handle = CS.rc_fork_handle()
    handle >= 0 || error("this process can not fork")
    flush(stdout)
    flush(stderr)
    t0 = time()
    pid = ccall(:fork, Cint, ())
    if pid == 0
        own = @ccall open("/proc/self/mem"::Cstring, (CS.RC_O_RDWR | CS.RC_O_SYNC | CS.RC_O_CLOEXEC)::Cint; 0::Cint)::Cint
        (own >= 0 && ccall(:dup3, Cint, (Cint, Cint, Cint), own, handle, CS.RC_O_CLOEXEC) == handle) ||
            ccall(:_exit, Cvoid, (Cint,), 3)
        ccall(:close, Cint, (Cint,), own)
        status = 1
        try
            log = open(archive * ".log", "w")
            redirect_stdout(log)
            redirect_stderr(log)
            try
                empty!(Core.ARGS)
                empty!(Base.ARGS)
                empty!(LOAD_PATH)
                empty!(DEPOT_PATH)
                empty!(Base.TOML_CACHE.d)
                Base.TOML.reinit!(Base.TOML_CACHE.p, "")
                Core.eval(Sys, :(BINDIR = ""; STDLIB = ""))
                set_output!(archive)
                ccall(:jl_write_compiler_output, Cvoid, ())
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
    status = Ref{Cint}(0)
    c0 = children_cpu()
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
    t1 = time()
    # The phases: until the provider wrote its manifest (the selection of the
    # code, the check of the records, new parts), then the heap and the objects.
    manifest = CS.apart_read_manifest(store, PRODUCT[])
    provider_end = manifest === nothing ? t0 : manifest.written
    counts = manifest === nothing ? nothing : manifest.counts
    return (seconds = round(t1 - t0; digits = 2), cpu_of_the_fork = round(children_cpu() - c0; digits = 2),
            until_provider_end = round(provider_end - t0; digits = 2), heap_and_objects = round(t1 - provider_end; digits = 2),
            held = counts === nothing ? -1 : counts.held, new = counts === nothing ? -1 : counts.new,
            reasons = counts === nothing ? "" : reasons_text(counts.reasons),
            status = status[], bytes = isfile(archive) ? filesize(archive) : 0)
end

reasons_text(reasons) = join([string(k, " ", v) for (k, v) in sort!(collect(reasons); by = last, rev = true)], ", ")

# The CPU time of the ended child processes of this process, in seconds.
function children_cpu()
    f = split(read("/proc/self/stat", String))
    return (parse(Int, f[16]) + parse(Int, f[17])) / 100
end
const PRODUCT = Ref("")

# Compile what the executable needs, as its build does: the workload of the app
# and its recorded statements.
function cover()
    return round(@elapsed(begin
        Base.include(Module(), joinpath(tree, "workload.jl"))
        for line in eachline(joinpath(tree, "statements.jl"))
            try
                Core.eval(Main, Meta.parse(line))
            catch
            end
        end
        workload()
    end); digits = 2)
end

# ── the answer of the image build, prepared in the loaded process ───────────
#
# The image writer of Julia calls two functions before it writes: the driver of
# the build, which selects the code of the image and infers each function of it
# (`Compiler.compile_and_emit_native`), and then the provider of the store with
# the result. In a fork, both do their whole work again at each save. Here the
# loaded process does that work, and keeps the two answers; the fork gets them
# with no work. A fork has the memory of its parent, so the answers hold in it
# as they are: the same code instances, the same objects of the slots.
#
# Stock Julia lets a process put its own function in place of the driver
# (`jl_set_compile_and_emit_func`). The writer calls it in the world of the
# compiler, in which a new method does not exist: an opaque closure runs in the
# world that made it.

const STOCK_DRIVER = Ref{Any}(nothing)
const DRIVER = Ref{Any}(nothing)
const PROVIDER = Ref{Any}(nothing)
# The prepared answers: `svec(codeinfos, cis)` of the driver, and the table of
# the provider; `nothing` when the next save must do the whole work.
const READY = Ref{Any}(nothing)
const TABLE = Ref{Any}(nothing)

function install_driver!()
    STOCK_DRIVER[] = unsafe_load(cglobal(:jl_compile_and_emit_func, Any))
    # The fork that writes the image takes the answer out of its global: the
    # image saves what a global reaches, and the answer is no part of the
    # program. The loaded process keeps its own copy of the global.
    DRIVER[] = Base.Experimental.@opaque (worlds, trim, external, newmodules, mod_array, all, init_order, foreign) -> begin
        ready = READY[]
        READY[] = nothing
        KEPT[] = nothing
        empty!(SESSION.parts)
        CS.apart_forget_caches!()
        ready === nothing ? STOCK_DRIVER[](worlds, trim, external, newmodules, mod_array, all, init_order, foreign) : ready
    end
    ccall(:jl_set_compile_and_emit_func, Cvoid, (Any,), DRIVER[])
    return nothing
end

# ── the prepare step ────────────────────────────────────────────────────────
#
# The loaded process does the work of the driver and of the provider for the
# program of now, and keeps the answers for the saves until the next apply.
# After an apply it does that work only for new code. Julia makes a new code
# instance for a function whose code an edit made invalid, so a code instance of
# the last prepare that is still valid has its source and its part as before.

# The parts that the provider served in its last call, by code instance.
const SESSION = CS.ApartSession()

# The pairs (code instance, source or `nothing`) of the last prepare, by the pass
# of the driver that made them: the pass of the latest world, and the pass of
# the world of the compiler. A pair with no source is of a function that the
# table of the provider serves.
mutable struct KeptPairs
    latest::Vector{Any}
    compiler::Vector{Any}
end
const KEPT = Ref{Union{Nothing, KeptPairs}}(nothing)

# The selection of the code of a system image, as the stock driver does it
# (the steps 1 to 3 of `Compiler.compile_and_emit_native`): the method instances
# that are worth compiling and the aliases of the C-callable entries, in the
# order of a build.
function image_selection(world::UInt)
    for mod in Base.loaded_modules_order
        isdefined(mod, :__init__) || continue
        precompile(Tuple{Core.Typeof(getglobal(mod, :__init__))})
    end
    methods = C.collect_all_method_defs(nothing, nothing)
    worklist = []
    C.infer_all_method_defs!(false, methods, world, worklist)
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
# and it has its source, or its part of the session under the name of now.
function pair_stays(ci::Core.CodeInstance, @nospecialize(source), world::UInt, latest::Bool)
    (latest ? ci.max_world == typemax(UInt) : ci.min_world <= world <= ci.max_world) || return false
    source === nothing || return true
    part = get(SESSION.parts, ci, nothing)
    return part !== nothing && part.part.name::String == CS.apart_part_name(ci)
end

# The work of the driver for the program of now: the pairs of the two passes,
# each as the pairs that stay followed by the new items. The walk of the compile
# pass does not enter a code instance that stays.
function driver_update(world::UInt, compiler_world::UInt)
    selected = image_selection(world)
    kept = KEPT[]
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
                pair_stays(ci, old[i + 1], pass_world, latest) || continue
                push!(staying, ci, old[i + 1])
                for queue_ in (latest ? (queue, later) : (queue,))
                    C.markinspected!(queue_, ci)
                    C.markinspected!(queue_, C.get_ci_mi(ci))
                end
                stay += 1
            end
        end
        fresh = Any[]
        append!(queue, selected)
        C.compile!(fresh, queue; invokelatest_queue = later, external_linkage = false, trim = false)
        answer[latest] = (staying, fresh)
    end
    last = Any[]
    C.compile!(last, later; invokelatest_queue = later, external_linkage = false, trim = false)
    append!(answer[true][2], last)
    return answer, stay, length(selected)
end

# The code instances of the method caches of the image, as the stock driver
# makes the list: each code instance of the pairs once, then each code instance
# that their edges reach, and of them those that a method cache holds.
function method_cache_list(codeinfos::Vector{Any})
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
function slim_pairs(items::Vector{Any}, served, aliases::Bool)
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
function restore_sources!(pairs::Vector{Any}, served, pass_world::UInt)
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
    C.compile!(fresh, queue; invokelatest_queue = nothing, external_linkage = false, trim = false)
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

function prepare!()
    READY[] = TABLE[] = nothing
    CS.apart_forget_caches!()
    CS.apart_for_image!(true)
    world = Base.get_world_counter()
    compiler_world = unsafe_load(cglobal(:jl_typeinf_world, UInt))
    c0 = self_cpu()
    t_driver = @elapsed answer, stay, selected = driver_update(world, compiler_world)
    latest = vcat(answer[true]...)
    compiler = haskey(answer, false) ? vcat(answer[false]...) : Any[]
    new_functions = count(x -> x isa Core.CodeInstance, answer[true][2]) + (haskey(answer, false) ? count(x -> x isa Core.CodeInstance, answer[false][2]) : 0)
    codeinfos = vcat(latest, compiler)
    t_list = @elapsed cis = method_cache_list(codeinfos)
    manifest = CS.apart_read_manifest(store, PRODUCT[])
    t_table = @elapsed table = Base.invokelatest(CS.apart_parts_for_writer, store, codeinfos, true, PRODUCT[], manifest.root; session = SESSION)
    served = Base.IdSet{Any}()
    for entry in table[1]
        push!(served, entry[1])
    end
    restored = restore_sources!(latest, served, world)
    isempty(compiler) || (restored += restore_sources!(compiler, served, compiler_world))
    if restored > 0
        codeinfos = vcat(latest, compiler)
        cis = method_cache_list(codeinfos)
    end
    KEPT[] = KeptPairs(slim_pairs(latest, served, false), slim_pairs(compiler, served, false))
    READY[] = Core.svec(slim_pairs(codeinfos, served, true), cis)
    TABLE[] = table
    PROVIDER[] = function (codeinfos)
        table = TABLE[]
        TABLE[] = nothing
        return table
    end
    ccall(:jl_set_code_parts, Cvoid, (Any,), PROVIDER[])
    counts = CS.apart_read_last(store, PRODUCT[])
    return (driver_seconds = round(t_driver; digits = 2), list_seconds = round(t_list; digits = 2), table_seconds = round(t_table; digits = 2),
            cpu = round(self_cpu() - c0; digits = 2), selected = selected, pairs_that_stay = stay, new_functions = new_functions,
            sources_restored = restored,
            code_instances = length(cis), served = length(served), held = counts.held, new = counts.new,
            reasons = reasons_text(counts.reasons), resident = resident_mib())
end

# The CPU time of this process, in seconds.
function self_cpu()
    f = split(read("/proc/self/stat", String))
    return (parse(Int, f[14]) + parse(Int, f[15])) / 100
end

function fork_image_main()
    println("FI start: output mode ", Base.generating_output(), ", threads ", Threads.nthreads(:default), "+", Threads.nthreads(:interactive))
    PRODUCT[] = only(CS.apart_products(store))
    state, load_s = load!()
    # The launcher of the app calls the entry of the package through .
    Core.eval(Main, :(import GenApp))
    c = cover()
    println("FI loaded process: load ", round(load_s; digits = 2), " s, workload and statements ", c, " s, resident ", resident_mib(),
            " MiB, can fork ", CS.rc_fork_handle() >= 0)
    install_driver!()
    r = save(joinpath(out, "image-1.o.a"))
    println("FI save 1, no edit, the fork does the whole work: ", r, ", resident of this process ", resident_mib(), " MiB")
    println("FI prepare in the loaded process, no edit: ", Base.invokelatest(prepare!))
    r = save(joinpath(out, "image-2.o.a"))
    println("FI save 2, no edit, prepared: ", r)
    gen_apply_edit!(tree, edit)
    READY[] = TABLE[] = nothing
    state, outcome, apply_s, reason = apply!(state, 1)
    println("FI apply of the edit (", edit, "): ", outcome, " ", round(apply_s; digits = 2), " s ", reason)
    c = cover()
    println("FI prepare in the loaded process, after the edit: workload and statements ", c, " s, ", Base.invokelatest(prepare!))
    r = save(joinpath(out, "image-3.o.a"))
    println("FI save 3, after the edit, prepared: ", r)
    println("FI prepare again, no change: ", Base.invokelatest(prepare!))
    flush(stdout)
    ccall(:_exit, Cvoid, (Cint,), 0)
end
fork_image_main()
