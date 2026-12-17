# The tree of holders (`holder.jl`) of one machine: a process that starts the root and gives each worktree a holder
# with the program of its files. It knows folders, bases and holders, and no test. The program that starts it
# gives the rest (`TreeHost`).
#
# A base is a state of the sources that many worktrees start from, such as a commit of the main branch. It has a holder
# of its own with the code of each recorded call. The holder of a worktree is a fork of the holder of its base, and
# takes the edits of the worktree.
#
# The protocol: each request is one line of words that tabs separate, at the Unix socket `tree.socket` of the
# store. Each answer is a line of `key=value` words.
#
#     open FOLDER BASE CLIENT
#                         give the worktree FOLDER, which started from BASE, a holder with the program of its files. The
#                         answer `status=ok` gives its `socket`, and the process number `sandbox` of its sandbox for the
#                         requests to it. The answer `status=refused` says why the tree can not do it. The holder
#                         is for this client until it closes the connection: no load changes its program, and a second
#                         client of the same worktree waits. CLIENT is the file of `take_client!` for the compiler
#                         children that the client waits for, or nothing
#     calls CALLS         (on the same connection) the folder CALLS has lists of calls that the forks of this client
#                         compiled: the holder compiles them after the client left
#     state               one line for each holder, and then a line for the tree
#     stop                end the tree. Each holder starts again from its files later
#
# The store holds:
#
#     tree.socket         the socket
#     root.toml           the base, the version and the program of the root, and the folder of its holders
#     calls/NAME.jl       the recorded calls
#     rN/                 the folder of one root: its log, its copy of the sources, and the sockets
#     rN/hN.toml          a holder: its parent and the files of changes that it loaded
#     rN/files/N/         a file of changes
#     idle.client         what a compiler child takes when no client waits for it (`take_client!`)
#
# The newest base takes the code of the recorded calls beside the clients, because each client compiles alone what the base
# does not have. The other work that no client waits for runs when there is no client: the calls that the forks of a client
# compiled, a new holder in the place of one that has too much memory alone, and the end of what nobody uses. A client that
# comes does not wait for this work: a compile works beside the client, and a holder loads its file when its own client left.

using Sockets: Sockets

"""
    TreeHost(; start_root, open_sandbox, open_base, close_base, is_newer, read_inputs, take_memory, give_memory, log = stdout)

What a tree asks the program that starts it:

- `start_root(base, socket, store, calls, log)` starts the process of a root (`serve_root`) with the sources of the
  base `base`, and answers it as a `Base.Process`. `calls` is the folder of the recorded calls.
- `open_sandbox(folder)` starts a process that waits in a sandbox where the folder of the sources shows `folder`. The
  answer is the process and the process number of the one that waits inside.
- `open_base(base)` answers a folder with the sources of `base`, and `close_base(base)` ends it.
- `is_newer(base, other)` tells whether `base` came after `other`.
- `read_inputs(folder)` answers the text of the inputs that no file of changes carries, such as a manifest.
- `take_memory()` asks for the memory of one compiler child that no client waits for, and answers whether there is room now. Without
  room, the tree asks again later. `give_memory()` gives it back after the child.

The tree writes what it does into `log`.
"""
Base.@kwdef struct TreeHost
    start_root::Any
    open_sandbox::Any
    open_base::Any
    close_base::Any
    is_newer::Any
    read_inputs::Any
    take_memory::Any = () -> true
    give_memory::Any = () -> nothing
    log::IO = stdout
end

# The limits of a tree: the memory in kB that the holder of a worktree has alone before a new one takes its place, the
# memory in kB of the root and all holders, the count of new calls that a base takes before its worktrees need them,
# and the seconds of one compiler child.
struct TreeLimits
    holder_kb::Int
    memory_kb::Int
    new_calls::Int
    child_seconds::Int
end

# One holder of a tree. `key` is its base, or the folder of its worktree, and `folder` the folder with its sources.
# `parent` is the holder that it is a fork of, or `nothing` for the root. `files` are the files of changes that it loaded,
# in their order, and `parent_files` how many files its parent had at the fork: with another count, `files` do not
# fit the parent. `lists` are the names of the lists of calls that the holder has and its parent does not. A holder that
# is not prepared lacks the code of some calls.
mutable struct TreeHolder
    const name::String
    const key::String
    const folder::String
    parent::Union{TreeHolder, Nothing}
    parent_files::Int
    files::Vector{String}
    const lists::Set{String}
    is_prepared::Bool
    is_running::Bool
    sandbox::Union{Tuple{Base.Process, Int}, Nothing}
    client::Union{String, Nothing}               # the file of the client that waits for this holder ("" for no file), or nothing
    alone_kb::Int
    leases::Int                                  # the clients that use this holder or one below it
    used::Float64
end

# The root of a tree and the holders below it, with the folder of their files. `lists` are the names of the lists of calls
# that changed after the root read them, and `new_calls` counts the calls that the newest base does not know.
mutable struct TreeRoot
    const base::String
    const inputs::String
    const folder::String
    const process::Base.Process
    const bases::Vector{TreeHolder}              # the newest one last
    const worktrees::Dict{String, TreeHolder}
    const lists::Set{String}
    const failed_bases::Set{String}              # the bases whose child failed one time
    new_calls::Int
    count::Int                                   # the number in the name of the newest holder or file
end

mutable struct Tree
    const host::TreeHost
    const store::String
    const version::String
    const limits::TreeLimits
    root::Union{TreeRoot, Nothing}
    const lock::ReentrantLock                    # for `root` and the tables of the holders
    const worktree_locks::Dict{String, ReentrantLock}
    clients::Int                                 # the clients that have a holder or wait for one
    additions::Int                               # how many times clients added calls
    is_stopping::Bool
end

# Why the tree does not serve a request.
struct TreeRefusal <: Exception
    reason::String
end
Base.showerror(io::IO, refusal::TreeRefusal) = print(io, refusal.reason)

# Write a line into the log of the tree.
say_in_tree(tree::Tree, words...) = (println(tree.host.log, Libc.strftime("%H:%M:%S", time()), ' ', words...); flush(tree.host.log))

# ── the requests to a holder ────────────────────────────────────────────────

# Send a request to the holder at `socket` and answer the words of its last line. A fork of the request that runs longer
# than `seconds` gets a SIGKILL. A holder that does not answer gives `status=no answer`.
function ask_holder(socket::String, words::String...; seconds::Int = 0)
    line = ""
    try
        connection = Sockets.connect(socket)
        try
            println(connection, join(words, '\t'))
            line = readline(connection)
            if startswith(line, "status=started")
                pid = parse(Int, split(line, "pid=")[2])
                timer = seconds == 0 ? nothing : Timer(_ -> ccall(:kill, Cint, (Cint, Cint), pid, RC_SIGKILL), seconds)
                line = readline(connection)
                timer === nothing || close(timer)
            end
        finally
            close(connection)
        end
    catch failure
        failure isa Union{Base.IOError, EOFError} || rethrow()
        line = ""
    end
    isempty(line) && return Dict("status" => "no answer")
    return Dict{String, String}(String(first(word)) => String(last(word))
                                for word in (split(word, '='; limit = 2) for word in split(line, '\t')))
end

# Send a request and fail when the status of its answer is not `ok`.
function ask_holder_ok(socket::String, words::String...)
    answer = ask_holder(socket, words...)
    get(answer, "status", "") == "ok" ||
        error("the holder at ", socket, " answers ", first(words), " with ", get(answer, "status", ""), ": ", get(answer, "reason", ""))
    return answer
end

# The socket of the holder `holder`, or of the root.
find_holder_socket(root::TreeRoot, holder::TreeHolder) = joinpath(root.folder, holder.name * ".socket")
find_holder_socket(root::TreeRoot, ::Nothing) = joinpath(root.folder, "root.socket")

# The memory of a holder or of the root: its share of all its pages, in kB.
read_pss(root::TreeRoot, holder::Union{TreeHolder, Nothing}) = parse(Int, get(ask_holder(find_holder_socket(root, holder), "memory"), "pss_kb", "0"))

# ── the state on the disk ───────────────────────────────────────────────────

function write_toml(file::String, values::Dict)
    write(file * ".part", sprint(io -> TOML.print(io, values; sorted = true)))
    mv(file * ".part", file; force = true)
    return nothing
end

read_toml(file::String) = isfile(file) ? TOML.parsefile(file) : Dict{String, Any}()

find_calls_folder(tree::Tree) = joinpath(tree.store, "calls")
find_holder_file(root::TreeRoot, holder::TreeHolder) = joinpath(root.folder, holder.name * ".toml")

write_holder(root::TreeRoot, holder::TreeHolder) =
    write_toml(find_holder_file(root, holder),
               Dict("key" => holder.key, "folder" => holder.folder, "parent" => holder.parent === nothing ? "" : holder.parent.name,
                    "parent_files" => holder.parent_files, "files" => holder.files, "lists" => sort!(collect(holder.lists)),
                    "is_prepared" => holder.is_prepared, "is_base" => holder in root.bases, "position" => something(findfirst(==(holder), root.bases), 0)))

# Read the holders of the folder of `root` into its tables. None of them runs.
function read_holders!(root::TreeRoot)
    states = Dict{String, Dict{String, Any}}()
    for file in readdir(root.folder)
        occursin(r"^h\d+\.toml$", file) && (states[first(splitext(file))] = read_toml(joinpath(root.folder, file)))
    end
    holders = Dict{String, TreeHolder}()
    for (name, state) in states
        holders[name] = TreeHolder(name, state["key"], state["folder"], nothing, state["parent_files"], String[state["files"]...],
                                   Set{String}(state["lists"]), state["is_prepared"], false, nothing, nothing, 0, 0, 0.0)
    end
    for (name, holder) in holders
        isempty(states[name]["parent"]) || (holder.parent = holders[states[name]["parent"]])
        states[name]["is_base"] || (root.worktrees[holder.key] = holder)
    end
    append!(root.bases, sort!([holder for (name, holder) in holders if states[name]["is_base"]]; by = holder -> states[holder.name]["position"]))
    numbers = [parse(Int, name[2:end]) for name in keys(states)]
    files = joinpath(root.folder, "files")
    isdir(files) && append!(numbers, parse.(Int, readdir(files)))
    root.count = maximum(numbers; init = 0)
    return nothing
end

# ── a holder ────────────────────────────────────────────────────────────────

list_holders(root::TreeRoot) = [root.bases; collect(values(root.worktrees))]
list_below(root::TreeRoot, holder::TreeHolder) = filter(below -> below.parent === holder, list_holders(root))
count_files(parent::Union{TreeHolder, Nothing}) = parent === nothing ? 0 : length(parent.files)
# Whether a fork of the parent of `holder` can load the files of `holder`.
fits_parent(holder::TreeHolder) = isempty(holder.files) || holder.parent_files == count_files(holder.parent)
# Whether the parent of `holder` took a file after the fork: a new fork then has code that `holder` does not have.
is_behind_parent(holder::TreeHolder) = holder.is_running && holder.parent_files != count_files(holder.parent)

# A holder below `parent` that does not run yet.
function make_holder!(root::TreeRoot, key::String, folder::String, parent::Union{TreeHolder, Nothing})
    root.count += 1
    return TreeHolder(string('h', root.count), key, folder, parent, count_files(parent), String[], Set{String}(), true, false, nothing, nothing, 0, 0, time())
end

# Make `holder` run: a fork of its parent that loads its files.
function start_holder!(root::TreeRoot, holder::TreeHolder)
    parent = holder.parent
    parent === nothing || start_holder!(root, parent)
    socket = find_holder_socket(root, holder)
    holder.is_running && get(ask_holder(socket, "memory"), "status", "") == "ok" && return nothing
    fits_parent(holder) || error("the files of ", holder.name, " do not fit its parent")
    holder.parent_files = count_files(parent)
    holder.is_running = false
    ask_holder_ok(find_holder_socket(root, parent), "holder", socket, holder.name)
    holder.is_running = true
    foreach(file -> load_file!(root, holder, file), holder.files)
    return nothing
end

load_file!(root::TreeRoot, holder::TreeHolder, file::String) =
    holder.alone_kb = parse(Int, ask_holder_ok(find_holder_socket(root, holder), "load", file)["after_alone_kb"])

# The process number of the sandbox of `holder`, as a word of a request.
function open_sandbox!(tree::Tree, holder::TreeHolder)
    sandbox = holder.sandbox
    if sandbox === nothing || !process_running(sandbox[1])
        sandbox = holder.sandbox = tree.host.open_sandbox(holder.folder)
    end
    return string(sandbox[2])
end

# End the process that waits in the sandbox of `holder`, and the one that started it.
function close_sandbox!(holder::TreeHolder)
    holder.sandbox === nothing && return nothing
    process, number = holder.sandbox
    ccall(:kill, Cint, (Cint, Cint), number, RC_SIGKILL)
    kill(process, Base.SIGKILL)
    holder.sandbox = nothing
    return nothing
end

# End the processes of `holder` and of each holder below it. Their files stay.
function stop_holder!(root::TreeRoot, holder::TreeHolder)
    foreach(below -> stop_holder!(root, below), list_below(root, holder))
    holder.is_running && ask_holder(find_holder_socket(root, holder), "stop")
    holder.is_running = false
    close_sandbox!(holder)
    return nothing
end

# End `holder` and each holder below it, and take them out of the tables. `remove_free_files` then removes their files.
function delete_holder!(root::TreeRoot, holder::TreeHolder)
    stop_holder!(root, holder)
    foreach(below -> delete_holder!(root, below), list_below(root, holder))
    get(root.worktrees, holder.key, nothing) === holder && delete!(root.worktrees, holder.key)
    filter!(!=(holder), root.bases)
    rm(find_holder_file(root, holder); force = true)
    rm(find_holder_socket(root, holder); force = true)
    return nothing
end

# Ask `holder` for a file of changes in the folder `out`. When no client waits for the file, the caller has the lock of the tree, and
# it is free during the compile: a client does not wait for this work. The caller goes on when `holder` has no client of its own.
# The answer is then `nothing` when the file does not fit the holder any more: the holder took another file, or it ended.
function compile_file(tree::Tree, root::TreeRoot, holder::TreeHolder, out::String, names::String...)
    place = string(open_sandbox!(tree, holder), ':', something(holder.client, joinpath(tree.store, "idle.client")))
    ask() = ask_holder(find_holder_socket(root, holder), "compile", out, place, names...; seconds = tree.limits.child_seconds)
    holder.client === nothing || return ask()
    count = length(holder.files)
    unlock(tree.lock)
    answer = try
        while !tree.host.take_memory()
            tree.is_stopping && return nothing
            sleep(5)
        end
        try
            ask()
        finally
            tree.host.give_memory()
        end
    finally
        lock(tree.lock)
    end
    while holder.client !== nothing && !tree.is_stopping
        unlock(tree.lock)
        sleep(0.2)
        lock(tree.lock)
    end
    return holder.is_running && length(holder.files) == count ? answer : nothing
end

# Give `holder` one file of changes: the difference between its program and its sources of now, and the code of the calls that
# have none, or only of those that `names` gives. Answer how many calls have no code then, -1 when there was nothing to
# do, or `nothing` when the file did not fit the holder any more. An edit that a file does not carry throws a `TreeRefusal`.
function take_file!(tree::Tree, root::TreeRoot, holder::TreeHolder, names::String...)
    number = root.count += 1
    out = joinpath(mkpath(joinpath(root.folder, "files")), string(number))
    started = time()
    answer = compile_file(tree, root, holder, out, names...)
    if answer === nothing
        rm(out; recursive = true, force = true)
        return nothing
    end
    status = get(answer, "compile", get(answer, "status", ""))
    if status != "written"
        status == "failed" || rm(out; recursive = true, force = true)
        status == "nothing" && return -1
        status == "refused" && throw(TreeRefusal(get(answer, "reason", "")))
        error("the compiler child of ", holder.name, " failed, see ", joinpath(out, "child.log"), ": ", status, ' ', get(answer, "reason", ""))
    end
    load_file!(root, holder, out)
    push!(holder.files, out)
    write_holder(root, holder)
    say_in_tree(tree, holder.name, " took the file ", number, " in ", round(time() - started; digits = 1), " s: ", answer["file_methods"], " methods, ",
                answer["calls_marked"], " calls, ", answer["calls_left"], " left, ", holder.alone_kb, " kB alone")
    return parse(Int, answer["calls_left"])
end

# Give `holder` the program of its sources. A fork of a prepared parent also gets the code of each call that the
# edit ended, with one file or more. Else the forks compile what one file leaves out.
function take_sources!(tree::Tree, root::TreeRoot, holder::TreeHolder)
    if holder.parent !== nothing && holder.parent.is_prepared && !is_behind_parent(holder)
        while something(take_file!(tree, root, holder), 1) > 0
        end
    else
        take_file!(tree, root, holder, CHILD_ENDED_CALLS)
    end
    return nothing
end

# Give `holder` the lists of calls that its parent does not have.
read_lists!(tree::Tree, root::TreeRoot, holder::TreeHolder) =
    isempty(holder.lists) || ask_holder_ok(find_holder_socket(root, holder), "calls", find_calls_folder(tree), sort!(collect(holder.lists))...)

# Put a new holder of the same sources into the place of `holder`. It takes all the edits in one file. When that fails,
# the worktree has no holder then.
function renew_holder!(tree::Tree, root::TreeRoot, holder::TreeHolder)
    new = make_holder!(root, holder.key, holder.folder, holder.parent)
    union!(new.lists, holder.lists)
    new.client = holder.client
    try
        start_holder!(root, new)
        read_lists!(tree, root, new)
        take_sources!(tree, root, new)
    catch
        delete_holder!(root, new)
        lock(() -> delete_holder!(root, holder), tree.lock)
        rethrow()
    end
    lock(tree.lock) do
        # A client can give the worktree another base during the compile.
        if get(root.worktrees, holder.key, nothing) !== holder
            delete_holder!(root, new)
            return nothing
        end
        new.leases = holder.leases
        union!(new.lists, holder.lists)
        new.is_prepared = holder.is_prepared
        delete_holder!(root, holder)
        root.worktrees[new.key] = new
        write_holder(root, new)
    end
    return new
end

# ── the root ────────────────────────────────────────────────────────────────

# Start a root with the sources of `base`. When it has the program of the stored root, it takes the holders of the store.
function start_root!(tree::Tree, base::String)
    state = read_toml(joinpath(tree.store, "root.toml"))
    number = get(state, "number", 0)
    is_stored = tree.root === nothing && get(state, "base", "") == base && get(state, "version", "") == tree.version
    is_stored || (number += 1)
    folder = joinpath(tree.store, string('r', number))
    say_in_tree(tree, "the root of ", base, " starts")
    started = time()
    is_stored || rm(folder; recursive = true, force = true)
    foreach(name -> rm(joinpath(folder, name); recursive = true, force = true), ("root", "record", "root.socket"))
    mkpath(folder)
    socket, log = joinpath(folder, "root.socket"), joinpath(folder, "root.log")
    process = tree.host.start_root(base, socket, joinpath(folder, "root"), mkpath(find_calls_folder(tree)), log)
    while !ispath(socket)
        process_running(process) || error("the root of ", base, " ended, see ", log)
        sleep(0.1)
    end
    program = ask_holder_ok(socket, "memory")["program"]
    if is_stored && program != state["program"]
        say_in_tree(tree, "the stored root had another program, so its holders go")
        foreach(file -> occursin(r"^h\d+\.toml$", file) && rm(joinpath(folder, file)), readdir(folder))
        rm(joinpath(folder, "files"); recursive = true, force = true)
    end
    root = TreeRoot(base, tree.host.read_inputs(tree.host.open_base(base)), folder, process, TreeHolder[], Dict{String, TreeHolder}(), Set{String}(), Set{String}(), 0, 0)
    read_holders!(root)
    if isempty(root.bases)
        holder = make_holder!(root, base, tree.host.open_base(base), nothing)
        holder.is_prepared = false
        push!(root.bases, holder)
        write_holder(root, holder)
    end
    write_toml(joinpath(tree.store, "root.toml"),
               Dict("base" => base, "version" => tree.version, "program" => program, "number" => number))
    if tree.root === nothing
        foreach(path -> occursin(r"^r\d+$", basename(path)) && path != folder && rm(path; recursive = true), readdir(tree.store; join = true))
    end
    get(ask_holder(socket, "record", joinpath(folder, "record")), "record", "") == "taken" ||
        say_in_tree(tree, "the root has no record of its top-level expressions")
    say_in_tree(tree, "the root of ", base, " waits after ", round(time() - started; digits = 1), " s, with ", length(list_holders(root)), " holders")
    return tree.root = root
end

# End the root `root` after the last client of its holders left.
function retire_root!(tree::Tree, root::TreeRoot)
    while any(holder -> holder.leases > 0, list_holders(root))
        sleep(0.2)
    end
    foreach(holder -> stop_holder!(root, holder), list_holders(root))
    ask_holder(find_holder_socket(root, nothing), "stop")
    wait(root.process)
    rm(root.folder; recursive = true, force = true)
    kept = tree.root
    foreach(base -> kept !== nothing && any(other -> other.key == base.key, kept.bases) || tree.host.close_base(base.key), root.bases)
    say_in_tree(tree, "the root of ", root.base, " ended")
    return nothing
end

# The root and its running holder of the base `base`. A base that the root does not have starts from the newest one before
# it. When no file carries the difference, a base that is newer than the root gets a new root. A child can also fail for a
# reason that is not the edit, such as a lack of memory, so the base gets a new root only after a second failure. `client` is
# the file of the client that waits. When that file is gone, the client ended and its child with it, so the failure does not
# count.
function find_base!(tree::Tree, base::String, client::String)
    root = tree.root
    if root === nothing || !process_running(root.process)
        tree.root = nothing
        state = read_toml(joinpath(tree.store, "root.toml"))
        root = start_root!(tree, get(state, "version", "") == tree.version ? state["base"]::String : base)
    end
    index = findfirst(holder -> holder.key == base, root.bases)
    if index !== nothing && !root.bases[index].is_running && !fits_parent(root.bases[index])
        delete_holder!(root, root.bases[index])
        index = nothing
    end
    if index === nothing
        holder = try
            add_base!(tree, root, base, client)
        catch failure
            tree.host.is_newer(base, root.base) || rethrow()
            if !(failure isa TreeRefusal || isfile(client) && base in root.failed_bases)
                isfile(client) && push!(root.failed_bases, base)
                rethrow()
            end
            say_in_tree(tree, "the base ", base, " needs a new root: ", sprint(showerror, failure))
            retired = root
            root = start_root!(tree, base)
            errormonitor(@async retire_root!(tree, retired))
            last(root.bases)
        end
    else
        holder = root.bases[index]
    end
    start_holder!(root, holder)
    return root, holder
end

# Give `root` a holder of the base `base`, below the newest base that is older.
function add_base!(tree::Tree, root::TreeRoot, base::String, client::String)
    folder = tree.host.open_base(base)
    tree.host.read_inputs(folder) == root.inputs || throw(TreeRefusal("the base has other inputs than the root"))
    place = something(findlast(other -> tree.host.is_newer(base, other.key), root.bases), 0)
    parent = root.bases[max(place, 1)]
    holder = make_holder!(root, base, folder, parent)
    holder.client = client
    try
        start_holder!(root, holder)
        take_sources!(tree, root, holder)
    catch
        stop_holder!(root, holder)
        rethrow()
    finally
        holder.client = nothing
    end
    insert!(root.bases, place + 1, holder)
    union!(holder.lists, root.lists)
    holder.is_prepared = parent.is_prepared && isempty(holder.lists)
    place + 1 == length(root.bases) && (root.new_calls = 0)
    foreach(other -> write_holder(root, other), root.bases)
    return holder
end

# ── the clients ─────────────────────────────────────────────────────────────

# The root and the holder of the worktree `folder` with the program of its files. The caller has the lock of the worktree,
# and one lease of the holder and of its parent.
function open_worktree!(tree::Tree, folder::String, base::String, client::String)
    root, holder = lock(tree.lock) do
        root, parent = find_base!(tree, base, client)
        tree.host.read_inputs(folder) == root.inputs || throw(TreeRefusal("the worktree has other inputs than the root"))
        holder = get(root.worktrees, folder, nothing)
        if holder !== nothing && holder.parent !== parent
            delete_holder!(root, holder)
            holder = nothing
        end
        holder === nothing && (holder = root.worktrees[folder] = make_holder!(root, folder, folder, parent))
        holder.leases += 1
        holder.client = client
        parent.leases += 1
        (root, holder)
    end
    try
        reason = is_behind_parent(holder) ? BEHIND_PARENT : ""
        if isempty(reason)
            try
                start_holder!(root, holder)
                take_sources!(tree, root, holder)
            catch failure
                # A new holder has no fault of the old one, and one file can carry the difference to the base when no file
                # carries the difference to the last edit.
                isempty(holder.files) && failure isa TreeRefusal && rethrow()
                reason = sprint(showerror, failure)
            end
        end
        if !isempty(reason)
            say_in_tree(tree, holder.name, " gets a new holder: ", reason)
            holder = renew_holder!(tree, root, holder)
        end
    catch
        close_worktree!(root, holder)
        rethrow()
    end
    return root, holder
end

# End the lease of a client.
function close_worktree!(root::TreeRoot, holder::TreeHolder)
    holder.leases -= 1
    holder.client = nothing
    holder.used = time()
    holder.parent.leases -= 1
    return nothing
end

# End the holder that waited the longest, again and again, until the memory of the tree is below its limit. Its files stay,
# so its next client starts it again. The newest base stays, and so does each holder with a client or with a holder
# below it.
function make_room!(tree::Tree, root::TreeRoot)
    while true
        running = filter(holder -> holder.is_running, list_holders(root))
        total = read_pss(root, nothing) + sum(holder -> read_pss(root, holder), running; init = 0)
        total <= tree.limits.memory_kb && return nothing
        free = filter(holder -> holder.leases == 0 && holder !== last(root.bases) && !any(below -> below.is_running, list_below(root, holder)), running)
        isempty(free) && return nothing
        holder = argmin(holder -> holder.used, free)
        say_in_tree(tree, "the holders have ", total, " kB, so ", holder.name, " ends: ", holder.key)
        stop_holder!(root, holder)
    end
end

# Add the calls of each list of the folder `folder` to the lists of the store. The holder compiles them when there is no
# client. When there are too many calls that the newest base does not know, the base takes them first.
function add_calls!(tree::Tree, root::TreeRoot, holder::TreeHolder, folder::String)
    tree.additions += 1
    for file in readdir(folder)
        endswith(file, ".jl") || continue
        texts = unique!(String[text for text in (find_call_text(line) for line in eachline(joinpath(folder, file))) if text !== nothing])
        isempty(texts) && continue
        stored = joinpath(find_calls_folder(tree), file)
        known = isfile(stored) ? readlines(stored) : String[]
        added = setdiff(texts, known)
        isempty(added) || write(stored, join([known; added], '\n') * "\n")
        name = String(first(splitext(file)))
        push!(holder.lists, name)
        push!(root.lists, name)
        root.new_calls += length(added)
        holder.is_prepared = false
    end
    if root.new_calls > tree.limits.new_calls
        base = last(root.bases)
        union!(base.lists, root.lists)
        base.is_prepared = false
        root.new_calls = 0
        write_holder(root, base)
    end
    write_holder(root, holder)
    return nothing
end

show_words(words::Pair...) = join((string(key, '=', replace(string(value), r"\s+" => " ")) for (key, value) in words), '\t')

function serve_worktree!(tree::Tree, connection, folder::String, base::String, client::String)
    started = time()
    root, holder = try
        open_worktree!(tree, folder, base, client)
    catch failure
        say_in_tree(tree, "the tree refuses ", folder, ": ", sprint(showerror, failure))
        println(connection, show_words("status" => "refused", "reason" => sprint(showerror, failure)))
        return nothing
    end
    try
        println(connection, show_words("status" => "ok", "socket" => find_holder_socket(root, holder), "sandbox" => open_sandbox!(tree, holder),
                                       "holder" => holder.name, "files" => length(holder.files), "is_prepared" => holder.parent.is_prepared,
                                       "ms" => round(Int, 1000 * (time() - started))))
        lock(() -> make_room!(tree, root), tree.lock)
        for line in eachline(connection)
            words = String.(split(line, '\t'))
            words[1] == "calls" && lock(() -> add_calls!(tree, root, holder, words[2]), tree.lock)
            println(connection, "status=ok")
        end
    finally
        close_worktree!(root, holder)
    end
    return nothing
end

function show_tree(tree::Tree, connection)
    root = tree.root
    if root !== nothing
        for holder in list_holders(root)
            println(connection, show_words("holder" => holder.name, "key" => holder.key, "parent" => holder.parent === nothing ? "root" : holder.parent.name,
                                           "files" => length(holder.files), "is_prepared" => holder.is_prepared, "is_running" => holder.is_running,
                                           "leases" => holder.leases, "alone_kb" => holder.alone_kb,
                                           "pss_kb" => holder.is_running ? read_pss(root, holder) : 0))
        end
    end
    println(connection, show_words("status" => "ok", "pid" => getpid(), "version" => tree.version, "clients" => tree.clients,
                                   "base" => root === nothing ? "" : root.base, "root" => root === nothing ? 0 : getpid(root.process)))
    return nothing
end

function stop_tree!(tree::Tree)
    tree.is_stopping = true
    root = tree.root
    root === nothing && return nothing
    foreach(base -> base.parent === nothing && stop_holder!(root, base), copy(root.bases))
    ask_holder(find_holder_socket(root, nothing), "stop")
    return nothing
end

function serve_client!(tree::Tree, connection, server)
    try
        words = String.(split(readline(connection), '\t'))
        if words[1] == "open" && length(words) in (3, 4)
            tree.clients += 1
            try
                worktree_lock = get!(ReentrantLock, tree.worktree_locks, words[2])
                lock(() -> serve_worktree!(tree, connection, words[2], words[3], [words; ""][4]), worktree_lock)
            finally
                tree.clients -= 1
            end
        elseif words[1] == "state"
            show_tree(tree, connection)
        elseif words[1] == "stop"
            stop_tree!(tree)
            println(connection, "status=ok")
            close(server)
        else
            println(connection, show_words("status" => "failed", "reason" => "the request $(words[1]) is not known"))
        end
    catch failure
        # A client can leave at each time.
        failure isa Union{Base.IOError, EOFError} || say_in_tree(tree, "a request failed: ", sprint(showerror, failure, catch_backtrace()))
    finally
        close(connection)
    end
    return nothing
end

# ── the work with no client ─────────────────────────────────────────────────

const BEHIND_PARENT = "its base got code after the fork"

# Why a new holder must take the place of the holder `holder` of a worktree, or "".
function find_renewal_reason(tree::Tree, holder::TreeHolder)
    (holder.is_running && holder.parent.is_prepared && !isempty(holder.files)) || return ""
    is_behind_parent(holder) && return BEHIND_PARENT
    holder.alone_kb > tree.limits.holder_kb && length(holder.files) > 1 && return "it has $(holder.alone_kb) kB alone"
    return ""
end

# Whether the work for `holder` goes on. The newest base takes its calls beside the clients. The other work ends when a client comes.
is_work_wanted(tree::Tree, root::TreeRoot, holder::TreeHolder) =
    !tree.is_stopping && tree.root === root && (tree.clients == 0 || holder === last(root.bases))

# Give `holder` the code of each call of the lists `names`, or of each list, as long as this work is wanted. A client
# can add calls during the compile: then the next step of the work looks again.
function prepare_holder!(tree::Tree, root::TreeRoot, holder::TreeHolder, names::String...)
    additions = tree.additions
    read_lists!(tree, root, holder)
    left = 1
    while left !== nothing && left > 0 && is_work_wanted(tree, root, holder)
        left = take_file!(tree, root, holder, names...)
    end
    left === nothing && return nothing
    holder.is_prepared = left <= 0 && tree.additions == additions
    write_holder(root, holder)
    return nothing
end

# Do one step of the work that no client waits for, and answer whether there was one.
function do_waiting_work!(tree::Tree, root::TreeRoot)
    base = last(root.bases)
    if !base.is_running || !base.is_prepared
        start_holder!(root, base)
        base.is_prepared ? read_lists!(tree, root, base) : prepare_holder!(tree, root, base)
        return true
    end
    tree.clients == 0 || return false
    for holder in collect(values(root.worktrees))
        if !isdir(holder.folder)
            say_in_tree(tree, "the worktree ", holder.folder, " left")
            delete_holder!(root, holder)
            remove_free_files(root)
            return true
        end
    end
    for holder in values(root.worktrees)
        (holder.is_running && !holder.is_prepared && holder.parent.is_prepared) || continue
        prepare_holder!(tree, root, holder, sort!(collect(holder.lists))...)
        return true
    end
    for holder in values(root.worktrees)
        reason = find_renewal_reason(tree, holder)
        isempty(reason) && continue
        say_in_tree(tree, holder.name, " gets a new holder: ", reason)
        renew_holder!(tree, root, holder)
        remove_free_files(root)
        return true
    end
    for base in root.bases[1:(end - 1)]
        any(below -> !(below in root.bases), list_below(root, base)) && continue
        take_out_base!(tree, root, base)
        remove_free_files(root)
        return true
    end
    return false
end

# Take the base `base`, with no worktree below it, out of the tree. Each base below it gets its files, so it has the same program
# with one process less.
function take_out_base!(tree::Tree, root::TreeRoot, base::TreeHolder)
    say_in_tree(tree, "no worktree uses the base ", base.key)
    stop_holder!(root, base)
    for below in list_below(root, base)
        fits_parent(below) || continue
        foreach(holder -> holder.parent_files += length(base.files), list_below(root, below))
        prepend!(below.files, base.files)
        union!(below.lists, base.lists)
        below.parent, below.parent_files = base.parent, base.parent_files
    end
    delete_holder!(root, base)
    tree.host.close_base(base.key)
    foreach(holder -> write_holder(root, holder), list_holders(root))
    return nothing
end

# Remove each file of changes that no holder names.
function remove_free_files(root::TreeRoot)
    folder = joinpath(root.folder, "files")
    isdir(folder) || return nothing
    used = Set{String}(file for holder in list_holders(root) for file in holder.files)
    foreach(path -> path in used || rm(path; recursive = true), readdir(folder; join = true))
    return nothing
end

# Run the steps of `do_waiting_work!` until the tree stops.
function serve_work!(tree::Tree)
    while !tree.is_stopping
        worked = false
        if tree.root !== nothing && process_running(tree.root.process)
            try
                worked = lock(() -> do_waiting_work!(tree, tree.root), tree.lock)
            catch failure
                tree.is_stopping || say_in_tree(tree, "the work that no client waits for failed: ", sprint(showerror, failure, catch_backtrace()))
                sleep(10)
            end
        end
        worked ? yield() : sleep(0.2)
    end
    return nothing
end

"""
    serve_tree(host::TreeHost, store::String; version = "", limits = TreeLimits(2^20, 16 * 2^20, 2500, 900))

Serve the tree of holders with the files of the folder `store` until the request `stop` (the protocol is at the top of
`tree.jl`). The first request starts the root. `version` names the programs that the tree runs on, such as the Julia: a
root of another version takes no file of the store.
"""
function serve_tree(host::TreeHost, store::String; version::String = "", limits::TreeLimits = TreeLimits(2^20, 16 * 2^20, 2500, 900))
    path = joinpath(mkpath(store), "tree.socket")
    rm(path; force = true)
    write(joinpath(store, "idle.client"), "nice\t19\n")
    server = Sockets.listen(path)
    tree = Tree(host, store, version, limits, nothing, ReentrantLock(), Dict{String, ReentrantLock}(), 0, 0, false)
    say_in_tree(tree, "the tree waits at ", path)
    work = errormonitor(@async serve_work!(tree))
    while isopen(server)
        connection = try
            Sockets.accept(server)
        catch failure
            failure isa Base.IOError || rethrow()
            break
        end
        errormonitor(@async serve_client!(tree, connection, server))
    end
    wait(work)
    tree.root === nothing || wait(tree.root.process)
    rm(path; force = true)
    return nothing
end
