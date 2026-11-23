# A gate for the fork of a loaded process: does a fork of a Julia process work
# when parent and child both compile new code?
#
#   julia --threads=1 --gcthreads=1,0 test/gates/fork_compile.jl <mode> <empty dir>
#
# mode "repair": the child gives the handle of the JIT for `/proc/self/mem` its
# own memory before it does other work. The gate passes when the last line
# says 0 bad rounds and 0 wrong functions.
# mode "plain": a fork and nothing more, to show the fault: on Linux the JIT
# writes new code through a handle that it opened at its start, and after a fork
# that handle still names the memory of the parent. The children fail with an
# illegal instruction, and the parent ends with a segmentation fault.
mode, dir = ARGS
function jit_memory_handle()
    me = getpid()
    for f in readdir("/proc/self/fd")
        target = try readlink("/proc/self/fd/$f") catch; continue end
        target == "/proc/$me/mem" && return parse(Cint, f)
    end
    return Cint(-1)
end
warm(x) = x + 1
warm(1)
const HANDLE = jit_memory_handle()
println("PROBE the handle of the JIT for the memory of its process: ", HANDLE)
value(i, n, m) = (y = i; for j in 1:n; y = y * m + j; end; y)
function compile_new(tag, k, extra, m)
    s = 0
    for i in 1:30
        f = Core.eval(Main, :($(Symbol(tag, "_", k, "_", i))(x) = (y = x; for j in 1:$(i + extra); y = y * $m + j; end; y)))
        s += Base.invokelatest(f, i)
    end
    return s
end
const WANT_CHILD = sum(value(i, i + 3, 3) for i in 1:30)
const WANT_PARENT = sum(value(i, i + 5, 5) for i in 1:30)
function main()
    bad = 0
    for k in 1:40
        pid = ccall(:fork, Cint, ())
        if pid == 0
            if mode == "repair" && HANDLE >= 0
                new = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", 0o2 | 0o4010000 | 0o2000000)
                ccall(:dup3, Cint, (Cint, Cint, Cint), new, HANDLE, 0o2000000)
                ccall(:close, Cint, (Cint,), new)
            end
            try
                s = compile_new("c", k, 3, 3)
                GC.gc()
                open(io -> print(io, s), joinpath(dir, "child-$k.txt"), "w")
            catch e
                open(io -> showerror(io, e), joinpath(dir, "child-$k.err"), "w")
            end
            ccall(:_exit, Cvoid, (Cint,), 0)
        end
        p = compile_new("p", k, 5, 5)
        status = Ref{Cint}(0)
        ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
        file = joinpath(dir, "child-$k.txt")
        c = isfile(file) ? read(file, String) : "no answer"
        ok = p == WANT_PARENT && c == string(WANT_CHILD) && status[] == 0
        ok || (bad += 1; bad <= 5 && println("PROBE round ", k, ": parent ", p == WANT_PARENT ? "right" : "WRONG", ", child ", c == string(WANT_CHILD) ? "right" : c, ", exit status of the child ", status[]))
    end
    # The code that the parent compiled in each round must still be its own.
    again = 0
    for k in 1:40, i in 1:30
        f = getglobal(Main, Symbol("p_", k, "_", i))
        Base.invokelatest(f, i) == value(i, i + 5, 5) || (again += 1)
    end
    println("PROBE mode ", mode, ": ", bad, " bad rounds of 40; ", again, " of 1200 functions of the parent give a wrong value after all rounds")
end
main()
