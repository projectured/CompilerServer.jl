# The setup of `reach.jl` for a generated project: load the packages of the project
# from their sources and run its workload. `REACH_ARGUMENTS[1]` is the folder that
# `generate` of `generate.jl` wrote.
#
#   julia --threads=1 bench/reach.jl FOLDER OUT_FOLDER bench/reach_generated.jl FOLDER

pushfirst!(LOAD_PATH, abspath(REACH_ARGUMENTS[1]))
include(joinpath(abspath(REACH_ARGUMENTS[1]), "workload.jl"))
