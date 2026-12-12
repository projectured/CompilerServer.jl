# A holder that makes a fork for each client that asks, and the fork belongs to the client.
#
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=ENV holder.jl SOCKET PACKAGE SUITE [--warm PART] [--threads N[,M]]
#
# The holder loads the test package PACKAGE and compiles the recorded calls of its lists, as the
# parent A of `copy_writes.jl` does. Then it waits at the socket SOCKET for the clients
# (`client.c`), one at a time. A client sends its three standard files, its control group, its set
# of cores, its score for the out-of-memory killer, its folder, its arguments and its
# environment. The holder makes a copy of itself by `fork`. The copy takes all that: it moves
# into the control group of the client, so the limits of the job of the client hold for it and not
# for the holder, and its standard files are those of the client. Then it does what the
# arguments ask:
#
#     show            print what the fork got, one `key=value` line for each fact
#     list            print the name of each part of the suite SUITE
#     part NAME       run the test part NAME of the suite SUITE
#     exit CODE       end with the exit code CODE
#     allocate MB     take MB megabytes of memory and write each page
#
# The holder waits for the end of the fork and answers its exit code to the client, or 128 plus
# the number of the signal that ended it. The request `stop` ends the holder.
#
# A fork writes its output through streams of the type `IOStream`, and the holder has streams of
# the event loop. So a fork compiles the code of its output. With `--warm PART`, the holder runs
# `show` and the part PART one time before it waits, with streams of the type of a fork that
# write to no file. Then the holder has that code, and a fork does not compile it.
#
# With a Julia that has `jl_reinit_forked_child` (the branch `fork-threads`), a fork calls it
# first: the fork then has its own event loop, signal listener, compiler file and random
# states. With `--threads N,M`, the fork then starts its threads with `jl_start_more_threads`,
# after it took the set of cores of the client: N threads of the default pool and M of the
# interactive pool, as the option `--threads=N,M` of Julia gives. The holder keeps its one
# thread.
#
# The holder and each fork use no event loop for this work: the socket, the copy and the
# standard files of the fork go through the system calls. The holder writes one line for each
# request to its own standard output: the microseconds of the `fork` call, and the answer.

const AF_UNIX = Cint(1)
const SOCK_STREAM = Cint(1)
const SOCK_CLOEXEC = Cint(0o2000000)
const SOL_SOCKET = Cint(1)
const SCM_RIGHTS = Cint(1)
const O_WRONLY = Cint(1)
const O_RDWR = Cint(2)
const O_SYNC = Cint(0o4010000)
const O_CLOEXEC = Cint(0o2000000)
const F_DUPFD_CLOEXEC = Cint(1030)

# The counts of threads of a fork (the default pool, the interactive pool), and the two functions
# of a Julia that can start a fork: null when this Julia does not have them.
const FORK_THREADS = Ref{Tuple{Int, Int}}((1, 0))
const REINIT = Ref{Ptr{Cvoid}}(C_NULL)
const ADD_THREADS = Ref{Ptr{Cvoid}}(C_NULL)

function find_fork_functions!()
    library = Base.Libc.Libdl.dlopen("libjulia-internal")
    for (place, name) in ((REINIT, :jl_reinit_forked_child), (ADD_THREADS, :jl_start_more_threads))
        found = Base.Libc.Libdl.dlsym(library, name; throw_error = false)
        place[] = found === nothing ? C_NULL : found
    end
    return REINIT[] != C_NULL && ADD_THREADS[] != C_NULL
end

const PACKAGE = Ref{Module}(Main)
const SUITE = Ref{Any}(nothing)

find_loaded(name::Symbol) = first(m for m in values(Base.loaded_modules) if nameof(m) === name)

# The calls of the recorded lists of the test package (`precompile/*.txt` in its folder).
function list_calls(package::Module)
    tool = find_loaded(:ProjecturedPrecompile)
    lists = joinpath(pkgdir(package), "precompile")
    calls = String[]
    isdir(lists) || return calls
    for file in sort!(readdir(lists; join = true))
        endswith(file, ".txt") && append!(calls, tool.read_recorded_calls(file))
    end
    return calls
end

# Compile each call in this process, as the compile ahead package compiles a recorded call.
function compile_calls!(calls::Vector{String}, package::Module)
    tool = find_loaded(:ProjecturedPrecompile).PrecompileModule
    modules = Dict{Symbol, Module}(nameof(loaded) => loaded for loaded in values(Base.loaded_modules))
    modules[nameof(package)] = package
    resolved = 0
    for call in calls
        tool._compile_recorded_call(package, modules, call) && (resolved += 1)
    end
    return resolved
end

# The file through which the compiler of Julia writes machine code into this process: the
# open file `/proc/PID/mem` of this process, or -1.
function find_code_file()
    target = string("/proc/", getpid(), "/mem")
    for name in readdir("/proc/self/fd")
        link = try
            readlink(joinpath("/proc/self/fd", name))
        catch
            continue
        end
        link == target && return parse(Cint, name)
    end
    return Cint(-1)
end

# A fork has the file of the holder at `code_file`, so its compiler would write into the memory
# of the holder. Put the memory of the fork there.
function take_code_file!(code_file::Cint)
    code_file >= 0 || return nothing
    own = @ccall open("/proc/self/mem"::Cstring, (O_RDWR | O_SYNC | O_CLOEXEC)::Cint; 0::Cint)::Cint
    (own >= 0 && ccall(:dup3, Cint, (Cint, Cint, Cint), own, code_file, O_CLOEXEC) == code_file) ||
        ccall(:_exit, Cvoid, (Cint,), 3)
    ccall(:close, Cint, (Cint,), own)
    return nothing
end

function listen_at(path::String)
    ncodeunits(path) < 108 || error("the path of the socket is too long")
    listener = ccall(:socket, Cint, (Cint, Cint, Cint), AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0)
    address = zeros(UInt8, 110)   # `struct sockaddr_un`: the family in two bytes, then the path
    address[1] = UInt8(AF_UNIX)
    copyto!(address, 3, codeunits(path), 1, ncodeunits(path))
    rm(path; force = true)
    (listener >= 0 && ccall(:bind, Cint, (Cint, Ptr{UInt8}, Cuint), listener, address, 110) == 0 &&
     ccall(:listen, Cint, (Cint, Cint), listener, 16) == 0) || error("the holder can not listen at ", path)
    return listener
end

function read_fully(fd::Cint, to::Ptr{UInt8}, bytes::Integer)
    got = 0
    while got < bytes
        n = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, to + got, bytes - got)
        n <= 0 && return false
        got += n
    end
    return true
end

struct Request
    files::NTuple{3, Cint}
    cgroup::String
    cores::Vector{UInt8}
    oom_score::String
    folder::String
    arguments::Vector{String}
    environment::Vector{String}
end

# Read the request of a client: the first message has the size of the payload and carries the
# three standard files of the client; the fields of the payload end with a zero byte each.
function read_request(connection::Cint)
    size = Ref{UInt32}(0)
    part = UInt[UInt(Base.unsafe_convert(Ptr{UInt32}, size)), 4]              # `struct iovec`
    control = zeros(UInt8, 64)
    message = UInt[0, 0, UInt(pointer(part)), 1, UInt(pointer(control)), 64, 0]   # `struct msghdr`
    got = GC.@preserve size part control message ccall(:recvmsg, Cssize_t, (Cint, Ptr{UInt}, Cint), connection, message, 0)
    got == 4 || return nothing
    words = reinterpret(Int32, control)
    # `struct cmsghdr`: the length in 8 bytes, the level, the type, then the files.
    (reinterpret(UInt, control)[1] == 16 + 3 * 4 && words[3] == SOL_SOCKET && words[4] == SCM_RIGHTS) || return nothing
    files = (Cint(words[5]), Cint(words[6]), Cint(words[7]))
    payload = Vector{UInt8}(undef, size[])
    read_fully(connection, pointer(payload), length(payload)) || return nothing
    fields = split(String(payload), '\0')
    length(fields) >= 6 || return nothing
    count = parse(Int, fields[5])
    return Request(files, String(fields[1]), hex2bytes(fields[2]), String(fields[3]), String(fields[4]),
                   String[String(field) for field in fields[6:5 + count]],
                   String[String(field) for field in fields[6 + count:end] if !isempty(field)])
end

function write_text(path::String, text::String)
    fd = @ccall open(path::Cstring, (O_WRONLY | O_CLOEXEC)::Cint; 0::Cint)::Cint
    fd < 0 && return false
    ok = ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), fd, text, ncodeunits(text)) == ncodeunits(text)
    ccall(:close, Cint, (Cint,), fd)
    return ok
end

# The number of the buffer mode "none" of a stream of Julia. A stream for the standard error
# has that mode from its start, and the mode is the field `bm` of `ios_t`, at the byte 16.
const NO_BUFFER = Ref{Cint}(-1)

function find_no_buffer_mode()
    stream = fdio(2)
    return GC.@preserve stream unsafe_load(Ptr{Cint}(pointer(stream.ios) + 16))
end

# A stream of Julia for the standard file `fd` that writes each output at once with a system
# call, and uses no event loop. The stream has a copy of the descriptor, as the standard
# streams of Julia have from the start: a block of `redirect_stdout` puts another file at `fd`,
# and its end puts the file of the stream back there.
function open_standard(fd::Integer)
    copy = @ccall fcntl(fd::Cint, F_DUPFD_CLOEXEC::Cint; 3::Cint)::Cint
    copy >= 0 || error("the fork can not copy its standard file $(fd)")
    stream = fdio(copy, true)
    ccall(:ios_bufmode, Cint, (Ptr{Cvoid}, Cint), stream.ios, NO_BUFFER[])
    return stream
end

# The fork takes what the client sent. Answers the facts that did not work, as a text.
function take_request!(request::Request)
    faults = String[]
    # The control group first: each page that the fork writes after the move counts for the
    # job of the client.
    if !isempty(request.cgroup)
        write_text(string("/sys/fs/cgroup", request.cgroup, "/cgroup.procs"), string(ccall(:getpid, Cint, ()))) ||
            push!(faults, "the fork did not move into the control group of the client")
    end
    for (fd, file) in zip(0:2, request.files)
        ccall(:dup2, Cint, (Cint, Cint), file, fd) == fd || push!(faults, string("the standard file ", fd, " is not that of the client"))
        ccall(:close, Cint, (Cint,), file)
    end
    isempty(request.cores) ||
        ccall(:sched_setaffinity, Cint, (Cint, Csize_t, Ptr{UInt8}), 0, length(request.cores), request.cores) == 0 ||
        push!(faults, "the fork did not take the cores of the client")
    isempty(request.oom_score) || write_text("/proc/self/oom_score_adj", request.oom_score) ||
        push!(faults, "the fork did not take the score of the client for the out-of-memory killer")
    ccall(:chdir, Cint, (Cstring,), request.folder) == 0 || push!(faults, "the fork is not in the folder of the client")
    ccall(:clearenv, Cint, ())
    for entry in request.environment
        key, value = split(entry, '='; limit = 2)
        ccall(:setenv, Cint, (Cstring, Cstring, Cint), key, value, 1)
    end
    empty!(ARGS)
    append!(ARGS, request.arguments)
    redirect_stdin(open_standard(0))
    redirect_stdout(open_standard(1))
    redirect_stderr(open_standard(2))
    return faults
end

function first_line(path::String)
    return try
        String(strip(first(eachline(path))))
    catch
        ""
    end
end

# What the fork got, for the check of the measure.
function show_facts()
    for fd in 0:2
        name = ccall(:ttyname, Cstring, (Cint,), fd)
        println("terminal", fd, "=", ccall(:isatty, Cint, (Cint,), fd), " ", name == C_NULL ? "" : unsafe_string(name))
    end
    println("folder=", pwd())
    println("arguments=", join(ARGS, " "))
    println("mark=", get(ENV, "CLIENT_FORK_MARK", ""))
    println("environment=", length(ENV))
    println("cgroup=", replace(first_line("/proc/self/cgroup"), r"^0::" => ""))
    println("cores=", match(r"Cpus_allowed_list:\s*(\S+)", read("/proc/self/status", String))[1])
    println("oom_score=", first_line("/proc/self/oom_score_adj"))
    println("threads=", Threads.nthreads(), ",", Threads.nthreads(:interactive))
    return Cint(0)
end

function run_named_part(name::String)
    tests = PACKAGE[]
    index = findfirst(entry -> entry.part.name == name, SUITE[])
    if index === nothing
        println(stderr, "the suite has no part ", name)
        return Cint(2)
    end
    entry = SUITE[][index]
    record = tests.run_part(entry.part; suite = entry.suite)
    return (record.fail == 0 && record.error == 0) ? Cint(0) : Cint(1)
end

# Take `megabytes` of memory in pieces of 16 MB, and write each page.
function allocate(megabytes::Int)
    kept = Vector{UInt8}[]
    for piece in 1:cld(megabytes, 16)
        bytes = Vector{UInt8}(undef, 16 << 20)
        for at in 1:4096:length(bytes)
            bytes[at] = 0x01
        end
        push!(kept, bytes)
        piece % 16 == 0 && println("allocated ", 16 * piece, " MB")
    end
    println("the fork holds ", 16 * length(kept), " MB")
    return Cint(0)
end

# Run `show` and the part `name` one time in this process, with standard streams of the type
# that a fork has. The standard files of this process stay as they are.
function warm_output!(name::String)
    streams = (open("/dev/null", "w"), open("/dev/null", "w"))
    before = (stdout, stderr)
    Base._redirect_io_global(streams[1], 1)
    Base._redirect_io_global(streams[2], 2)
    try
        show_facts()
        run_named_part(name)
    finally
        Base._redirect_io_global(before[1], 1)
        Base._redirect_io_global(before[2], 2)
        foreach(close, streams)
    end
    return nothing
end

function run_request(arguments::Vector{String})
    isempty(arguments) && return Cint(0)
    arguments[1] == "show" && return show_facts()
    arguments[1] == "list" && return (foreach(entry -> println(entry.part.name), SUITE[]); Cint(0))
    arguments[1] == "part" && return run_named_part(arguments[2])
    arguments[1] == "exit" && return parse(Cint, arguments[2])
    arguments[1] == "allocate" && return allocate(parse(Int, arguments[2]))
    println(stderr, "the request ", arguments[1], " is not known")
    return Cint(2)
end

# The work of the fork. It does not return.
function run_fork(request::Request, connection::Cint, listener::Cint, parent::Cint, code_file::Cint)
    code = Cint(1)
    try
        if REINIT[] == C_NULL
            take_code_file!(code_file)
        else
            answer = ccall(REINIT[], Cint, ())
            answer == 0 || error("jl_reinit_forked_child answers $(answer)")
        end
        ccall(:close, Cint, (Cint,), connection)
        ccall(:close, Cint, (Cint,), listener)
        # The fork ends when the holder ends.
        @ccall prctl(1::Cint; 9::Culong)::Cint
        ccall(:getppid, Cint, ()) == parent || ccall(:_exit, Cvoid, (Cint,), 1)
        faults = take_request!(request)
        foreach(fault -> println(stderr, fault), faults)
        ccall(:jl_gc_enable, Cint, (Cint,), 1)
        if FORK_THREADS[] != (1, 0)
            answer = ccall(ADD_THREADS[], Cint, (Int16, Int16), FORK_THREADS[][1], FORK_THREADS[][2])
            answer == 0 || error("jl_start_more_threads answers $(answer)")
        end
        code = Base.invokelatest(run_request, request.arguments)::Cint
    catch failure
        text = try
            string("the fork failed: ", sprint(showerror, failure, catch_backtrace()), "\n")
        catch
            "the fork failed\n"
        end
        ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), 2, text, ncodeunits(text))
    end
    ccall(:_exit, Cvoid, (Cint,), code)
end

function serve_clients(listener::Cint, code_file::Cint)
    parent = ccall(:getpid, Cint, ())
    served = 0
    while true
        connection = ccall(:accept4, Cint, (Cint, Ptr{Cvoid}, Ptr{Cvoid}, Cint), listener, C_NULL, C_NULL, SOCK_CLOEXEC)
        connection < 0 && continue
        request = read_request(connection)
        if request === nothing
            ccall(:close, Cint, (Cint,), connection)
            continue
        end
        stop = request.arguments == ["stop"]
        code = Ref{Int32}(0)
        micros = 0
        if !stop
            started = time_ns()
            pid = ccall(:fork, Cint, ())
            pid == 0 && run_fork(request, connection, listener, parent, code_file)
            micros = (time_ns() - started) ÷ 1000
            status = Ref{Cint}(0)
            if pid < 0 || ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0) != pid
                code[] = 126
            else
                signal = status[] & 0x7f
                code[] = signal == 0 ? (status[] >> 8) & 0xff : 128 + signal
            end
        end
        foreach(file -> ccall(:close, Cint, (Cint,), file), request.files)
        ccall(:write, Cssize_t, (Cint, Ptr{Int32}, Csize_t), connection, code, 4)
        ccall(:close, Cint, (Cint,), connection)
        served += 1
        println("request ", served, ": ", join(request.arguments, " "), "; the fork call took ", micros, " us; the answer is ", code[])
        flush(stdout)
        stop && break
    end
    return nothing
end

function main(arguments::Vector{String})
    path, package, suite_name = arguments[1], arguments[2], arguments[3]
    seconds = @elapsed Core.eval(Main, Expr(:using, Expr(:., Symbol(package))))
    tests = Base.invokelatest(getglobal, Main, Symbol(package))::Module
    PACKAGE[] = tests
    println("the load of ", package, " took ", round(seconds; digits = 1), " s")
    warm_at = findfirst(==("--warm"), arguments)
    warm = warm_at === nothing ? "" : arguments[warm_at + 1]
    threads_at = findfirst(==("--threads"), arguments)
    counts = threads_at === nothing ? [1] : parse.(Int, split(arguments[threads_at + 1], ','))
    FORK_THREADS[] = (counts[1], length(counts) > 1 ? counts[2] : 0)
    Base.invokelatest(prepare_and_serve, path, tests, suite_name, warm)
    return nothing
end

function prepare_and_serve(path::String, tests::Module, suite_name::String, warm::String)
    SUITE[] = tests.list_parts(getglobal(tests, Symbol(suite_name)); level = :fast)
    calls = list_calls(tests)
    seconds = @elapsed resolved = compile_calls!(calls, tests)
    println(length(calls), " recorded calls, ", resolved, " resolve, in ", round(seconds; digits = 1), " s; ", length(SUITE[]), " parts")
    # Compile the work of a fork in the holder, so that no fork compiles it.
    for signature in (Tuple{typeof(run_fork), Request, Cint, Cint, Cint, Cint}, Tuple{typeof(take_request!), Request},
                      Tuple{typeof(take_code_file!), Cint},
                      Tuple{typeof(run_request), Vector{String}}, Tuple{typeof(show_facts)}, Tuple{typeof(run_named_part), String},
                      Tuple{typeof(allocate), Int}, Tuple{typeof(read_request), Cint}, Tuple{typeof(open_standard), Int})
        precompile(signature)
    end
    NO_BUFFER[] = find_no_buffer_mode()
    has_fork_functions = find_fork_functions!()
    has_fork_functions || FORK_THREADS[] == (1, 0) || error("this Julia can not start threads in a fork")
    println("a fork ", has_fork_functions ? "calls jl_reinit_forked_child" : "takes its compiler file", " and runs with ",
            FORK_THREADS[][1], " thread(s) of the default pool and ", FORK_THREADS[][2], " of the interactive pool")
    if !isempty(warm)
        seconds = @elapsed warm_output!(warm)
        println("the holder ran `show` and the part ", warm, " in ", round(seconds; digits = 2), " s")
    end
    listener = listen_at(path)
    GC.gc(true)
    GC.gc(true)
    # The holder collects no more: a collection writes the pages that the forks share.
    GC.enable(false)
    code_file = find_code_file()
    println("the holder ", ccall(:getpid, Cint, ()), " waits at ", path, "; the file of its compiler is ", code_file)
    flush(stdout)
    serve_clients(listener, code_file)
    rm(path; force = true)
    println("the holder ends")
    return nothing
end

main(ARGS)
