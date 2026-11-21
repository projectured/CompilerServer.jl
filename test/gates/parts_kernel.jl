# The measurement of a package file whose code comes from parts, on
# ProjecturedKernel: the stock writer and the writer with parts write its
# package file, with the code of its recorded list
# (`package/ProjecturedKernel/precompile/projectured.txt`). The gate times each
# write, counts the functions that each writer compiles with LLVM, and times
# the precompile loop of the list in a process that loads each file.
#
#   julia --project=<CompilerServer.jl> test/gates/parts_kernel.jl <work dir> <projectured-julia checkout>
using CompilerServer
const CS = CompilerServer

function signatures(list)
    scope = CS.oracle_scope()
    sigs = Any[]
    for line in eachline(list)
        startswith(line, "Tuple{") || continue
        sig = try
            Core.eval(scope, Meta.parse(line))
        catch
            nothing
        end
        sig isa Type && push!(sigs, sig)
    end
    return sigs
end

# The parts of each function that the package file can hold: the code of the
# list, and each specialization of a method of the kernel.
function compile_parts(store, list)
    mis = Core.MethodInstance[]
    for sig in signatures(list)
        mi = try
            Base.method_instance(sig)
        catch
            nothing
        end
        mi isa Core.MethodInstance && push!(mis, mi)
    end
    seen = Set{Module}()
    function visit(mod)
        mod in seen && return
        push!(seen, mod)
        for name in names(mod; all = true)
            isdefined(mod, name) || continue
            f = getglobal(mod, name)
            if f isa Module
                parentmodule(f) === mod && f !== mod && visit(f)
            elseif f isa Union{Function, DataType, UnionAll} && parentmodule(f) === mod
                for m in methods(f), mi in Base.specializations(m)
                    Base.isdispatchtuple(mi.specTypes) && push!(mis, mi)
                end
            end
        end
    end
    visit(ProjecturedKernel)
    t = @elapsed r = CS.compile_apart(unique(mis); file = store)
    println("COMPILE in ", round(t; digits = 1), " s: ", (parts = r.parts, in_system_image = r.in_system_image,
            calls = r.calls, keyless = r.keyless, infer_seconds = round(r.infer_seconds; digits = 1),
            emit_seconds = round(r.emit_seconds; digits = 1)))
end

function run_list(list)
    sigs = signatures(list)
    Base.cumulative_compile_timing(true)
    before = Base.cumulative_compile_time_ns()[1]
    wall = @elapsed for sig in sigs
        precompile(sig)
    end
    after = Base.cumulative_compile_time_ns()[1]
    println("RUN precompile of ", length(sigs), " signatures: ", round(wall; digits = 2), " s of wall time, ",
            round((after - before) / 1e9; digits = 2), " s of compile time")
end

function child(mode, store, list)
    if mode == "compile"
        @eval using ProjecturedKernel
        Base.invokelatest(compile_parts, store, list)
    elseif mode == "plain" || mode == "parts"
        pkg = Base.identify_package("ProjecturedKernel")
        t = @elapsed mode == "plain" ? Base.compilecache(pkg) : CS.compilecache_with_parts(pkg, store)
        folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", "ProjecturedKernel")
        image = only(filter(endswith(".so"), readdir(folder; join = true)))
        symbols = readlines(`nm $image`)
        compiled = count(l -> occursin(r" [tT] julia_", l), symbols)
        parts = count(l -> occursin(r" [tT] japart_", l), symbols)
        println("WRITE ", mode, " in ", round(t; digits = 1), " s: ", compiled, " functions compiled, ",
                parts, " symbols of parts, ", filesize(image), " bytes")
    else
        @eval using ProjecturedKernel
        Base.invokelatest(run_list, list)
    end
end

if ARGS[1] in ("compile", "plain", "parts", "run")
    child(ARGS[1], ARGS[2], ARGS[3])
    exit(0)
end

work, checkout = abspath(ARGS[1]), abspath(ARGS[2])
rm(work; recursive = true, force = true)
mkpath(work)
clone = joinpath(work, "repo")
run(`git clone -q --shared $checkout $clone`)
kernel = joinpath(clone, "package", "ProjecturedKernel")
list = joinpath(kernel, "precompile", "projectured.txt")
store = joinpath(work, "store")
separator = Sys.iswindows() ? ';' : ':'
function run_child(mode, depot; flags = ``)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(["@", dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    return readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel $flags $(@__FILE__) $mode $store $list`, env))
end
plain_depot = mkpath(joinpath(work, "plain-depot"))
parts_depot = mkpath(joinpath(work, "parts-depot"))
env = copy(ENV)
env["JULIA_LOAD_PATH"] = join(["@", dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel -e 'import Pkg; Pkg.instantiate()'`, env))
println(run_child("plain", plain_depot))
println(run_child("run", plain_depot))
println(run_child("compile", parts_depot; flags = `--pkgimages=no`))
println(run_child("parts", parts_depot))
println(run_child("run", parts_depot))
