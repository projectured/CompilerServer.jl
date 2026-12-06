# The probe of a file of changes at the size of the test project.
#   julia --project=<CompilerServer.jl> documentation/study/probes/changes/scale.jl <work dir> <edit> [reuse]
# It needs a Julia with `session-methods.patch`. With `reuse` it keeps the
# executable of the last run in the work dir and takes the first tree again.
work = abspath(ARGS[1])
edit = ARGS[2]
reuse = length(ARGS) >= 3 && ARGS[3] == "reuse"
const here = @__DIR__
const server = dirname(dirname(dirname(dirname(@__DIR__))))
const bench = joinpath(server, "bench")
const julia = Base.julia_cmd().exec[1]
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
exe = joinpath(app, "bin", "GenApp")
image = joinpath(app, "lib", "julia", "sys.so")
if !(reuse && isfile(exe))
    rm(work; recursive = true, force = true)
    mkpath(work)
    println("=== the project and the normal build of its executable")
    run(pipeline(`$julia --startup-file=no $(joinpath(bench, "generate.jl")) $tree`; stdout = devnull))
    cp(tree, joinpath(work, "tree-first"))
    t = @elapsed run(pipeline(setenv(`$julia --startup-file=no --project=$server $(joinpath(bench, "run.jl")) app parts $tree $app $store`,
                                     environment("$server:@stdlib", "app-depot")); stdout = devnull))
    println("    ", round(t; digits = 1), " s, image ", filesize(image), " bytes")
else
    # The tree of the first build comes back.
    rm(tree; recursive = true, force = true)
    cp(joinpath(work, "tree-first"), tree)
end
rm(out; recursive = true, force = true)
mkpath(out)
reference_first = first_lines(read(`$exe`, String))
println("=== the executable of the first build: ", replace(reference_first, '\n' => " | "))

println("=== the process of the changes (it starts from the image of the executable)")
t_write = @elapsed for line in eachline(setenv(`$julia --startup-file=no --sysimage=$image --threads=1 $(joinpath(here, "scale_write.jl")) $tree $out $edit`,
                                              environment("@stdlib", "changes-depot")))
    println("    ", line)
end
println("    the whole process: ", round(t_write; digits = 2), " s")
for f in readdir(out)
    println("    ", f, " ", filesize(joinpath(out, f)), " bytes")
end
t_link = @elapsed Base.Linking.link_image(joinpath(out, "Changes.o.a"), joinpath(out, "Changes.so"))
println("    link ", round(t_link; digits = 3), " s, Changes.so ", filesize(joinpath(out, "Changes.so")), " bytes")

println("=== the reference: a session from the edited sources")
reference = first_lines(read(setenv(`$julia --startup-file=no -e 'using GenApp; GenApp.julia_main()'`,
                                    environment("$tree:@stdlib", "session-depot")), String))
println("    ", replace(reference, '\n' => " | "))

println("=== the program with the image of the first build and the file of changes")
none = joinpath(work, "no-changes"); mkpath(none)
for (what, dir) in (("with no file of changes", none), ("with the file of changes", out))
    trace = joinpath(work, "trace.txt"); rm(trace; force = true)
    errors = IOBuffer()
    cmd = setenv(`$julia --startup-file=no --sysimage=$image --trace-compile=$trace $(joinpath(here, "scale_load.jl")) $dir`, environment("@stdlib", "changes-depot"))
    output = first_lines(read(pipeline(cmd; stderr = errors), String))
    compiled = isfile(trace) ? readlines(trace) : String[]
    program = filter(l -> occursin("Gen", l), compiled)
    println("    ", what, ": ", replace(output, '\n' => " | "))
    println("        equal to the reference of the edited sources: ", output == reference, "; equal to the first build: ", output == reference_first)
    println("        compiled at the run: ", length(compiled), " (", length(program), " name the program)")
    foreach(l -> println("          ", first(l, 160)), first(program, 5))
    println("        ", strip(String(take!(errors))))
    times = Float64[]
    for _ in 1:5
        push!(times, @elapsed read(pipeline(setenv(`$julia --startup-file=no --sysimage=$image $(joinpath(here, "scale_load.jl")) $dir`, environment("@stdlib", "changes-depot")); stderr = devnull)))
    end
    println("        the whole run, 5 times: ", join(round.(sort(times); digits = 3), " "), " s")
end
