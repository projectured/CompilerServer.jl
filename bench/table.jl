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

# The other measures: one line for each step and measure, with one column for
# each label and version.
measure_rows = reduce(vcat, (gen_read_measures(joinpath(dirname(f), "measures.csv")) for f in ARGS);
                      init = Dict{SubString{String}, SubString{String}}[])
if !isempty(measure_rows)
    println()
    mcolumns = unique((r["label"], r["version"]) for r in measure_rows)
    keys_ = unique((r["scenario"], r["step"], r["measure"]) for r in measure_rows)
    print(rpad("scenario", 22), rpad("step", 46), rpad("measure", 24))
    for (label, version) in mcolumns
        print(rpad(string(label, " ", version), 26))
    end
    println()
    for (scenario, step, measure) in keys_
        print(rpad(scenario, 22), rpad(strip(step, '"'), 46), rpad(measure, 24))
        for (label, version) in mcolumns
            found = findfirst(r -> r["label"] == label && r["version"] == version && r["scenario"] == scenario &&
                                   r["step"] == step && r["measure"] == measure, measure_rows)
            value = found === nothing ? "-" : measure_rows[found]["value"]
            print(rpad(length(value) > 24 ? value[1:21] * "..." : value, 26))
        end
        println()
    end
end
