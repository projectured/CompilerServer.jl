using CompilerServer
using CompilerServer.SourceDiff: changed_expressions
using Test

const CS = CompilerServer
const PACKAGES = joinpath(@__DIR__, "packages")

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

    @testset "the load from copies, with marks" begin
        pushfirst!(LOAD_PATH, PACKAGES)
        try
            root = joinpath(PACKAGES, "MarkApp", "src", "MarkApp.jl")
            shapes = joinpath(PACKAGES, "MarkApp", "src", "shapes.jl")
            # The copy of `shapes.jl` differs from the file: the load must take the copy.
            dir = mktempdir()
            shapes_copy = joinpath(dir, "shapes.jl")
            write(shapes_copy, replace(read(shapes, String), "s.side^2" => "s.side * 10"))
            mods = CS.rc_load_tracked([root, shapes], [Symbol[], [:MarkApp]], [root, shapes_copy])
            app = only(mods)
            @test nameof(app) === :MarkApp
            @test Base.invokelatest(app.area, Base.invokelatest(app.Square, 2)) == 20
            area = only(methods(app.area))
            @test (CS.rc_toplevel_file(area), CS.rc_toplevel_line(area)) == (Symbol(shapes), 4)
            # A method that a macro defines has the place of the user of the macro.
            doubled = only(methods(app.doubled))
            @test (CS.rc_toplevel_file(doubled), CS.rc_toplevel_line(doubled)) == (Symbol(root), 6)
            # The methods of an `@eval` loop have the place of the loop.
            for f in (app.three, app.four)
                m = only(methods(f))
                @test (CS.rc_toplevel_file(m), CS.rc_toplevel_line(m)) == (Symbol(root), 7)
            end
        finally
            popfirst!(LOAD_PATH)
        end
    end

    @testset "the warm-up and the filter after the fact" begin
        CS.rc_warm()
        @test CS.RC_WARMED[]
    end
end
