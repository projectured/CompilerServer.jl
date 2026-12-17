# A holder: a process that holds the program of one state of the sources, with the machine code of
# its calls, and that only loads files and forks. The root holder loads the package files. A holder
# below it is a fork: it shares the memory of its parent, and it loads files of changes
# (`changes.jl`) until its program is that of its own sources. A compiler child
# (`compiler_child.jl`) is a fork that applies an edit and writes the next file. A call runs in a
# fork too, with threads of its own, so no call changes the program of the holder.
#
# The holder knows packages, sources and calls. It knows no test: the caller names the function
# that a fork runs.
#
# A holder needs a Julia whose process can fork and give the fork new threads
# (`jl_reinit_forked_child`, `jl_start_more_threads`). It runs with one thread and no helper thread
# of the collector: `--threads=1 --gcthreads=1,0`.
#
# The protocol: each request is one line of words that tabs separate, at the Unix socket of the
# holder. Each answer is a line of `key=value` words.
#
#     holder SOCKET NAME              fork a holder that waits at SOCKET
#     compile OUT PLACE [CALLS...]    fork a compiler child for the sources of now: it writes the file of
#                                     changes, and what `compiler_child.jl` lists, into the folder OUT. When the
#                                     answer has `calls_left` above 0, a child after the load compiles more of them.
#                                     CALLS are names of lists, each list when there is none, or `@ended` for
#                                     the calls that had code before the edit
#     load OUT                        load the file of changes of the folder OUT
#     record OUT                      fork a process that evaluates each top-level expression of the
#                                     sources of this holder that has no record, and writes the results
#                                     and what each one used into the folder OUT; the holder then takes
#                                     them. When such a fork runs, the answer is that of this one
#     calls FOLDER [NAMES...]         read the lists of calls of FOLDER, one for each file `NAME.jl`, or only
#                                     those with the given names
#     run LOG PLACE FUNCTION [ARGUMENTS...]
#                                     fork a process that calls the function `Package.name` with the
#                                     arguments, as strings, with its output in the file LOG
#     trace CALLS LOG PLACE FUNCTION [ARGUMENTS...]
#                                     the same, and write each call that the fork compiles into the file
#                                     CALLS, as a list of `calls` holds it
#     memory                          the memory of this holder, and the identity of its program
#     stop                            end this holder
#
# PLACE says where a fork works: `SANDBOX` or `SANDBOX:CLIENT`. SANDBOX is the process number of a process in the
# sandbox of a worktree, or 0. A fork enters the namespaces of that process before it reads a file, so it sees
# the files of that worktree. CLIENT is a file with what the fork takes from its client (`take_client!`), such as its
# environment and its control group: then the work of the fork counts for the client. `run`, `trace`, `compile`
# and `record` answer two lines: the process number of the fork at its start, and at its end its exit code, its
# time, its processor time and its peak.
#
# An edit can give a top-level expression that it does not change another result: a constant whose
# value comes from a function that the edit changes. So the apply evaluates each expression that the
# edit can reach again, and compares the results of before and after the edit (`replay.jl`). With the
# results of `record`, it evaluates only the expressions that used something that the edit changed.
# A holder below takes the results with the memory of its parent. Each file that a holder loads
# ends some of them (`rc_forget_results!`), and an expression with no result costs its evaluation. So
# the holder forks the process of `record` by itself after each load, and the next edit finds the
# results there. An edit that comes before this fork ended evaluates the missing ones itself.

const HOLDER_CLONE_NEWUSER = Cint(0x10000000)
const HOLDER_CLONE_NEWNS = Cint(0x00020000)
const HOLDER_CLONE_NEWNET = Cint(0x40000000)
const HOLDER_PR_CAPBSET_DROP = Cint(24)
const HOLDER_PR_SET_NO_NEW_PRIVS = Cint(38)
const HOLDER_CAPABILITY_VERSION = 0x20080522     # _LINUX_CAPABILITY_VERSION_3
const HOLDER_O_WRONLY = Cint(1)
const HOLDER_O_CREAT = Cint(0o100)
const HOLDER_O_TRUNC = Cint(0o1000)
const HOLDER_F_DUPFD_CLOEXEC = Cint(1030)
const HOLDER_SOCK_CLOEXEC = Cint(0o2000000)
const HOLDER_WNOHANG = Cint(1)

# A recorded call: its text in a list, and its signature, or `nothing` when the text names no type
# of this program.
mutable struct RecordedCall
    const text::String
    signature::Union{Type, Nothing}
end

# How the compiler children of a tree work: the threads of the inference and of the machine code
# of one child, the level of optimization of the machine code, or -1 for the level of the process, and how many calls one
# child compiles at most, or 0 for no limit.
struct ChildOptions
    infer_threads::Int
    image_threads::Int
    opt_level::Int
    call_limit::Int
end

# A fork that runs a request: the connection that waits for its end (-1 for none), its start, the
# kind of the request, and the folder that a compiler child or a `record` writes into.
struct RunningFork
    connection::Cint
    started::UInt64
    kind::String
    out::String
end

# The state of a holder. `folder` is the folder of the sources, at which each worktree stands in
# its sandbox, and `packages` the folders of the tracked packages: each loaded package inside
# `folder`. `calls` holds each list of calls by its name, and `call_of_text` the one entry of each call that
# the lists share. `snapshot` is the folder with the copies of the sources of the program of this holder,
# and `projects` the prints of the project files (`chain_projects`). With `is_recording`, the holder
# makes the missing records after each load.
mutable struct Holder
    name::String
    const folder::String
    const packages::Vector{String}
    snapshot::String
    const projects::Dict{String, String}
    const calls::Dict{String, Vector{RecordedCall}}
    const call_of_text::Dict{String, RecordedCall}
    const options::ChildOptions
    const is_recording::Bool
    const running::Dict{Cint, RunningFork}
end

const HOLDER = Ref{Union{Holder, Nothing}}(nothing)
const HOLDER_REINIT = Ref{Ptr{Cvoid}}(C_NULL)
const HOLDER_ADD_THREADS = Ref{Ptr{Cvoid}}(C_NULL)
const HOLDER_NO_BUFFER = Ref{Cint}(-1)
# The exit code of a fork that can not become a process of its own: this and the answer of
# `jl_reinit_forked_child`, for example 102 when the parent had a watch of a file. A process that
# waits for the lock of a package file has such a watch.
const HOLDER_EXIT_START = 100
# The threads of a fork that runs a call: those of the default pool and of the interactive pool.
const HOLDER_CALL_THREADS = (2, 1)

# ── the fork ────────────────────────────────────────────────────────────────

# Find the functions of this Julia that make a fork a process of its own. Answer whether it has them.
function find_fork_functions!()
    library = Libdl.dlopen("libjulia-internal")
    for (place, name) in ((HOLDER_REINIT, :jl_reinit_forked_child), (HOLDER_ADD_THREADS, :jl_start_more_threads))
        found = Libdl.dlsym(library, name; throw_error = false)
        place[] = found === nothing ? C_NULL : found
    end
    return HOLDER_REINIT[] != C_NULL && HOLDER_ADD_THREADS[] != C_NULL
end

# The first work of each fork after `enter_sandbox!`: it becomes a process of its own, it ends when its
# parent ends, and it closes the files that belong to the parent.
function start_fork!(closed::Cint...)
    failed = ccall(HOLDER_REINIT[], Cint, ())
    failed == 0 || ccall(:_exit, Cvoid, (Cint,), HOLDER_EXIT_START + failed)
    @ccall prctl(RC_PR_SET_PDEATHSIG::Cint; RC_SIGKILL::Culong)::Cint
    for fd in closed
        fd >= 0 && ccall(:close, Cint, (Cint,), fd)
    end
    running = (HOLDER[]::Holder).running
    for fork in values(running)
        fork.connection >= 0 && ccall(:close, Cint, (Cint,), fork.connection)
    end
    empty!(running)
    return nothing
end

# Give this fork `default` threads of the default pool and `interactive` threads of the interactive one.
function add_threads!(default::Integer, interactive::Integer)
    answer = ccall(HOLDER_ADD_THREADS[], Cint, (Int16, Int16), default, interactive)
    answer == 0 || error("jl_start_more_threads answers ", answer)
    return nothing
end

# Enter the sandbox of the process `pid`: its user, mount and network namespaces. The working folder is
# `folder` then. Only a process with one thread can do this, and `start_fork!` starts the thread that
# takes the signals, so a fork calls this first. Answers why the fork is not in the sandbox, or "". With the
# number 0 the fork stays where it is.
function enter_sandbox!(pid::Integer, folder::String)
    pid == 0 && return ""
    for (name, kind) in (("user", HOLDER_CLONE_NEWUSER), ("mnt", HOLDER_CLONE_NEWNS), ("net", HOLDER_CLONE_NEWNET))
        path = string("/proc/", pid, "/ns/", name)
        ispath(path) || return string("the process ", pid, " of the sandbox does not run")
        # A process can not enter the user namespace that it is in.
        readlink(path) == readlink(string("/proc/self/ns/", name)) && continue
        fd = @ccall open(path::Cstring, RC_O_CLOEXEC::Cint; 0::Cint)::Cint
        fd >= 0 || return string("the fork can not open ", path, ": ", Libc.strerror())
        answer = ccall(:setns, Cint, (Cint, Cint), fd, kind)
        reason = answer == 0 ? "" : Libc.strerror()
        ccall(:close, Cint, (Cint,), fd)
        answer == 0 || return string("the fork can not enter the ", name, " namespace of the process ", pid, ": ", reason)
    end
    reason = drop_capabilities!()
    isempty(reason) || return reason
    answer = ccall(:chdir, Cint, (Cstring,), folder)
    return answer == 0 ? "" : string("the fork can not enter the folder ", folder, ": ", Libc.strerror())
end

# Give up each capability, as a program in the sandbox has none. A process that enters a user namespace gets all of
# them there, and could then read a folder that its mode closes. Answers why the fork still has them, or "".
function drop_capabilities!()
    for capability in 0:63
        (@ccall prctl(HOLDER_PR_CAPBSET_DROP::Cint; capability::Culong)::Cint) == 0 || break
    end
    header, none = UInt32[HOLDER_CAPABILITY_VERSION, 0], zeros(UInt32, 6)
    ccall(:capset, Cint, (Ptr{UInt32}, Ptr{UInt32}), header, none) == 0 || return string("the fork keeps its capabilities: ", Libc.strerror())
    @ccall prctl(HOLDER_PR_SET_NO_NEW_PRIVS::Cint; 1::Culong, 0::Culong, 0::Culong, 0::Culong)::Cint
    return ""
end

# The process number of the sandbox and the file of the client of the word PLACE of a request.
function read_place(word::String)
    number, client = [split(word, ':'; limit = 2); ""][1:2]
    return parse(Int, number), String(client)
end

# Give this fork what the file `client` says, one thing on each line, as words that tabs separate:
#
#     group FOLDER       the control group of the client: its limit of memory holds, and its end ends the fork
#     cpus LIST          the processors, in the form `0-3,8`
#     nice NUMBER        the priority
#     heap BYTES         the memory that the collector of Julia aims at
#     env NAME VALUE     a variable of the environment, with the value as `escape_string` gives it
#     input FILE         the standard input
#
# The threads that the fork starts later have the same processors and the same priority.
function take_client!(client::String)
    for line in eachline(client)
        kind, value = split(line, '\t'; limit = 2)
        if kind == "group"
            write(joinpath(value, "cgroup.procs"), string(getpid()))
        elseif kind == "cpus"
            mask = zeros(UInt8, 128)
            for range in split(value, ',')
                bounds = parse.(Int, split(range, '-'))
                foreach(cpu -> mask[cpu ÷ 8 + 1] |= 0x01 << (cpu % 8), first(bounds):last(bounds))
            end
            ccall(:sched_setaffinity, Cint, (Cint, Csize_t, Ptr{UInt8}), 0, length(mask), mask) == 0 ||
                error("the fork can not take the processors ", value, ": ", Libc.strerror())
        elseif kind == "nice"
            ccall(:setpriority, Cint, (Cint, Cuint, Cint), 0, 0, parse(Int, value))
        elseif kind == "heap"
            ccall(:jl_gc_set_max_memory, Cvoid, (UInt64,), parse(UInt64, value))
        elseif kind == "env"
            name, text = split(value, '\t'; limit = 2)
            ENV[name] = unescape_string(text)
        elseif kind == "input"
            redirect_stdin(open(String(value)))
        else
            error("the file ", client, " of a client has the line ", line)
        end
    end
    return nothing
end

# The mode "no buffer" of a stream of Julia, as the stream of the standard error has it.
find_no_buffer_mode() = (stream = fdio(2); GC.@preserve stream unsafe_load(Ptr{Cint}(pointer(stream.ios) + 16)))

# A stream of Julia for the standard file `fd` that writes each output at once with a system call,
# on a copy of the descriptor. It uses no event loop: the one of the parent is not for a fork.
function open_standard(fd::Integer)
    copy = @ccall fcntl(fd::Cint, HOLDER_F_DUPFD_CLOEXEC::Cint; 3::Cint)::Cint
    copy >= 0 || error("the fork can not copy its standard file ", fd)
    stream = fdio(copy, true)
    ccall(:ios_bufmode, Cint, (Ptr{Cvoid}, Cint), stream.ios, HOLDER_NO_BUFFER[])
    return stream
end

# Send the standard output and the standard error of this fork to the file `log`.
function redirect_to_file!(log::String)
    flags = HOLDER_O_WRONLY | HOLDER_O_CREAT | HOLDER_O_TRUNC | RC_O_CLOEXEC
    fd = @ccall open(log::Cstring, flags::Cint; 0o644::Cint)::Cint
    fd >= 0 || error("the fork can not open ", log, ": ", Libc.strerror())
    ccall(:dup2, Cint, (Cint, Cint), fd, 1)
    ccall(:dup2, Cint, (Cint, Cint), fd, 2)
    ccall(:close, Cint, (Cint,), fd)
    redirect_stdout(open_standard(1))
    redirect_stderr(open_standard(2))
    return nothing
end

# ── the socket ──────────────────────────────────────────────────────────────

function listen_at(path::String)
    ncodeunits(path) < 108 || error("the path of the socket is too long: ", path)
    listener = ccall(:socket, Cint, (Cint, Cint, Cint), RC_AF_UNIX, RC_SOCK_STREAM | HOLDER_SOCK_CLOEXEC, 0)
    address = rc_sockaddr(path)
    rm(path; force = true)
    (listener >= 0 && ccall(:bind, Cint, (Cint, Ptr{UInt8}, Cuint), listener, address, length(address)) == 0 &&
     ccall(:listen, Cint, (Cint, Cint), listener, 64) == 0) || error("the holder can not listen at ", path, ": ", Libc.strerror())
    return listener
end

# Wait at most `milliseconds` until `fd` can be read.
function wait_readable(fd::Cint, milliseconds::Integer)
    poll = Int32[fd, 1]   # `struct pollfd`: the file, then the events POLLIN and the answer in two half words
    return ccall(:poll, Cint, (Ptr{Int32}, Culong, Cint), poll, 1, milliseconds) > 0
end

# Write the line `text` to the connection `fd`. A client that left gets no answer.
function write_line(fd::Cint, text::String)
    line = text * "\n"
    ccall(:send, Cssize_t, (Cint, Cstring, Csize_t, Cint), fd, line, ncodeunits(line), 0x4000)   # MSG_NOSIGNAL
    return nothing
end

"""
    request(socket::String, words::String...; lines = 1) -> Vector{Dict{String, String}}

Send a request to the holder at `socket` and answer its `lines` lines, each as its `key=value`
words.
"""
function request(socket::String, words::String...; lines::Int = 1)
    fd = ccall(:socket, Cint, (Cint, Cint, Cint), RC_AF_UNIX, RC_SOCK_STREAM | HOLDER_SOCK_CLOEXEC, 0)
    address = rc_sockaddr(socket)
    try
        (fd >= 0 && ccall(:connect, Cint, (Cint, Ptr{UInt8}, Cuint), fd, address, length(address)) == 0) ||
            error("no holder answers at ", socket, ": ", Libc.strerror())
        write_line(fd, join(words, '\t'))
        answers = Dict{String, String}[]
        for _ in 1:lines
            line = rc_read_line(fd)
            isempty(line) && break
            push!(answers, Dict{String, String}(String(key) => String(value) for (key, value) in
                                                (split(word, '='; limit = 2) for word in split(line, '\t') if '=' in word)))
            get(last(answers), "status", "") == "failed" && break
        end
        return answers
    finally
        fd >= 0 && ccall(:close, Cint, (Cint,), fd)
    end
end

# ── the facts ───────────────────────────────────────────────────────────────

# The memory of this process from the system, in kB, by the names of `/proc/self/smaps_rollup`.
function read_memory()
    found = Dict{String, Int}()
    for line in eachline("/proc/self/smaps_rollup")
        words = split(line)
        (length(words) == 3 && words[3] == "kB") || continue
        found[String(rstrip(words[1], ':'))] = parse(Int, words[2])
    end
    return found
end

# Add the memory of this process to `facts`: the part that only this process has (`alone`), and its
# share of all its pages (`pss`).
function add_memory!(facts::Dict{String, Int}, prefix::String)
    memory = read_memory()
    facts[prefix * "alone_kb"] = get(memory, "Private_Clean", 0) + get(memory, "Private_Dirty", 0)
    facts[prefix * "pss_kb"] = get(memory, "Pss", 0)
    return facts
end

# The words `key=value` of `facts`, in the order of the keys.
show_facts(facts::Dict) = join((string(key, "=", facts[key]) for key in sort!(collect(keys(facts)))), '\t')

# One line with the text of an error.
show_failure(failure) = replace(sprint(showerror, failure), r"\s+" => " ")

# ── the heap ────────────────────────────────────────────────────────────────

# Empty the leaf cache of the dispatch, the way Julia does it: a new method that shadows a cached
# method instance ends each entry. A fork shares each page of the cache that it does not write.
function empty_leaf_cache!()
    space = Module(:LeafCacheEmptier)
    Core.eval(space, :(probe(value) = 1))
    Base.invokelatest(Core.eval(space, :probe), 1)
    Core.eval(space, :(probe(value::Int) = 2))
    return nothing
end

# Give each object of the heap to the collections of the forks as old and marked for all time, so a
# collection in a fork writes no page of it. The collector of a holder is off after this.
function freeze!(facts::Dict{String, Int})
    Base.invokelatest(empty_leaf_cache!)
    GC.enable(true)
    seconds = @elapsed ccall(:jl_gc_freeze, Csize_t, ())
    GC.enable(false)
    facts["freeze_ms"] = round(Int, seconds * 1000)
    return facts
end

# ── the calls ───────────────────────────────────────────────────────────────

# The signature that the text of a call of a list names, or `nothing`. A module that the text names
# and `staging` does not bind is taken from the loaded modules by its name.
function resolve_call(staging::Module, text::String)
    expression = try
        rc_positional(Meta.parse(text))
    catch
        return nothing
    end
    Meta.isexpr(expression, :call, 2) || return nothing
    while true
        value = try
            Core.eval(staging, expression.args[2])
        catch failure
            failure isa UndefVarError || return nothing
            name = failure.var
            # A name that is missing inside another module is no missing package.
            isdefined(failure, :scope) && failure.scope !== staging && return nothing
            found = Module[loaded for (id, loaded) in Base.loaded_modules if Symbol(id.name) === name]
            length(found) == 1 || return nothing
            Core.eval(staging, :(const $name = $(found[1])))
            continue
        end
        return value isa Type ? value : nothing
    end
end

# The text of the call on a line of a list, or `nothing`. `--trace-compile` writes a comment after a call that it
# compiled again.
function find_call_text(line::String)
    at = findfirst("precompile(", line)
    at === nothing && return nothing
    return String(chopsuffix(rstrip(SubString(line, first(at))), " # recompile"))
end

# Read the lists of calls of `folder` into the holder: each file `NAME.jl` holds lines
# `precompile(Tuple{...})`, as `--trace-compile` writes them, and replaces the list `NAME`. With `names`, read only
# those lists. Answer the counts of the lists, of their calls, of those that do not resolve, and of those that
# this holder compiled (`compile_calls_of_images!`).
function read_calls!(holder::Holder, folder::String, names::Vector{String} = String[])
    staging = Module(:HolderCalls)
    isempty(names) && (names = String[first(splitext(file)) for file in sort!(readdir(folder)) if endswith(file, ".jl")])
    lists = total = failed = 0
    for name in names
        calls = RecordedCall[]
        seen = Set{String}()
        for line in eachline(joinpath(folder, name * ".jl"))
            text = find_call_text(line)
            (text === nothing || text in seen) && continue
            push!(seen, text)
            call = get!(() -> RecordedCall(text, resolve_call(staging, text)), holder.call_of_text, text)
            call.signature === nothing && (failed += 1)
            push!(calls, call)
        end
        holder.calls[name] = calls
        lists += 1
        total += length(calls)
    end
    return (lists = lists, calls = total, unresolved = failed, compiled = compile_calls_of_images!(holder, names))
end

# Compile each call of the lists `names` whose code is in an image that has no machine code for it, and answer how
# many there are. A package file can hold only the result of the inference, and no file of changes can give
# machine code to the object of another image. So this holder compiles these calls itself, and its forks share the code.
function compile_calls_of_images!(holder::Holder, names)
    world = Base.get_world_counter()
    count = 0
    for name in names, call in holder.calls[name]
        mi = find_lacking_instance(call.signature, world)
        (mi === nothing || !has_code_of_image(mi)) && continue
        precompile(call.signature) && (count += 1)
    end
    return count
end

# Resolve again each call whose text names a global of `set`, the globals that a change set
# (`list_set_globals`): a type with that name can be another one now.
function refresh_calls!(holder::Holder, set::Vector{Any})
    isempty(set) && return 0
    names = Set{String}()
    for entry in set
        push!(names, String(entry[2]::Symbol))
    end
    staging = Module(:HolderCalls)
    count = 0
    for call in values(holder.call_of_text)
        named = false
        for word in eachsplit(call.text, ('.', '{', '}', '(', ')', ',', ' ', '"'); keepempty = false)
            word in names && (named = true; break)
        end
        named || continue
        call.signature = resolve_call(staging, call.text)
        count += 1
    end
    return count
end

# ── the sources ─────────────────────────────────────────────────────────────

# The folders of the packages of this process whose root file is inside `folder`.
function find_packages_inside(folder::String)
    found = String[]
    for pkg in keys(Base.loaded_modules)
        origin = get(Base.pkgorigins, pkg, nothing)
        (origin === nothing || origin.path === nothing) && continue
        path = normpath(origin.path::String)
        startswith(path, rstrip(folder, '/') * "/") && push!(found, dirname(dirname(path)))
    end
    return sort!(found)
end

# The tracked files of the packages of the holder now, as `file => module` pairs.
function list_tracked(packages::Vector{String})
    tracked = Pair{String, String}[]
    for package in packages
        tracked = _merge_tracked(tracked, tracked_sources(package))
    end
    return tracked
end

# Give each method of the files of `tracked` the first line of the source expression that defined
# it. The line that Julia keeps can be another line of that expression: a module under a docstring
# reaches the evaluation as an expression, and that holds the line of the first field of a `struct`
# and not the line of the `struct`. Answer the count of the methods, of the corrected ones, and of
# those whose line is in no expression.
function settle_places!(tracked::Vector{Pair{String, String}})
    entries = Dict{String, Vector{SourceDiff.Entry}}()
    for (file, _) in tracked
        haskey(entries, file) || (entries[file] = sort(rc_parsed_entries(file, read(file, String)); by = entry -> first(entry.lines)))
    end
    count = corrected = lost = 0
    for (file, methods) in rc_methods_by_definer(keys(entries))
        found = entries[file]
        for method in methods
            line = Int(rc_toplevel_line(method))
            index = searchsortedlast(found, line; by = value -> value isa Int ? value : first(value.lines))
            count += 1
            if index == 0 || line > last(found[index].lines)
                lost += 1
            elseif line != first(found[index].lines)
                rc_set_toplevel_line!(method, first(found[index].lines))
                corrected += 1
            end
        end
    end
    return (methods = count, corrected = corrected, lost = lost)
end

# ── the load of a file of changes ───────────────────────────────────────────

# The stock loader puts the root module of each package file into the list of the loaded modules, so
# a later package file can name it as a requirement. A holder does it for a file of changes.
function register_changes_module!(mod::Module)
    key = Base.PkgId(mod, String(nameof(mod)))
    @lock Base.require_lock begin
        push!(Base.loaded_modules_order, mod)
        push!(get!(Vector{Module}, Base.loaded_precompiles, key), mod)
    end
    return nothing
end

# Load the file of changes of the folder `out`, keep the code that stays correct, and make the heap
# ready for forks again. The program of the holder is then that of the sources of the child.
function load_changes!(holder::Holder, out::String)
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    started = time_ns()
    # Julia refuses a package file whose level of optimization is not that of the process, so the
    # load has the level of the child.
    level = Int(Base.JLOptions().opt_level)
    opt_level = holder.options.opt_level
    opt_level >= 0 && changes_set_option!(:opt_level, opt_level)
    world = Base.get_world_counter()
    keeps = has_read_traces()
    gone = keeps ? find_gone() : Base.IdSet{Any}()
    restored = try
        changes_restore(out)
    finally
        opt_level >= 0 && changes_set_option!(:opt_level, level)
    end
    restored === nothing && error("the folder ", out, " has no file of changes")
    counts = keeps ? install_with_keep!(facts, restored, world, gone, out) : changes_install_restored!(restored)
    mod = (restored[1]::Vector{Any})[end]::Module
    register_changes_module!(mod)
    facts["calls_refreshed"] = refresh_calls!(holder, Base.invokelatest(getglobal, mod, :SET)::Vector{Any})
    holder.snapshot = joinpath(out, "snapshot")
    facts["parse_us"] = round(Int, 1e6 * @elapsed rc_keep_parses!(read_new_texts(out)))
    CHANGES_IMAGE[] = read(joinpath(out, CHILD_NEXT_ID), String)
    rc_forget_results!(read_ended_results(out))
    facts["results"] = RC_STORED[] === nothing ? 0 : length(RC_STORED[])
    facts["load_us"] = round(Int, (time_ns() - started) / 1000)
    facts["file_code"], facts["file_code_valid"], facts["file_methods"] = counts.code, counts.valid, counts.methods
    freeze!(facts)
    return add_memory!(facts, "after_")
end

# ── the forks ───────────────────────────────────────────────────────────────

# The function that the text `Package.name` or `Package.Module.name` names.
function find_function(text::String)
    names = Symbol.(split(text, '.'))
    found = Module[loaded for (id, loaded) in Base.loaded_modules if Symbol(id.name) === first(names)]
    length(found) == 1 || error("this process has no package ", first(names))
    return foldl((mod, name) -> Base.invokelatest(getglobal, mod, name), names[2:end]; init = found[1])
end

# Make this process write each call that it compiles from now on into `file`, as `--trace-compile` does.
function trace_calls!(file::String)
    write(file, "")
    changes_set_option!(:trace_compile, file)
    return nothing
end

# The work of the fork of `run` and of `trace`. It does not return. The exit code is the answer of the function when
# that is an integer, and 1 when the function fails. `no_sandbox` is the answer of `enter_sandbox!`. The calls that the
# fork compiles go into the file `calls`, or nowhere when it is "", and `client` is the file of the client, or "".
function run_call_child(log::String, calls::String, no_sandbox::String, client::String, name::String, arguments::Vector{String})
    code = Cint(1)
    try
        redirect_to_file!(log)
        isempty(no_sandbox) || error(no_sandbox)
        isempty(client) || take_client!(client)
        isempty(calls) || trace_calls!(calls)
        GC.enable(true)
        add_threads!(HOLDER_CALL_THREADS...)
        answer = Base.invokelatest(find_function(name), arguments...)
        code = answer isa Integer ? Cint(answer) : Cint(0)
    catch failure
        text = string("the call failed: ", sprint(showerror, failure, catch_backtrace()), "\n")
        ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), 2, text, ncodeunits(text))
    end
    ccall(:_exit, Cvoid, (Cint,), code)
end

# The work of the fork of `record`. It does not return.
function run_record_child(holder::Holder, out::String)
    code = Cint(1)
    try
        redirect_to_file!(joinpath(out, "record.log"))
        GC.enable(true)
        changes_release_start_handles!()
        files, roots, copies = _reactive_read_sources(holder.snapshot)
        found = rc_image_results(files, rc_root_paths(roots), copies, joinpath(out, "evaluations.log"); known = rc_recorded_keys())
        if found !== nothing
            forms, open = changes_write_results!(out, found)
            facts = Dict("candidates" => found.candidates, "results" => length(found.results), "forms" => forms, "open" => open,
                         "evaluate_ms" => round(Int, 1000 * found.seconds))
            write(joinpath(out, CHILD_FACTS), show_facts(facts) * "\n")
            code = Cint(0)
        end
    catch failure
        println("the record failed: ", sprint(showerror, failure, catch_backtrace()))
    end
    flush(stdout)
    ccall(:_exit, Cvoid, (Cint,), code)
end

# Add the results and the records that a fork of this holder wrote into the folder `out` to those of
# the holder, when they are those of the program of now, and make the heap ready for forks again.
# Answer the words of the answer of `record`.
function take_results!(out::String)
    file = joinpath(out, CHILD_FACTS)
    isfile(file) || return string("record=failed\treason=the fork wrote no results, see ", joinpath(out, "record.log"))
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    is_taken = false
    facts["read_ms"] = round(Int, 1000 * @elapsed begin
        results = changes_read_results(out)
        if results !== nothing
            is_taken = true
            rc_add_results!(results, changes_read_record(out))
            facts["recorded"] = length(rc_recorded_keys())
        end
    end)
    freeze!(facts)
    add_memory!(facts, "after_")
    return string("record=", is_taken ? "taken" : "other", "\t", strip(read(file, String)), "\t", show_facts(facts))
end

# Reap each fork that ended, and answer its request: its exit code, its signal, and from the rusage
# words (two times of two words, then the largest resident memory in kB) its processor time and peak.
function reap_forks!(holder::Holder)
    status = Ref{Cint}(0)
    usage = zeros(Int, 18)
    while true
        pid = ccall(:wait4, Cint, (Cint, Ptr{Cint}, Cint, Ptr{Int}), -1, status, HOLDER_WNOHANG, usage)
        pid > 0 || return nothing
        signal = status[] & 0x7f
        ending = string("pid=", pid, "\texit=", signal == 0 ? (status[] >> 8) & 0xff : -1, "\tsignal=", signal)
        if !haskey(holder.running, pid)
            println(holder.name, ": a holder below ended: ", ending)
            flush(stdout)
            continue
        end
        fork = pop!(holder.running, pid)
        answer = string("status=ended\t", ending, "\tms=", round(Int, (time_ns() - fork.started) / 1e6),
                        "\tcpu_ms=", round(Int, 1000 * (usage[1] + usage[3]) + (usage[2] + usage[4]) / 1000),
                        "\tpeak_kb=", usage[5])
        fork.kind == "compile" && (answer = string(answer, "\t", Base.invokelatest(finish_child, fork.out)::String))
        fork.kind == "record" && (answer = string(answer, "\t", Base.invokelatest(take_results!, fork.out)::String))
        if fork.connection >= 0
            write_line(fork.connection, answer)
            ccall(:close, Cint, (Cint,), fork.connection)
        end
        println(holder.name, ": ", first(answer, 400))
        flush(stdout)
    end
end

# Start the fork that makes the missing records of the program of now, in the folder `out`. `closed`
# are the descriptors that the fork closes, and `connection` waits for its end. Answer the process
# number of the fork, or a negative number.
function start_record!(holder::Holder, out::String, connection::Cint, closed::Cint...)
    mkpath(out)
    flush(stdout)
    started = time_ns()
    pid = ccall(:fork, Cint, ())
    if pid == 0
        start_fork!(closed..., connection)
        run_record_child(holder, out)
    end
    pid > 0 && (holder.running[pid] = RunningFork(connection, started, "record", out))
    return pid
end

# The process number of the running fork of a `record` that no connection waits for, or 0.
function find_free_record(holder::Holder)
    for (pid, fork) in holder.running
        fork.kind == "record" && fork.connection < 0 && return pid
    end
    return Cint(0)
end

# End the fork that makes the records of the program of before a load: no holder can take them.
function stop_free_record!(holder::Holder)
    pid = find_free_record(holder)
    pid == 0 || ccall(:kill, Cint, (Cint, Cint), pid, RC_SIGKILL)
    return nothing
end

# ── the requests ────────────────────────────────────────────────────────────

# Answer one request, or "" when the end of a fork answers it.
function handle_request(holder::Holder, words::Vector{String}, listener::Cint, connection::Cint)
    kind = words[1]
    if kind == "holder"
        below = listen_at(words[2])
        flush(stdout)
        pid = ccall(:fork, Cint, ())
        if pid == 0
            start_fork!(listener, connection)
            holder.name = words[3]
            serve_requests(holder, below)
            ccall(:_exit, Cvoid, (Cint,), 0)
        end
        ccall(:close, Cint, (Cint,), below)
        return string("status=ok\tpid=", pid)
    elseif kind == "record"
        pid = find_free_record(holder)
        if pid == 0
            pid = start_record!(holder, words[2], connection, listener)
            pid > 0 || return "status=failed\treason=no fork"
        else
            fork = holder.running[pid]
            holder.running[pid] = RunningFork(connection, fork.started, fork.kind, fork.out)
        end
        write_line(connection, string("status=started\tpid=", pid))
        return ""
    elseif kind == "compile" || kind == "run" || kind == "trace"
        calls = kind == "trace" ? popat!(words, 2) : ""
        out = kind == "compile" ? words[2] : ""
        isempty(out) || mkpath(out)
        sandbox, client = read_place(words[3])
        flush(stdout)
        started = time_ns()
        pid = ccall(:fork, Cint, ())
        if pid == 0
            no_sandbox = enter_sandbox!(sandbox, holder.folder)
            start_fork!(listener, connection)
            kind == "compile" ? run_compiler_child(holder, out, no_sandbox, client, words[4:end]) :
                                run_call_child(words[2], calls, no_sandbox, client, words[4], words[5:end])
        end
        pid > 0 || return "status=failed\treason=no fork"
        holder.running[pid] = RunningFork(connection, started, kind, out)
        write_line(connection, string("status=started\tpid=", pid))
        return ""
    elseif kind == "load"
        stop_free_record!(holder)
        return string("status=ok\t", show_facts(load_changes!(holder, words[2])))
    elseif kind == "calls"
        GC.enable(true)
        counts = read_calls!(holder, words[2], words[3:end])
        facts = add_memory!(freeze!(Dict{String, Int}()), "after_")
        return string("status=ok\tlists=", counts.lists, "\tcalls=", counts.calls, "\tunresolved=", counts.unresolved,
                      "\tcompiled=", counts.compiled, "\t", show_facts(facts))
    elseif kind == "memory"
        return string("status=ok\tpid=", getpid(), "\tprogram=", CHANGES_IMAGE[], "\t", show_facts(add_memory!(Dict{String, Int}(), "")))
    elseif kind == "stop"
        return "status=ok"
    end
    return string("status=failed\treason=the request ", kind, " is not known")
end

function serve_requests(holder::Holder, listener::Cint)
    println(holder.name, ": the holder ", getpid(), " waits")
    flush(stdout)
    while true
        reap_forks!(holder)
        wait_readable(listener, isempty(holder.running) ? 200 : 10) || continue
        connection = ccall(:accept4, Cint, (Cint, Ptr{Cvoid}, Ptr{Cvoid}, Cint), listener, C_NULL, C_NULL, HOLDER_SOCK_CLOEXEC)
        connection < 0 && continue
        words = String.(split(rc_read_line(connection), '\t'))
        answer = try
            Base.invokelatest(handle_request, holder, words, listener, connection)::String
        catch failure
            string("status=failed\treason=", show_failure(failure))
        end
        isempty(answer) && continue
        write_line(connection, answer)
        ccall(:close, Cint, (Cint,), connection)
        println(holder.name, ": ", join(words, ' '), " -> ", first(answer, 400))
        flush(stdout)
        words[1] == "stop" && return nothing
        words[1] == "load" && holder.is_recording && startswith(answer, "status=ok") &&
            start_record!(holder, joinpath(words[2], "record"), Cint(-1), listener)
    end
end

# The identity of the program of the root: the same for each process that loads the same package
# files, so a root that starts again takes the files of changes of the one before it.
function compute_root_identity()
    builds = sort!(String[string(id, ' ', Base.module_build_id(loaded)) for (id, loaded) in Base.loaded_modules])
    return bytes2hex(sha256(join(builds, '\n')))[1:16]
end

# The functions of this package that a holder and its forks run: the root compiles them before its
# freeze, so no fork compiles them again.
function warm_holder!()
    for signature in (Tuple{typeof(handle_request), Holder, Vector{String}, Cint, Cint}, Tuple{typeof(serve_requests), Holder, Cint},
                      Tuple{typeof(reap_forks!), Holder}, Tuple{typeof(load_changes!), Holder, String},
                      Tuple{typeof(rc_keep_parses!), Vector{Tuple{String, String}}},
                      Tuple{typeof(run_call_child), String, String, String, String, String, Vector{String}},
                      Tuple{typeof(run_compiler_child), Holder, String, String, String, Vector{String}}, Tuple{typeof(take_client!), String},
                      Tuple{typeof(finish_child), String}, Tuple{typeof(refresh_calls!), Holder, Vector{Any}},
                      Tuple{typeof(run_record_child), Holder, String}, Tuple{typeof(take_results!), String},
                      Tuple{typeof(rc_forget_results!), Nothing}, Tuple{typeof(rc_forget_results!), Set{UInt}},
                      Tuple{typeof(start_record!), Holder, String, Cint, Cint}, Tuple{typeof(stop_free_record!), Holder},
                      Tuple{typeof(rc_add_results!), Dict{UInt, Tuple{UInt, UInt}}, RcRecord},
                      Tuple{typeof(start_fork!), Cint, Cint}, Tuple{typeof(freeze!), Dict{String, Int}},
                      Tuple{typeof(enter_sandbox!), Int, String}, Tuple{typeof(redirect_to_file!), String},
                      Tuple{typeof(changes_restore), String}, Tuple{typeof(changes_install!), Module},
                      Tuple{typeof(install_with_keep!), Dict{String, Int}, Core.SimpleVector, UInt, Base.IdSet{Any}, String},
                      Tuple{typeof(compute_keep), UInt, Base.IdSet{Any}, SetGlobals, Vector{Any}},
                      Tuple{typeof(run_rounds!), Keep, Vector{Vector{RecordedCall}}, LackingCalls, LackingCalls, Vector{Any}, Vector{Any}, Int})
        precompile(signature)
    end
    return nothing
end

"""
    serve_root(socket, folder, store; name = "root", calls = nothing, options = ChildOptions(...), warm = () -> nothing,
               is_recording = true)

Make this process the root holder of a tree, and serve its requests at `socket` until `stop`. The
process has loaded its packages from their package files. Each package inside `folder` is tracked: a
compiler child takes the edits of its sources. The folder `store` takes the copy of the sources of
the root. `calls` is a folder with lists of calls (`read_calls!`). `warm` runs before the heap
freezes, so each fork has the code that it compiled. With `is_recording`, each holder makes the
missing records of the top-level expressions after each load.
"""
function serve_root(socket::String, folder::String, store::String; name::String = "root", calls::Union{String, Nothing} = nothing,
                    options::ChildOptions = ChildOptions(Sys.CPU_THREADS, Sys.CPU_THREADS, -1, 2500), warm = () -> nothing,
                    is_recording::Bool = true)
    Threads.nthreads(:default) + Threads.nthreads(:interactive) == 1 || error("a holder runs with one thread: --threads=1 --gcthreads=1,0")
    find_fork_functions!() || error("this Julia can not start a fork")
    HOLDER_NO_BUFFER[] = find_no_buffer_mode()
    RC_IN_TREE[] = true
    packages = find_packages_inside(folder)
    tracked = list_tracked(packages)
    snapshot = joinpath(store, "snapshot")
    chain_snapshot(tracked, snapshot)
    CHANGES_IMAGE[] = compute_root_identity()
    holder = Holder(name, folder, packages, snapshot, chain_projects(tracked), Dict{String, Vector{RecordedCall}}(),
                    Dict{String, RecordedCall}(), options, is_recording, Dict{Cint, RunningFork}())
    HOLDER[] = holder
    println(name, ": ", length(packages), " tracked packages with ", length(tracked), " files in ", folder)
    places = settle_places!(tracked)
    println(name, ": ", places.methods, " methods with a place, ", places.corrected, " corrected, ", places.lost, " in no expression")
    if calls !== nothing
        counts = read_calls!(holder, calls)
        println(name, ": ", counts.calls, " calls in ", counts.lists, " lists, ", counts.unresolved, " do not resolve, ", counts.compiled,
                " compiled here")
    end
    rc_warm()
    changes_warm()
    Base.invokelatest(warm_holder!)
    Base.invokelatest(warm)
    # The warm-up parses small files of its own.
    foreach(file -> delete!(RC_PARSED, file), setdiff(keys(RC_PARSED), first.(tracked)))
    flush(stdout)
    GC.gc(true)
    println(name, ": ", show_facts(add_memory!(freeze!(Dict{String, Int}()), "after_")))
    Base.invokelatest(serve_requests, holder, listen_at(socket))
    return nothing
end
