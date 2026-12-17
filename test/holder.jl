# The test of the tree of holders (`src/holder.jl`) on the two small packages of
# `packages/HolderTree`. A root process loads them from their package files. After each edit of the
# sources a compiler child writes a file of changes, and a holder loads it on top of the files
# before it. Then the program of the holder is compared with that of a new process on the same
# sources: the results of each caller, and the digest of the two packages. And the record of each valid
# code instance of the holder must name valid code (`CompilerServer.list_stale_entries`). Some roots
# record the results of their top-level expressions, so the apply evaluates only some of them.
#
# The parts of the test: each edit alone, each ordered pair of edits, and chains of random steps. A
# step of a chain makes an edit, or it takes out one that an earlier step made. After a chain, a new
# holder of the root takes all its edits in one file: a tree replaces a holder that is too large in
# this way. A run of all pairs and of 100 chains takes about a quarter of an hour, so the test runs a
# few of them by default. The environment sets more:
#
# - HOLDER_TEST_PAIRS: the count of the first edits whose pairs run, or "all";
# - HOLDER_TEST_CHAINS: the count of the chains;
# - HOLDER_TEST_SEED: the start value of the random order;
# - HOLDER_TEST_TREES: the count of the trees that work at the same time;
# - HOLDER_TEST_ONLY: the steps of one chain, as "4,7,-4", for a run that looks for a fault: the last
#   step takes the edit 4 out; or "worktrees" for the test of two worktrees, "calls" for the test of the
#   calls that a fork compiled, or "tree" for the test of `tree.jl`, and then HOLDER_TEST_TREE names one part of it;
# - HOLDER_TEST_WORK: the folder of the test, which then stays.
#
# The test needs a Julia whose process can fork (`CompilerServer.find_fork_functions!`). Run it
# alone with `julia --project=<this package> test/holder.jl`.

module TestHolder

using CompilerServer
using Random
using Sockets
using Test

const HOLDER_PACKAGES = ["HolderApp", "HolderLow"]
const CHAIN_LENGTH = 8

# ── the edits ───────────────────────────────────────────────────────────────

const LOW = "HolderLow/src/HolderLow.jl"
const SHAPES = "HolderLow/src/shapes.jl"
const LOOP = "HolderApp/src/loop.jl"
const MORE = "HolderLow/src/more.jl"
const CALLERS = "HolderApp/src/callers.jl"
const PLACES = "HolderLow/src/places.jl"
const TABLES = "HolderLow/src/tables.jl"
const APP = "HolderApp/src/HolderApp.jl"

# One edit: its name, whether the apply carries it out, the texts that it replaces as
# `(file, old, new)`, and the files that it adds. No two edits replace the same text, so each set of
# edits gives one program.
struct Edit
    name::String
    is_taken::Bool
    texts::Vector{NTuple{3, String}}
    files::Dict{String, String}
end
Edit(name::String, texts::NTuple{3, String}...; is_taken::Bool = true, files::Dict{String, String} = Dict{String, String}()) =
    Edit(name, is_taken, collect(NTuple{3, String}, texts), files)

const EDITS = [
    Edit("the body of a function", (LOW, "x * 2", "x * 3")),
    Edit("the body of a function that a macro call fills", (LOW, "@twice x", "@twice (x + 1)")),
    Edit("a comment", (LOW, "include(\"shapes.jl\")", "# The types of the package.\ninclude(\"shapes.jl\")")),
    Edit("a constant", (LOW, "const LIMIT = 5", "const LIMIT = 7")),
    Edit("a new method", (LOW, "@noinline kind_of(x) =", "@noinline kind_of(x::Float64) = \"float\"\n@noinline kind_of(x) =")),
    Edit("a deleted method", (LOW, "@noinline kind_of(x::Integer) = \"integer\"\n", "")),
    Edit("a new field of a type", (SHAPES, "    y::Int\n", "    y::Int\n    z::Int\n"), (SHAPES, "Point(x, 2x)", "Point(x, 2x, 3x)"),
         (SHAPES, "p.x + p.y", "p.x + p.y + p.z")),
    Edit("a new export", (LOW, "shown, Point", "shown, hidden, Point")),
    Edit("a method that moves to a new file", (LOW, "@noinline shown(x::Int) = x + 100\n", "include(\"more.jl\")\n");
         files = Dict(MORE => "@noinline shown(x::Int) = x + 1000\n")),
    Edit("the methods of a loop", (LOOP, "x + \$value", "x - \$value"); is_taken = false),
    Edit("a new function and its caller", (LOW, "@noinline hidden", "@noinline added(x::Int) = x + 5\n@noinline hidden"),
         (CALLERS, "doubled(x) + 1", "doubled(x) + HolderLow.added(x)")),
    Edit("the type of a typed global", (LOW, "global level::Int = 3", "global level::Float64 = 3.5"); is_taken = false),
    Edit("the type of a result", (LOW, "min(x, LIMIT)", "min(x, LIMIT) / 2")),
    Edit("the body of a caller", (CALLERS, "make_point(x)", "make_point(x + 1)")),
    Edit("a new recursion", (LOW, "x > 0 ? 1 : 2", "x > 0 ? 1 : settle_again(x)")),
    Edit("a new generated function, and the body of a function that its generator reaches", (LOW, "x + 200", "x + 300"),
         (CALLERS, "hide_more(1))", "hide_more(1) + hide_most(1))"),
         (CALLERS, "@noinline loop_more(x::Int)", "@generated hide_most(x::Int) = :(x + \$(hide_more(1)))\n@noinline loop_more(x::Int)")),
    Edit("a constructor of a type that moves", (SHAPES, "# An edit of one constructor", "# The limits of a range.\n#\n# An edit of one constructor"),
         (SHAPES, "low + 1", "low + 2")),
    Edit("a deleted constructor", (SHAPES, "    Span(low::Int, high::Int) = new(low, high)\n", "")),
    Edit("a constant that uses a later method", (PLACES, "place_kind(\"kind\")", "place_kind(1)"); is_taken = false),
    Edit("a macro call that uses a later method", (PLACES, "@label \"label\"", "@label 1"); is_taken = false),
    Edit("a constant that reads a later constant", (PLACES, "length(\"read\")", "read_late()"); is_taken = false),
    Edit("a constant that uses a later method and has the same value", (PLACES, "length(place_kind(\"count\"))", "min(length(place_kind(1)), 3)")),
    Edit("a constant that uses no later thing", (CALLERS, "const SCALED = scale(4)", "const SCALED = scale(5)")),
    Edit("a new type and a new constant", (TABLES, "const TABLE_SIZE = length(TABLE)\n",
                                           "const TABLE_SIZE = length(TABLE)\nstruct Mark\n    size::Int\nend\nconst MARK = Mark(sum_table())\n")),
    Edit("a constant that writes another value into a table", (TABLES, "register!(\"first\", 1)", "register!(\"first\", 10)"); is_taken = false),
    Edit("a constant that writes the same value into a table", (TABLES, "register!(\"second\", 2)", "register!(\"second\", 1 + 1)")),
    Edit("the value of a global that a constant reads", (TABLES, "table_level::Int = 4", "table_level::Int = 5"); is_taken = false),
    Edit("a new function in the module of a loop", (APP, "include(\"loop.jl\")", "before_loop(x::Int) = x\ninclude(\"loop.jl\")")),
    Edit("the docstring of a module", (LOW, "The low package of the test of the holder.", "The low package of the test of the holder.\nIt has a constant.")),
    Edit("the first docstring of a module", (APP, "module HolderApp\n", "\"The program of the test of the holder.\"\nmodule HolderApp\n")),
    Edit("a deleted method before a constant that called it, and the body of a later method", (PLACES, "moved_kind(x::Integer) = \"integer\"\n", ""),
         (PLACES, "moved_kind(x::String) = \"text\"", "moved_kind(x::String) = \"a text\"")),
    Edit("the type that an alias names", (PLACES, "const KindShape = Point", "const KindShape = Span")),
    Edit("a method that moves past the constant that calls it", (PLACES, "late_kind(x::Integer) = \"integer\"\nconst LATE_KIND = late_kind(1)\n",
                                                                 "const LATE_KIND = late_kind(1)\nlate_kind(x::Integer) = \"integer\"\n"); is_taken = false),
    Edit("a method that changes and moves past the constant that calls it",
         (PLACES, "passed_kind(x::Integer) = \"integer\"\nconst PASSED_KIND = passed_kind(1)\n",
                  "const PASSED_KIND = passed_kind(1)\npassed_kind(x::Integer) = \"an integer\"\n"); is_taken = false)]

# The sources of the two packages with the edits `on`, the numbers of `EDITS`: each file and its text.
function render_sources(base::Dict{String, String}, on::Vector{Int})
    texts = copy(base)
    for index in sort(on)
        edit = EDITS[index]
        for (file, old, new) in edit.texts
            count(old, texts[file]) == 1 || error("the text is not one time in ", file, ": ", old)
            texts[file] = replace(texts[file], old => new)
        end
        merge!(texts, edit.files)
    end
    return texts
end

# ── the tree ────────────────────────────────────────────────────────────────

# The folders and the processes of one tree. `fresh` holds the program of a new process for each set of edits.
struct TestTree
    work::String      # the folder of the tree
    folder::String    # the sources of the root: the two packages and their environment
    base::Dict{String, String}   # each source file and its text with no edit
    root::Base.Process
    is_recording::Bool           # the holders make the records of the top-level expressions
    fresh::Dict{Vector{Int}, Any}
    count::Ref{Int}   # the count of the holders and of the programs, for their names
    writes::ReentrantLock        # held by a task that writes the sources in `folder` and reads them in a new process
end

# The command of Julia for a process of the test: it finds the packages in the environment of `folder`,
# and it writes their package files into a depot beside `folder`. With one depot for all trees, a
# root can wait for the lock of another one, and a process that watched a lock can not start a fork.
function make_julia_command(folder::String, flags::Vector{String}, code::String)
    environment = copy(ENV)
    environment["JULIA_LOAD_PATH"] = join(["@", dirname(@__DIR__), "@stdlib"], ':')
    environment["JULIA_DEPOT_PATH"] = join([joinpath(dirname(folder), "depot"); DEPOT_PATH], ':')
    return setenv(`$(first(Base.julia_cmd())) --startup-file=no $flags --project=$(joinpath(folder, "environment")) -e $code`, environment)
end

find_socket(tree::TestTree, name::String) = joinpath(tree.work, name * ".socket")

# Send a request to the holder `name` and answer the words of its last line. The other trees work while
# this one waits, so this uses a socket of the event loop and not `CompilerServer.request`.
function ask(tree::TestTree, name::String, words::String...)
    connection = connect(find_socket(tree, name))
    line = ""
    try
        println(connection, join(words, '\t'))
        for _ in 1:(first(words) in ("run", "trace", "compile", "record") ? 2 : 1)
            line = readline(connection)
        end
    finally
        close(connection)
    end
    isempty(line) && return Dict("status" => "no answer")
    return Dict{String, String}(String(first(word)) => String(last(word)) for word in split.(split(line, '\t'), '='; limit = 2))
end

# Start the tree `number` in the folder `work`. Two trees of three record the results of their top-level
# expressions, at the root and after each load. One of these two compares each expression that the record spares
# and takes the long way of the check of the load order too (`RC_RECORD_CHECK`).
# A compiler child compiles at most `call_limit` calls, or all with 0. With the limit 1, the second call of the list has no
# code in some programs of a chain.
function start_tree(work::String, number::Int; call_limit::Int = 0)
    folder = joinpath(work, "app")
    cp(joinpath(@__DIR__, "packages", "HolderTree"), folder)
    run(`chmod -R u+w $folder`)
    base = Dict{String, String}()
    for file in (LOW, SHAPES, LOOP, CALLERS, PLACES, TABLES, APP)
        base[file] = read(joinpath(folder, file), String)
    end
    socket = joinpath(work, "root.socket")
    code = """
        using HolderApp, HolderLow, CompilerServer
        CompilerServer.RC_RECORD_CHECK[] = CompilerServer.RC_STORED_CHECK[] = $(number % 3 == 1)
        CompilerServer.serve_root($(repr(socket)), $(repr(folder)), $(repr(joinpath(work, "root")));
                                  calls = $(repr(joinpath(work, "calls"))), options = CompilerServer.ChildOptions(4, 2, -1, $call_limit),
                                  is_recording = $(number % 3 != 0))
        """
    mkpath(joinpath(work, "calls"))
    # The calls of one list: those of the report.
    write(joinpath(work, "calls", "report.jl"),
          "precompile(Tuple{typeof(HolderApp.report), String})\nprecompile(Tuple{typeof(HolderApp.scale_most), Int64})\n")
    log = joinpath(work, "root.log")
    root = run(pipeline(make_julia_command(folder, ["--threads=1", "--gcthreads=1,0"], code); stdout = log, stderr = log); wait = false)
    tree = TestTree(work, folder, base, root, number % 3 != 0, Dict{Vector{Int}, Any}(), Ref(0), ReentrantLock())
    while !ispath(socket)
        process_running(root) || error("the root ended: ", read(log, String))
        sleep(0.1)
    end
    if tree.is_recording
        answer = ask(tree, "root", "record", joinpath(work, "record"))
        get(answer, "record", "") == "taken" && get(answer, "open", "") == "0" || error("the root has no record: ", show_words(answer))
    end
    return tree
end

# A name that no other holder and no other program of the tree has.
make_name(tree::TestTree, word::String) = string(word, '-', tree.count[] += 1)

# Start a holder with the program of the holder `parent`, and answer its name.
function start_holder(tree::TestTree, parent::String)
    name = make_name(tree, "holder")
    ask(tree, parent, "holder", find_socket(tree, name), name)
    return name
end

# The folder with the files of changes of the holder `name`. The holder reads the snapshot of its sources in
# the newest one, so the folder stays until the holder stops.
find_changes_folder(tree::TestTree, name::String) = joinpath(tree.work, name * "-changes")

function stop_holder(tree::TestTree, name::String)
    ask(tree, name, "stop")
    haskey(ENV, "HOLDER_TEST_WORK") || rm(find_changes_folder(tree, name); recursive = true, force = true)
    return nothing
end

# Write the sources with the edits `on` into the folder of the tree: only the files whose text changes.
function write_sources(tree::TestTree, on::Vector{Int})
    texts = render_sources(tree.base, on)
    for (file, text) in texts
        path = joinpath(tree.folder, file)
        isfile(path) && read(path, String) == text || write(path, text)
    end
    haskey(texts, MORE) || rm(joinpath(tree.folder, MORE); force = true)
    return nothing
end

# What a program gives: the lines of the report and of the digest.
read_program(report::String, digest::String) = (readlines(report), readlines(digest))

# The program of a new process on the sources with the edits `on`, which the folder of the tree has. The
# process evaluates the two packages from their sources.
function read_fresh(tree::TestTree, on::Vector{Int})
    return get!(tree.fresh, sort(on)) do
        name = make_name(tree, "fresh")
        report, digest = joinpath(tree.work, name * ".report"), joinpath(tree.work, name * ".digest")
        code = """
            using HolderApp, HolderLow, CompilerServer
            HolderApp.report($(repr(report)))
            CompilerServer.write_digest($(repr(digest)), $(join(repr.(HOLDER_PACKAGES), ", ")))
            """
        run(make_julia_command(tree.folder, ["--threads=1", "--compiled-modules=existing"], code))
        read_program(report, digest)
    end
end

# The program of the holder `holder` and the lines of its stale entries, read by forks of it. The forks enter
# the sandbox of the process with the number `sandbox`, or no sandbox when it is "0".
function read_holder(tree::TestTree, holder::String, sandbox::String = "0")
    name = joinpath(tree.work, make_name(tree, "read"))
    report, digest, stale = name * ".report", name * ".digest", name * ".stale"
    for (function_name, arguments) in (("HolderApp.report", [report]), ("CompilerServer.write_digest", [digest; HOLDER_PACKAGES]),
                                       ("CompilerServer.write_stale_entries", [stale]))
        log = string(name, '.', function_name, ".log")
        answer = ask(tree, holder, "run", log, sandbox, function_name, arguments...)
        get(answer, "exit", "") == "0" || error("the fork of ", function_name, " failed: ", answer, "\n", isfile(log) ? read(log, String) : "")
    end
    return read_program(report, digest), readlines(stale)
end

# ── the steps ───────────────────────────────────────────────────────────────

show_words(words) = join((string(key, "=", words[key]) for key in sort!(collect(keys(words)))), ' ')

# What one step gave: whether the child took it, and the words of each difference.
struct StepResult
    before::Vector{Int}      # the edits that the program had before the step
    step::Int                # the number of the edit that the step makes, minus that of the one that it takes out,
                             # or 0 for a new holder that takes all the edits in one file
    status::String
    reason::String
    faults::Vector{String}
end

# The edits of the program after the step `step` on top of the edits `before`.
make_step(before::Vector{Int}, step::Int) = step == 0 ? before : step > 0 ? [before; step] : filter(!=(-step), before)

# Make the step `step` on top of the edits `before` in the holder `holder`, and compare the program of the
# holder with that of a new process. A refused step leaves the holder as it is. The step 0 makes all the edits
# `before`, in a holder that has the program of the root.
function apply_step(tree::TestTree, holder::String, before::Vector{Int}, step::Int)
    on = make_step(before, step)
    write_sources(tree, on)
    fresh = @async read_fresh(tree, on)
    faults = String[]
    out = joinpath(mkpath(find_changes_folder(tree, holder)), make_name(tree, "step"))
    answer = ask(tree, holder, "compile", out, "0")
    status = get(answer, "compile", "no answer")
    words = [show_words(answer)]
    if status == "written"
        loaded = ask(tree, holder, "load", out)
        push!(words, show_words(loaded))
        get(loaded, "status", "") == "ok" || push!(faults, "the load failed")
        get(loaded, "keep_unexplained", "0") == "0" || push!(faults, "the record of ended code does not show why it ended")
        # The holder makes the missing records by itself. Each second step waits for them, and the next edit
        # of the other ones can come before.
        if tree.is_recording && isodd(length(on))
            recorded = ask(tree, holder, "record", joinpath(out, "waited"))
            push!(words, show_words(recorded))
            get(recorded, "record", "") == "taken" && get(recorded, "open", "") == "0" || push!(faults, "the holder has no record")
        end
    elseif !(status in ("nothing", "refused"))
        push!(faults, "the child failed")
    end
    get(answer, "keep_unexplained", "0") == "0" || push!(faults, "the record of ended code does not show why it ended, in the child")
    new = fetch(fresh)
    if status != "refused"
        program, stale = read_holder(tree, holder)
        for (line, other) in zip(program[1], new[1])
            line == other || push!(faults, string("the holder gives \"", line, "\", and a new process \"", other, "\""))
        end
        length(program[1]) == length(new[1]) || push!(faults, "another count of results")
        for line in first(setdiff(program[2], new[2]), 3)
            push!(faults, string("only the digest of the holder has: ", line))
        end
        for line in first(setdiff(new[2], program[2]), 3)
            push!(faults, string("only the digest of a new process has: ", line))
        end
        for line in first(stale, 3)
            push!(faults, string("a record names no valid code: ", line))
        end
    end
    # A check of the record names each expression that differs and that the record spared.
    log = joinpath(out, "apply.log")
    append!(faults, filter(contains(" MISS: "), isfile(log) ? readlines(log) : String[]))
    isempty(faults) || append!(faults, words)
    return StepResult(before, step, status, get(answer, "reason", ""), faults)
end

# Each step of `chain` in a new holder, each on top of the ones before it that the child took. Then the holder
# that replaces this one: it takes the edits of the last state in one file.
function run_chain(tree::TestTree, chain::Vector{Int})
    results = StepResult[]
    holder = start_holder(tree, "root")
    before = Int[]
    for step in chain
        # The child refused an earlier step of this edit, so the program has the state after this step.
        (step > 0) == (abs(step) in before) && continue
        result = apply_step(tree, holder, before, step)
        push!(results, result)
        result.status == "refused" || (before = make_step(before, step))
    end
    stop_holder(tree, holder)
    if length(before) > 1
        replacement = start_holder(tree, "root")
        push!(results, apply_step(tree, replacement, before, 0))
        stop_holder(tree, replacement)
    end
    return results
end

# The edit `first` in a new holder, and then each other edit of `seconds` in a holder of its own, which starts
# with the program of that holder.
function run_pairs(tree::TestTree, first::Int, seconds::Vector{Int})
    holder = start_holder(tree, "root")
    results = [apply_step(tree, holder, Int[], first)]
    if only(results).status != "refused"
        for second in seconds
            second == first && continue
            child = start_holder(tree, holder)
            push!(results, apply_step(tree, child, [first], second))
            stop_holder(tree, child)
        end
    end
    stop_holder(tree, holder)
    return results
end

# Run each function of `works` with a tree: `count` trees work at the same time. Answers their results.
function run_in_trees(works::Vector{Any}, count::Int, work::String)
    queue = Channel{Any}(length(works))
    foreach(function_of_tree -> put!(queue, function_of_tree), works)
    close(queue)
    results = StepResult[]
    @sync for number in 1:min(count, length(works))
        @async begin
            tree = start_tree(mkpath(joinpath(work, "tree-$number")), number; call_limit = number % 2)
            try
                for function_of_tree in queue
                    append!(results, function_of_tree(tree))
                end
            finally
                ask(tree, "root", "stop")
                wait(tree.root)
            end
        end
    end
    return results
end

# ── the worktrees ───────────────────────────────────────────────────────────

# A folder with the sources of the two packages, and a process that waits in a sandbox where the folder of
# the tree shows this one. A fork that enters the sandbox reads the sources of the worktree at the path of
# the tree.
struct Worktree
    folder::String
    sandbox::Base.Process
    number::Int          # the process number of the process that waits
end

# Make the worktree `name` with the edits `on`, or answer `nothing` when no process can make a sandbox here.
function start_worktree(tree::TestTree, name::String, on::Vector{Int})
    folder = joinpath(tree.work, name)
    cp(tree.folder, folder)
    foreach(((file, text),) -> write(joinpath(folder, file), text), render_sources(tree.base, on))
    file = joinpath(tree.work, name * ".number")
    script = "echo \$\$ > $(Base.shell_escape(file * ".part")); mv $(Base.shell_escape(file * ".part")) $(Base.shell_escape(file)); exec sleep 600"
    sandbox = run(pipeline(`bwrap --dev-bind / / --bind $folder $(tree.folder) --unshare-net --die-with-parent sh -c $script`; stderr = devnull); wait = false)
    while !isfile(file)
        process_running(sandbox) || return nothing
        sleep(0.05)
    end
    return Worktree(folder, sandbox, parse(Int, read(file, String)))
end

# The step from the program of the root to the edits `on` in the holder `holder`, with each fork in the
# sandbox of `worktree`. Answers the words of each fault.
function run_in_worktree(tree::TestTree, holder::String, worktree::Worktree, on::Vector{Int})
    sandbox = string(worktree.number)
    out = joinpath(mkpath(find_changes_folder(tree, holder)), make_name(tree, "step"))
    answer = ask(tree, holder, "compile", out, sandbox)
    get(answer, "compile", "") == "written" || return [string("no file of changes: ", show_words(answer))]
    loaded = ask(tree, holder, "load", out)
    get(loaded, "status", "") == "ok" || return [string("the load failed: ", show_words(loaded))]
    faults = String[]
    # The file of a source that a fork reads at the path of the tree, and its network devices.
    copied = joinpath(tree.work, make_name(tree, "copy"))
    answer = ask(tree, holder, "run", copied * ".log", sandbox, "HolderApp.copy_source", copied)
    get(answer, "exit", "") == "0" || return [string("the fork failed: ", show_words(answer), "\n", read(copied * ".log", String))]
    read(copied) == read(joinpath(worktree.folder, LOW)) || push!(faults, "a fork did not read the source of its worktree")
    read(copied * ".devices", String) == "lo" || push!(faults, "a fork in a sandbox with no network has a device")
    read(copied * ".closed", String) == "closed" || push!(faults, "a fork in a sandbox reads a folder that its mode closes")
    program, stale = read_holder(tree, holder, sandbox)
    isempty(stale) || push!(faults, string("a record names no valid code: ", first(stale)))
    lock(tree.writes) do
        write_sources(tree, on)
        program == read_fresh(tree, on) || push!(faults, "the program is not that of a new process")
    end
    return faults
end

# Two worktrees with different edits work at the same time, each in a holder of its own.
function test_worktrees(work::String)
    tree = start_tree(mkpath(work), 1)
    worktrees = Worktree[]
    edits = ([1, 5], [4, 14])
    try
        for (index, on) in enumerate(edits)
            worktree = start_worktree(tree, "worktree-$index", on)
            worktree === nothing && return @info "no sandbox can start here: the test of two worktrees does not run"
            push!(worktrees, worktree)
        end
        holders = [start_holder(tree, "root") for _ in edits]
        faults = asyncmap((holder, worktree, on) -> run_in_worktree(tree, holder, worktree, on), holders, worktrees, edits)
        foreach(holder -> stop_holder(tree, holder), holders)
        @test faults == [String[], String[]]
    finally
        foreach(worktree -> (kill(worktree.sandbox); wait(worktree.sandbox)), worktrees)
        ask(tree, "root", "stop")
        wait(tree.root)
    end
    return nothing
end

# The calls of one list, as the holder `holder` compiles them in a fork that runs the report.
function trace_report(tree::TestTree, holder::String, name::String)
    calls, report = joinpath(tree.work, "calls", name * ".jl"), joinpath(tree.work, make_name(tree, "traced") * ".report")
    answer = ask(tree, holder, "trace", calls, report * ".log", "0", "HolderApp.report", report)
    @test get(answer, "exit", "") == "0"
    return readlines(calls), readlines(report)
end

# Give the holder `holder` the code of the calls of `names` that have none, and answer how many files that took.
function prepare_calls(tree::TestTree, holder::String, names::String...)
    for count in 1:100
        out = joinpath(mkpath(find_changes_folder(tree, holder)), make_name(tree, "calls"))
        answer = ask(tree, holder, "compile", out, "0", names...)
        @test get(answer, "compile", "") == "written"
        @test get(ask(tree, holder, "load", out), "status", "") == "ok"
        get(answer, "calls_left", "") == "0" && return count
    end
    error("a child has calls left after 100 files")
end

# A fork writes the calls that it compiled into a list. Files of changes with no edit then give the holder the code of
# that list, and a second run compiles none of it. One child compiles at most `call_limit` calls, or all with 0. The same
# holds after an edit of a method that many of these calls use.
function test_traced_calls(work::String, call_limit::Int)
    tree = start_tree(mkpath(work), 2; call_limit)
    try
        holder = start_holder(tree, "root")
        first_calls, report = trace_report(tree, holder, "traced")
        @test !isempty(first_calls)
        answer = ask(tree, holder, "calls", joinpath(tree.work, "calls"), "traced")
        @test get(answer, "lists", "") == "1"
        @test get(answer, "calls", "") == string(length(unique(replace.(first_calls, " # recompile" => ""))))
        files = prepare_calls(tree, holder, "traced")
        @test call_limit == 0 ? files == 1 : files > 1
        again, report_again = trace_report(tree, holder, "traced-again")
        @test isempty(intersect(again, first_calls))
        @test report_again == report
        write_sources(tree, [1])
        prepare_calls(tree, holder, "traced")
        again, report_again = trace_report(tree, holder, "traced-edited")
        @test isempty(intersect(again, first_calls))
        @test report_again == first(read_fresh(tree, [1]))
        stop_holder(tree, holder)
    finally
        ask(tree, "root", "stop")
        wait(tree.root)
    end
    return nothing
end

read_count(name::String, default::Int, all::Int) = (text = get(ENV, name, string(default)); text == "all" ? all : parse(Int, text))

# Print the count of the edits of each status, and test that no edit has a fault.
function test_results(results::Vector{StepResult})
    refused = Dict{String, Int}()
    for result in results
        result.status == "refused" || continue
        name = result.step == 0 ? string("the edits ", join(result.before, ','), " in one file") : EDITS[abs(result.step)].name
        words = string(result.step < 0 ? "without " : "", name, ": ", result.reason)
        refused[words] = get(refused, words, 0) + 1
    end
    taken = count(result -> result.status != "refused", results)
    println("  ", length(results), " steps, ", taken, " taken")
    for (words, count) in sort!(collect(refused); by = last, rev = true)
        println("  refused ", count, " times: ", words)
    end
    for result in results
        isempty(result.faults) || println("  the edits ", join(result.before, ','), " and the step ", result.step, ":\n    ", join(result.faults, "\n    "))
        @test isempty(result.faults)
    end
    return nothing
end

# The steps of a random chain: each one takes an edit of `taken`, and makes it or takes it out.
function make_chain(random::AbstractRNG, taken::Vector{Int})
    on = Int[]
    chain = Int[]
    for _ in 1:CHAIN_LENGTH
        index = rand(random, taken)
        push!(chain, index in on ? -index : index)
        on = make_step(on, last(chain))
    end
    return chain
end

function test_tree_of_holders(work::String)
    trees = read_count("HOLDER_TEST_TREES", 4, Sys.CPU_THREADS)
    numbers = collect(eachindex(EDITS))
    get(ENV, "HOLDER_TEST_ONLY", "") == "worktrees" && return test_worktrees(work)
    get(ENV, "HOLDER_TEST_ONLY", "") == "tree" && return test_tree(work)
    get(ENV, "HOLDER_TEST_ONLY", "") == "calls" && return foreach(limit -> test_traced_calls(joinpath(work, string(limit)), limit), (0, 5))
    if haskey(ENV, "HOLDER_TEST_ONLY")
        chain = parse.(Int, split(ENV["HOLDER_TEST_ONLY"], ','))
        results = run_in_trees(Any[tree -> run_chain(tree, chain)], 1, work)
        foreach(result -> println(result.before, ' ', result.step, ' ', result.status, ' ', result.reason), results)
        return test_results(results)
    end
    @testset "each edit alone" begin
        results = run_in_trees(Any[tree -> run_chain(tree, [number]) for number in numbers], trees, joinpath(work, "alone"))
        test_results(results)
        for result in results
            @test (result.status == "refused") == !EDITS[result.step].is_taken
        end
    end
    # In the second step of the first chain, the compiler runs kept code whose machine code calls an old body.
    # The second step of the fifth chain deletes a method that the first one kept in an expression
    # that moved. One file of changes with both edits of the chain before the last one gives a function a new method
    # and takes one from it. The first step of the last chain deletes a method that the record of kept code names, and
    # the second step ends that code.
    @testset "the chains that showed a fault" begin
        chains = ([1, -1], [15, 1, -15, -1], [16, -16], [8, -8, 15], [17, 18, -17, -18], [5, 6], [7, 13])
        test_results(run_in_trees(Any[tree -> run_chain(tree, chain) for chain in chains], trees, joinpath(work, "faults")))
    end
    @testset "two worktrees" begin
        test_worktrees(joinpath(work, "worktrees"))
    end
    @testset "the calls that a fork compiled" begin
        test_traced_calls(joinpath(work, "traced"), 0)
        test_traced_calls(joinpath(work, "traced-limit"), 5)
    end
    @testset "the tree that gives each worktree a holder" begin
        can_make_sandbox() ? test_tree(joinpath(work, "tree")) : @info("no sandbox can start here: the test of the tree does not run")
    end
    taken = [number for number in numbers if EDITS[number].is_taken]
    random = Xoshiro(read_count("HOLDER_TEST_SEED", 1, 1))
    @testset "pairs of edits" begin
        firsts = shuffle(random, taken)[1:min(end, read_count("HOLDER_TEST_PAIRS", 2, length(taken)))]
        test_results(run_in_trees(Any[tree -> run_pairs(tree, first, taken) for first in firsts], trees, joinpath(work, "pairs")))
    end
    @testset "chains of edits" begin
        chains = [make_chain(random, taken) for _ in 1:read_count("HOLDER_TEST_CHAINS", 4, 100)]
        results = run_in_trees(Any[tree -> run_chain(tree, chain) for chain in chains], trees, joinpath(work, "chains"))
        test_results(results)
        # The chains test too little when the child refuses too many edits.
        steps = filter(result -> result.step != 0, results)
        @test 4 * count(result -> result.status != "refused", steps) >= 3 * length(steps)
        # Each edit of a replaced holder is one that a file took, and so a file takes them all.
        @test all(result -> result.status == "written", filter(result -> result.step == 0, results))
    end
    return nothing
end

# Whether a process can make a sandbox here.
can_make_sandbox() = Sys.which("bwrap") !== nothing && success(pipeline(`bwrap --dev-bind / / --unshare-net true`; stderr = devnull))

include("tree.jl")

if CompilerServer.find_fork_functions!() && CompilerServer.has_read_traces()
    @testset "the tree of holders" begin
        # A run that looks for a fault names a folder of its own, which stays.
        test_tree_of_holders(get(() -> mktempdir(), ENV, "HOLDER_TEST_WORK"))
    end
else
    @info "this Julia can not run a tree of holders: the test of it does not run"
end

end
