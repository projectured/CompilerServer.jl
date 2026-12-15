# The test of the tree of holders (`src/holder.jl`) on the two small packages of
# `packages/HolderTree`. A root process loads them from their package files. Each step
# changes the sources, a compiler child writes a file of changes, and a holder loads it on top of
# the files before it. After each step the program of the holder is compared with that of a fresh
# process: the results of each caller, and the digest of the two packages.
#
# The test needs a Julia whose process can fork (`CompilerServer.find_fork_functions!`). Run it
# alone with `julia --project=<this package> test/holder.jl`.

using CompilerServer
using Test

const HOLDER_PACKAGES = ["HolderApp", "HolderLow"]

# The folders and the processes of one test.
struct TestTree
    work::String      # the folder of the test
    folder::String    # the sources of the root: the two packages and their environment
    root::Base.Process
end

# The command of Julia for a process of the test: it finds the packages in the environment of `folder`.
function make_julia_command(folder::String, flags::Vector{String}, code::String)
    environment = copy(ENV)
    environment["JULIA_LOAD_PATH"] = join(["@", dirname(@__DIR__), "@stdlib"], ':')
    environment["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, ':')
    return setenv(`$(first(Base.julia_cmd())) --startup-file=no $flags --project=$(joinpath(folder, "environment")) -e $code`, environment)
end

find_socket(tree::TestTree, name::String) = joinpath(tree.work, name * ".socket")

# Send a request to the holder `name` and answer the words of its last line.
function ask(tree::TestTree, name::String, words::String...)
    answers = CompilerServer.request(find_socket(tree, name), words...; lines = first(words) in ("run", "compile") ? 2 : 1)
    return isempty(answers) ? Dict("status" => "no answer") : last(answers)
end

function start_tree(work::String)
    folder = joinpath(work, "app")
    cp(joinpath(@__DIR__, "packages", "HolderTree"), folder)
    run(`chmod -R u+w $folder`)
    socket = joinpath(work, "root.socket")
    code = """
        using HolderApp, HolderLow, CompilerServer
        CompilerServer.serve_root($(repr(socket)), $(repr(folder)), $(repr(joinpath(work, "root")));
                                  calls = $(repr(joinpath(work, "calls"))), options = CompilerServer.ChildOptions(4, 2, -1))
        """
    mkpath(joinpath(work, "calls"))
    # The calls of one list: those of the report.
    write(joinpath(work, "calls", "report.jl"),
          "precompile(Tuple{typeof(HolderApp.report), String})\nprecompile(Tuple{typeof(HolderApp.scale_most), Int64})\n")
    log = joinpath(work, "root.log")
    root = run(pipeline(make_julia_command(folder, ["--threads=1", "--gcthreads=1,0"], code); stdout = log, stderr = log); wait = false)
    tree = TestTree(work, folder, root)
    while !ispath(socket)
        process_running(root) || error("the root ended: ", read(log, String))
        sleep(0.1)
    end
    return tree
end

# What a program gives: the lines of the report and of the digest.
read_program(report::String, digest::String) = (readlines(report), readlines(digest))

# The program of a fresh process on the sources in `folder`, which loads the packages from their package files.
function read_fresh(tree::TestTree, name::String)
    report, digest = joinpath(tree.work, name * ".report"), joinpath(tree.work, name * ".digest")
    code = """
        using HolderApp, HolderLow, CompilerServer
        HolderApp.report($(repr(report)))
        CompilerServer.write_digest($(repr(digest)), $(join(repr.(HOLDER_PACKAGES), ", ")))
        """
    run(make_julia_command(tree.folder, ["--threads=1"], code))
    return read_program(report, digest)
end

# The program of the holder `holder`, read by two forks of it.
function read_holder(tree::TestTree, holder::String, name::String; sandbox::Int = 0)
    report, digest = joinpath(tree.work, name * ".report"), joinpath(tree.work, name * ".digest")
    for (function_name, arguments) in (("HolderApp.report", [report]), ("CompilerServer.write_digest", [digest; HOLDER_PACKAGES]))
        log = joinpath(tree.work, string(name, '.', function_name, ".log"))
        answer = ask(tree, holder, "run", log, string(sandbox), function_name, arguments...)
        get(answer, "exit", "") == "0" || error("the fork of ", function_name, " failed: ", answer, "\n", isfile(log) ? read(log, String) : "")
    end
    return read_program(report, digest)
end

# Change the text `old` of the source `file` to `new`.
function edit_source(folder::String, file::String, (old, new)::Pair{String, String})
    path = joinpath(folder, file)
    text = read(path, String)
    count(old, text) == 1 || error("the text is not one time in ", file, ": ", old)
    write(path, replace(text, old => new))
    return nothing
end

const LOW = "HolderLow/src/HolderLow.jl"
const SHAPES = "HolderLow/src/shapes.jl"
const CALLERS = "HolderApp/src/callers.jl"

# Each step: its name, its edit of the sources of a folder, and the status that the child must answer.
const HOLDER_STEPS = [
    ("the body of a function", "written", folder -> edit_source(folder, LOW, "x * 2" => "x * 3")),
    ("the body of a function that a macro call fills", "written", folder -> edit_source(folder, LOW, "@twice x" => "@twice (x + 1)")),
    ("a comment", "written", folder -> edit_source(folder, LOW, "export scale" => "# The names of the package.\nexport scale")),
    ("a constant that kept code read", "written", folder -> edit_source(folder, LOW, "const LIMIT = 5" => "const LIMIT = 7")),
    ("a new method", "written", folder -> edit_source(folder, LOW, "@noinline kind_of(x::Integer)" =>
                                                       "@noinline kind_of(x::Float64) = \"float\"\n@noinline kind_of(x::Integer)")),
    ("a deleted method", "written", folder -> edit_source(folder, LOW, "@noinline kind_of(x::Integer) = \"integer\"\n" => "")),
    ("a new field of a type", "written", folder -> begin
        edit_source(folder, SHAPES, "    y::Int\n" => "    y::Int\n    z::Int\n")
        edit_source(folder, SHAPES, "Point(x, 2x)" => "Point(x, 2x, 3x)")
        edit_source(folder, SHAPES, "p.x + p.y" => "p.x + p.y + p.z")
    end),
    ("a new export", "written", folder -> edit_source(folder, LOW, "shown, Point" => "shown, hidden, Point")),
    ("a new file", "written", folder -> begin
        write(joinpath(folder, "HolderLow/src/more.jl"), "@noinline shown(x::Int) = x + 1000\n")
        edit_source(folder, LOW, "@noinline shown(x::Int) = x + 100\n" => "include(\"more.jl\")\n")
    end),
    ("the methods of a loop", "written", folder -> edit_source(folder, LOW, "x + \$value" => "x - \$value")),
    ("a new function and its caller", "written", folder -> begin
        edit_source(folder, LOW, "@noinline hidden" => "@noinline added(x::Int) = x + 5\n@noinline hidden")
        edit_source(folder, CALLERS, "doubled(x) + 1" => "doubled(x) + HolderLow.added(x)")
    end),
    ("no change", "nothing", folder -> nothing),
    ("the body of the first step again", "written", folder -> edit_source(folder, LOW, "x * 3" => "x * 2"))]

# Apply each step in the folder of the tree, each on top of the one before it, and compare.
function test_steps(tree::TestTree)
    ask(tree, "root", "holder", find_socket(tree, "edits"), "edits")
    only = get(ENV, "HOLDER_TEST_STEPS", "")   # the numbers of the steps of a run that looks for a fault, as "4,7"
    for (index, (name, expected, edit!)) in enumerate(HOLDER_STEPS)
        isempty(only) || string(index) in split(only, ',') || continue
        @testset "$name" begin
            edit!(tree.folder)
            out = joinpath(tree.work, "step-$index")
            answer = ask(tree, "edits", "compile", out, "0")
            println("  ", name, ": ", join((string(key, "=", answer[key]) for key in sort!(collect(keys(answer)))), ' '))
            status = get(answer, "compile", "no answer")
            @test status == expected
            if status == "written"
                loaded = ask(tree, "edits", "load", out)
                println("    ", join((string(key, "=", loaded[key]) for key in sort!(collect(keys(loaded)))), ' '))
                @test loaded["status"] == "ok"
            end
            fresh = read_fresh(tree, "fresh-$index")
            holder = read_holder(tree, "edits", "holder-$index")
            @test holder[1] == fresh[1]
            @test setdiff(holder[2], fresh[2]) == String[]
            @test setdiff(fresh[2], holder[2]) == String[]
        end
    end
    ask(tree, "edits", "stop")
    return nothing
end

@testset "the tree of holders" begin
    # A run that looks for a fault names a folder of its own, which stays.
    work = get(() -> mktempdir(), ENV, "HOLDER_TEST_WORK")
    tree = start_tree(mkpath(work))
    try
        test_steps(tree)
    finally
        ask(tree, "root", "stop")
        wait(tree.root)
    end
end
