using CompilerServer
using CompilerServer.SourceDiff: changed_expressions
using Test

@testset "CompilerServer" begin
    @testset "the source diff" begin
        old = """
        module M
        f(x) = x + 1
        g(x) = 2x
        end
        """
        # An edit of `g`, and a line above it that moves every later line.
        new = """
        module M

        f(x) = x + 1
        g(x) = 3x
        end
        """
        diff = changed_expressions(old, new, "m.jl")
        @test length(diff.changed) == 1
        @test diff.changed[1][1] == [:M]
        @test isempty(diff.removed)
    end
end
