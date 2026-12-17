# The test of the tree (`src/tree.jl`) on the packages of `packages/HolderTree`. `holder.jl` includes this file. A base is a
# folder with the sources and some edits, and a worktree is a folder with the sources of its base and some edits
# more. The test opens worktrees as a client does, and compares the results of a fork with those of a new process on the
# files of the worktree.

# The folders of one test of the tree. `base_edits` holds the edits of each base. The name of a base is a number, and a
# larger number is a newer base.
struct TreeWork
    work::String
    texts::Dict{String, String}
    base_edits::Dict{String, Vector{Int}}
    log::IOStream
end

find_app(work::TreeWork) = joinpath(work.work, "app")
find_store(work::TreeWork) = joinpath(work.work, "store")

function make_tree_work(work::String)
    source = joinpath(@__DIR__, "packages", "HolderTree")
    texts = Dict{String, String}(file => read(joinpath(source, file), String) for file in (LOW, SHAPES, LOOP, CALLERS, PLACES, TABLES, APP))
    return TreeWork(mkpath(work), texts, Dict{String, Vector{Int}}(), open(joinpath(work, "tree.log"), "a"))
end

# Write the sources with the edits `on` and the text `inputs` of the inputs into `folder`.
function write_folder(work::TreeWork, folder::String, on::Vector{Int}; inputs::String = "1")
    if !isdir(folder)
        cp(joinpath(@__DIR__, "packages", "HolderTree"), folder)
        run(`chmod -R u+w $folder`)
    end
    texts = render_sources(work.texts, on)
    foreach(((file, text),) -> write(joinpath(folder, file), text), texts)
    haskey(texts, MORE) || rm(joinpath(folder, MORE); force = true)
    write(joinpath(folder, "inputs.txt"), inputs)
    return folder
end

function make_base(work::TreeWork, base::String, on::Vector{Int}; inputs::String = "1")
    work.base_edits[base] = on
    write_folder(work, joinpath(mkpath(joinpath(work.work, "bases")), base), on; inputs)
    return base
end

make_worktree(work::TreeWork, name::String, on::Vector{Int}; inputs::String = "1") =
    write_folder(work, joinpath(mkpath(joinpath(work.work, "worktrees")), name), on; inputs)

# The options of `bwrap` for a process that sees `folder` at the place of the sources.
make_sandbox_command(work::TreeWork, folder::String) = `bwrap --dev-bind / / --bind $folder $(find_app(work)) --unshare-net --die-with-parent`

function open_test_sandbox(work::TreeWork, folder::String)
    file = tempname(work.work)
    script = "echo \$\$ > $file.part; mv $file.part $file; exec sleep 3600"
    process = run(pipeline(`$(make_sandbox_command(work, folder)) sh -c $script`; stderr = devnull); wait = false)
    while !isfile(file)
        process_running(process) || error("no sandbox")
        sleep(0.02)
    end
    number = parse(Int, read(file, String))
    rm(file)
    return process, number
end

function start_test_root(work::TreeWork, base::String, socket::String, store::String, calls::String, log::String)
    write_folder(work, find_app(work), work.base_edits[base])
    code = """
        using HolderApp, HolderLow, CompilerServer
        CompilerServer.serve_root($(repr(socket)), $(repr(find_app(work))), $(repr(store)); calls = $(repr(calls)),
                                  options = CompilerServer.ChildOptions(4, 2, -1, 5))
        """
    return run(pipeline(make_julia_command(find_app(work), ["--threads=1", "--gcthreads=1,0"], code); stdout = log, stderr = log); wait = false)
end

# Start the tree in a task of this process.
function start_test_tree(work::TreeWork; holder_kb::Int = 2^20, memory_kb::Int = 2^24, new_calls::Int = 1000, take_memory = () -> true,
                         give_memory = () -> nothing)
    host = CompilerServer.TreeHost(; start_root = (words...) -> start_test_root(work, words...), open_sandbox = folder -> open_test_sandbox(work, folder),
                                   open_base = base -> joinpath(work.work, "bases", base), close_base = _ -> nothing,
                                   is_newer = (base, other) -> parse(Int, base) > parse(Int, other),
                                   read_inputs = folder -> read(joinpath(folder, "inputs.txt"), String), take_memory, give_memory, log = work.log)
    socket = joinpath(find_store(work), "tree.socket")
    rm(socket; force = true)
    tree = errormonitor(@async CompilerServer.serve_tree(host, find_store(work); version = "1", limits = CompilerServer.TreeLimits(holder_kb, memory_kb, new_calls, 300)))
    while !ispath(socket)
        sleep(0.05)
    end
    return tree
end

read_words(line::String) = Dict{String, String}(String(first(word)) => String(last(word)) for word in split.(split(line, '\t'), '='; limit = 2))

# The answer of the tree to `state`: the words of each holder by its key, and the words of the tree.
function read_state(work::TreeWork)
    connection = connect(joinpath(find_store(work), "tree.socket"))
    println(connection, "state")
    lines = [read_words(line) for line in eachline(connection)]
    return Dict(basename(line["key"]) => line for line in lines[1:(end - 1)]), last(lines)
end

function stop_test_tree(work::TreeWork, tree::Task)
    connection = connect(joinpath(find_store(work), "tree.socket"))
    println(connection, "stop")
    readline(connection)
    wait(tree)
end

# The file of a client: what its forks take (`CompilerServer.take_client!`).
function write_client(work::TreeWork; input::String = "", variable::String = "", group::String = String(readchomp(`sed -n s,^0::,,p /proc/self/cgroup`)))
    file = tempname(work.work)
    cpus = match(r"Cpus_allowed_list:\s+(\S+)", read("/proc/self/status", String))[1]
    write(file, string("group\t/sys/fs/cgroup", group, "\ncpus\t", first(split(cpus, r"[-,]")), "\nheap\t", 2^30, "\n",
                       isempty(input) ? "" : "input\t$input\n", "env\tHOLDER_TEST_VARIABLE\t", escape_string(variable), "\n"))
    return file
end

# Open the worktree `folder` as a client does, run `work_in` with the words of the answer, and leave.
function open_in_tree(work_in, work::TreeWork, folder::String, base::String; client::String = write_client(work))
    connection = connect(joinpath(find_store(work), "tree.socket"))
    try
        println(connection, "open\t", folder, '\t', base, '\t', client)
        return work_in(read_words(readline(connection)), connection)
    finally
        close(connection)
    end
end

# Run the function `name` in a fork of the holder that the words `opened` name. With `calls`, write the calls that the fork
# compiled. `client` is the file of the client.
function run_in_tree(work::TreeWork, opened::Dict{String, String}, name::String, arguments::String...; calls::String = "",
                     client::String = write_client(work))
    log = tempname(work.work)
    connection = connect(opened["socket"])
    println(connection, join([isempty(calls) ? ["run"] : ["trace", calls]; log; string(opened["sandbox"], ':', client); name; arguments...], '\t'))
    readline(connection)
    answer = read_words(readline(connection))
    get(answer, "exit", "") == "0" || error("the fork failed: ", answer, "\n", read(log, String))
    return nothing
end

# The report of a new process that sees `folder` at the place of the sources.
function read_fresh_report(work::TreeWork, folder::String)
    report = tempname(work.work)
    command = make_julia_command(find_app(work), ["--threads=1", "--compiled-modules=existing"], "using HolderApp; HolderApp.report($(repr(report)))")
    run(setenv(`$(make_sandbox_command(work, folder)) $(command.exec)`, command.env))
    return readlines(report)
end

# Open the worktree `folder`, and test that a fork of its holder gives what a new process gives. Answer the words of the tree.
function test_worktree(work::TreeWork, folder::String, base::String)
    return open_in_tree(work, folder, base) do opened, _
        @test opened["status"] == "ok"
        opened["status"] == "ok" || return opened
        report = tempname(work.work)
        run_in_tree(work, opened, "HolderApp.report", report)
        @test readlines(report) == read_fresh_report(work, folder)
        opened
    end
end

# Wait until `is_done` holds for the state of the tree, and test that it does in a minute.
function test_later(is_done, work::TreeWork)
    for _ in 1:300
        is_done(first(read_state(work))) && return @test true
        sleep(0.2)
    end
    println("the state of the tree: ", read_state(work), "\n", read(work.log.name[7:(end - 1)], String))
    return @test false
end

# The folders of the files of changes in the store.
list_changes(work::TreeWork) = String[file for root in filter(isdir, readdir(find_store(work); join = true)) if isdir(joinpath(root, "files"))
                                      for file in readdir(joinpath(root, "files"); join = true)]

# The life of two worktrees and two bases.
function test_life_of_worktrees(work::TreeWork)
    tree = start_test_tree(work)
    make_base(work, "1", Int[])
    first_worktree, second_worktree = make_worktree(work, "first", [1]), make_worktree(work, "second", [4, 5])
    @testset "the first request starts the root" begin
        @test test_worktree(work, first_worktree, "1")["files"] == "1"
    end
    @testset "a request with no edit takes no file" begin
        @test test_worktree(work, first_worktree, "1")["files"] == "1"
    end
    @testset "two worktrees work at the same time" begin
        asyncmap(((first_worktree, [1, 14]), (second_worktree, [4]))) do (folder, on)
            write_folder(work, folder, on)
            test_worktree(work, folder, "1")
        end
    end
    @testset "a worktree moves to a new base" begin
        make_base(work, "2", [2, 6])
        write_folder(work, first_worktree, [1, 2, 6, 14])
        test_worktree(work, first_worktree, "2")
        holders = first(read_state(work))
        @test holders["2"]["parent"] == holders["1"]["holder"]
        @test holders["first"]["parent"] == holders["2"]["holder"]
        @test holders["second"]["parent"] == holders["1"]["holder"]
        test_worktree(work, second_worktree, "1")
    end
    @testset "an older base" begin
        make_base(work, "0", [13])
        older = make_worktree(work, "older", [13, 1])
        test_worktree(work, older, "0")
        test_worktree(work, first_worktree, "2")
        rm(older; recursive = true)
        test_later(holders -> !haskey(holders, "older") && !haskey(holders, "0"), work)
    end
    @testset "a worktree leaves, and then no worktree uses its base" begin
        rm(second_worktree; recursive = true)
        test_later(holders -> sort!(collect(keys(holders))) == ["2", "first"] && holders["2"]["parent"] == "root", work)
        @test test_worktree(work, first_worktree, "2")["files"] == "1"
        test_later(_ -> length(list_changes(work)) == sum(holder -> parse(Int, holder["files"]), values(first(read_state(work)))), work)
    end
    @testset "a refused edit goes to another worktree as a word" begin
        loop = make_worktree(work, "loop", [2, 6, 10])
        open_in_tree(work, loop, "2") do opened, _
            @test opened["status"] == "refused"
            @test !isempty(opened["reason"])
        end
        write_folder(work, loop, [2, 6, 11])
        test_worktree(work, loop, "2")
    end
    @testset "a source that does not parse" begin
        broken = make_worktree(work, "broken", [2, 6])
        write(joinpath(broken, LOOP), "function (\n")
        open_in_tree(work, broken, "2") do opened, _
            @test opened["status"] == "refused"
            @test occursin("loop.jl:1 does not parse", opened["reason"])
        end
        write_folder(work, broken, [2, 6, 14])
        test_worktree(work, broken, "2")
    end
    @testset "an edit that stops its trial" begin
        early = make_worktree(work, "early", [2, 6])
        # In a new process, no function `report` is there yet.
        write(joinpath(early, LOOP), string(work.texts[LOOP], "\nconst IS_EARLY = isdefined(@__MODULE__, :report) ? error(\"too late\") : true\n"))
        open_in_tree(work, early, "2") do opened, _
            @test opened["status"] == "refused"
            @test occursin("its trial stopped: too late", opened["reason"])
        end
        rm(early; recursive = true)
    end
    @testset "a holder ends with no request" begin
        pid = open_in_tree((opened, _) -> read_words(ask_line(opened["socket"], "memory"))["pid"], work, first_worktree, "2")
        run(`kill -9 $pid`)
        test_worktree(work, first_worktree, "2")
    end
    root = last(read_state(work))["root"]
    stop_test_tree(work, tree)
    @testset "the tree starts again" begin
        tree = start_test_tree(work)
        files = length(list_changes(work))
        test_worktree(work, first_worktree, "2")
        @test length(list_changes(work)) == files
        @test last(read_state(work))["root"] != root
    end
    @testset "a base with other inputs gets a new root" begin
        make_base(work, "3", [2, 6, 3]; inputs = "2")
        other = make_worktree(work, "other", [2, 6, 3, 1]; inputs = "2")
        @test open_in_tree((opened, _) -> opened["status"], work, other, "2") == "refused"
        open_in_tree(work, first_worktree, "2") do opened, _
            test_worktree(work, other, "3")
            # The holder of the old root lives as long as its client.
            report = tempname(work.work)
            run_in_tree(work, opened, "HolderApp.report", report)
            @test readlines(report) == read_fresh_report(work, first_worktree)
        end
        @test last(read_state(work))["base"] == "3"
        @test open_in_tree((opened, _) -> opened["status"], work, first_worktree, "2") == "refused"
        test_later(_ -> count(startswith('r'), filter(name -> isdir(joinpath(find_store(work), name)), readdir(find_store(work)))) == 1, work)
    end
    @testset "a base that no file carries gets a new root" begin
        make_base(work, "4", [2, 6, 3, 10]; inputs = "2")
        test_worktree(work, make_worktree(work, "later", [2, 6, 3, 10, 1]; inputs = "2"), "4")
        @test last(read_state(work))["base"] == "4"
    end
    @testset "a base whose child fails two times gets a new root" begin
        make_base(work, "5", [2, 6, 3, 10, 4]; inputs = "2")
        last_worktree = make_worktree(work, "last", [2, 6, 3, 10, 4, 1]; inputs = "2")
        fail(client = write_client(work; group = "/no-such-group")) = open_in_tree((opened, _) -> opened["status"], work, last_worktree, "5"; client)
        # The file of a client that ended is gone, and its failure does not count.
        @test [fail(tempname(work.work)) for _ in 1:2] == ["refused", "refused"]
        @test fail() == "refused"
        @test last(read_state(work))["base"] == "4"
        @test fail() == "refused"
        @test last(read_state(work))["base"] == "5"
        test_worktree(work, last_worktree, "5")
    end
    stop_test_tree(work, tree)
    return nothing
end

ask_line(socket::String, words::String...) = (connection = connect(socket); println(connection, join(words, '\t')); readline(connection))

# A fork takes the standard input, the environment, the control group and the processors of its client.
function test_places_of_clients(work::TreeWork)
    tree = start_test_tree(work)
    make_base(work, "1", Int[])
    open_in_tree(work, make_worktree(work, "first", [1]), "1") do opened, _
        input, output = tempname(work.work), tempname(work.work)
        write(input, "a line\nand another one\n")
        run_in_tree(work, opened, "HolderApp.report_place", output; client = write_client(work; input, variable = "two words\nand a line"))
        place = Dict(split(line, " = "; limit = 2) for line in readlines(output))
        @test place["input"] == repr("a line\nand another one\n")
        @test place["variable"] == repr("two words\nand a line")
        @test place["group"] == readchomp(`sed -n s,^0::,,p /proc/self/cgroup`)
        @test tryparse(Int, place["cpus"]) !== nothing
    end
    stop_test_tree(work, tree)
    return nothing
end

# A small limit for the memory of one holder and of all holders.
function test_limits_of_memory(work::TreeWork)
    tree = start_test_tree(work; holder_kb = 1, memory_kb = 1)
    make_base(work, "1", Int[])
    first_worktree, second_worktree = make_worktree(work, "first", [1]), make_worktree(work, "second", [4])
    @testset "a holder with too much memory alone gets a new one in its place" begin
        test_worktree(work, first_worktree, "1")
        write_folder(work, first_worktree, [1, 5])
        @test test_worktree(work, first_worktree, "1")["files"] == "2"
        test_later(holders -> holders["first"]["files"] == "1", work)
    end
    @testset "the holder that waited the longest ends when the memory is short" begin
        test_worktree(work, second_worktree, "1")
        test_later(holders -> holders["first"]["is_running"] == "false" && holders["second"]["is_running"] == "true", work)
        test_worktree(work, first_worktree, "1")
        test_later(holders -> holders["first"]["is_running"] == "true" && holders["second"]["is_running"] == "false", work)
    end
    stop_test_tree(work, tree)
    return nothing
end

# The calls that the forks of a client compiled get their code when the client left.
function test_calls_of_clients(work::TreeWork)
    tree = start_test_tree(work; new_calls = 2)
    make_base(work, "1", Int[])
    worktree, other = make_worktree(work, "first", [1]), make_worktree(work, "second", [4])
    # The calls that a fork compiles for the function `name`, and the holder that the fork came from.
    trace_in_tree(list::String, name::String, arguments::String...) = open_in_tree(work, worktree, "1") do opened, connection
        calls = mkpath(joinpath(work.work, list))
        run_in_tree(work, opened, name, tempname(work.work), arguments...; calls = joinpath(calls, "$name.jl"))
        println(connection, "calls\t", calls)
        @test readline(connection) == "status=ok"
        Set(readlines(joinpath(calls, "$name.jl"))), opened["holder"]
    end
    first_calls, first_holder = trace_in_tree("calls-1", "HolderApp.report")
    @test length(first_calls) > 2
    # These calls are more than `new_calls`, so the base takes them, and the worktree gets a new holder below it.
    test_later(holders -> holders["1"]["is_prepared"] == "true" && parse(Int, holders["1"]["files"]) > 1 && holders["first"]["holder"] != first_holder &&
                          holders["first"]["is_prepared"] == "true", work)
    @test isempty(intersect(first_calls, first(trace_in_tree("calls-2", "HolderApp.report"))))
    @testset "the base takes calls beside a client, and the next request of a worktree gets a new holder" begin
        open_in_tree(work, other, "1") do _, _
            count = parse(Int, first(read_state(work))["1"]["files"])
            digest_calls, holder = trace_in_tree("calls-3", "CompilerServer.write_digest", HOLDER_PACKAGES...)
            @test length(digest_calls) > 2
            test_later(holders -> holders["1"]["is_prepared"] == "true" && parse(Int, holders["1"]["files"]) > count, work)
            @test first(read_state(work))["first"]["holder"] == holder
            next_calls, next_holder = trace_in_tree("calls-4", "CompilerServer.write_digest", HOLDER_PACKAGES...)
            @test next_holder != holder
            @test isempty(intersect(digest_calls, next_calls))
        end
    end
    stop_test_tree(work, tree)
    return nothing
end

# A client does not wait for a compile that no client waits for. The compiler child of this test waits for a line of a
# pipe, so it works until the test lets it go on.
function test_clients_during_the_work(work::TreeWork)
    has_room, taken = Ref(false), Ref(0)
    tree = start_test_tree(work; take_memory = () -> (taken[] += has_room[]; has_room[]), give_memory = () -> taken[] -= 1)
    make_base(work, "1", Int[])
    worktree, other = make_worktree(work, "first", [1]), make_worktree(work, "second", [4])
    @testset "the work waits for memory, and a client does not" begin
        test_worktree(work, worktree, "1")
        sleep(1)
        @test first(read_state(work))["1"]["is_prepared"] == "false"
        has_room[] = true
        test_later(holders -> holders["1"]["is_prepared"] == "true", work)
        @test taken[] == 0
    end
    idle, pipe = joinpath(find_store(work), "idle.client"), joinpath(work.work, "pipe")
    text = read(idle, String)
    run(`mkfifo $pipe`)
    # Let a fork of the function `name` compile calls, so that the tree starts a child for them, and run `client` while this
    # child waits. Answer whether the holder took the file of the child.
    function run_during_work(client, name::String, arguments::String...)
        files = list_changes(work)
        write(idle, string(text, "input\t", pipe, "\n"))
        open_in_tree(work, worktree, "1") do opened, connection
            calls = mktempdir(work.work)
            run_in_tree(work, opened, name, tempname(work.work), arguments...; calls = joinpath(calls, "$name.jl"))
            println(connection, "calls\t", calls)
            @test readline(connection) == "status=ok"
        end
        test_later(_ -> length(list_changes(work)) > length(files), work)
        file = only(setdiff(list_changes(work), files))
        write(idle, text)
        client()
        @test first(read_state(work))["first"]["is_prepared"] == "false" && !isfile(joinpath(file, "status.tsv"))
        open(close, pipe, "w")
        test_later(holders -> holders["first"]["is_prepared"] == "true", work)
        return isdir(file)
    end
    @testset "a client of another worktree: the holder takes the file when the client left" begin
        @test run_during_work(() -> test_worktree(work, other, "1"), "HolderApp.report")
    end
    @testset "a client of the same worktree: its file comes first, so the tree makes the other one again" begin
        @test !run_during_work("CompilerServer.write_digest", HOLDER_PACKAGES...) do
            write_folder(work, worktree, [1, 5])
            test_worktree(work, worktree, "1")
        end
    end
    stop_test_tree(work, tree)
    return nothing
end

function test_tree(work::String)
    for (name, test) in (("places", test_places_of_clients), ("life", test_life_of_worktrees), ("memory", test_limits_of_memory),
                         ("calls", test_calls_of_clients), ("work", test_clients_during_the_work))
        get(ENV, "HOLDER_TEST_TREE", name) == name || continue
        tree_work = make_tree_work(mkpath(joinpath(work, name)))
        test(tree_work)
        close(tree_work.log)
    end
    return nothing
end
