# The measurement of compile apart from load (step B) on the signatures that
# ProjecturedKernel compiles ahead (`package/ProjecturedKernel/precompile/projectured.txt`).
# It needs a Julia with `jl_emit_object` and `jl_install_object`.
#
#   julia --project=<CompilerServer.jl> test/gates/apart_kernel.jl <work dir> <projectured-julia checkout>
#
# Three processes load the kernel with `--pkgimages=no`, so a cache file holds
# inferred code and no machine code:
#   compile   compiles apart the method instances of the list into one object
#   baseline  `precompile` of each signature with the JIT
#   install   installs the object, then the same `precompile` loop
# A session loads CompilerServer with its machine code, but `--pkgimages=no`
# also takes the machine code of CompilerServer. So the install mode compiles
# the install code with `precompile` before it times the install.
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

function child(mode, work, list)
    @eval using ProjecturedKernel
    sigs = Base.invokelatest(signatures, list)
    store = joinpath(work, "kernel.apart")
    if mode == "compile"
        mis = Core.MethodInstance[]
        for sig in sigs
            # `Base.method_instance` of stock Julia ends the process for a
            # signature that is a `UnionAll`, and makes later calls run a wrong
            # method for an argument type that is a `Union`. A `catch` gets
            # neither, so such a signature stays out.
            sig isa DataType && !any(p -> p isa Union, sig.parameters) || continue
            mi = try
                Base.method_instance(sig)
            catch
                nothing
            end
            mi isa Core.MethodInstance && push!(mis, mi)
        end
        r = Base.invokelatest(CS.compile_apart, mis; file = store)
        println("COMPILE ", length(sigs), " signatures, ", length(mis), " method instances; ", r)
        return
    end
    if mode == "install"
        precompile(CS.install_apart, (String,))
        precompile(CS.apart_value, (CS.ApartKey,))
        precompile(CS.apart_cached, (Core.MethodInstance, UInt))
        for (f, types) in ((CS.apart_types_hold, (Dict{String, Vector{String}}, IdDict{Core.TypeName, Bool}, Any)),
                           (CS.apart_binding_print, (Module, Symbol)), (CS.apart_value_string, (Any, Int)),
                           (CS.apart_type_string, (Any,)), (CS.apart_typename_print, (Core.TypeName,)),
                           (CS.apart_method, (CS.ApartMethod, Any)), (CS.apart_source_hash, (Method,)),
                           (CS.apart_hash_node, (Any, UInt)), (CS.apart_edge, (CS.ApartKey, IdDict{Core.MethodInstance, Core.CodeInstance}, UInt)),
                           (CS.apart_slot, (CS.ApartKey, IdDict{Core.MethodInstance, Core.CodeInstance})),
                           (CS.apart_existing_address, (Core.CodeInstance, Int32, Any)))
            precompile(f, types)
        end
        r = Base.invokelatest(CS.install_apart, store)
        println("INSTALL ", r)
    end
    Base.cumulative_compile_timing(true)
    before = Base.cumulative_compile_time_ns()[1]
    compiled = 0
    wall = @elapsed for sig in sigs
        precompile(sig) && (compiled += 1)
    end
    after = Base.cumulative_compile_time_ns()[1]
    println(uppercase(mode), " precompile of ", length(sigs), " signatures (", compiled, " true): ",
            round(wall; digits = 2), " s of wall time, ", round((after - before) / 1e9; digits = 2), " s of compile time")
end

if ARGS[1] in ("compile", "baseline", "install")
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
separator = Sys.iswindows() ? ';' : ':'
env = copy(ENV)
env["JULIA_LOAD_PATH"] = join(["@", Base.active_project(), "@stdlib"], separator)
run(setenv(`$(Base.julia_cmd()) --startup-file=no --project=$kernel -e 'import Pkg; Pkg.instantiate()'`, env))
# Each mode three times after the compile, because one process varies.
for mode in ("compile", "baseline", "install", "baseline", "install", "baseline", "install")
    run(setenv(`$(Base.julia_cmd()) --startup-file=no --pkgimages=no --project=$kernel $(@__FILE__) $mode $work $list`, env))
end
