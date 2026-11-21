# The gate of the driver: build, status and watch on HazardApp.
# julia --project=<CompilerServer.jl> test/gates/build_status_watch.jl <work dir> [<folder of HazardApp>]   (default: test/fixtures/m6_hazard)
using CompilerServer
const CS = CompilerServer

work = ARGS[1]
rm(work; recursive = true, force = true)
mkpath(work)
# The folder that holds `HazardApp` and `workload.jl`.
tool = get(ARGS, 2, joinpath(@__DIR__, "..", "fixtures", "m6_hazard"))
pkg = joinpath(work, "HazardApp")
cp(joinpath(tool, "HazardApp"), pkg)
workload = joinpath(work, "workload.jl")
cp(joinpath(tool, "workload.jl"), workload)
app = joinpath(work, "app")
root = joinpath(pkg, "src", "HazardApp.jl")
step(s) = (println("STEP ", s); flush(stdout))
run_app() = read(`$(joinpath(app, "bin", "HazardApp"))`, String)
records() = isfile(joinpath(app, "reactive-store", "builds.txt")) ? readlines(joinpath(app, "reactive-store", "builds.txt")) : String[]

step("whole build")
t = @elapsed CS.build(pkg, app; workload)
println("WHOLE ", round(t; digits = 1), " s")
out = run_app()
println("RUN1 ", length(out), " bytes, marker ", occursin("rebuilt", out))

step("edit and rebuild")
edit!(marker) = write(root, replace(read(root, String), "    return 0\n" => "    print(\"$marker\\n\")\n    return 0\n"; count = 1))
edit!("rebuilt")
t = @elapsed CS.build(pkg, app)
println("REBUILD ", round(t; digits = 1), " s")
out = run_app()
println("RUN2 marker ", occursin("rebuilt", out))

step("no change")
t = @elapsed CS.build(pkg, app)
println("NOCHANGE ", round(t; digits = 1), " s, records ", length(records()))

step("status")
CS.print_store_status(stdout, app)

step("watch")
before = length(records())
task = @async CS.watch_app(app, () -> CS.build(pkg, app); settle = 0.5)
sleep(3)
edit!("watched")
deadline = time() + 900
while length(records()) == before && time() < deadline && !istaskdone(task)
    sleep(1)
end
println("WATCH records ", before, " -> ", length(records()))
istaskdone(task) || schedule(task, InterruptException(); error = true)
try
    wait(task)
catch
end
out = run_app()
println("RUN3 marker ", occursin("watched", out))
CS.stop_server(app)
println("LAST ", last(records()))
