# The share of the functions of the workload that one test part compiles. Two new
# processes load the project from package files with no machine code
# (`--pkgimages=no`): one runs the workload, the other runs one part of a test
# package. The count is the count of the functions that the process compiles
# (`--trace-compile`): all of them, and the ones whose signature names a package of
# the project. The share is of the functions of the project.
#
#   JULIA_LOAD_PATH=FOLDER:@stdlib JULIA_DEPOT_PATH=DEPOT: julia bench/part_share.jl FOLDER

import TOML

# The functions that a new process compiles when it runs `code`: all of them, and
# the ones whose signature names a package of `names`.
function count_compiles(code::String, names::Vector{String})
    trace = tempname()
    run(`$(Base.julia_cmd()) --startup-file=no --pkgimages=no --trace-compile=$trace -e $code`)
    lines = isfile(trace) ? filter(startswith("precompile("), readlines(trace)) : String[]
    return (all = length(lines), project = count(line -> any(name -> occursin(name * ".", line), names), lines))
end

function measure_part_share(folder::String)
    description = TOML.parsefile(joinpath(folder, "description.toml"))
    names = String[package["name"] for package in description["packages"]]
    workload = count_compiles("include($(repr(joinpath(folder, description["workload"]))))", names)
    println("the workload compiles ", workload.all, " functions, ", workload.project, " of the project")
    for package in description["packages"], part in unique((first(package["parts"]), last(package["parts"])))
        compiles = count_compiles("import $(package["test"]); $(package["test"]).run_part(:$part)", names)
        println(rpad(string(package["test"], " ", part), 28), compiles.all, " functions, ", compiles.project, " of the project, ",
                round(100 * compiles.project / workload.project; digits = 1), " % of the workload")
    end
end

measure_part_share(abspath(ARGS[1]))
