# The gate of a package file whose code comes from parts (Step 10 of the plan):
# HazardApp, with two precompile statements for its workload, written once by
# the stock writer and once from the parts of a store. Both files load in fresh
# processes, which must give the same output of the workload. The gate counts
# the functions of HazardApp that each writer compiles with LLVM, and times
# each write.
#
#   julia --project=<CompilerServer.jl> test/gates/parts_package.jl <work dir>
using CompilerServer
const CS = CompilerServer

const WORKLOAD = "HazardApp.report() * HazardApp.changes_report()"

# The parts of each function that the package file holds: the code of the
# workload, and each specialization of a method of HazardApp.
function compile_parts(store)
        mis = Core.MethodInstance[Base.method_instance(Tuple{typeof(HazardApp.report)}),
                                  Base.method_instance(Tuple{typeof(HazardApp.changes_report)})]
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
        visit(HazardApp)
        r = CS.compile_apart(unique(mis); file = store)
        println("COMPILE ", (parts = r.parts, in_system_image = r.in_system_image, calls = r.calls,
                             keyless = r.keyless, emit_seconds = round(r.emit_seconds; digits = 2)))
end

function child(mode, store)
    if mode == "compile"
        @eval using HazardApp
        Base.invokelatest(compile_parts, store)
    elseif mode == "plain" || mode == "parts"
        pkg = Base.identify_package("HazardApp")
        t = @elapsed mode == "plain" ? Base.compilecache(pkg) : CS.compilecache_with_parts(pkg, store)
        folder = joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", "HazardApp")
        image = only(filter(endswith(".so"), readdir(folder; join = true)))
        symbols = readlines(`nm $image`)
        compiled = count(l -> occursin(r" [tT] julia_", l), symbols)
        parts = count(l -> occursin(r" [tT] japart_", l), symbols)
        println("WRITE ", mode, " in ", round(t; digits = 2), " s: ", compiled, " functions compiled, ",
                parts, " from parts, ", filesize(image), " bytes")
    else
        @eval using HazardApp
        print(Base.invokelatest(() -> eval(Meta.parse(WORKLOAD))))
    end
end

if ARGS[1] in ("compile", "plain", "parts", "run")
    child(ARGS[1], ARGS[2])
    exit(0)
end

work = abspath(ARGS[1])
rm(work; recursive = true, force = true)
packages = mkpath(joinpath(work, "packages"))
app = joinpath(packages, "HazardApp")
cp(joinpath(@__DIR__, "..", "fixtures", "m6_hazard", "HazardApp"), app)
main = joinpath(app, "src", "HazardApp.jl")
write(main, replace(read(main, String), "end # module HazardApp" =>
    "precompile(report, ())\nprecompile(changes_report, ())\n\nend # module HazardApp"))
store = joinpath(work, "store")
separator = Sys.iswindows() ? ';' : ':'
function run_child(mode, depot; flags = ``)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join([packages, dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    return readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no $flags $(@__FILE__) $mode $store`, env))
end
plain_depot = mkpath(joinpath(work, "plain-depot"))
parts_depot = mkpath(joinpath(work, "parts-depot"))
println(run_child("plain", plain_depot))
expected = run_child("run", plain_depot)
println(run_child("compile", parts_depot; flags = `--pkgimages=no`))
println(run_child("parts", parts_depot))
got = run_child("run", parts_depot)
# The `bench:` lines hold timings.
bench(text) = join(filter(l -> !startswith(l, "bench:"), split(text, '\n')), '\n')
expected, got = bench(expected), bench(got)
println("OUTPUT ", got == expected ? "the same" : "DIFFERENT", " (", count(==('\n'), expected), " lines)")
got == expected || (println("EXPECTED\n", expected); println("GOT\n", got))
