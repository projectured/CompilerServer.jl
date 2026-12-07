# What a build shows on the console while it works (R36): one line for each
# stage with its time, and one line that changes each second.
#
# A child process of a build reports a stage with a line on its standard
# output, which is its log file (`progress_report`):
#
#   PR <stage><tab><done><tab><total><tab><name>
#
# The stage is a step of the record of the builds (`load`, `prepare`, `save`).
# `done` of `total` is the count of the work of the stage, 0 of 0 for a stage
# with no count, and the name says what the stage works on now. The first line
# of a stage starts it. A loop reports after a fixed count of its work, and
# not after a time: two builds of the same sources write the same lines.
#
# The process of the build holds the stage that runs (`BuildProgress`). It
# reads the new lines of the log of the child that runs, and it draws the line
# again, each on a timer. A child writes its log as it does with no progress,
# so no report can stop a child.
#
# The output has two forms. A terminal gets one line that changes in place. Any
# other output gets a line of a stage after `PROGRESS_FIRST_LINE` seconds, one
# line each `PROGRESS_PLAIN_PERIOD` seconds after it, and a line at the end of
# the stage. A stage of less than `PROGRESS_SHORT` seconds leaves no line.
#
# Each line that stays on the console also goes to the details file of the
# build, with what the console does not show.

const PROGRESS_VARIABLE = "COMPILER_SERVER_PROGRESS"
const PROGRESS_PREFIX = "PR "
# The seconds between two reads of the log of a child process.
const PROGRESS_PERIOD = 0.2
# On an output that is no terminal: the seconds before the first line of a
# stage, and between two of its lines.
const PROGRESS_FIRST_LINE = 1.0
const PROGRESS_PLAIN_PERIOD = 30.0
# The seconds below which a stage leaves no line.
const PROGRESS_SHORT = 0.05
const PROGRESS_TITLE_WIDTH = 27

# ── the child process ───────────────────────────────────────────────────────

"""
    progress_report(stage, done = 0, total = 0, name = "")

Report the stage `stage` of this child process of a build to the process of
the build: the count `done` of `total` of its work, and the name of what it
works on. Only a child of a build reports: the build names itself in the
environment (`PROGRESS_VARIABLE`).
"""
function progress_report(stage::String, done::Int = 0, total::Int = 0, name::String = "")
    get(ENV, PROGRESS_VARIABLE, "") == "1" || return nothing
    # One write for the line: the reader of the log takes whole lines.
    write(stdout, string(PROGRESS_PREFIX, stage, '\t', done, '\t', total, '\t', replace(name, '\t' => ' ', '\n' => ' ', '\r' => ' '), '\n'))
    flush(stdout)
    return nothing
end

# The report of the line `line` of a log, or `nothing` for a line of another kind.
function progress_parse(line::AbstractString)
    startswith(line, PROGRESS_PREFIX) || return nothing
    fields = split(chopprefix(line, PROGRESS_PREFIX), '\t')
    length(fields) == 4 || return nothing
    done, total = tryparse(Int, fields[2]), tryparse(Int, fields[3])
    (done === nothing || total === nothing || isempty(fields[1])) && return nothing
    return (stage = String(fields[1]), done = done, total = total, name = String(fields[4]))
end

# ── the words ───────────────────────────────────────────────────────────────

# The title of each stage, by its step in the record of the builds, and the
# word for one unit of its count.
const PROGRESS_STAGES = Dict{String, Tuple{String, String}}(
    "app_folder" => ("Bundle the libraries", ""),
    "package_files" => ("Compile the dependencies", "packages"),
    "load" => ("Load the sources", "packages"),
    "workload" => ("Run the workload", "statements"),
    "prepare" => ("Compile the program", "functions"),
    "save" => ("Write the image", ""),
    "link" => ("Link the image", ""),
    "results_process" => ("Prepare the next builds", ""),
    "changes_process" => ("Compile the changes", ""),
    "apply" => ("Apply the changes", ""),
    "compile_again" => ("Compile the changes", "functions"))

progress_title(stage::String) = haskey(PROGRESS_STAGES, stage) ? PROGRESS_STAGES[stage][1] : stage
progress_unit(stage::String) = haskey(PROGRESS_STAGES, stage) ? PROGRESS_STAGES[stage][2] : ""

# A time for a reader: `6.7 s`, `27 s`, `5 min 10 s`, `1 h 5 min`. A clock
# shows whole seconds.
function progress_time_text(seconds::Real; clock::Bool = false)
    seconds = max(0.0, Float64(seconds))
    seconds < 9.95 && !clock && return string(round(seconds; digits = 1), " s")
    whole = clock ? floor(Int, seconds) : round(Int, seconds)
    whole < 60 && return string(whole, " s")
    if whole < 3600
        minutes, rest = divrem(whole, 60)
        return rest == 0 ? string(minutes, " min") : string(minutes, " min ", rest, " s")
    end
    hours, minutes = divrem(whole ÷ 60, 60)
    return minutes == 0 ? string(hours, " h") : string(hours, " h ", minutes, " min")
end

# A count for a reader, with a comma between each three digits.
function progress_count_text(count::Integer)
    digits = string(abs(count))
    groups = String[]
    while length(digits) > 3
        pushfirst!(groups, digits[(end - 2):end])
        digits = digits[1:(end - 3)]
    end
    return string(count < 0 ? "-" : "", join(pushfirst!(groups, digits), ','))
end

# ── the state of the stages ─────────────────────────────────────────────────

"""
    BuildProgress(io; terminal = progress_is_terminal(io), last = Dict{String, Float64}())

What a build shows on the output `io`: the stage that runs, with the last
report of its child process. `last` holds the time of each stage in the last
build of the same way, which the line shows beside the clock of the stage.
`details` is the open details file of the build, when it has one.
`progress_start!` starts the timer that reads the log of the child and draws,
and `progress_close!` ends it.
"""
mutable struct BuildProgress
    io::IO
    terminal::Bool
    lock::ReentrantLock
    last::Dict{String, Float64}
    # The stage that runs, the empty string for none, with its last report.
    stage::String
    started::Float64
    done::Int
    total::Int
    name::String
    # The line that the terminal shows now. On another output: whether the
    # stage has a line, and the time of its last one.
    shown::String
    announced::Bool
    printed::Float64
    # The log of the child process that runs, the empty string for none: the
    # bytes that are read, and the start of a line whose end is not written.
    log::String
    offset::Int
    partial::String
    timer::Union{Nothing, Timer}
    details::Union{Nothing, IO}
end

BuildProgress(io::IO; terminal::Bool = progress_is_terminal(io), last::Dict{String, Float64} = Dict{String, Float64}()) =
    BuildProgress(io, terminal, ReentrantLock(), last, "", 0.0, 0, 0, "", "", false, 0.0, "", 0, "", nothing, nothing)

progress_is_terminal(io::IO) = io isa Base.TTY
progress_is_terminal(io::IOContext) = progress_is_terminal(io.io)

# The text of the stage that runs, after its title: the count, the name of what
# it works on, the clock, and the time of the stage in the last build.
function progress_detail(progress::BuildProgress, now::Float64)
    counted = progress.total > 0
    parts = String[]
    if counted
        unit = progress_unit(progress.stage)
        push!(parts, string(progress_count_text(progress.done), " of ", progress_count_text(progress.total),
                            isempty(unit) ? "" : string(" ", unit)))
    elseif !isempty(progress.name)
        push!(parts, progress.name)
    end
    push!(parts, progress_time_text(now - progress.started; clock = true))
    last = get(progress.last, progress.stage, nothing)
    return string(join(parts, ", "), last === nothing ? "" : string(" (the last time: ", progress_time_text(last), ")"),
                  counted && !isempty(progress.name) ? string(": ", progress.name) : "")
end

progress_line(progress::BuildProgress, now::Float64) =
    string("  ", rpad(progress_title(progress.stage), PROGRESS_TITLE_WIDTH), progress_detail(progress, now))

# The line of a stage that ended after `seconds`.
progress_end_line(stage::String, seconds::Float64) =
    string("  ", rpad(progress_title(stage), PROGRESS_TITLE_WIDTH), lpad(progress_time_text(seconds), 11))

# ── the output ──────────────────────────────────────────────────────────────

# Write `text` into the details file of the build, when it has one.
function progress_details!(progress::BuildProgress, text::AbstractString)
    details = progress.details
    details === nothing && return nothing
    println(details, text)
    flush(details)
    return nothing
end

# Put `line` in the place of the line that moves. With `stays`, the line stays
# on the terminal, and the next one goes below it: such a line also goes to the
# details file.
function progress_put!(progress::BuildProgress, line::String, stays::Bool)
    stays && progress_details!(progress, line)
    io = progress.io
    if progress.terminal
        width = max(20, displaysize(io)[2] - 1)
        print(io, '\r', stays ? line : first(line, width), "\e[K", stays ? "\n" : "")
        progress.shown = stays ? "" : line
    else
        println(io, line)
    end
    flush(io)
    return nothing
end

# Draw the line of the stage that runs, when it is due: on a terminal when its
# text changed, and on another output after `PROGRESS_FIRST_LINE` seconds and
# then each `PROGRESS_PLAIN_PERIOD` seconds.
function progress_draw!(progress::BuildProgress, now::Float64)
    isempty(progress.stage) && return nothing
    line = progress_line(progress, now)
    if progress.terminal
        line == progress.shown || progress_put!(progress, line, false)
    elseif now - progress.printed >= (progress.announced ? PROGRESS_PLAIN_PERIOD : PROGRESS_FIRST_LINE)
        progress.announced, progress.printed = true, now
        progress_put!(progress, line, false)
    end
    return nothing
end

# End the stage that runs at the time `now`, with a line that holds its time.
function progress_end_stage!(progress::BuildProgress, now::Float64)
    isempty(progress.stage) && return nothing
    seconds = now - progress.started
    if seconds >= PROGRESS_SHORT || progress.announced
        progress_put!(progress, progress_end_line(progress.stage, seconds), true)
    elseif progress.terminal && !isempty(progress.shown)
        print(progress.io, "\r\e[K")
        progress.shown = ""
    end
    progress.stage = ""
    return nothing
end

"""
    progress_stage!(progress, stage, now = time())

Start the stage `stage` of the build: the stage that runs ends
(`progress_end_stage!`). The empty string starts no stage. The stage that runs
stays when it is `stage`.
"""
function progress_stage!(progress::BuildProgress, stage::String, now::Float64 = time())
    @lock progress.lock begin
        stage == progress.stage && return nothing
        progress_end_stage!(progress, now)
        progress.stage, progress.started, progress.printed, progress.announced = stage, now, now, false
        progress.done = progress.total = 0
        progress.name = ""
        progress.terminal && progress_draw!(progress, now)
    end
    return nothing
end
progress_stage!(::Nothing, stage::String, now::Float64 = time()) = nothing

"""
    progress_message!(progress, text)

Print the line `text` of the build: on a terminal it goes above the line that
moves.
"""
function progress_message!(progress::BuildProgress, text::AbstractString, now::Float64 = time())
    @lock progress.lock begin
        progress_put!(progress, String(text), true)
        progress.terminal && progress_draw!(progress, now)
    end
    return nothing
end

# Take the report `report` of a child process: its stage starts when it does
# not run yet.
function progress_take!(progress::BuildProgress, report, now::Float64 = time())
    @lock progress.lock begin
        progress_stage!(progress, report.stage, now)
        progress.done, progress.total, progress.name = report.done, report.total, report.name
    end
    return nothing
end

# ── the log of the child process ────────────────────────────────────────────

# Take each report of the lines that the child process wrote into its log
# since the last read.
function progress_read_log!(progress::BuildProgress, now::Float64 = time())
    @lock progress.lock begin
        (isempty(progress.log) || !isfile(progress.log)) && return nothing
        data = open(progress.log, "r") do io
            seek(io, progress.offset)
            read(io)
        end
        isempty(data) && return nothing
        progress.offset += length(data)
        lines = split(string(progress.partial, String(data)), '\n')
        progress.partial = String(pop!(lines))
        for line in lines
            report = progress_parse(line)
            report === nothing || progress_take!(progress, report, now)
        end
    end
    return nothing
end

"""
    progress_watch(run, progress, log)

Call `run()`, which runs a child process of the build with its output in the
file `log`, and take the reports of that file while it runs. The details file
names the log.
"""
function progress_watch(run, progress::BuildProgress, log::String)
    @lock progress.lock (progress.log, progress.offset, progress.partial) = (log, 0, "")
    try
        return run()
    finally
        progress_read_log!(progress)
        @lock progress.lock begin
            progress.log = ""
            progress_details!(progress, string("    the log of the process: ", log))
        end
    end
end
progress_watch(run, ::Nothing, log::String) = run()

# The work of the timer: the new reports of the child, and the line. A fault of
# the output stops no build.
function progress_tick!(progress::BuildProgress, now::Float64 = time())
    try
        @lock progress.lock begin
            progress_read_log!(progress, now)
            progress_draw!(progress, now)
        end
    catch
    end
    return nothing
end

function progress_start!(progress::BuildProgress)
    progress.timer = Timer(_ -> progress_tick!(progress), PROGRESS_PERIOD; interval = PROGRESS_PERIOD)
    return progress
end

# End the work of `progress`, and close its details file. A stage that runs
# still, after an error of the build, leaves its last line on the terminal.
function progress_close!(progress::BuildProgress)
    timer = progress.timer
    timer === nothing || close(timer)
    @lock progress.lock begin
        progress.timer = nothing
        if !isempty(progress.stage)
            progress.terminal && !isempty(progress.shown) && progress_put!(progress, progress.shown, true)
            progress.stage = ""
        end
        details = progress.details
        progress.details = nothing
        details === nothing || close(details)
    end
    return nothing
end

# ── the record of the builds ────────────────────────────────────────────────

# The time of the last build of the way `way` in the record of the builds of
# the build state `state`, by the name of each step, with the whole build as
# `seconds`. No such build gives no time.
function progress_last_times(state::String, way::String)
    found = Dict{String, Float64}()
    file = _reactive_record(state)
    isfile(file) || return found
    for line in eachline(file)
        fields = split(line, '\t')
        length(fields) >= 2 && fields[2] == way || continue
        empty!(found)
        for field in view(fields, 3:length(fields))
            pair = split(field, '='; limit = 2)
            length(pair) == 2 || continue
            seconds = tryparse(Float64, pair[2])
            seconds === nothing || (found[String(pair[1])] = seconds)
        end
    end
    return found
end
