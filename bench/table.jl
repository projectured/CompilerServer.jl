# The table of the measurements (Step 12 of the plan): the rows of one or more
# `results.csv` files of `run.jl`, with one line for each step and one group of
# columns for each label and version: the wall time and the CPU time of the
# writers, the peak memory of a writer, the functions that LLVM compiles, and the
# parts kept and new. `measures.jl` defines each number, and the table prints the
# definitions first.
#
#   julia bench/table.jl <results.csv> ...

include(joinpath(@__DIR__, "measures.jl"))
print(GEN_DEFINITIONS)
println()

rows = reduce(vcat, (gen_read_rows(f) for f in ARGS); init = Dict{SubString{String}, SubString{String}}[])
columns = unique((r["label"], r["version"]) for r in rows)
steps = unique((r["scenario"], r["step"]) for r in rows)
cell(r) = r === nothing ? "-" :
    string(r["seconds"], " s ", r["cpu_seconds"], " cpu ", r["peak_mib"], " MiB ", r["llvm_functions"], " llvm",
           r["version"] == "stock" ? "" : string(" ", r["parts_kept"], "/", r["parts_new"], " ", r["output"]))
width = 70
print(rpad("scenario", 22), rpad("step", 52))
for (label, version) in columns
    print(rpad(string(label, " ", version), width))
end
println()
for (scenario, step) in steps
    print(rpad(scenario, 22), rpad(strip(step, '"'), 52))
    for (label, version) in columns
        found = findfirst(r -> r["label"] == label && r["version"] == version && r["scenario"] == scenario && r["step"] == step, rows)
        print(rpad(cell(found === nothing ? nothing : rows[found]), width))
    end
    println()
end
