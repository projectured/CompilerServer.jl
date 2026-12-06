# pg_fork.jl <case> [path of KernelModule.jl]: the content of before by a copy of the process. Part Y7 of step SY of
# the plan `test-project-builds.md`.
#
# The check of the written pages needs the bytes of each written page from before the evaluation. A `fork` gives a
# copy of the process that shares each page with it until one of the two writes the page. So the copy holds the
# content of before, and the system copies only the pages that the process writes.
#
# The script forks, clears the soft-dirty bits, evaluates the statement, reads the bits, sends the addresses of the
# pages with the bit to the copy, gets their content of before, and counts the words that differ. It prints the
# time of each step. The fork goes the way of the package (`rc_in_fork`).
#
# The cases are those of `pg_probe.jl`.
include(joinpath(@__DIR__, "pg_probe.jl"))

# The three steps of a fork of the package (`replay.jl`), written here again: the image of projectured holds the
# package of its build, which does not have each of them.

# The handle through which the JIT of this process writes new machine code, or -1.
function jit_handle()
    Threads.nthreads(:default) + Threads.nthreads(:interactive) == 1 || return Cint(-1)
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

# In the copy: give the handle of the JIT the memory of the copy, and end with the process that made the copy.
function become_copy!(handle::Cint, parent::Cint)
    own = @ccall open("/proc/self/mem"::Cstring, (Cint(0o2) | Cint(0o4010000) | Cint(0o2000000))::Cint; 0::Cint)::Cint
    (own >= 0 && ccall(:dup3, Cint, (Cint, Cint, Cint), own, handle, Cint(0o2000000)) == handle) || ccall(:_exit, Cvoid, (Cint,), 3)
    ccall(:close, Cint, (Cint,), own)
    @ccall prctl(Cint(1)::Cint; Culong(9)::Culong)::Cint
    ccall(:getppid, Cint, ()) == parent || ccall(:_exit, Cvoid, (Cint,), 4)
    return nothing
end

function read_all(fd::Cint, to::Ptr{UInt8}, bytes::Integer)
    done = 0
    while done < bytes
        count = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, to + done, bytes - done)
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || return false
        done += count
    end
    return true
end

function write_all(fd::Cint, from::Ptr{UInt8}, bytes::Integer)
    done = 0
    while done < bytes
        count = ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, from + done, bytes - done)
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || return false
        done += count
    end
    return true
end

# The work of the copy: read a count and that many addresses of pages, and answer the content of each page.
function keep(request::Cint, answer::Cint, addresses::Vector{UInt}, count::Vector{UInt})
    read_all(request, Ptr{UInt8}(pointer(count)), 8) || return 1
    read_all(request, Ptr{UInt8}(pointer(addresses)), 8 * count[1]) || return 2
    for i in 1:Int(count[1])
        write_all(answer, Ptr{UInt8}(addresses[i]), PAGE) || return 3
    end
    return 0
end

function make_pipe()
    ends = zeros(Cint, 2)
    ccall(:pipe, Cint, (Ptr{Cint},), ends) == 0 || error("pipe: ", Libc.strerror())
    return ends
end

# One round: the times in ms, and the counts.
function round_with_copy(G::Module, statement, handle::Cint)
    start, stop = RANGE[1], RANGE[2]
    pages = Int((stop - start) ÷ PAGE)
    bits = Vector{UInt64}(undef, pages)
    addresses = Vector{UInt}(undef, pages)
    count = UInt[0]
    page = Vector{UInt8}(undef, PAGE)
    request, answer = make_pipe(), make_pipe()
    was = GC.enable(false)
    parent = ccall(:getpid, Cint, ())
    t0 = time_ns()
    pid = ccall(:fork, Cint, ())
    if pid == 0
        become_copy!(handle, parent)
        ccall(:close, Cint, (Cint,), request[2])
        ccall(:close, Cint, (Cint,), answer[1])
        ccall(:_exit, Cvoid, (Cint,), keep(request[1], answer[2], addresses, count))
    end
    t1 = time_ns()
    pid > 0 || error("fork: ", Libc.strerror())
    ccall(:close, Cint, (Cint,), request[1])
    ccall(:close, Cint, (Cint,), answer[2])
    open(io -> write(io, "4"), "/proc/self/clear_refs", "w")
    t2 = time_ns()
    Core.eval(G, statement)
    t3 = time_ns()
    open("/proc/self/pagemap", "r") do io
        seek(io, (start ÷ PAGE) * 8)
        read!(io, bits)
    end
    t4 = time_ns()
    found = 0
    for index in 1:pages
        bits[index] & (UInt64(1) << 55) == 0 && continue
        found += 1
        addresses[found] = start + (index - 1) * PAGE
    end
    count[1] = found
    write_all(request[2], Ptr{UInt8}(pointer(count)), 8) || error("the copy does not take the count")
    write_all(request[2], Ptr{UInt8}(pointer(addresses)), 8 * found) || error("the copy does not take the addresses")
    differ = words = 0
    for i in 1:found
        read_all(answer[1], pointer(page), PAGE) || error("the copy does not answer the page ", i)
        now = Ptr{UInt}(addresses[i])
        before = Ptr{UInt}(pointer(page))
        changed = 0
        for k in 1:Int(PAGE ÷ WORD)
            changed += unsafe_load(now, k) != unsafe_load(before, k)
        end
        differ += changed > 0
        words += changed
    end
    t5 = time_ns()
    status = Ref{Cint}(0)
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
    t6 = time_ns()
    ccall(:close, Cint, (Cint,), request[2])
    ccall(:close, Cint, (Cint,), answer[1])
    GC.enable(was)
    ms(a, b) = round((b - a) / 1e6; digits = 2)
    return (fork = ms(t0, t1), clear = ms(t1, t2), statement = ms(t2, t3), read = ms(t3, t4), exchange = ms(t4, t5), wait = ms(t5, t6),
            total = ms(t0, t6), dirty = found, differ = differ, words = words, status = status[])
end

# A fork whose copy ends at once: the time of the fork and of the end of the copy, in ms.
function plain_fork()
    was = GC.enable(false)
    t0 = time_ns()
    pid = ccall(:fork, Cint, ())
    pid == 0 && ccall(:_exit, Cvoid, (Cint,), 0)
    t1 = time_ns()
    status = Ref{Cint}(0)
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
    t2 = time_ns()
    GC.enable(was)
    return round((t1 - t0) / 1e6; digits = 2), round((t2 - t1) / 1e6; digits = 2)
end

# The statement alone, with the clear and the read of the bits, and no copy: the time in ms.
function statement_alone(G::Module, statement)
    was = GC.enable(false)
    open(io -> write(io, "4"), "/proc/self/clear_refs", "w")
    t0 = time_ns()
    Core.eval(G, statement)
    t1 = time_ns()
    GC.enable(was)
    return round((t1 - t0) / 1e6; digits = 2)
end

function fork_main(case::String, arguments::Vector{String})
    handle = jit_handle()
    handle >= 0 || error("this process can not fork for a check")
    G, statement, after = startswith(case, "kernel") ? kernel_case(case, arguments[1]) : test_project_case(case)
    resident() = round(parse(Int, split(read("/proc/self/statm", String))[2]) * 4096 / 2^30; digits = 2)
    println("CASE ", case, ": image mapping ", round((RANGE[2] - RANGE[1]) / 2^20; digits = 1), " MB; the process has ", resident(), " GB resident")
    # Two rounds with no statement compile the code of the round.
    for _ in 1:2
        round_with_copy(G, :(nothing), handle)
    end
    for i in 1:5
        fork_ms, end_ms = plain_fork()
        println("  a fork whose copy ends at once: the fork ", fork_ms, " ms, the end of the copy ", end_ms, " ms")
    end
    r = round_with_copy(G, :(nothing), handle)
    println("  the statement `nothing` with a copy: ", r)
    for i in 1:3
        println("  the statement alone, round ", i, ": ", statement_alone(G, statement), " ms")
        r = round_with_copy(G, statement, handle)
        println("  the statement with a copy, round ", i, ": ", r)
    end
    line = after()
    isempty(line) || println("  ", line)
    println("  the process has ", resident(), " GB resident at its end")
    return nothing
end

fork_main(ARGS[1], ARGS[2:end])
