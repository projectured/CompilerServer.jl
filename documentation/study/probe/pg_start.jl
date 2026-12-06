# pg_start.jl: what a plain Julia process has when it starts with the image of an application of projectured.
# It loads no package file and compiles no package: it only asks the loader.
using TOML
t_all = time_ns()
project = Base.active_project()
names = sort!(collect(keys(TOML.parsefile(project)["deps"])))
println("PROJECT ", project, ": ", length(names), " dependencies")
println("  the image: ", unsafe_string(Base.JLOptions().image_file))
loaded = @lock Base.require_lock collect(keys(Base.loaded_modules))
println("  root modules in the process at its start: ", length(loaded), "; with a name that starts with Projectured: ",
        count(k -> startswith(k.name, "Projectured"), loaded), "; CompilerServer: ", any(k -> k.name == "CompilerServer", loaded),
        "; a module Changes: ", any(k -> k.name == "Changes", loaded))
present = String[]; absent = String[]; unknown = String[]
for name in names
    pkg = Base.identify_package(name)
    pkg === nothing ? push!(unknown, name) : Base.root_module_exists(pkg) ? push!(present, name) : push!(absent, name)
end
println("  dependencies of the project: in the process ", length(present), ", not in the process ", length(absent),
        ", not found ", length(unknown))
isempty(absent) || println("  not in the process: ", join(first(absent, 12), ", "), length(absent) > 12 ? ", ..." : "")
t_using = @elapsed for name in present
    Core.eval(Main, :(using $(Symbol(name))))
end
println("  `using` of the ", length(present), " dependencies that are in the process: ", round(t_using * 1000; digits = 1), " ms")
if "ProjecturedKernel" in present
    kernel = Core.eval(Main, :ProjecturedKernel)
    println("  ProjecturedKernel: ", length(Base.names(kernel)), " exported names; pkgdir ", pkgdir(kernel))
end
println("  the script: ", round((time_ns() - t_all) / 1e6; digits = 1), " ms; resident ",
        round(parse(Int, split(read("/proc/self/statm", String))[2]) * 4096 / 2^30; digits = 2), " GB")
