# A measure of the image write from the loaded process (Step S6 of the plan
# test-project-builds.md; the mechanism is `src/image.jl`). The loaded process
# runs in the output mode of an image build. It prepares the answers of the
# image build, and a fork of it writes the image of the executable: no new
# process loads the project. Then it applies an edit, prepares again, with work
# only for the new code, and saves again.
#
# The app folder and the store come from a build of the executable in the
# normal way (`bench/run.jl app parts <worktree> <app> <store>`). Then:
#
#   JULIA_LOAD_PATH=<worktree>:<CompilerServer.jl>:@stdlib JULIA_IMAGE_THREADS=8 \
#       julia --startup-file=no --pkgimages=no --cpu-target=native \
#             --deterministic-object-ids=yes --sysimage=<the base image> \
#             --output-o=<out>/unused.o.a --threads=1 --gcthreads=1,0 \
#             bench/fork_image.jl <worktree> <store> <depot> <out> [<edit>]
#
# It writes `<out>/image-1.o.a` with no edit, and `<out>/image-2.o.a` after the
# edit (a name of `edits.jl`; the body of a leaf function when none is given),
# which stays in the worktree. Each archive links into a system image as
# PackageCompiler links its own (`PackageCompiler.create_sysimg_from_object_file`),
# and the executable of the app folder runs with it. `test/gates/fork_image.jl`
# does all of it and compares the outputs.
include(joinpath(@__DIR__, "reactive.jl"))
const out = abspath(ARGS[4])
mkpath(out)
const edit = length(ARGS) >= 5 ? ARGS[5] : "the body of a leaf function"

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

# The CPU time of this process, and of its ended child processes, in seconds.
function cpu_seconds(children::Bool)
    f = split(read("/proc/self/stat", String))
    return (parse(Int, f[children ? 16 : 14]) + parse(Int, f[children ? 17 : 15])) / 100
end

# A prepare of the image writer, with its times in a short form.
function prepare(writer)
    c0 = cpu_seconds(false)
    t = @elapsed p = Base.invokelatest(CS.image_prepare!, writer)
    reasons = join([string(k, " ", v) for (k, v) in sort!(collect(p.reasons); by = last, rev = true)], ", ")
    return (seconds = round(t; digits = 2), driver = round(p.driver_seconds; digits = 2), list = round(p.list_seconds; digits = 2),
            provider = round(p.table_seconds; digits = 2), cpu = round(cpu_seconds(false) - c0; digits = 2),
            pairs_that_stay = p.pairs_that_stay, new_functions = p.new_functions, sources_restored = p.sources_restored,
            parts_taken = p.held, parts_new = p.new, reasons = reasons, resident = resident_mib())
end

# A save of the image writer, with the CPU time of its fork.
function save(writer, archive::String)
    c0 = cpu_seconds(true)
    r = Base.invokelatest(CS.image_save, writer, archive)
    return (seconds = round(r.seconds; digits = 2), cpu_of_the_fork = round(cpu_seconds(true) - c0; digits = 2),
            status = r.status, bytes = r.bytes)
end

function fork_image_main()
    println("FI start: output mode ", Base.generating_output(), ", threads ", Threads.nthreads(:default), "+",
            Threads.nthreads(:interactive), ", can fork ", CS.rc_fork_handle() >= 0)
    product = only(CS.apart_products(store))
    writer = CS.ImageWriter(store, product, CS.apart_read_manifest(store, product).root)
    state, load_s = load!()
    # The launcher of the app calls the entry of the package through the main module.
    Core.eval(Main, Expr(:import, Expr(:., Symbol(gen_application_name(gen_read_description(tree))))))
    c = cover()
    println("FI loaded process: load ", round(load_s; digits = 2), " s, workload and statements ", c, " s, resident ",
            resident_mib(), " MiB")
    println("FI the first prepare, the whole work: ", prepare(writer))
    println("FI save 1, no edit: ", save(writer, joinpath(out, "image-1.o.a")))
    gen_apply_edit!(tree, edit)
    state, outcome, apply_s, reason = apply!(state, 1)
    println("FI apply of the edit (", edit, "): ", outcome, " ", round(apply_s; digits = 2), " s ", reason)
    c = cover()
    println("FI workload and statements again: ", c, " s")
    println("FI prepare after the edit: ", prepare(writer))
    println("FI save 2, after the edit: ", save(writer, joinpath(out, "image-2.o.a")))
    println("FI prepare again, no change: ", prepare(writer))
    flush(stdout)
    # This process is in the output mode: a normal exit would write its image.
    ccall(:_exit, Cvoid, (Cint,), 0)
end
fork_image_main()
