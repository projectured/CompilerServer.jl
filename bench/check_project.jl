# Check a generated project through its description: each file of the description
# exists, each package loads, each part of each test package passes, the entries of
# the application exist, and the workload runs.
#
#   JULIA_LOAD_PATH=FOLDER:@stdlib julia bench/check_project.jl FOLDER

import TOML
using Test

function check_project(folder::String)
    description = TOML.parsefile(joinpath(folder, "description.toml"))
    parts = 0
    @testset "the project of $(basename(folder))" begin
        for package in description["packages"]
            for file in package["files"]
                @test isfile(joinpath(folder, package["name"], "src", file))
            end
            tests = Base.require(Main, Symbol(package["test"]))
            for part in package["parts"]
                Base.invokelatest(tests.run_part, Symbol(part))
                parts += 1
            end
        end
        application = Base.require(Main, Symbol(description["application"]["package"]))
        for key in ("entry", "c_entry", "run")
            @test isdefined(application, Symbol(description["application"][key]))
        end
        for target in description["targets"]
            @test occursin(target["name"], read(joinpath(folder, target["file"]), String))
        end
    end
    include(joinpath(folder, description["workload"]))
    println("checked ", length(description["packages"]), " packages, ", parts, " parts, ", length(description["targets"]), " targets")
end

check_project(abspath(ARGS[1]))
