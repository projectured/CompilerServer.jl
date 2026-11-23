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
#             bench/fork_image.jl <worktree> <store> <depot> <out>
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
        ready === nothing ? STOCK_DRIVER[](worlds, trim, external, newmodules, mod_array, all, init_order, foreign) : ready
    end
    ccall(:jl_set_compile_and_emit_func, Cvoid, (Any,), DRIVER[])
    return nothing
end

# Do in this process the work of the driver and of the provider for the program
# of now, and keep the answers for the saves until the next apply.
function prepare!()
    READY[] = TABLE[] = nothing
    world = Base.get_world_counter()
    compiler_world = unsafe_load(cglobal(:jl_typeinf_world, UInt))
    worlds = compiler_world == 0 || compiler_world == world ? UInt[world] : UInt[compiler_world, world]
    init_order = Any[m for m in Base.loaded_modules_order if isdefined(m, :__init__)]
    c0 = self_cpu()
    t_driver = @elapsed result = Core.invoke_in_world(compiler_world == 0 ? world : compiler_world, STOCK_DRIVER[], worlds, 0x00,
                                                       false, nothing, nothing, false, init_order, Any[])
    codeinfos, cis = result[1]::Vector{Any}, result[2]::Vector{Any}
    manifest = CS.apart_read_manifest(store, PRODUCT[])
    t_table = @elapsed table = Base.invokelatest(CS.apart_parts_for_writer, store, codeinfos, true, PRODUCT[], manifest.root)
    CS.apart_forget_caches!()
    # The writer takes no source of a function that the table serves.
    served = Base.IdSet{Any}()
    for entry in table[1]
        push!(served, entry[1])
    end
    slim = Any[]
    i = 1
    while i <= length(codeinfos)
        item = codeinfos[i]
        if item isa Core.CodeInstance
            push!(slim, item, item in served ? nothing : codeinfos[i + 1])
            i += 2
        else
            push!(slim, item)
            i += 1
        end
    end
    READY[] = Core.svec(slim, cis)
    TABLE[] = table
    PROVIDER[] = function (codeinfos)
        table = TABLE[]
        TABLE[] = nothing
        return table
    end
    ccall(:jl_set_code_parts, Cvoid, (Any,), PROVIDER[])
    counts = CS.apart_read_last(store, PRODUCT[])
    return (driver_seconds = round(t_driver; digits = 2), table_seconds = round(t_table; digits = 2),
            cpu = round(self_cpu() - c0; digits = 2), functions = length(cis), served = length(served),
            held = counts.held, new = counts.new, reasons = reasons_text(counts.reasons), resident = resident_mib())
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
    gen_apply_edit!(tree, "the body of a leaf function")
    READY[] = TABLE[] = nothing
    state, outcome, apply_s, reason = apply!(state, 1)
    println("FI apply of the edit of a body: ", outcome, " ", round(apply_s; digits = 2), " s ", reason)
    c = cover()
    println("FI prepare in the loaded process, after the edit: workload and statements ", c, " s, ", Base.invokelatest(prepare!))
    r = save(joinpath(out, "image-3.o.a"))
    println("FI save 3, after the edit, prepared: ", r)
    flush(stdout)
    ccall(:_exit, Cvoid, (Cint,), 0)
end
fork_image_main()
