# The memory log of a build: a measure, which is off by default. When the
# environment variable `COMPILER_SERVER_MEMORY_LOG` names a file, each process
# of a build writes one line into that file at each step of its work
# (`memory_mark`), with the memory of the process at that time.
# `executable_build` takes the file as its option `memory_log` and gives it to
# each process that it starts. The script `bench/build_memory.jl` reads the log
# together with the sizes that the system reports for each process.
#
# The provider of a system image loads this file in a module of its own
# (`APART_PROVIDER_FILES`).
#
# The columns of a line, with a tab between them. A size is in bytes, and a
# time is in seconds:
#
#   pid                the process
#   time               the time of the mark (`time()`)
#   step               the name of the step that ended
#   resident           the resident anonymous memory of the process
#   peak               the largest resident size of the process up to now
#   lazy_free          the resident pages that the system can take back
#   live               the bytes that the collector counts as live
#   malloc_used        the bytes in use in the C allocator
#   malloc_free        the free bytes that the C allocator keeps
#   malloc_mapped      the bytes of the large blocks of the C allocator
#   jit                the bytes of the code that the process compiled
#   collector_seconds  the time of the collector up to now
#   collections        the count of the collections up to now
#   full_collections   and of them, the full ones
#
# With `COMPILER_SERVER_MEMORY_COLLECT=1`, a mark that allows it runs a full
# collection after its line and writes a second line, with ` [collected]` after
# the name of the step: `live` is then the data that the process needs. A
# collection changes the time and the memory of a build, so a build with it and
# a build without it are two measures.

const MEMORY_LOG_VARIABLE = "COMPILER_SERVER_MEMORY_LOG"
const MEMORY_COLLECT_VARIABLE = "COMPILER_SERVER_MEMORY_COLLECT"
const MEMORY_COLUMNS = ("pid", "time", "step", "resident", "peak", "lazy_free", "live", "malloc_used", "malloc_free",
                        "malloc_mapped", "jit", "collector_seconds", "collections", "full_collections")

# The file of the memory log of this process; empty when the log is off.
memory_log_file() = get(ENV, MEMORY_LOG_VARIABLE, "")

"""
    memory_mark(step::String; file = memory_log_file(), collect = true)

Write one line with the memory of this process into the memory log `file`, for
the step `step` that ended. With no log (`file` is empty), do nothing. With
`collect` and the collect mode of the log, a full collection and a second line
follow. A caller gives `collect = false` where a collection changes the work
that comes next: before a fork, and in a fork.
"""
function memory_mark(step::String; file::String = memory_log_file(), collect::Bool = true)
    isempty(file) && return nothing
    memory_write_line(file, step)
    if collect && get(ENV, MEMORY_COLLECT_VARIABLE, "0") == "1"
        GC.gc(true)
        memory_write_line(file, step * " [collected]")
    end
    return nothing
end

# `struct mallinfo2` of the GNU C library.
struct MemoryAllocatorInfo
    arena::Csize_t
    ordblks::Csize_t
    smblks::Csize_t
    hblks::Csize_t
    hblkhd::Csize_t
    usmblks::Csize_t
    fsmblks::Csize_t
    uordblks::Csize_t
    fordblks::Csize_t
    keepcost::Csize_t
end

# The bytes in use, the free bytes and the bytes of the large blocks of the C
# allocator of this process; zeros where the C library does not report them.
function memory_allocator()
    try
        info = ccall(:mallinfo2, MemoryAllocatorInfo, ())
        return (used = Int(info.uordblks), free = Int(info.fordblks), mapped = Int(info.hblkhd))
    catch
        return (used = 0, free = 0, mapped = 0)
    end
end

# The value of the line `key` of the file `file` of this process in `/proc`,
# in bytes; 0 where the system has no such file or line.
function memory_proc_bytes(file::String, key::String)
    try
        for line in eachline(string("/proc/self/", file))
            startswith(line, key) && return parse(Int, split(line)[2]) * 1024
        end
    catch
    end
    return 0
end

# One line of the log for the step `step`. The line goes to the file in one
# write at its end, so the lines of two processes do not mix.
function memory_write_line(file::String, step::String)
    allocator = memory_allocator()
    num = Base.gc_num()
    line = join((ccall(:getpid, Cint, ()), time(), replace(step, '\t' => ' ', '\n' => ' '),
                 memory_proc_bytes("status", "RssAnon:"), memory_proc_bytes("status", "VmHWM:"),
                 memory_proc_bytes("smaps_rollup", "LazyFree:"), Base.gc_live_bytes(), allocator.used, allocator.free,
                 allocator.mapped, Base.jit_total_bytes(), num.total_time / 1e9, num.pause, num.full_sweep), '\t')
    header = isfile(file) ? "" : string(join(MEMORY_COLUMNS, '\t'), '\n')
    open(io -> write(io, header, line, '\n'), file, "a")
    return nothing
end

# A writer of a package file runs the marks of its provider with the code of
# the package file of this package: it compiles no code of a mark itself.
precompile(memory_log_file, ())
precompile(memory_mark, (String,))
precompile(Core.kwcall, (@NamedTuple{collect::Bool}, typeof(memory_mark), String))
precompile(Core.kwcall, (@NamedTuple{file::String}, typeof(memory_mark), String))
precompile(memory_write_line, (String, String))
precompile(memory_allocator, ())
precompile(memory_proc_bytes, (String, String))
