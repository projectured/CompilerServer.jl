# The gate of the image of a loaded process (`src/image.jl`): the executable of
# the generated test project of `bench/`, with an image that a fork of the
# loaded process wrote, gives the output of its sources, with no edit and after
# an edit.
#
#   julia --project=<CompilerServer.jl> test/gates/fork_image.jl <work dir> [<edit>]
#
# It builds the executable in the normal way (the app folder, the store, the
# reference output), runs the loaded process of `bench/fork_image.jl`, which
# saves an image with no edit and an image after the edit, links each image as
# PackageCompiler links its own, runs the executable with it, and compares the
# first two lines of its output (ready, and the checksums) with the reference:
# the normal build for the first image, a session from the edited sources for
# the second one. The gate takes the name of the application and of its entry from
# the description of the project. It needs Linux and the Julia of this package.
work = abspath(ARGS[1])
edit = length(ARGS) >= 2 ? ARGS[2] : "the body of a leaf function"
rm(work; recursive = true, force = true)
mkpath(work)
const server = dirname(dirname(@__DIR__))
const bench = joinpath(server, "bench")
const julia = Base.julia_cmd().exec[1]
include(joinpath(bench, "description.jl"))
tree, store, app, out = joinpath(work, "tree"), joinpath(work, "store"), joinpath(work, "app"), joinpath(work, "out")
depot(name) = join([joinpath(work, name), DEPOT_PATH...], ':')
first_lines(text) = join(first(split(text, '\n'), 2), '\n')
function environment(load_path, depot_name)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = depot(depot_name)
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    env["JULIA_IMAGE_THREADS"] = string(Sys.CPU_THREADS)
    return env
end

println("=== the project and the normal build of its executable")
run(pipeline(`$julia --startup-file=no $(joinpath(bench, "generate.jl")) $tree`; stdout = devnull))
t = @elapsed run(pipeline(setenv(`$julia --startup-file=no --project=$server $(joinpath(bench, "run.jl")) app parts $tree $app $store`,
                                 environment("$server:@stdlib", "app-depot")); stdout = devnull))
description = gen_read_description(tree)
exe = joinpath(app, "bin", gen_application_name(description))
image = joinpath(app, "lib", "julia", "sys.so")
reference = String[first_lines(read(`$exe`, String))]
println("    ", round(t; digits = 1), " s, image ", filesize(image), " bytes")

println("=== the loaded process: prepare, save, apply the edit, prepare, save")
base_image = unsafe_string(Base.JLOptions().image_file)
loaded = `$julia --startup-file=no --pkgimages=no --cpu-target=native --deterministic-object-ids=yes --sysimage=$base_image
          --output-o=$(joinpath(out, "unused.o.a")) --threads=1 --gcthreads=1,0
          $(joinpath(bench, "fork_image.jl")) $tree $store $(joinpath(work, "loaded-depot")) $out $edit`
mkpath(out)
for line in eachline(setenv(loaded, environment("$tree:$server:@stdlib", "loaded-depot")))
    startswith(line, "FI ") && println("    ", line)
end
# The edit stays in the worktree: a session from these sources is the reference.
push!(reference, first_lines(read(setenv(`$julia --startup-file=no -e $(gen_entry_code(description))`,
                                         environment("$tree:@stdlib", "session-depot")), String)))

println("=== the executable with each image")
PC = Base.require(Base.PkgId(Base.UUID("9b87118b-4619-50d2-8e1e-99f35a4d4d9d"), "PackageCompiler"))
normal = read(image)
failures = String[]
for (k, what) in ((1, "no edit"), (2, "after the edit"))
    archive = joinpath(out, "image-$k.o.a")
    if !isfile(archive)
        push!(failures, string("image ", k, " (", what, "): the fork wrote no archive, see ", archive, ".log"))
        continue
    end
    linked = joinpath(out, string(k), "sys.so")
    t = @elapsed Base.invokelatest(PC.create_sysimg_from_object_file, [archive], linked; version = nothing, compat_level = "major",
                                   soname = nothing)
    cp(linked, image; force = true)
    output = try
        first_lines(read(`$exe`, String))
    catch
        "the executable failed"
    end
    ok = output == reference[k]
    println("    image ", k, " (", what, "): link ", round(t; digits = 2), " s, ", filesize(linked), " bytes, the output ",
            ok ? "is that of its sources" : "DIFFERS")
    ok || push!(failures, string("image ", k, " (", what, "): the output is\n", output, "\nand the reference is\n", reference[k]))
end
write(image, normal)
if isempty(failures)
    println("=== FORK IMAGE GATE: each executable gives the output of its sources")
else
    foreach(println, failures)
    println("=== FORK IMAGE GATE FAILED")
    exit(1)
end
