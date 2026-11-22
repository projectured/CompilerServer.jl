# The time of each item of a writer of a package file of the generated project,
# for stock and for parts (Step S1 of the plan test-project-builds.md):
#
# - start: from the call of the parent to the first line of the prelude of the
#   writer (the process starts and loads its system image);
# - dependencies: from there to the end of the load of the last dependency
#   (`Base.package_callbacks`);
# - source and workload: from there to the first exit hook of the writer, which
#   runs when the evaluation of the source and the workload end; the workload
#   runs its code with the JIT, so this item holds inference and the JIT too;
# - provider: the call of the provider of parts (parts only);
# - image LLVM: the optimization and the machine code of the image
#   (`JULIA_IMAGE_TIMINGS`, the wall times of its modules);
# - rest: from the exit hook to the return of the call, without the provider
#   and the image LLVM: the selection of the code, the serialization, the link
#   and the write of the files, and the exit.
#
#   julia --project=<CompilerServer.jl> bench/phases.jl <worktree> <store> [runs]
#
# The load path names the worktree, CompilerServer.jl and `@stdlib`. Each call of
# `Base.compilecache` writes the package file again, in `runs` runs (3), and the
# numbers are the medians. With parts, the first run can make new parts; the
# median is a writer with no new part.

using CompilerServer
const CS = CompilerServer

tree, store = ARGS[1], ARGS[2]
runs = length(ARGS) >= 3 ? parse(Int, ARGS[3]) : 3

# The prelude of a measured writer. `Main` of the writer is closed, and it can
# evaluate into no other module: the marks are lines of its standard output, from
# callable objects of Base, and the parent notes when each line arrives.
function phase_prelude(parts::Bool, product, root)
    provider = parts ? """
        let server = Base.require(Base.PkgId(Base.UUID("b9f42e07-4c72-477d-b783-e20d04cdfd76"), "CompilerServer"))
            Base.invokelatest(Base.invokelatest(getproperty, server, :apart_set_provider), $(repr(abspath(store))),
                              false, $(repr(product)), $(repr(root)))
        end
        """ : ""
    return """
        println("PHASE prelude")
        push!(Base.package_callbacks, Base.Fix1(println, "PHASE dependency "))
        atexit(Base.Fix1(println, "PHASE exit "))
        $provider
        """
end

# The wall times of the LLVM modules of the image in the output of a writer with
# `JULIA_IMAGE_TIMINGS`.
function image_llvm_seconds(text)
    s = 0.0
    for m in eachmatch(r"Total Execution Time: [0-9.]+ seconds \(([0-9.]+) wall clock\)", text)
        s += parse(Float64, m[1])
    end
    return s
end

function measure(pkg, parts::Bool, workload::Bool = true)
    prelude = tempname() * ".jl"
    product, root = CS.apart_product(pkg)
    write(prelude, phase_prelude(parts, product, root))
    log = tempname()
    out = Pipe()
    marks = Tuple{String, UInt64}[]
    t0 = time_ns()
    reader = nothing
    try
        withenv("JULIA_IMAGE_TIMINGS" => "1", "JULIA_DEBUG" => parts ? "CompilerServer" : nothing,
                "GEN_WORKLOAD" => workload ? "yes" : "no") do
            open(log, "w") do io
                Base.link_pipe!(out; reader_supports_async = true, writer_supports_async = true)
                reader = @async while !eof(out)
                    line = readline(out)
                    startswith(line, "PHASE ") && push!(marks, (split(line)[2], time_ns()))
                end
                Base.compilecache(pkg, io, out; flags = `-L $prelude`)
            end
        end
    catch
        print(stderr, read(log, String))
        rethrow()
    finally
        close(out.in)
    end
    t_end = time_ns()
    wait(reader)
    text = read(log, String)
    rm.((prelude, log); force = true)
    first_t(name) = minimum(t for (n, t) in marks if n == name)
    prelude_t = first_t("prelude")
    deps = [t for (n, t) in marks if n == "dependency"]
    dependencies_t = isempty(deps) ? prelude_t : maximum(deps)
    exit_t = first_t("exit")
    provider = 0.0
    for m in eachmatch(r"CompilerServer: the provider\n│   seconds = ([0-9.e-]+)", text)
        provider += parse(Float64, m[1])
    end
    llvm = image_llvm_seconds(text)
    s(a, b) = (Int(b) - Int(a)) / 1e9
    return (start = s(t0, prelude_t), dependencies = s(prelude_t, dependencies_t),
            source_and_workload = s(dependencies_t, exit_t), provider = provider, image_llvm = llvm,
            rest = s(exit_t, t_end) - provider - llvm, total = s(t0, t_end))
end

const FIELDS = (:start, :dependencies, :source_and_workload, :provider, :image_llvm, :rest, :total)

println(rpad("package", 8), rpad("version", 8), join((lpad(string(f), 21) for f in FIELDS)))
# The versions: stock, parts, and stock with no workload (the package files of
# GenLow and GenMid have the workload again before the next package).
for name in ("GenLow", "GenMid", "GenApp")
    pkg = Base.identify_package(name)
    for (version, parts, workload) in (("source", false, false), ("stock", false, true), ("parts", true, true))
        rows = [measure(pkg, parts, workload) for _ in 1:runs]
        # The median of each item over the runs.
        med(f) = sort([getfield(r, f) for r in rows])[(runs + 1) ÷ 2]
        println(rpad(name, 8), rpad(version, 8),
                join((lpad(string(round(med(f); digits = 3)), 21) for f in FIELDS)))
    end
end
