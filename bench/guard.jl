# The guards of the gains against stock (G1 of the plan): read the rows of a
# `results.csv` file of `run.jl`, and check each step of the version `parts`
# against the same step of `stock` in the same run. The run fails when one check
# fails; the message gives the measured values.
#
#   julia bench/guard.jl <results.csv>
#
# The checks of each step:
#
# - output: the workload gives the output of stock.
# - llvm: the writer with parts compiles no more functions with LLVM than stock.
# - seconds, cpu, peak: the wall time, the CPU time and the peak memory of parts
#   are not above those of stock, with a small tolerance for the noise of one run
#   (`GEN_TOLERANCE`).
# - reuse: a step that rebuilds code that the pool has (a taking back, a new
#   worktree, a comment) compiles no new part and no function with LLVM.
# - whole: the package files of the step equal those of a whole build of the
#   same sources in every byte (`measures.csv`), and the image of the executable
#   but for the name of the temporary folder of PackageCompiler.
# - sizes, starts, peaks, executable builds: each measure of `GEN_MEASURE_BOUNDS`
#   is not above stock in the same step, or inside the bound of its gap.
#
# A gap is a measure of a step where stock is still better: it has its own
# bound, so that it gets no worse while it lasts (`GEN_GAPS`). A gap that is
# closed in a run is reported, so that it can go from the list.

include(joinpath(@__DIR__, "measures.jl"))

# The tolerance of a measure: parts may be above stock by this fraction and this
# amount, for the noise of one run. On the machine of the first runs, the rows of
# stock for one step differ by about 1 % in time and by 2 MiB in peak.
const GEN_TOLERANCE = Dict(:seconds => (0.03, 0.05), :cpu => (0.05, 0.1), :peak => (0.03, 5))

# The gaps: the rows that a gap is for, the measure, and the bound as a factor of
# stock, with the reason.
gen_founding(r) = r["scenario"] == "founding"
gen_new_parts(r) = r["scenario"] != "founding" && parse(Int, r["parts_new"]) > 0
const GEN_GAPS = [
    (rows = gen_founding, measure = :seconds, bound = 3.0,
     why = "a founding with an empty pool compiles each function as a part with its record"),
    (rows = gen_founding, measure = :cpu, bound = 6.0,
     why = "a founding with an empty pool compiles each function as a part with its record, on all cores"),
    (rows = gen_founding, measure = :peak, bound = 1.15,
     why = "a founding with an empty pool keeps the tables of the records of all parts"),
    (rows = gen_new_parts, measure = :seconds, bound = 1.25,
     why = "a writer that makes new parts infers their callees and compiles Serialization code with the JIT"),
    (rows = gen_new_parts, measure = :peak, bound = 1.15,
     why = "a writer that makes new parts sets up LLVM for their emission"),
]

# The measures of `measures.csv` with a bound against stock in the same step: the
# tolerance of the noise as a factor of stock, and, where stock is still better,
# the bound of the gap as a factor of stock with the reason.
const GEN_MEASURE_BOUNDS = [
    (measure = "package_ji_bytes", tolerance = 1.0, bound = 1.01, why = "a package file names the parts of its code"),
    (measure = "package_so_bytes", tolerance = 1.0, bound = 1.13,
     why = "the code of a package is one object for each part: more symbols, slots and debug information"),
    (measure = "exe_image_bytes", tolerance = 1.0, bound = 1.09,
     why = "a slot with its symbol and a unit of debug information for each part, and what the run of the provider leaves"),
    (measure = "exe_app_bytes", tolerance = 1.0, bound = 1.02, why = "the image of the executable"),
    (measure = "exe_build_seconds", tolerance = 1.03, bound = 3.7,
     why = "a first build compiles each function as a part, and a build that makes a part writes the image twice"),
    (measure = "exe_build_peak_mib", tolerance = 1.03, bound = 1.03, why = ""),
    (measure = "exe_start_ms", tolerance = 1.05, bound = 1.05, why = ""),
    (measure = "exe_maxrss_mib", tolerance = 1.02, bound = 1.2,
     why = "the first stack trace reads the debug information of the image, which has a unit for each part"),
    (measure = "exe_jit", tolerance = 1.0, bound = 1.0, why = ""),
    (measure = "use_jit", tolerance = 1.0, bound = 1.0, why = ""),
    (measure = "use_maxrss_mib", tolerance = 1.02, bound = 1.02, why = ""),
]
# The known failures: a measure that is not that of stock, with the reason and
# what removes it. A known failure does not fail the guard, and a run that
# passes it says so, so that it can go from this list.
const GEN_KNOWN_FAILURES = Dict(
    "exe_trace" => "the table of an image names a function of a part once for each time that the list of the " *
                   "writer names its code instance, and the lookup of a frame takes the first index, which has " *
                   "no code instance; the probe docs/probes/one-table-index-for-each-code-instance.patch of the " *
                   "Julia branch removes it",
)

# The build of an executable after the first one: the bound of its gap.
const GEN_EXECUTABLE_REBUILD_BOUND = 1.7

# The steps that rebuild code that the pool already has: no new part, no
# function compiled with LLVM.
const GEN_REUSE = [
    ("taking back", r""),
    ("new worktree", r""),
    ("two at the same time", r""),
    ("edit", r"^a comment$"),
]

function gen_guard(file)
    rows = gen_read_rows(file)
    stock = Dict((r["label"], r["scenario"], r["step"]) => r for r in rows if r["version"] == "stock")
    failures = String[]
    gaps_closed = String[]
    lines = String[]
    for r in rows
        r["version"] == "parts" || continue
        scenario, step = r["scenario"], strip(r["step"], '"')
        s = get(stock, (r["label"], r["scenario"], r["step"]), nothing)
        where = string(scenario, ": ", step)
        check(ok, text) = (push!(lines, string(ok ? "pass " : "FAIL ", rpad(where, 70), text)); ok || push!(failures, string(where, ": ", text)))
        # The workload of stock must run the code of its build too.
        s === nothing || s["output"] == "reference" || check(false, string("output of stock ", s["output"]))
        check(r["output"] == "the same", string("output ", r["output"]))
        r["output"] == "the same" || continue
        s === nothing && (check(false, "no row of stock"); continue)
        p_llvm, s_llvm = parse(Int, r["llvm_functions"]), parse(Int, s["llvm_functions"])
        check(p_llvm <= s_llvm, string("llvm ", p_llvm, " <= ", s_llvm, " of stock"))
        for (measure, column) in ((:seconds, "seconds"), (:cpu, "cpu_seconds"), (:peak, "peak_mib"))
            p, q = parse(Float64, r[column]), parse(Float64, s[column])
            fraction, amount = GEN_TOLERANCE[measure]
            gap = findfirst(g -> g.measure == measure && g.rows(r), GEN_GAPS)
            unit = measure == :peak ? " MiB" : " s"
            if p <= q * (1 + fraction) + amount
                check(true, string(measure, " ", p, unit, " <= ", q, unit, " of stock"))
                gap === nothing || push!(gaps_closed, string(where, ": ", measure, " (", GEN_GAPS[gap].why, ")"))
            elseif gap !== nothing
                g = GEN_GAPS[gap]
                check(p <= q * g.bound, string(measure, " ", p, unit, " <= ", g.bound, " x ", q, unit,
                                               " of stock (a gap: ", g.why, ")"))
            else
                check(false, string(measure, " ", p, unit, " > ", q, unit, " of stock"))
            end
        end
        if any(((sc, pattern),) -> sc == scenario && occursin(pattern, step), GEN_REUSE)
            check(r["parts_new"] == "0" && p_llvm == 0,
                  string("reuse: ", r["parts_new"], " new parts and ", p_llvm, " llvm, of ", r["parts_kept"], " kept"))
        end
    end
    # The new steps must give the results of stock: the tests, the session of
    # use and the executable. The package files of each step equal those of a
    # whole build of the same sources in every byte.
    measures = gen_read_measures(joinpath(dirname(file), "measures.csv"))
    for m in measures
        m["version"] == "parts" || continue
        m["measure"] in ("test_verdict", "use_output", "exe_output", "use_trace", "exe_trace", "whole_bytes_differ") || continue
        where = string(m["scenario"], ": ", strip(m["step"], '"'))
        ok = m["value"] == (m["measure"] == "whole_bytes_differ" ? "0" : "the same")
        known = get(GEN_KNOWN_FAILURES, m["measure"], nothing)
        if known !== nothing
            push!(lines, string(ok ? "pass " : "known ", rpad(where, 70), m["measure"], " ", m["value"]))
            ok && push!(gaps_closed, string(where, ": ", m["measure"], " (a known failure: ", known, ")"))
            continue
        end
        push!(lines, string(ok ? "pass " : "FAIL ", rpad(where, 70), m["measure"], " ", m["value"]))
        ok || push!(failures, string(where, ": ", m["measure"], " ", m["value"]))
    end
    # The image of the executable of a step equals that of a whole build but
    # for the name of the temporary folder of PackageCompiler (at most 64 bytes),
    # and the process that writes it makes no part.
    for m in measures
        m["version"] == "parts" && m["measure"] == "exe_whole_bytes_differ" || continue
        where = string(m["scenario"], ": ", strip(m["step"], '"'))
        n = tryparse(Int, m["value"])
        ok = n !== nothing && 0 <= n <= 64
        push!(lines, string(ok ? "pass " : "FAIL ", rpad(where, 70), m["measure"], " ", m["value"]))
        ok || push!(failures, string(where, ": ", m["measure"], " ", m["value"]))
    end
    # The sizes, the starts, the peaks and the builds of the executable against
    # stock in the same step.
    stock_measures = Dict((m["scenario"], m["step"], m["measure"]) => m["value"] for m in measures if m["version"] == "stock")
    for b in GEN_MEASURE_BOUNDS, m in measures
        m["version"] == "parts" && m["measure"] == b.measure || continue
        q = tryparse(Float64, get(stock_measures, (m["scenario"], m["step"], m["measure"]), ""))
        p = tryparse(Float64, m["value"])
        (p === nothing || q === nothing) && continue
        where = string(m["scenario"], ": ", strip(m["step"], '"'))
        bound = b.measure == "exe_build_seconds" && m["scenario"] != "founding" ? GEN_EXECUTABLE_REBUILD_BOUND : b.bound
        if p <= q * b.tolerance
            push!(lines, string("pass ", rpad(where, 70), b.measure, " ", m["value"], " <= ", q, " of stock"))
            isempty(b.why) || push!(gaps_closed, string(where, ": ", b.measure, " (", b.why, ")"))
        else
            ok = p <= q * bound
            text = string(b.measure, " ", m["value"], " <= ", bound, " x ", q, " of stock",
                          isempty(b.why) ? "" : string(" (a gap: ", b.why, ")"))
            push!(lines, string(ok ? "pass " : "FAIL ", rpad(where, 70), text))
            ok || push!(failures, string(where, ": ", text))
        end
    end
    # The executable compiles nothing in its session of use: its packages and its
    # recorded lists have each call of the session.
    for m in measures
        m["version"] == "parts" && m["measure"] == "exe_jit" || continue
        where = string(m["scenario"], ": ", strip(m["step"], '"'))
        ok = m["value"] == "0"
        push!(lines, string(ok ? "pass " : "FAIL ", rpad(where, 70), "exe_jit ", m["value"], " == 0"))
        ok || push!(failures, string(where, ": exe_jit ", m["value"], ", and the session of use must compile nothing"))
    end
    for m in measures
        m["version"] == "stock" || continue
        m["measure"] in ("test_verdict", "use_output", "exe_output") || continue
        m["value"] == "reference" && continue
        where = string(m["scenario"], ": ", strip(m["step"], '"'))
        push!(lines, string("FAIL ", rpad(where, 70), m["measure"], " of stock ", m["value"]))
        push!(failures, string(where, ": ", m["measure"], " of stock ", m["value"]))
    end
    foreach(println, lines)
    for g in gaps_closed
        println("a gap is closed in this run: ", g)
    end
    if isempty(failures)
        println("all ", length(lines), " checks pass")
        return true
    end
    println(length(failures), " of ", length(lines), " checks fail:")
    foreach(f -> println("  ", f), failures)
    return false
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 1 || error("usage: guard.jl <results.csv>")
    print(GEN_DEFINITIONS)
    exit(gen_guard(ARGS[1]) ? 0 : 1)
end
