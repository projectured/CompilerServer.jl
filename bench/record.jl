# The record of a run of a history (PD13 and D16 of the plan of the test project).
# A run of each change (`history_run.jl`) and a run before a land (`land_run.jl`)
# write the file `summary.tsv` in their work folder: one measure in each row, with
# its kind. A stored record is such a file, from the runs that were accepted. A run
# is worse than its record when one of its measures is worse than the record by
# more than the tolerance of its kind:
#
#   seconds  a time, at most 1.25 times the record
#   MiB      a peak of memory, at most 1.15 times the record
#   ratio    a time against stock in the same run, at most 1.10 times the record
#   fewer    a count, at most the record (the commits that are not equal, ...)
#   more     a count, at least the record (the commits that the apply took)
#
# A time and a peak hold the speed of the machine of the accepted runs; a ratio
# does not.
#
#   julia bench/record.jl RECORD SUMMARY               compare SUMMARY with RECORD
#   julia bench/record.jl --store RECORD SUMMARY...    store the worst value of each measure of the summaries
#
# The comparison prints each measure with its value, its record and its bound, and
# exits with 1 when a measure is worse than its bound or is not in SUMMARY.

const RECORD_TOLERANCE = Dict("seconds" => 1.25, "MiB" => 1.15, "ratio" => 1.10)

quantile_of(values, share) = isempty(values) ? 0.0 : sort(values)[clamp(ceil(Int, share * length(values)), 1, length(values))]

# The rows of a file of tab-separated values with a header, as named tuples of strings.
function read_tsv_rows(file::String)
    lines = readlines(file)
    names = Tuple(Symbol.(split(lines[1], '\t')))
    return [NamedTuple{names}(Tuple(String.(split(line, '\t')))) for line in lines[2:end]]
end

function write_measures(file::String, measures)
    open(file, "w") do io
        println(io, "measure\tvalue\tkind")
        for (name, value, kind) in measures
            println(io, name, '\t', value isa Integer ? value : round(Float64(value); digits = 3), '\t', kind)
        end
    end
    return file
end

read_measures(file::String) = [(row.measure, parse(Float64, row.value), row.kind) for row in read_tsv_rows(file)]

# The counts of the rows of a run of a history (`rows.tsv` of `history_run.jl`).
function compute_history_counts(rows)
    return [("applied", count(row -> row.outcome == "applied", rows), "more"),
            ("not taken", count(row -> !(row.outcome in ("applied", "loaded")), rows), "fewer"),
            ("loads", count(row -> row.outcome == "loaded", rows), "fewer"),
            ("not equal to a fresh load", count(row -> row.equal == "no", rows), "fewer")]
end

# The measures of a run of each change: the times of the run, of a step of an
# applied commit (the apply, the workload and the parts), the peaks and the counts.
function compute_history_measures(rows; chain_seconds::Real, whole_seconds::Real, job_mib::Integer)
    applied = [row for row in rows if row.outcome == "applied"]
    steps = [sum(parse(Float64, getfield(row, name)) for name in (:seconds, :workload, :parts_seconds)) for row in applied]
    return [("the whole run", whole_seconds, "seconds"),
            ("the loads and the applies", chain_seconds, "seconds"),
            ("a step of an applied commit, median", quantile_of(steps, 0.5), "seconds"),
            ("a step of an applied commit, largest", quantile_of(steps, 1.0), "seconds"),
            ("the peak of the largest process", maximum(parse(Int, row.peak) for row in rows), "MiB"),
            ("the peak of the job", job_mib, "MiB"),
            compute_history_counts(rows)...]
end

# The measures of a run before a land, from `land.tsv` and the rows of its two ways.
# The count of the commits that fit in the budget is a time, so it is not a measure.
function compute_land_measures(work::String)
    rows = read_tsv_rows(joinpath(work, "land.tsv"))
    seconds(row) = parse(Float64, row.seconds)
    job(row) = parse(Int, row.job_peak_mib)
    process(row) = parse(Int, row.process_peak_mib)
    failed(row) = startswith(row.result, "FAILED")
    find_row(phase, commit, version) = only(row for row in rows if row.phase == phase && row.commit == string(commit) && row.version == version)
    two = only(row for row in rows if row.phase == "two ways")
    measures = Any[("the two ways", seconds(two), "seconds"), ("the two ways, the peak of the job", job(two), "MiB"),
                   ("the two ways, the peak of one process", process(two), "MiB")]
    for (name, value, kind) in compute_history_counts(read_tsv_rows(joinpath(work, "two-ways", "rows.tsv")))
        push!(measures, ("the two ways, " * name, value, kind))
    end
    builds = [row for row in rows if row.phase in ("package files", "executable")]
    push!(measures, ("builds that failed", count(failed, builds), "fewer"))
    for (phase, title) in (("package files", "the package files"), ("executable", "the executable"))
        parts = [row for row in rows if row.phase == phase && row.version == "parts" && !failed(row)]
        isempty(parts) && continue
        first_parts, first_stock = find_row(phase, 0, "parts"), find_row(phase, 0, "stock")
        push!(measures, (title * " of the first commit, parts against stock", seconds(first_parts) / seconds(first_stock), "ratio"))
        push!(measures, (title * " of the first commit, the peak of the job", job(first_parts), "MiB"))
        push!(measures, (title * " of the first commit, the peak of one process", process(first_parts), "MiB"))
        later = [row for row in parts if row.commit != "0"]
        isempty(later) && continue
        stock = sum(seconds(find_row(phase, row.commit, "stock")) for row in later)
        push!(measures, (title * " of the later commits, parts against stock", sum(seconds, later) / stock, "ratio"))
        push!(measures, (title * " of the later commits, the peak of the job", maximum(job, later), "MiB"))
    end
    exe = [row for row in rows if row.phase == "executable" && row.version == "parts" && !failed(row)]
    isempty(exe) || push!(measures, ("the first build of the executable", seconds(find_row("executable", 0, "parts")), "seconds"))
    return measures
end

# The bound of a measure from its record, and whether a value is worse than it.
record_bound(held::Real, kind::AbstractString) = kind in ("fewer", "more") ? held : held * RECORD_TOLERANCE[kind]
is_worse_than_bound(value::Real, bound::Real, kind::AbstractString) = kind == "more" ? value < bound : value > bound

function compare_with_record(record_file::String, summary_file::String)
    summary = Dict(name => value for (name, value, _) in read_measures(summary_file))
    worse = 0
    for (name, held, kind) in read_measures(record_file)
        value = get(summary, name, nothing)
        bound = record_bound(held, kind)
        verdict = value === nothing ? "missing" : is_worse_than_bound(value, bound, kind) ? "worse" : "ok"
        verdict == "ok" || (worse += 1)
        println(rpad(verdict, 8), rpad(name, 64), lpad(value === nothing ? "-" : string(value), 10), "  record ", held,
                kind in ("fewer", "more") ? "" : string(", bound ", round(bound; digits = 3)), " (", kind, ")")
    end
    println(worse == 0 ? "the run is not worse than its record" : string(worse, " measures are worse than the record"))
    return worse == 0 ? 0 : 1
end

# The worst value of each measure of the summaries: the largest one, or the smallest
# one for a count of the kind `more`.
function store_record(record_file::String, summary_files::Vector{String})
    all = [read_measures(file) for file in summary_files]
    measures = map(first(all)) do (name, _, kind)
        values = [value for list in all for (other, value, _) in list if other == name]
        worst = kind == "more" ? minimum(values) : maximum(values)
        (name, kind in ("fewer", "more", "MiB") ? round(Int, worst) : worst, kind)
    end
    return write_measures(record_file, measures)
end

if abspath(PROGRAM_FILE) == @__FILE__
    if ARGS[1] == "--store"
        println("stored: ", store_record(ARGS[2], ARGS[3:end]))
    else
        exit(compare_with_record(ARGS[1], ARGS[2]))
    end
end
