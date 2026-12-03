# The full test suite of a worktree of the generated project, in one process: a
# line for each part of each test package, with `pass`, `fail` or `error`. The
# test packages load from their sources, and the packages of the project from
# the package files of the build: a package of the project that loads from its
# sources gives a line with `source`, and the tests did not test its build.
#
#   julia --compiled-modules=existing bench/run_tests.jl <worktree>

using Test
include(joinpath(@__DIR__, "description.jl"))

tree = ARGS[1]
description = gen_read_description(tree)
for package in description["packages"]
    tests = Base.require(Main, Symbol(package["test"]))
    for part in package["parts"]
        verdict = try
            Base.invokelatest(tests.run_part, Symbol(part))
            "pass"
        catch e
            e isa Test.TestSetException ? "fail" : "error"
        end
        println("TEST ", package["test"], "/", part, " ", verdict)
    end
end
for name in gen_package_names(description)
    origin = get(Base.pkgorigins, Base.identify_package(name), nothing)
    origin === nothing || origin.cachepath === nothing || continue
    println("TEST ", name, "/load source")
end
