# The full test suite of a worktree of the generated project, in one process: a
# line for each unit file, with `pass`, `fail` or `error`.
#
#   julia bench/run_tests.jl <worktree>

using Test

tree = ARGS[1]
for p in ("GenLow", "GenMid", "GenApp")
    dir = joinpath(tree, p, "test")
    for f in sort(filter(f -> startswith(f, "unit") && endswith(f, ".jl"), readdir(dir)))
        verdict = try
            include(joinpath(dir, f))
            "pass"
        catch e
            e isa Test.TestSetException ? "fail" : "error"
        end
        println("TEST ", p, "/", f, " ", verdict)
    end
end
