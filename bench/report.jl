# The report of a run of `run.jl` (Step S1 of the plan test-project-builds.md):
# one line for each goal that the run measures, with stock and parts, from
# `results.csv` and `measures.csv` of the work folder. `measures.jl` defines each
# number; a value of a group of steps is the median over those steps.
#
#   julia bench/report.jl <work dir>

include(joinpath(@__DIR__, "measures.jl"))

work = ARGS[1]
builds = gen_read_rows(joinpath(work, "results.csv"))
measures = gen_read_measures(joinpath(work, "measures.csv"))

median_of(xs) = isempty(xs) ? NaN : sort(xs)[(length(xs) + 1) ÷ 2]
num(x) = parse(Float64, x)
build(version, f, col) = median_of([num(r[col]) for r in builds if r["version"] == version && f(r)])
measure(version, f, name) = median_of([num(m["value"]) for m in measures
                                       if m["version"] == version && m["measure"] == name && f(m)])
edit(r) = r["scenario"] == "edit"
any_step(r) = true
founding(r) = r["scenario"] == "founding"
agents(n) = m -> m["scenario"] == "agents" && strip(m["step"], '"') == "$n agents"

# The cycle of an edit: the build and the full test suite of each edit step.
function cycle(version)
    xs = Float64[]
    for r in builds
        r["version"] == version && edit(r) || continue
        t = findfirst(m -> m["version"] == version && m["scenario"] == r["scenario"] && m["step"] == r["step"] &&
                           m["measure"] == "test_seconds", measures)
        t === nothing || push!(xs, num(r["seconds"]) + num(measures[t]["value"]))
    end
    return median_of(xs)
end

rows = [
    ("the build of an edit, wall s (median of the edits)", v -> build(v, edit, "seconds")),
    ("the build of an edit, CPU s", v -> build(v, edit, "cpu_seconds")),
    ("the build of an edit, CPU use", v -> measure(v, edit, "build_cpu_use")),
    ("the build of an edit, peak MiB of one writer", v -> build(v, edit, "peak_mib")),
    ("the first build, wall s", v -> build(v, founding, "seconds")),
    ("the development cycle of an edit (build and full tests), s", cycle),
    ("the full test suite, s (median of all steps)", v -> measure(v, any_step, "test_seconds")),
    ("the package files, .ji bytes (the first build)", v -> measure(v, founding, "package_ji_bytes")),
    ("the package files, .so bytes (the first build)", v -> measure(v, founding, "package_so_bytes")),
    ("the session of use from package files, JIT compilations", v -> measure(v, any_step, "use_jit")),
    ("the first frame from package files, ms", v -> measure(v, any_step, "frame_first_ms")),
    ("the slowest frame from package files, ms", v -> measure(v, any_step, "frame_p99_ms")),
    ("the session from package files, peak MiB", v -> measure(v, any_step, "use_maxrss_mib")),
    ("the executable, first build s", v -> measure(v, founding, "exe_build_seconds")),
    ("the executable, build after an edit s", v -> measure(v, edit, "exe_build_seconds")),
    ("the executable, passes of the first build", v -> measure(v, founding, "exe_passes")),
    ("the executable, passes of the build after an edit", v -> measure(v, edit, "exe_passes")),
    ("the executable, new parts of the build after an edit", v -> measure(v, edit, "exe_parts_new")),
    ("the executable, bytes that differ from a whole build", v -> measure(v, any_step, "exe_whole_bytes_differ")),
    ("the executable, build peak MiB", v -> measure(v, any_step, "exe_build_peak_mib")),
    ("the executable, image bytes", v -> measure(v, any_step, "exe_image_bytes")),
    ("the executable, app folder bytes", v -> measure(v, any_step, "exe_app_bytes")),
    ("the executable, start ms", v -> measure(v, any_step, "exe_start_ms")),
    ("the executable, JIT compilations in use", v -> measure(v, any_step, "exe_jit")),
    ("the executable, first frame ms", v -> measure(v, any_step, "exe_frame_first_ms")),
    ("the executable, slowest frame ms", v -> measure(v, any_step, "exe_frame_p99_ms")),
    ("the executable, peak MiB", v -> measure(v, any_step, "exe_maxrss_mib")),
    ("2 agents, cycles in an hour", v -> measure(v, agents(2), "agents_cycles_per_hour")),
    ("4 agents, cycles in an hour", v -> measure(v, agents(4), "agents_cycles_per_hour")),
    ("8 agents, cycles in an hour", v -> measure(v, agents(8), "agents_cycles_per_hour")),
    ("8 agents, the longest build s", v -> measure(v, agents(8), "agents_build_seconds_max")),
]

print(GEN_DEFINITIONS)
println()
println(rpad("goal", 62), lpad("stock", 14), lpad("parts", 14), lpad("parts/stock", 13))
for (name, f) in rows
    s, p = f("stock"), f("parts")
    ratio = isnan(s) || isnan(p) || s == 0 ? "-" : string(round(p / s; digits = 2))
    show_(x) = isnan(x) ? "-" : x >= 1e6 ? string(round(Int, x)) : string(round(x; digits = 2))
    println(rpad(name, 62), lpad(show_(s), 14), lpad(show_(p), 14), lpad(ratio, 13))
end
