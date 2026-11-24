# The compiler server: a process that holds the program of the last snapshot
# of a store, applies each edit of the tracked sources, and stays. A client
# starts it with `julia -e 'using CompilerServer; CompilerServer.serve(socket)'`
# and talks to it over a Unix socket: one request per connection, one line each
# way. The requests:
#
#   apply <spec.toml>   the arguments of `rc_apply_tracked` and the trace
#   status              the world, the applies, the resident size
#   quit                the server exits
#
# The reply is `ok ...`, `refused <refusal file>` or `error <message>`. On stock
# Julia a server writes no image: the products of a store come from whole
# builds, and the server keeps the program of the sources that it applied.

const RC_AF_UNIX = Cint(1)
const RC_SOCK_STREAM = Cint(1)

# sockaddr_un: a family of two bytes, then the path in 108 bytes.
function rc_sockaddr(path::String)
    length(path) < 108 || error("rc: the socket path is too long: ", path)
    addr = zeros(UInt8, 110)
    addr[1] = UInt8(RC_AF_UNIX)
    copyto!(addr, 3, codeunits(path), 1, length(path))
    return addr
end

function rc_listen(path::String)
    rm(path; force = true)
    fd = ccall(:socket, Cint, (Cint, Cint, Cint), RC_AF_UNIX, RC_SOCK_STREAM, 0)
    fd < 0 && error("rc: socket: ", Libc.strerror())
    addr = rc_sockaddr(path)
    ccall(:bind, Cint, (Cint, Ptr{UInt8}, UInt32), fd, addr, length(addr)) == 0 ||
        error("rc: bind ", path, ": ", Libc.strerror())
    ccall(:listen, Cint, (Cint, Cint), fd, 4) == 0 || error("rc: listen: ", Libc.strerror())
    return fd
end

function rc_read_line(fd::Cint)
    line = UInt8[]
    byte = Ref{UInt8}(0)
    while length(line) < 1 << 16
        n = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, byte, 1)
        n == 1 || break
        byte[] == UInt8('\n') && break
        push!(line, byte[])
    end
    return String(line)
end

function rc_write_all(fd::Cint, text::String)
    data = codeunits(text)
    offset = 0
    while offset < length(data)
        n = ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, pointer(data, offset + 1), length(data) - offset)
        n > 0 || error("rc: write: ", Libc.strerror())
        offset += n
    end
    return nothing
end

rc_root_paths(roots) = Vector{Symbol}[isempty(root) ? Symbol[] : Symbol.(split(root, '.')) for root in roots]

function rc_resident_kb()
    for line in eachline("/proc/self/status")
        startswith(line, "VmRSS:") && return parse(Int, split(line)[2])
    end
    return 0
end

# The apply of the request `spec`, a TOML file with the arguments of
# `rc_apply_tracked` and the trace. The tracked packages of the old sources
# load first from their stored copies, when this process does not hold them
# yet (`rc_load_tracked`): a server that starts, and the process of a check.
# Each check of the apply then runs in a copy of the process (`rc_in_copy`).
function rc_apply_request(spec::String; keep_ledger::Bool = true)
    s = Base.parsed_toml(spec)
    old_files = String.(s["old_files"])
    old_roots = rc_root_paths(s["old_roots"])
    old_copies = String.(s["old_copies"])
    rc_load_tracked(old_files, old_roots, old_copies)
    RC_REACH_CHECK[] = get(s, "check_reach", false)::Bool
    RC_REQUEST[] = spec
    empty!(RC_ANSWERS)
    try
        state = rc_apply_tracked(old_files, old_roots, old_copies,
                                 String.(s["files"]), rc_root_paths(s["roots"]),
                                 String(s["old_reads"]), s["reads_out"], s["refusal_out"]; keep_ledger)
        haskey(s, "trace") && rc_precompile_trace(s["trace"])
        rc_report_new(state)
        # No image follows an apply on stock Julia: the program of the server
        # is the program of the new sources.
        RC_APPLY_OPEN[] = false
    finally
        RC_REQUEST[] = nothing
        empty!(RC_ANSWERS)
    end
    return nothing
end

function rc_dispatch(request::String, applies::Ref{Int})
    parts = split(request, ' '; limit = 2)
    command = parts[1]
    argument = length(parts) == 2 ? String(parts[2]) : ""
    if command == "apply"
        RC_APPLY_OPEN[] && error("rc: the server holds an apply that did not end")
        rc_apply_request(argument)
        applies[] += 1
        return "ok"
    elseif command == "status"
        return string("ok world=", Base.get_world_counter(), " applies=", applies[], " rss_kb=", rc_resident_kb())
    elseif command == "quit"
        return "ok"
    end
    return "error unknown request $request"
end

# Serve the requests on the Unix socket `socket` until `quit`.
function serve(socket::String)
    RC_APPLY_OPEN[] = false
    fd = rc_listen(socket)
    applies = Ref(0)
    println("rc: server ", ccall(:getpid, Cint, ()), " listens on ", socket)
    flush(stdout)
    while true
        client = ccall(:accept, Cint, (Cint, Ptr{Cvoid}, Ptr{Cvoid}), fd, C_NULL, C_NULL)
        client < 0 && error("rc: accept: ", Libc.strerror())
        request = rc_read_line(client)
        t0 = time()
        println("rc: request ", request)
        reply = try
            rc_dispatch(request, applies)
        catch e
            if e isa RcRefusal
                string("refused ", e.path)
            else
                showerror(stdout, e, catch_backtrace())
                println(stdout)
                string("error ", sprint(showerror, e))
            end
        end
        println("rc: reply ", reply, " in ", round(time() - t0; digits = 1), " s")
        flush(stdout)
        rc_write_all(client, reply * "\n")
        ccall(:close, Cint, (Cint,), client)
        startswith(request, "quit") && break
        # A request that fails in the middle of an apply leaves a program that
        # is not that of the last snapshot. The server exits, and the next
        # build starts a new one.
        if startswith(reply, "error") && RC_APPLY_OPEN[]
            println("rc: the server exits: its program holds an apply that did not end")
            break
        end
    end
    ccall(:close, Cint, (Cint,), fd)
    rm(socket; force = true)
    println("rc: server exits")
    flush(stdout)
    return nothing
end
