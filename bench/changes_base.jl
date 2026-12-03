# The first build of a program that takes files of changes (Step S6 of the plan
# test-project-builds.md; the mechanism is `src/changes.jl`). The loaded process
# loads the packages of the worktree from a copy of their sources in the base
# folder, and a fork of it writes the image of the executable, as
# `bench/fork_image.jl` does. The image holds the program and CompilerServer.jl,
# and the base folder holds the sources of the image: a later process starts
# from the image and writes a file of changes for the sources of its time
# (`CompilerServer.changes_build`).
#
# The app folder and the store come from a build of the executable in the
# normal way (`bench/run.jl app parts <worktree> <app> <store>`). Then:
#
#   JULIA_LOAD_PATH=<worktree>:<CompilerServer.jl>:@stdlib JULIA_IMAGE_THREADS=8 \
#       julia --startup-file=no --pkgimages=no --cpu-target=native \
#             --deterministic-object-ids=yes --sysimage=<the base image> \
#             --output-o=<out>/unused.o.a --threads=1 --gcthreads=1,0 \
#             bench/changes_base.jl <worktree> <store> <depot> <out> <base>
#
# It writes `<out>/image.o.a`, which links into a system image as
# PackageCompiler links its own. `test/gates/changes.jl` does all of it.
include(joinpath(@__DIR__, "reactive.jl"))
const out = abspath(ARGS[4])
const base = abspath(ARGS[5])
mkpath(out)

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

function changes_base_main()
    product = only(CS.apart_products(store))
    writer = CS.ImageWriter(store, product, CS.apart_read_manifest(store, product).root)
    state, load_s = CS.changes_base!(app, base)
    # The launcher of the app calls the entry of the package through the main module.
    Core.eval(Main, Expr(:import, Expr(:., Symbol(gen_application_name(gen_read_description(tree))))))
    c = cover()
    println("CB loaded process: load ", round(load_s; digits = 2), " s, workload and statements ", c, " s, resident ",
            resident_mib(), " MiB")
    t = @elapsed p = Base.invokelatest(CS.image_prepare!, writer)
    println("CB the first prepare: ", round(t; digits = 2), " s, ", p.new_functions, " new functions")
    r = Base.invokelatest(CS.image_save, writer, joinpath(out, "image.o.a"))
    println("CB save: ", round(r.seconds; digits = 2), " s, status ", r.status, ", ", r.bytes, " bytes")
    flush(stdout)
    # This process is in the output mode: a normal exit would write its image.
    ccall(:_exit, Cvoid, (Cint,), 0)
end
changes_base_main()
