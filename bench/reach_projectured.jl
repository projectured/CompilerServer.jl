# The setup of `reach.jl` for projectured: load its packages from their sources and
# run fast parts of its test suites as the workload, with the loader and the test
# runner of `tool/probe-lowered-forms.jl` of projectured. `REACH_ARGUMENTS[1]` is the
# checkout of projectured-julia. The other arguments:
#
#   --late PACKAGE                  load PACKAGE and each package that needs it last
#   --test PACKAGE NAME             run the fast parts of the suite NAME of PACKAGE
#   --parts PACKAGE NAME TEXT,TEXT  run the fast parts of the suite whose name holds
#                                   one of the texts
#   --skip PART                     run no part of this name
#   PACKAGE...                      the packages to load
#
# Run it in the checkout, with the project `environment/all`:
#
#   julia --threads=1 --project=environment/all <this package>/bench/reach.jl \
#       package OUT_FOLDER <this package>/bench/reach_projectured.jl . --late Projectured \
#       --test ProjecturedKernelTest test_kernel ProjecturedKernel ProjecturedKernelTest

include(joinpath(abspath(REACH_ARGUMENTS[1]), "tool", "probe-lowered-forms.jl"))

function read_resident_megabytes()
    for line in eachline("/proc/self/status")
        startswith(line, "VmRSS:") && return parse(Int, split(line)[2]) ÷ 1024
    end
    0
end

function load_and_run(rest::Vector{String}, folder::String)
    take_option! = Reach.take_option!
    late = take_option!(rest, "--late", 1)
    tests = vcat([(package, suite, String[]) for (package, suite) in take_option!(rest, "--test", 2)],
                 [(package, suite, String.(split(texts, ','))) for (package, suite, texts) in take_option!(rest, "--parts", 3)])
    skipped = String[only(skip) for skip in take_option!(rest, "--skip", 1)]
    all_packages = read_packages()
    run = make_run(:plain, nothing, nothing, Dict(get_package_key(package) => package for package in values(all_packages)))
    RUN[] = run
    roots = [root for root in rest if haskey(all_packages, root)]
    isempty(late) || (roots = order_roots(all_packages, roots, only(only(late))))
    start = time()
    for package in order_packages(all_packages, roots)
        load_package!(run, package)
    end
    println("LOAD ", round(time() - start; digits = 1), " s")
    for (package_name, suite_name, selected) in tests
        start = time()
        count = Base.invokelatest(run_fast_parts, run, package_name, suite_name, joinpath(folder, "tests-$suite_name.tsv"), skipped;
                                  selected)
        println("TESTS ", suite_name, ": ", count, " parts in ", round(time() - start; digits = 1), " s, resident ",
                read_resident_megabytes(), " MB")
    end
end

load_and_run(REACH_ARGUMENTS[2:end], mktempdir())
