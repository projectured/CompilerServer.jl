# What a copy of a process by `fork` writes, by kind.
#
#     julia --startup-file=no --threads=1 --gcthreads=1,0 copy_writes.jl OUT toy
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=ENV copy_writes.jl OUT suite PACKAGE SUITE
#           [--limit N] [--only REGEX] [--skip REGEX] [--cold SETTING|none] [--warm]
#           [--ways WAY,...] [--edit Module.Path@file:line]... [--frozen [--trim] [--hold]]
#           [--load [--chain] [--pairs]] [--empty-leaf]
#
# The parent process P loads the program. For each part and each setting, P makes two copies
# of itself, one after the other:
#
#   T  the twin: it runs nothing, so it holds each page as it was at the copy;
#   C  the copy that runs the part.
#
# After the part, P reads the page map of C. A page that C has alone (the bit "exclusive" of
# /proc/PID/pagemap) is memory of its own: C wrote it, or C got it new. For a page that
# existed at the copy, P compares the content of C with the content of T, word by word, and
# gives each word that differs a kind. T and C answer one question of P about the pools of
# the collector: the cell and the cell size at an address.
#
# With `--warm`, P also makes a middle process M for each part. M runs the part one time, so M
# holds the compiled code and the state of the part. Then M does the measure above with copies
# of itself.
#
# `--ways` names the ways in which a parent gets the compiled code before its copies:
#
#   each_ran     a middle process for each part runs the part one time (the same as `--warm`);
#   each_traced  a middle process for each part compiles the calls that a copy of it compiled
#                while the copy ran the part with a trace; no part runs in the middle process;
#   all_traced   one parent A, a copy of P, compiles the traced calls of all parts;
#   all_list     one parent A compiles the recorded lists of the test package.
#
# A compiles each call as the compile ahead package of projectured-julia compiles a recorded
# call. Then A measures a copy of itself for each part. Each `--edit` gives one more process E,
# a copy of A: E evaluates again the definition that starts at `file:line` in the module
# `Module.Path`, compiles the calls again, and measures a copy of itself for each part. Before
# that, A measures for each edit a copy of itself that only evaluates the definition, so the rows
# `apply_WAY_SETTING` give what the apply of an edit writes with no compile after it. `--load`
# needs the package CompilerServer on the load path: for each edit, a compiler child, a copy of A,
# applies the edit, compiles the ended code again and writes a file of changes when it exits; a
# new process links the file; a copy of A that only loads the file gives the rows
# `load_WAY_SETTING`; and a holder B, a copy of A, loads the file and measures a copy of itself
# for each part (`load-WAY-K.tsv`). The holder evaluates no definition and compiles nothing.
# `--chain` then gives the holder of each edit but the last one a compiler child of its own for the
# next edit, and a holder C, a copy of that holder, loads the file of that child and measures a
# copy of itself for each part (`chain-WAY-K.tsv`). `--pairs` makes A measure two copies of itself
# that each load a file of changes, as two holders with one parent: the rows `pair_WAY_SETTING`
# give the pages that each has alone, with equal content and with other content.
# `--empty-leaf` needs `--frozen`: A empties the leaf cache of the dispatch before its freeze, so
# a copy of A that inserts a method finds an empty cache.
# `--cold none` measures no copy that compiles. `--frozen` needs a Julia with `jl_gc_freeze`: A then also
# freezes its heap and measures a copy of itself for each part again, and each E freezes its heap
# after its compile. `--trim` then gives the free pages of the heap of `malloc` of A back to the
# system before each copy, and measures a copy for each part again. `--hold` then also takes each
# free chunk of that heap with a `malloc` before each copy, and measures a copy for each part again.
#
# The mode `toy` needs no project: it measures five small actions in a process with about
# 200 MB of small objects. The mode `suite` measures the fast parts of a test suite that
# gives `list_parts`, `run_part` and `TestPart`, as the test packages of projectured-julia do.
#
# Outputs in OUT: `rows.tsv` (one row for each setting and part), `fields.tsv` (the words that
# changed inside an object of the parent, by type and field), `summary.txt`, and with `--warm`
# one file `warm-N.tsv` for each part. The ways write `traced-N.tsv` for each part, `all-WAY.tsv`
# for the parent A, and `edit-WAY-K.tsv` for each edit. `report.py` makes the tables from them.

const PAGE = UInt(4096)
const GC_PAGE = UInt(1) << 14
const PM_SOFT_DIRTY = UInt64(1) << 55
const PM_EXCLUSIVE = UInt64(1) << 56
const PM_FILE = UInt64(1) << 61
const PM_SWAP = UInt64(1) << 62
const PM_PRESENT = UInt64(1) << 63
const O_RDONLY = Cint(0)
const O_WRONLY = Cint(1)
const O_RDWR = Cint(2)
const O_SYNC = Cint(0o4010000)
const O_CLOEXEC = Cint(0o2000000)
const TAG_MASK = ~UInt(15)
const SMALL_LIMIT = UInt(64 << 4)
const SMALL_TYPEOF = cglobal(:jl_small_typeof, Ptr{Cvoid})
const DATATYPE_TAG = unsafe_load(Ptr{UInt}(pointer_from_objref(Int)) - 8) & TAG_MASK
const TYPENAME_ADDRESS = UInt(pointer_from_objref(Core.TypeName))
const BUFFER_TAG = try
    (UInt(cglobal(:_jl_buff_tag, UInt)) + 8 + 15) & TAG_MASK
catch
    UInt(1)
end
@assert fieldname(DataType, 1) === :name && fieldoffset(DataType, 1) == 0

# ---------------------------------------------------------------- the two copies

# The handle through which the JIT writes machine code (`/proc/PID/mem`), or -1.
function jit_handle()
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

function copy_start!(handle::Cint, parent::Cint)
    if handle >= 0
        own = @ccall open("/proc/self/mem"::Cstring, (O_RDWR | O_SYNC | O_CLOEXEC)::Cint; 0::Cint)::Cint
        (own >= 0 && ccall(:dup3, Cint, (Cint, Cint, Cint), own, handle, O_CLOEXEC) == handle) ||
            ccall(:_exit, Cvoid, (Cint,), 3)
        ccall(:close, Cint, (Cint,), own)
    end
    @ccall prctl(1::Cint; 9::Culong)::Cint
    ccall(:getppid, Cint, ()) == parent || ccall(:_exit, Cvoid, (Cint,), 4)
    return nothing
end

function clear_soft_dirty()
    fd = @ccall open("/proc/self/clear_refs"::Cstring, (O_WRONLY | O_CLOEXEC)::Cint; 0::Cint)::Cint
    fd < 0 && return false
    ok = ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), fd, "4", 1) == 1
    ccall(:close, Cint, (Cint,), fd)
    return ok
end

# Seven counters of the process, into `buffer` from the slot `at`.
function snap!(buffer::Ptr{Int64}, at::Int)
    n = Base.gc_num()
    unsafe_store!(buffer, Int64(n.pause), at)
    unsafe_store!(buffer, Int64(n.full_sweep), at + 1)
    unsafe_store!(buffer, Int64(ccall(:jl_jit_total_bytes, Csize_t, ())), at + 2)
    m = ccall(:mallinfo2, NTuple{10, Csize_t}, ())
    unsafe_store!(buffer, Int64(m[1] + m[5]), at + 3)
    unsafe_store!(buffer, Int64(m[8] + m[5]), at + 4)
    unsafe_store!(buffer, Int64(time_ns()), at + 5)
    unsafe_store!(buffer, Int64(Base.gc_live_bytes()), at + 6)
    return nothing
end

# Answer each question of P: the cell of the pool that holds an address, and its size.
function serve(request::Cint, answer::Cint, buffer::Ptr{Int64})
    words = Ptr{UInt}(buffer)
    while ccall(:read, Cssize_t, (Cint, Ptr{UInt}, Csize_t), request, words, 8) == 8
        unsafe_store!(words, UInt(0), 3)
        cell = ccall(:jl_gc_find_taggedvalue_pool, Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{UInt}),
                     Ptr{Cvoid}(unsafe_load(words)), words + 16)
        unsafe_store!(words, UInt(cell), 2)
        ccall(:write, Cssize_t, (Cint, Ptr{UInt}, Csize_t), answer, words + 8, 16) == 16 || break
    end
    return nothing
end

# The work of C after its start: the part, its counters, then the answers.
function copy_body(@nospecialize(runner), no_full::Bool, request::Cint, answer::Cint, buffer::Ptr{Int64})
    ccall(:jl_gc_enable, Cint, (Cint,), 1)
    before = no_full ? ccall(:jl_gc_enable_auto_full_collection, Cint, (Cint,), 0) : Cint(1)
    clear_soft_dirty()
    snap!(buffer, 1)
    result = try
        Base.invokelatest(runner)::NTuple{6, Int64}
    catch
        (Int64(-1), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
    end
    snap!(buffer, 9)
    for i in 1:6
        unsafe_store!(buffer, result[i], 16 + i)
    end
    ccall(:write, Cssize_t, (Cint, Ptr{Int64}, Csize_t), answer, buffer, 24 * 8)
    serve(request, answer, buffer)
    return before
end

# ---------------------------------------------------------------- the read of a copy

struct Region
    low::UInt
    high::UInt
    permissions::String
    path::String
end

function read_regions(pid::Integer)
    regions = Region[]
    for line in eachline(string("/proc/", pid, "/maps"))
        fields = split(line; limit = 6)
        bounds = split(fields[1], '-')
        path = length(fields) >= 6 ? String(strip(fields[6])) : ""
        push!(regions, Region(parse(UInt, bounds[1]; base = 16), parse(UInt, bounds[2]; base = 16),
                              String(fields[2]), path))
    end
    return regions
end

function region_kind(region::Region)
    path = region.path
    if isempty(path)
        return occursin('x', region.permissions) ? "jit" : "anon"
    elseif path == "[heap]"
        return "malloc"
    elseif startswith(path, "[stack")
        return "stack"
    elseif startswith(path, "[")
        return "system"
    elseif startswith(path, "/memfd") || startswith(path, "/dev/shm") || startswith(path, "/proc/")
        return "jit"
    elseif occursin("/compiled/", path) || occursin("sys.so", path) || occursin("/sys-", path)
        return "image"
    else
        return "library"
    end
end

function read_fully(fd::Cint, to::Ptr, bytes::Integer)
    got = 0
    while got < bytes
        n = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, Ptr{UInt8}(to) + got, bytes - got)
        n <= 0 && return false
        got += n
    end
    return true
end

mutable struct Side
    pid::Cint
    request::Cint
    answer::Cint
    memory::Cint
    pagemap::Cint
    gc_page::UInt
    base::UInt
    cell_size::UInt
    types::Dict{UInt, Bool}
    words::Vector{UInt}
end

function Side(pid::Cint, request::Cint, answer::Cint)
    memory = @ccall open(string("/proc/", pid, "/mem")::Cstring, (O_RDONLY | O_CLOEXEC)::Cint; 0::Cint)::Cint
    pagemap = @ccall open(string("/proc/", pid, "/pagemap")::Cstring, (O_RDONLY | O_CLOEXEC)::Cint; 0::Cint)::Cint
    (memory >= 0 && pagemap >= 0) || error("the memory of the copy ", pid, " can not be read")
    return Side(pid, request, answer, memory, pagemap, typemax(UInt), 0, 0, Dict{UInt, Bool}(), zeros(UInt, 3))
end

function close_side!(side::Side)
    for fd in (side.request, side.answer, side.memory, side.pagemap)
        ccall(:close, Cint, (Cint,), fd)
    end
    ccall(:kill, Cint, (Cint, Cint), side.pid, 9)
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), side.pid, C_NULL, 0)
    return nothing
end

# A cell of the pool page that holds `address`, and the cell size; (0, 0) outside a pool.
function pool_layout(side::Side, address::UInt)
    gc_page = address & ~(GC_PAGE - 1)
    if gc_page != side.gc_page
        side.words[1] = gc_page + (GC_PAGE >> 1)
        ccall(:write, Cssize_t, (Cint, Ptr{UInt}, Csize_t), side.request, side.words, 8) == 8 ||
            error("the copy ", side.pid, " takes no question")
        read_fully(side.answer, pointer(side.words, 2), 16) || error("the copy ", side.pid, " gives no answer")
        side.gc_page, side.base, side.cell_size = gc_page, side.words[2], side.words[3]
    end
    return side.base, side.cell_size
end

function cell_of(side::Side, address::UInt)
    base, size = pool_layout(side, address)
    base == 0 && return UInt(0)
    gc_page = address & ~(GC_PAGE - 1)
    cell = address >= base ? base + ((address - base) ÷ size) * size :
           base - (((base - address) + size - 1) ÷ size) * size
    return (cell >= gc_page && cell + size <= gc_page + GC_PAGE) ? cell : UInt(0)
end

function word_at(side::Side, address::UInt)
    (PAGE <= address < UInt(1) << 47) || return UInt(0)
    word = Ref{UInt}(0)
    got = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), side.memory, word, 8, Int64(address))
    return got == 8 ? word[] : UInt(0)
end

# Whether `header` is the header of an object: its tag names a type of that process.
function is_object_header(side::Side, header::UInt)
    tag = header & TAG_MASK
    tag == BUFFER_TAG && return true
    tag < SMALL_LIMIT && return unsafe_load(SMALL_TYPEOF, tag ÷ 8 + 1) != C_NULL
    return get!(side.types, tag) do
        (word_at(side, tag - 8) & TAG_MASK) == DATATYPE_TAG || return false
        name = word_at(side, tag)
        name != 0 && (word_at(side, name - 8) & TAG_MASK) == TYPENAME_ADDRESS
    end
end

const TYPE_LABELS = Dict{UInt, Any}()
const SELF_MEMORY = Ref(Cint(-1))

# A word of this process, read through the system: a wrong address gives 0 and no fault.
function self_word(address::UInt)
    (PAGE <= address < UInt(1) << 47) || return UInt(0)
    SELF_MEMORY[] < 0 && (SELF_MEMORY[] = @ccall open("/proc/self/mem"::Cstring, (O_RDONLY | O_CLOEXEC)::Cint; 0::Cint)::Cint)
    word = Ref{UInt}(0)
    got = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), SELF_MEMORY[], word, 8, Int64(address))
    return got == 8 ? word[] : UInt(0)
end

const FLAGS_OFFSET = UInt(fieldoffset(DataType, findfirst(==(:flags), fieldnames(DataType))))
const CONCRETE_FLAG = UInt(0x0002)
is_concrete_at(address::UInt) = (self_word(address + FLAGS_OFFSET) & CONCRETE_FLAG) != 0

# The type that the tag named in the twin, as an object of this process. `missing` when the tag
# names no concrete type of this process. A word in a free cell can look like a header and name
# a type that the collector freed. A concrete type stays in the cache of its name, so the
# collector never frees it, and only a concrete type is safe to ask.
function type_of_tag(tag::UInt, twin::Side)
    tag == BUFFER_TAG && return nothing
    if tag < SMALL_LIMIT
        small = unsafe_load(SMALL_TYPEOF, tag ÷ 8 + 1)
        return small == C_NULL ? missing : unsafe_pointer_to_objref(small)
    end
    haskey(TYPE_LABELS, tag) && return TYPE_LABELS[tag]
    name = word_at(twin, tag)
    same = name != 0 && (self_word(tag - 8) & TAG_MASK) == DATATYPE_TAG && self_word(tag) == name &&
           (self_word(name - 8) & TAG_MASK) == TYPENAME_ADDRESS && is_concrete_at(tag)
    same || return missing
    T = unsafe_pointer_to_objref(Ptr{Cvoid}(tag))
    TYPE_LABELS[tag] = T
    return T
end

# The name of the type and of the field at `offset` bytes of an object with the tag `tag`.
function field_label(tag::UInt, offset::Int, twin::Side)
    T = type_of_tag(tag, twin)
    T === nothing && return "buffer"
    T === missing && return "(no concrete type of the parent)"
    T isa DataType || return "?"
    try
        name = string(parentmodule(T), ".", nameof(T))
        T <: GenericMemory && return string("Memory{", first(string(eltype(T)), 40), "}", offset < 16 ? ".header" : "[elements]")
        T === String && return "String[bytes]"
        T === Core.SimpleVector && return offset == 0 ? "SimpleVector.length" : "SimpleVector[elements]"
        count = fieldcount(T)
        for i in count:-1:1
            fieldoffset(T, i) <= offset && return string(name, ".", fieldname(T, i))
        end
        return string(name, "+", offset)
    catch
        return "?"
    end
end

bump!(counts::Dict{String, Int}, key::String, by::Int = 1) = (counts[key] = get(counts, key, 0) + by; nothing)

const OBJECT_SIZES = Dict{UInt, Int}()

# The size in bytes of an object with the tag `tag`: 0 when the type gives no fixed size, -1 when
# the tag names no type.
function object_size(tag::UInt, twin::Side)
    haskey(OBJECT_SIZES, tag) && return OBJECT_SIZES[tag]
    T = type_of_tag(tag, twin)
    T === nothing && return 0
    (T === missing || !(T isa DataType)) && return -1
    size = try
        (T <: GenericMemory || T === String || T === Core.SimpleVector) ? 0 : T === Module ? 512 : max(Int(sizeof(T)), 1)
    catch
        0
    end
    OBJECT_SIZES[tag] = size
    return size
end

# The size in bytes of the object at `header` when its type gives no fixed size: the object
# starts with its length.
function variable_size(tag::UInt, header::UInt, twin::Side)
    T = type_of_tag(tag, twin)
    T isa DataType || return typemax(Int) >> 1
    length = word_at(twin, header + 8)
    length < UInt(1) << 40 || return 0
    return try
        T === String ? 9 + Int(length) : T === Core.SimpleVector ? 8 + 8 * Int(length) :
        T <: GenericMemory ? 16 + Int(length) * max(Int(Base.elsize(T)), 1) : typemax(Int) >> 1
    catch
        typemax(Int) >> 1
    end
end

function type_label(tag::UInt, twin::Side)
    T = type_of_tag(tag, twin)
    T === nothing && return "buffer"
    T isa DataType || return "?"
    return try
        string(parentmodule(T), ".", nameof(T))
    catch
        "?"
    end
end

const SCAN_PAGE = Vector{UInt}(undef, 512)
const SCAN_AT = Ref(UInt(0))
const PERMANENT_HEADERS = (UInt(15), UInt(11))

# The header of the image object that holds the word at `word`, as the twin has it: its place
# and its tag. The header of an image object has the permanent bit, and a pointer has not. The
# search goes back from the word, and it takes a header only when the word is inside the size
# of its type.
function find_image_object(twin::Side, word::UInt, address::UInt, before::Vector{UInt}, changed_to::UInt)
    cursor = word
    for _ in 1:2048
        page = cursor & ~(PAGE - 1)
        value = if page == address
            before[(cursor - page) ÷ 8 + 1]
        else
            if SCAN_AT[] != page
                ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), twin.memory, SCAN_PAGE, PAGE, Int64(page)) == PAGE ||
                    return UInt(0), UInt(0)
                SCAN_AT[] = page
            end
            SCAN_PAGE[(cursor - page) ÷ 8 + 1]
        end
        # The word that changed is a header only when its tag stays.
        if (value & 15) in PERMANENT_HEADERS && (cursor != word || (value ⊻ changed_to) <= 15)
            tag = value & TAG_MASK
            size = object_size(tag, twin)
            size == 0 && (size = variable_size(tag, cursor, twin))
            size > 0 && word - cursor < UInt(size) + 8 && return cursor, tag
        end
        cursor -= 8
    end
    return UInt(0), UInt(0)
end

function label_image_word!(counts, fields, twin::Side, word::UInt, address::UInt, before::Vector{UInt}, changed_to::UInt)
    header, tag = find_image_object(twin, word, address, before, changed_to)
    if header == 0
        bump!(fields, "image: (no header found)")
    elseif header == word
        bump!(counts, "words_image_header")
        bump!(fields, string("image: ", type_label(tag, twin), ".(header)"))
    else
        bump!(fields, "image: " * field_label(tag, Int(word - header - 8), twin))
    end
    return nothing
end

# ---------------------------------------------------------------- the heap of malloc

# The heap of `malloc` (the region [heap]) of the twin, cut into the chunks of glibc. A chunk
# starts with two words: the size of the chunk before it, which only a free chunk before it
# sets, and its own size with three flags. The low flag of the size of the next chunk tells
# whether the chunk is in use. The collector puts there its big objects, each behind a header
# of 64 bytes at a place that is a multiple of 64, and the elements of each `Memory` that it
# got from `malloc`. A small chunk in the cache of a thread or in a fast list of glibc is free,
# but its flag says in use, so the walk counts it as in use: glibc keeps at most a few hundred.
const CHUNK_USED = 0x00
const CHUNK_FREE = 0x01
const CHUNK_TOP = 0x02

# The place of `gc_tls_common.heap.mallocarrays` in the state of a thread of the probe Julia,
# from the debug information of libjulia-internal-debug. `read_malloc_arrays` checks it.
const MALLOC_ARRAYS_OFFSET = UInt(2880)

struct MallocHeap
    starts::Vector{UInt}
    states::Vector{UInt8}
    walked_to::UInt
    array_starts::Vector{UInt}
    array_ends::Vector{UInt}
    array_labels::Vector{String}
    libraries::Vector{Tuple{UInt, UInt, String}}
end

const BLOCK = UInt(1) << 20

mutable struct BlockReader
    fd::Cint
    low::UInt
    high::UInt
    base::UInt
    limit::UInt
    words::Vector{UInt}
end

BlockReader(fd::Cint, low::UInt, high::UInt) = BlockReader(fd, low, high, UInt(0), UInt(0), Vector{UInt}(undef, Int(BLOCK ÷ 8)))

function read_word!(reader::BlockReader, address::UInt)
    if !(reader.base <= address < reader.limit)
        reader.base = max(address & ~(BLOCK - 1), reader.low)
        bytes = min(BLOCK, reader.high - reader.base)
        got = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), reader.fd, reader.words, bytes, Int64(reader.base))
        got == bytes || return UInt(0)
        reader.limit = reader.base + bytes
    end
    return reader.words[(address - reader.base) ÷ 8 + 1]
end

function size_class(bytes::Integer)
    bytes <= 256 ? "<=256 B" : bytes <= 4096 ? "<=4 KB" : bytes <= 65536 ? "<=64 KB" : bytes <= 1 << 20 ? "<=1 MB" : ">1 MB"
end

# The elements of each `Memory` that the collector got from `malloc`, from the list of the main
# thread of the twin: their first and their last place, and the type of the `Memory`.
function read_malloc_arrays(twin::Side, low::UInt, high::UInt)
    starts, ends, labels = UInt[], UInt[], String[]
    list = UInt(ccall(:jl_get_ptls_states, Ptr{Cvoid}, ())) + MALLOC_ARRAYS_OFFSET
    count, room, items = word_at(twin, list), word_at(twin, list + 8), word_at(twin, list + 16)
    (count <= room && count < UInt(1) << 26) || return starts, ends, labels, -1
    pointers = Vector{UInt}(undef, Int(count))
    count == 0 || ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), twin.memory, pointers, 8 * count, Int64(items)) == 8 * count ||
        return starts, ends, labels, -1
    memories = 0
    for item in pointers
        memory = item & ~UInt(1)
        T = type_of_tag(word_at(twin, memory - 8) & TAG_MASK, twin)
        (T isa DataType && T <: GenericMemory) || continue
        memories += 1
        data = word_at(twin, memory + 8)
        low <= data < high || continue
        bytes = word_at(twin, memory) * max(UInt(Base.elsize(T)), UInt(1))
        push!(starts, data)
        push!(ends, data + max(bytes, UInt(1)))
        push!(labels, string("malloc array: ", field_label(word_at(twin, memory - 8) & TAG_MASK, 16, twin), " ", size_class(bytes)))
    end
    order = sortperm(starts)
    return starts[order], ends[order], labels[order], memories == length(pointers) ? memories : -memories
end

# Walk the chunks of the heap of `malloc` of the twin.
function make_malloc_heap(counts::Dict{String, Int}, twin::Side, regions::Vector{Region})
    # The system can show the heap as more than one region, one after the other.
    parts = sort!(filter(region -> region.path == "[heap]", regions); by = region -> region.low)
    high = parts[1].high
    for part in parts[2:end]
        part.low == high && (high = part.high)
    end
    counts["malloc_heap_regions"] = length(parts)
    heap = Region(parts[1].low, high, parts[1].permissions, "[heap]")
    reader = BlockReader(twin.memory, heap.low, heap.high)
    starts, states = UInt[], UInt8[]
    chunk = heap.low
    while chunk + 32 <= heap.high
        size = read_word!(reader, chunk + 8) & ~UInt(7)
        (size >= 32 && size % 16 == 0 && chunk + size <= heap.high) || break
        push!(starts, chunk)
        next = chunk + size
        push!(states, next + 16 > heap.high ? CHUNK_TOP : (read_word!(reader, next + 8) & 1) == 1 ? CHUNK_USED : CHUNK_FREE)
        chunk = next
    end
    counts["malloc_heap_kb"] = Int((heap.high - heap.low) >> 10)
    counts["malloc_heap_walked_kb"] = Int((chunk - heap.low) >> 10)
    counts["malloc_heap_chunks"] = length(starts)
    counts["malloc_heap_free_chunks"] = count(==(CHUNK_FREE), states)
    array_starts, array_ends, array_labels, memories = read_malloc_arrays(twin, heap.low, heap.high)
    counts["malloc_heap_arrays"] = length(array_starts)
    counts["malloc_arrays_checked"] = memories
    libraries = Tuple{UInt, UInt, String}[(region.low, region.high, basename(region.path))
                                          for region in regions if region_kind(region) in ("library", "image")]
    return MallocHeap(starts, states, chunk, array_starts, array_ends, array_labels, libraries)
end

function library_of(heap::MallocHeap, address::UInt)
    for (low, high, name) in heap.libraries
        low <= address < high && return name
    end
    return nothing
end

# The kind of the chunk that holds `word` in the twin, and the label of the word.
function label_malloc_word(heap::MallocHeap, twin::Side, word::UInt)
    at = searchsortedlast(heap.starts, word)
    (at == 0 || word >= heap.walked_to) && return "unknown", "malloc: (no chunk)"
    chunk = heap.starts[at]
    # The first word of a chunk is the last word of the chunk before it while that one is in use.
    if word == chunk && at > 1 && heap.states[at - 1] != CHUNK_FREE
        at -= 1
        chunk = heap.starts[at]
    end
    size = (at < length(heap.starts) ? heap.starts[at + 1] : heap.walked_to) - chunk
    offset = word - chunk
    state = heap.states[at]
    offset < 16 && return "size", "malloc: the size words of a chunk"
    state == CHUNK_TOP && return "top", "malloc: the top chunk"
    state == CHUNK_FREE && return (offset < 48 ? ("free_links", "malloc: free chunk, its links") : ("free_body", "malloc: free chunk, the rest"))
    payload = chunk + 16
    if payload % 64 == 0 && size >= 16 + 64 + 8
        header = word_at(twin, payload + 56)
        big = word_at(twin, payload + 16)
        if is_object_header(twin, header) && 64 <= big <= size
            word < payload + 56 && return "big", "malloc big object: (its links)"
            word == payload + 56 && return "big", string("malloc big object: ", type_label(header & TAG_MASK, twin), ".(header)")
            return "big", "malloc big object: " * field_label(header & TAG_MASK, Int(word - payload - 64), twin)
        end
    end
    index = searchsortedlast(heap.array_starts, word)
    index > 0 && word < heap.array_ends[index] && return "array", heap.array_labels[index]
    library = library_of(heap, word_at(twin, payload))
    return "other", string("malloc other: ", library === nothing ? "" : string("first word into ", library, ", "), size_class(size))
end

# Compare one page that existed at the copy.
function compare_page!(counts, fields, twin::Side, copy::Side, kind::String, address::UInt,
                       before::Vector{UInt}, after::Vector{UInt}, heap::Union{MallocHeap, Nothing} = nothing)
    ok = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), twin.memory, before, PAGE, Int64(address)) == PAGE &&
         ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), copy.memory, after, PAGE, Int64(address)) == PAGE
    if !ok
        bump!(counts, "pages_unread_" * kind)
        return nothing
    end
    differ = 0
    bits = 0
    data = 0
    header_words = 0
    old_words = 0
    malloc_kinds = heap === nothing ? nothing : Dict{String, Int}()
    for i in 1:512
        x, y = before[i], after[i]
        x == y && continue
        differ += 1
        word = address + 8 * (i - 1)
        if kind != "pool"
            (x ⊻ y) <= 3 ? (bits += 1) : (data += 1)
            kind == "image" && label_image_word!(counts, fields, twin, word, address, before, y)
            if malloc_kinds !== nothing
                malloc_kind, label = label_malloc_word(heap, twin, word)
                bump!(malloc_kinds, malloc_kind)
                bump!(counts, "words_malloc_kind_" * malloc_kind)
                bump!(fields, label)
            end
            continue
        end
        cell_before = cell_of(twin, word)
        cell_after = cell_of(copy, word)
        header_before = cell_before == 0 ? UInt(0) : cell_before >= address ? before[(cell_before - address) ÷ 8 + 1] : word_at(twin, cell_before)
        header_after = cell_after == 0 ? UInt(0) : cell_after >= address ? after[(cell_after - address) ÷ 8 + 1] : word_at(copy, cell_after)
        used_before = cell_before != 0 && is_object_header(twin, header_before)
        used_after = cell_after != 0 && is_object_header(copy, header_after)
        same = used_before && used_after && cell_before == cell_after &&
               (header_before & TAG_MASK) == (header_after & TAG_MASK)
        if same && word == cell_before
            bits += 1
            header_words += 1
            bump!(counts, "words_pool_header_bits")
        elseif same
            data += 1
            old_words += 1
            bump!(counts, "words_pool_old_object")
            bump!(fields, field_label(header_before & TAG_MASK, Int(word - cell_before - 8), twin))
        elseif used_after && !used_before
            data += 1
            bump!(counts, "words_pool_new_in_free_cell")
        elseif used_after
            data += 1
            bump!(counts, "words_pool_cell_used_again")
        elseif used_before
            data += 1
            bump!(counts, "words_pool_object_freed")
        else
            data += 1
            bump!(counts, "words_pool_free_cells")
        end
    end
    if differ == 0
        bump!(counts, "pages_equal_" * kind)
    elseif data == 0
        bump!(counts, "pages_bits_only_" * kind)
    else
        bump!(counts, "pages_data_" * kind)
    end
    if malloc_kinds !== nothing && !isempty(malloc_kinds)
        bump!(counts, "pages_malloc_kind_" * first(sort!(collect(malloc_kinds); by = last, rev = true))[1])
    end
    if kind != "pool"
        bump!(counts, "words_bits_" * kind, bits)
        bump!(counts, "words_data_" * kind, data)
    elseif differ > 0
        # old_field: a field of an object that existed at the copy changed. header: only the bits
        # in the header of such an object changed. free_space: each change is in a cell that held
        # no object of the copy at the copy.
        bump!(counts, old_words > 0 ? "pages_pool_class_old_field" : header_words > 0 ? "pages_pool_class_header" : "pages_pool_class_free_space")
    end
    return nothing
end

function read_entries!(entries::Vector{UInt64}, fd::Cint, first::UInt, count::Int)
    got = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt64}, Csize_t, Int64), fd, entries, count * 8, Int64(first * 8))
    got == count * 8 || fill!(view(entries, 1:count), 0)
    return nothing
end

function rollup(pid::Integer, counts::Dict{String, Int})
    for line in eachline(string("/proc/", pid, "/smaps_rollup"))
        fields = split(line)
        length(fields) >= 2 || continue
        name = rstrip(fields[1], ':')
        name in ("Rss", "Pss", "Private_Dirty", "Private_Clean", "Shared_Dirty", "Shared_Clean", "AnonHugePages", "Swap") &&
            (counts["rollup_kb_" * name] = parse(Int, fields[2]))
    end
    return nothing
end

const CHUNK = 1 << 15

# The pages that the copy has alone, by kind, and the words that differ from the twin.
function read_copy!(counts::Dict{String, Int}, fields::Dict{String, Int}, twin::Side, copy::Side)
    theirs = Vector{UInt64}(undef, CHUNK)
    ours = Vector{UInt64}(undef, CHUNK)
    before = Vector{UInt}(undef, 512)
    after = Vector{UInt}(undef, 512)
    huge = Dict{UInt, Int}()
    SCAN_AT[] = 0
    heap = nothing
    for region in read_regions(copy.pid)
        region.permissions[1] == 'r' || continue
        kind = region_kind(region)
        kind == "system" && continue
        page = region.low ÷ PAGE
        last = region.high ÷ PAGE
        while page < last
            n = Int(min(CHUNK, last - page))
            read_entries!(ours, copy.pagemap, page, n)
            read_entries!(theirs, twin.pagemap, page, n)
            for i in 1:n
                entry = ours[i]
                (entry & PM_PRESENT) == 0 && continue
                alone = (entry & PM_EXCLUSIVE) != 0 && (entry & PM_FILE) == 0
                if !alone
                    (entry & PM_SOFT_DIRTY) != 0 && (entry & PM_FILE) == 0 && bump!(counts, "pages_soft_dirty_not_alone")
                    continue
                end
                address = (page + UInt(i - 1)) * PAGE
                existed = (theirs[i] & (PM_PRESENT | PM_SWAP)) != 0 || kind == "image" || kind == "library"
                page_kind = kind
                if kind == "anon"
                    in_pool = pool_layout(copy, address)[1] != 0 || (existed && pool_layout(twin, address)[1] != 0)
                    page_kind = in_pool ? "pool" : "anon"
                end
                if existed
                    bump!(counts, "pages_copied_" * page_kind)
                    page_kind == "pool" && (huge[address >> 21] = get(huge, address >> 21, 0) + 1)
                    page_kind == "malloc" && heap === nothing && (heap = make_malloc_heap(counts, twin, read_regions(twin.pid)))
                    compare_page!(counts, fields, twin, copy, page_kind, address, before, after,
                                  page_kind == "malloc" ? heap : nothing)
                else
                    bump!(counts, "pages_new_" * page_kind)
                end
            end
            page += UInt(n)
        end
    end
    counts["pool_2m_ranges_copied_whole"] = count(>=(500), values(huge))
    rollup(copy.pid, counts)
    return nothing
end

# ---------------------------------------------------------------- one measure

const RESULT_NAMES = ("collections", "full_collections", "jit_bytes", "malloc_system_bytes",
                      "malloc_used_bytes", "time_ns", "live_bytes")

function wait_readable(fd::Cint, seconds::Int)
    poll = Ref((fd, Cshort(1), Cshort(0)))
    return ccall(:poll, Cint, (Ptr{Cvoid}, Culong, Cint), poll, 1, seconds * 1000) > 0
end

function make_pipe()
    fds = zeros(Cint, 2)
    ccall(:pipe, Cint, (Ptr{Cint},), fds) == 0 || error("no pipe")
    return fds[1], fds[2]
end

function measure(@nospecialize(runner), no_full::Bool, handle::Cint, buffer::Ptr{Int64}, limit::Int)
    counts = Dict{String, Int}()
    fields = Dict{String, Int}()
    twin_request, twin_answer = make_pipe(), make_pipe()
    copy_request, copy_answer = make_pipe(), make_pipe()
    # The free memory of `malloc` in this process: the copies get it as it is.
    info = ccall(:mallinfo2, NTuple{10, Csize_t}, ())
    counts["parent_malloc_free_chunks"], counts["parent_malloc_free_kb"] = Int(info[2]), Int(info[9] >> 10)
    counts["parent_malloc_fast_chunks"], counts["parent_malloc_heap_kb"] = Int(info[3]), Int(info[1] >> 10)
    parent = ccall(:getpid, Cint, ())
    twin_pid = ccall(:fork, Cint, ())
    if twin_pid == 0
        copy_start!(handle, parent)
        for fd in (twin_request[2], twin_answer[1], copy_request[1], copy_request[2], copy_answer[1], copy_answer[2])
            ccall(:close, Cint, (Cint,), fd)
        end
        serve(twin_request[1], twin_answer[2], buffer)
        ccall(:_exit, Cvoid, (Cint,), 0)
    end
    copy_pid = ccall(:fork, Cint, ())
    if copy_pid == 0
        copy_start!(handle, parent)
        for fd in (twin_request[1], twin_request[2], twin_answer[1], twin_answer[2], copy_request[2], copy_answer[1])
            ccall(:close, Cint, (Cint,), fd)
        end
        copy_body(runner, no_full, copy_request[1], copy_answer[2], buffer)
        ccall(:_exit, Cvoid, (Cint,), 0)
    end
    (twin_pid > 0 && copy_pid > 0) || error("the process can not make a copy of itself")
    for fd in (twin_request[1], twin_answer[2], copy_request[1], copy_answer[2])
        ccall(:close, Cint, (Cint,), fd)
    end
    twin = Side(twin_pid, twin_request[2], twin_answer[1])
    copy = Side(copy_pid, copy_request[2], copy_answer[1])
    result = zeros(Int64, 24)
    counts["ended"] = 0
    status = Ref{Cint}(0)
    waited = 0
    while waited < limit
        if wait_readable(copy.answer, 1)
            counts["ended"] = read_fully(copy.answer, pointer(result), 24 * 8) ? 1 : 0
            break
        end
        ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), copy_pid, status, 1) != 0 && break
        waited += 1
    end
    if counts["ended"] == 1
        for (i, name) in enumerate(RESULT_NAMES)
            counts[name] = result[8 + i] - result[i]
        end
        counts["pass"], counts["fail"], counts["error"], counts["broken"] = result[17], result[18], result[19], result[20]
        counts["compile_ms"], counts["allocated_bytes"] = result[21], result[22]
        try
            read_copy!(counts, fields, twin, copy)
        catch failure
            counts["ended"] = -1
            println("  the read of the copy failed: ", sprint(showerror, failure))
        end
    end
    close_side!(copy)
    close_side!(twin)
    return counts, fields
end

# Start a copy of this process. It runs `runner` and then answers the questions of this process;
# with `nothing` it only answers. `sides` are the copies that this process started before.
function start_side(@nospecialize(runner), no_full::Bool, handle::Cint, buffer::Ptr{Int64}, sides::Vector{Side})
    request, answer = make_pipe(), make_pipe()
    parent = ccall(:getpid, Cint, ())
    pid = ccall(:fork, Cint, ())
    if pid == 0
        copy_start!(handle, parent)
        ccall(:close, Cint, (Cint,), request[2])
        ccall(:close, Cint, (Cint,), answer[1])
        for side in sides, fd in (side.request, side.answer)
            ccall(:close, Cint, (Cint,), fd)
        end
        runner === nothing ? serve(request[1], answer[2], buffer) : copy_body(runner, no_full, request[1], answer[2], buffer)
        ccall(:_exit, Cvoid, (Cint,), 0)
    end
    pid > 0 || error("the process can not make a copy of itself")
    ccall(:close, Cint, (Cint,), request[1])
    ccall(:close, Cint, (Cint,), answer[2])
    return Side(pid, request[2], answer[1])
end

is_alone(entry::UInt64) = (entry & PM_PRESENT) != 0 && (entry & PM_EXCLUSIVE) != 0 && (entry & PM_FILE) == 0

# The pages that two copies of one parent each have alone, by kind: `pair_equal_KIND` for a
# page that both have alone at one address with equal content, `pair_differ_KIND` for a page that
# both have alone with other content (`pair_words_KIND` counts its words that differ), and
# `pair_only_first_KIND` and `pair_only_second_KIND` for a page that one of them has alone.
function read_pair!(counts::Dict{String, Int}, first::Side, second::Side)
    ours = Vector{UInt64}(undef, CHUNK)
    theirs = Vector{UInt64}(undef, CHUNK)
    left = Vector{UInt}(undef, 512)
    right = Vector{UInt}(undef, 512)
    for (name, x, y) in (("first", first, second), ("second", second, first))
        for region in read_regions(x.pid)
            region.permissions[1] == 'r' || continue
            kind = region_kind(region)
            kind == "system" && continue
            page = region.low ÷ PAGE
            last = region.high ÷ PAGE
            while page < last
                n = Int(min(CHUNK, last - page))
                read_entries!(ours, x.pagemap, page, n)
                read_entries!(theirs, y.pagemap, page, n)
                for i in 1:n
                    is_alone(ours[i]) || continue
                    address = (page + UInt(i - 1)) * PAGE
                    page_kind = kind == "anon" && pool_layout(x, address)[1] != 0 ? "pool" : kind
                    if !is_alone(theirs[i])
                        bump!(counts, string("pair_only_", name, "_", page_kind))
                        continue
                    end
                    name == "first" || continue
                    ok = ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), x.memory, left, PAGE, Int64(address)) == PAGE &&
                         ccall(:pread64, Cssize_t, (Cint, Ptr{UInt}, Csize_t, Int64), y.memory, right, PAGE, Int64(address)) == PAGE
                    if !ok
                        bump!(counts, string("pair_unread_", page_kind))
                        continue
                    end
                    differ = count(k -> left[k] != right[k], 1:512)
                    bump!(counts, string(differ == 0 ? "pair_equal_" : "pair_differ_", page_kind))
                    differ == 0 || bump!(counts, string("pair_words_", page_kind), differ)
                end
                page += UInt(n)
            end
        end
    end
    return nothing
end

# Two copies of this process, each with its runner, as two holders with one parent. Answers the
# pages that each has alone, as `read_pair!` counts them, and the results of the two runners.
function measure_pair(@nospecialize(first_runner), @nospecialize(second_runner), no_full::Bool, handle::Cint,
                      buffer::Ptr{Int64}, limit::Int)
    counts = Dict{String, Int}()
    sides = Side[]
    push!(sides, start_side(first_runner, no_full, handle, buffer, sides))
    push!(sides, start_side(second_runner, no_full, handle, buffer, sides))
    result = zeros(Int64, 24)
    ended = 0
    for (name, side) in zip(("first", "second"), sides)
        wait_readable(side.answer, limit) && read_fully(side.answer, pointer(result), 24 * 8) || continue
        ended += 1
        counts[string(name, "_valid")], counts[string(name, "_time_ns")] = result[17], result[14] - result[6]
    end
    counts["ended"] = ended
    if ended == 2
        try
            read_pair!(counts, sides[1], sides[2])
        catch failure
            counts["ended"] = -1
            println("  the read of the pair failed: ", sprint(showerror, failure))
        end
    end
    foreach(close_side!, sides)
    return counts
end

function print_pair(label::String, name::String, counts::Dict{String, Int})
    total(prefix) = 4 * sum(value for (key, value) in counts if startswith(key, prefix); init = 0)
    println(rpad(label, 30), rpad(name, 8), "ended ", counts["ended"], "  equal ", lpad(total("pair_equal_"), 7), " kB  differ ",
            lpad(total("pair_differ_"), 7), " kB  only the first ", lpad(total("pair_only_first_"), 7), " kB  only the second ",
            lpad(total("pair_only_second_"), 7), " kB")
    flush(stdout)
    return nothing
end

# Run the code of a copy one time in this process, so that no copy compiles it.
function warm!(@nospecialize(runner), buffer::Ptr{Int64})
    request, answer = make_pipe(), make_pipe()
    ccall(:close, Cint, (Cint,), request[2])
    before = copy_body(runner, true, request[1], answer[2], buffer)
    ccall(:jl_gc_enable_auto_full_collection, Cint, (Cint,), before)
    for fd in (request[1], answer[1], answer[2])
        ccall(:close, Cint, (Cint,), fd)
    end
    return nothing
end

# Wait until the process `pid` ends, at most `seconds`; then stop it. Answers its status.
function wait_for!(pid::Cint, seconds::Real)
    status = Ref{Cint}(0)
    waited = 0.0
    while ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 1) == 0
        Libc.systemsleep(0.05)
        waited += 0.05
        if waited > seconds
            ccall(:kill, Cint, (Cint, Cint), pid, 9)
            ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
            return Cint(-9)
        end
    end
    return status[]
end

# Run `body()` in a copy of this process, and wait for it at most `seconds`.
function in_middle_process(body::Function, handle::Cint, seconds::Real, what::String)
    parent = ccall(:getpid, Cint, ())
    flush(stdout)
    pid = ccall(:fork, Cint, ())
    if pid == 0
        code = Cint(0)
        try
            copy_start!(handle, parent)
            SELF_MEMORY[] = Cint(-1)
            body()
        catch failure
            println("  ", what, " failed: ", sprint(showerror, failure, catch_backtrace()))
            code = Cint(1)
        end
        flush(stdout)
        ccall(:_exit, Cvoid, (Cint,), code)
    end
    pid > 0 || error("the process can not make a copy of itself")
    status = wait_for!(pid, seconds)
    status == 0 || println("  ", what, " ended with the status ", status)
    return status
end

function write_counts(io::IO, label::String, name::String, counts::Dict{String, Int}, fields::Dict{String, Int})
    for (key, value) in counts
        println(io, label, '\t', name, '\t', key, '\t', value)
    end
    for (key, value) in fields
        println(io, label, '\t', name, '\t', "field:", key, '\t', value)
    end
    flush(io)
    return nothing
end

function print_alone(label::String, name::String, counts::Dict{String, Int})
    alone = sum(value for (key, value) in counts if startswith(key, "pages_copied_") || startswith(key, "pages_new_"); init = 0)
    println(rpad(label, 30), rpad(first(name, 40), 42), "ended ", counts["ended"], "  alone ", lpad(alone * 4, 8), " kB")
    flush(stdout)
    return nothing
end

# ---------------------------------------------------------------- a parent that holds the code

# The test package of the run.
const PACKAGE = Ref{Module}(Main)
const TRACE_FIELD = findfirst(==(:trace_compile), fieldnames(Base.JLOptions))

find_loaded(name::Symbol) = first(m for m in values(Base.loaded_modules) if nameof(m) === name)

# The memory of this process from the system, in kB, by the names of `/proc/self/smaps_rollup`.
function self_memory()
    found = Dict{String, Int}()
    for line in eachline("/proc/self/smaps_rollup")
        words = split(line)
        (length(words) == 3 && words[3] == "kB") || continue
        found[String(rstrip(words[1], ':'))] = parse(Int, words[2])
    end
    return found
end

# The memory of the heap of `malloc` of this process (the regions `[heap]`), in kB, by the names
# of `/proc/self/smaps`.
function heap_memory()
    found = Dict{String, Int}()
    in_heap = false
    for line in eachline("/proc/self/smaps")
        words = split(line)
        isempty(words) && continue
        if !endswith(words[1], ':')
            in_heap = length(words) >= 6 && words[6] == "[heap]"
        elseif in_heap && length(words) == 3 && words[3] == "kB"
            key = String(rstrip(words[1], ':'))
            found[key] = get(found, key, 0) + parse(Int, words[2])
        end
    end
    return found
end

# In a copy only: from now on, the runtime writes each call that it compiles to `path`, as
# `--trace-compile=path` does.
function start_trace!(path::String)
    text = Ptr{UInt8}(Libc.malloc(sizeof(path) + 1))
    unsafe_copyto!(text, pointer(path), sizeof(path))
    unsafe_store!(text + sizeof(path), 0x00)
    unsafe_store!(Ptr{Ptr{UInt8}}(Ptr{UInt8}(cglobal(:jl_options)) + fieldoffset(Base.JLOptions, TRACE_FIELD)), text)
    return nothing
end

# Run the part in a copy of this process with a trace of the compile, and answer the calls that
# the copy compiled, in the form of a recorded list of the compile ahead package.
function trace_part(@nospecialize(runner), path::String, handle::Cint, limit::Int)
    isfile(path) && rm(path)
    parent = ccall(:getpid, Cint, ())
    flush(stdout)
    pid = ccall(:fork, Cint, ())
    if pid == 0
        copy_start!(handle, parent)
        start_trace!(path)
        ccall(:jl_gc_enable, Cint, (Cint,), 1)
        try
            Base.invokelatest(runner)
        catch
        end
        ccall(:_exit, Cvoid, (Cint,), 0)
    end
    pid > 0 || error("the process can not make a copy of itself")
    wait_for!(pid, limit)
    isfile(path) || return String[]
    calls = find_loaded(:ProjecturedPrecompile).collect_traced_calls(path)
    rm(path)
    return calls
end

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
# Answers the count of the calls that resolve, the seconds, and the seconds of compile.
function compile_calls!(calls::Vector{String}, package::Module)
    GC.enable(true)
    tool = find_loaded(:ProjecturedPrecompile).PrecompileModule
    modules = Dict{Symbol, Module}(nameof(loaded) => loaded for loaded in values(Base.loaded_modules))
    modules[nameof(package)] = package
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    started = time_ns()
    resolved = 0
    for call in calls
        tool._compile_recorded_call(package, modules, call) && (resolved += 1)
    end
    seconds = (time_ns() - started) / 1e9
    compile_seconds = (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e9
    return resolved, seconds, compile_seconds
end

function add_memory!(counts::Dict{String, Int}, prefix::String)
    memory = self_memory()
    for key in ("Rss", "Pss", "Private_Dirty", "Shared_Dirty", "Anonymous", "Swap")
        counts[prefix * key * "_kb"] = get(memory, key, 0)
    end
    heap = heap_memory()
    for key in ("Size", "Rss", "Private_Dirty")
        counts[prefix * "heap_" * key * "_kb"] = get(heap, key, 0)
    end
    counts[prefix * "live_bytes"] = Int(Base.gc_live_bytes())
    return counts
end

# The middle process M of one part: it gets the code of the part, then it measures copies of
# itself that run the part. The way `ran`: M runs the part one time, so M also holds the state
# of the part. The way `traced`: a copy of M runs the part with a trace, and M compiles the calls
# of the trace; no part runs in M.
function measure_from_prepared_parent(path::String, name::String, @nospecialize(runner), handle::Cint,
                                      buffer::Ptr{Int64}, limit::Int, way::String)
    GC.enable(true)
    SELF_MEMORY[] = Cint(-1)
    extra = Dict{String, Int}()
    started = time_ns()
    if way == "ran"
        first_result = try
            Base.invokelatest(runner)::NTuple{6, Int64}
        catch
            (Int64(-1), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
        end
        extra["first_pass"], extra["first_fail"], extra["first_error"] = first_result[1], first_result[2], first_result[3]
        extra["first_compile_ms"], extra["first_allocated_bytes"] = first_result[5], first_result[6]
        extra["first_time_ns"] = Int(time_ns() - started)
    else
        traced_seconds = @elapsed calls = trace_part(runner, path * ".trace", handle, limit)
        resolved, seconds, compile_seconds = compile_calls!(calls, PACKAGE[])
        extra["calls"], extra["calls_resolved"] = length(calls), resolved
        extra["trace_ms"] = round(Int, traced_seconds * 1000)
        extra["prepare_compile_ms"] = round(Int, compile_seconds * 1000)
        extra["prepare_ms"] = round(Int, seconds * 1000)
    end
    label = way == "ran" ? "warm_" : "traced_"
    open(path, "w") do io
        for (setting, collected, no_full) in SETTINGS
            collected && (collect_parent!(); settle_parent!())
            add_memory!(extra, "middle_")
            counts, fields = measure(runner, no_full, handle, buffer, limit)
            GC.enable(true)
            merge!(counts, extra)
            write_counts(io, label * setting, name, counts, fields)
            print_alone(label * setting, name, counts)
        end
    end
    return nothing
end

function run_prepared_each(out::String, names::Vector{String}, runners::Vector{Any}, handle::Cint,
                           buffer::Ptr{Int64}, limit::Int, way::String)
    for (index, (name, runner)) in enumerate(zip(names, runners))
        startswith(name, "(") && continue
        path = joinpath(out, string(way == "ran" ? "warm-" : "traced-", index, ".tsv"))
        in_middle_process(handle, 4 * limit + 600, string("the middle process of ", name)) do
            measure_from_prepared_parent(path, name, runner, handle, buffer, limit, way)
        end
    end
    return nothing
end

# The module that `path` names from a loaded module, as `ProjecturedKernel.CellModule`.
function find_module(path::AbstractString)
    names = Symbol.(split(path, '.'))
    found = find_loaded(names[1])
    for name in names[2:end]
        found = getglobal(found, name)
    end
    return found::Module
end

# The module and the definition that starts at a line of a file. `spec` is
# `Module.Path@file:line`, the file from the folder of the run.
function read_definition(spec::String)
    module_path, place = split(spec, '@'; limit = 2)
    file, line = rsplit(place, ':'; limit = 2)
    text = read(file, String)
    at = 1
    for _ in 1:(parse(Int, line) - 1)
        at = findnext('\n', text, at) + 1
    end
    definition, _ = Meta.parse(text, at; greedy = true)
    return find_module(module_path), definition
end

# Evaluate again the definition that starts at a line of a file, in its module: an edit of one
# method that gives the same text.
function apply_edit!(spec::String)
    target, definition = read_definition(spec)
    Core.eval(target, definition)
    return nothing
end

# A runner that only applies one edit. The parent reads the definition and compiles the runner,
# so the copy does the evaluation and nothing else: the runtime adds the method and ends the
# code that depends on the old one, and no code compiles again.
struct ApplyRunner
    target::Module
    definition::Any
end

function (runner::ApplyRunner)()
    Core.eval(runner.target, runner.definition)
    return (Int64(0), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
end

function make_apply_runner(spec::String)
    target, definition = read_definition(spec)
    precompile(Tuple{ApplyRunner})
    return ApplyRunner(target, definition)
end

# A copy of the prepared parent A takes one edit: it evaluates the definition, compiles the calls
# again (only what the edit ended compiles), collects, and measures copies of itself.
function measure_after_edit(path::String, spec::String, calls::Vector{String}, names::Vector{String},
                            runners::Vector{Any}, handle::Cint, buffer::Ptr{Int64}, limit::Int)
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    edit_seconds = @elapsed Base.invokelatest(apply_edit!, spec)
    add_memory!(facts, "applied_")
    resolved, seconds, compile_seconds = compile_calls!(calls, PACKAGE[])
    collect_parent!()
    add_memory!(facts, "after_")
    facts["edit_ms"] = round(Int, edit_seconds * 1000)
    facts["calls"], facts["calls_resolved"] = length(calls), resolved
    facts["prepare_ms"], facts["prepare_compile_ms"] = round(Int, seconds * 1000), round(Int, compile_seconds * 1000)
    if FROZEN[]
        frozen = freeze_parent!()
        facts["frozen_bytes"], facts["freeze_ms"] = frozen["frozen_bytes"], frozen["freeze_ms"]
    end
    label, no_full = FROZEN[] ? ("edit_frozen", false) : ("edit_collected_no_full", true)
    open(path, "w") do io
        write_counts(io, "edit", "(middle process)", facts, Dict{String, Int}())
        println(rpad("edit", 30), spec, ": compile ", round(compile_seconds; digits = 1), " s, the middle process has alone ",
                facts["applied_Private_Dirty_kb"], " kB after the edit and ", facts["after_Private_Dirty_kb"], " kB after the compile")
        for (name, runner) in zip(names, runners)
            settle_parent!()
            counts, fields = measure(runner, no_full, handle, buffer, limit)
            write_counts(io, label, name, counts, fields)
            print_alone(label, name, counts)
        end
    end
    return nothing
end

# With `--load`, a holder gets the result of an edit from a file of changes of the package
# CompilerServer, and a compiler child writes that file.
const LOAD = Ref(false)
const COMPILER_SERVER = Ref{Module}(Main)

# Run `body` in a copy of this process and wait for its end. Answers the status of the copy, its
# seconds from the start of the copy to its end, its processor seconds, and its largest resident
# memory in kB. A body that calls `exit(0)` ends the copy as a Julia process ends.
function in_child_with_usage(body::Function, handle::Cint, seconds::Real, what::String)
    parent = ccall(:getpid, Cint, ())
    flush(stdout)
    started = time_ns()
    pid = ccall(:fork, Cint, ())
    if pid == 0
        code = Cint(0)
        try
            copy_start!(handle, parent)
            SELF_MEMORY[] = Cint(-1)
            body()
        catch failure
            println("  ", what, " failed: ", sprint(showerror, failure, catch_backtrace()))
            code = Cint(1)
        end
        flush(stdout)
        ccall(:_exit, Cvoid, (Cint,), code)
    end
    pid > 0 || error("the process can not make a copy of itself")
    status = Ref{Cint}(0)
    usage = zeros(Int, 18)   # `struct rusage`: two times of two words, then the largest resident memory
    waited = 0.0
    while ccall(:wait4, Cint, (Cint, Ptr{Cint}, Cint, Ptr{Int}), pid, status, 1, usage) == 0
        Libc.systemsleep(0.05)
        waited += 0.05
        if waited > seconds
            ccall(:kill, Cint, (Cint, Cint), pid, 9)
            ccall(:wait4, Cint, (Cint, Ptr{Cint}, Cint, Ptr{Int}), pid, status, 0, usage)
            status[] = Cint(-9)
            break
        end
    end
    status[] == 0 || println("  ", what, " ended with the status ", status[])
    processor = usage[1] + usage[3] + (usage[2] + usage[4]) / 1e6
    return (status = Int(status[]), seconds = (time_ns() - started) / 1e9, processor_seconds = processor, peak_kb = usage[5])
end

# The work of a compiler child: it applies one edit, compiles again the code that the edit ended,
# selects the changes of its session, and gives them to Julia. Its exit then writes the file of
# changes into `folder`. It writes its own facts to `facts_path` before the exit.
function write_changes_of_edit!(folder::String, spec::String, facts_path::String)
    server = COMPILER_SERVER[]
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    Base.invokelatest(server.changes_begin!, folder)
    before = Base.invokelatest(server.changes_stale)
    facts["stale_before"] = length(before)
    facts["apply_ms"] = round(Int, 1000 * @elapsed Base.invokelatest(apply_edit!, spec))
    add_memory!(facts, "applied_")
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    seconds = @elapsed again = Base.invokelatest(server.changes_compile_again!, before)
    facts["compile_again_ms"] = round(Int, 1000 * seconds)
    facts["compile_ms"] = round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6)
    facts["stale_found"], facts["stale_compiled"] = again.found, again.compiled
    add_memory!(facts, "compiled_")
    target, _ = read_definition(spec)
    modules = Base.invokelatest(server.changes_modules, Any[Base.moduleroot(target), PACKAGE[]])
    seconds = @elapsed selection = Base.invokelatest(server.changes_select, modules, before)
    facts["select_ms"] = round(Int, 1000 * seconds)
    facts["file_methods"], facts["file_code"], facts["file_names"] = length(selection.methods), length(selection.code), length(selection.names)
    wrote = Base.invokelatest(server.changes_write!, folder, selection)::Bool
    facts["wrote"] = wrote ? 1 : 0
    add_memory!(facts, "selected_")
    open(io -> write_counts(io, "compiler_child", spec, facts, Dict{String, Int}()), facts_path, "w")
    println(rpad("compiler_child", 30), spec, ": apply ", facts["apply_ms"], " ms; ", again.found, " stale, ", again.compiled,
            " compiled again in ", round(facts["compile_again_ms"] / 1000; digits = 1), " s; the file gets ", facts["file_methods"],
            " methods and ", facts["file_code"], " code instances; the child has alone ", facts["selected_Private_Dirty_kb"], " kB")
    flush(stdout)
    wrote && exit(0)   # the exit of Julia writes the package file of the changes
    return nothing
end

# Link the objects of the file of changes in `folder` in a new Julia process, which no holder
# is the parent of in the design. Answers the seconds, or -1.0 when the link failed.
function link_changes(folder::String)
    objects = joinpath(folder, "Changes.o.a")
    isfile(objects) || return 0.0
    julia = joinpath(Sys.BINDIR, "julia")
    code = "Base.Linking.link_image(ARGS[1], ARGS[2])"
    command = string(Base.shell_escape(julia), " --startup-file=no -e ", Base.shell_escape(code), " ",
                     Base.shell_escape(objects), " ", Base.shell_escape(joinpath(folder, "Changes.so")))
    seconds = @elapsed status = ccall(:system, Cint, (Cstring,), command)
    return status == 0 ? seconds : -1.0
end

# A runner that only loads a file of changes. Its answer has the count of the valid code
# instances of the file in the place of the passes, and of the others in the place of the fails.
struct LoadRunner
    folder::String
end

function (runner::LoadRunner)()
    counts = Base.invokelatest(COMPILER_SERVER[].changes_load, runner.folder)
    counts === nothing && return (Int64(-1), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
    return (Int64(counts.valid), Int64(counts.code - counts.valid), Int64(0), Int64(0), Int64(0), Int64(0))
end

# Compile the functions of a load in this process, so that a copy that loads compiles less.
function prepare_load!()
    server = COMPILER_SERVER[]
    precompile(Tuple{LoadRunner})
    precompile(server.changes_load, (String,))
    precompile(server.changes_restore, (String,))
    precompile(server.changes_install_restored!, (Core.SimpleVector,))
    precompile(server.changes_install!, (Module,))
    precompile(register_changes_module!, (Module,))
    precompile(count_leaf_entries, ())
    return nothing
end

# With `--chain`, the holder of each edit but the last one gets a compiler child of its own for
# the next edit, and a holder C, a copy of that holder, loads the file of that child. With
# `--pairs`, the parent A measures two copies of itself that each load a file of changes.
const CHAIN = Ref(false)
const PAIRS = Ref(false)

# The stock loader puts the root module of each package file that it restores into the list of
# the loaded modules, so a later package file can name it as a requirement. The load of a file
# of changes does not. A holder does it here, so the file of a compiler child of the holder can
# name an object of the file that the holder loaded.
function register_changes_module!(mod::Module)
    key = Base.PkgId(mod, String(nameof(mod)))
    @lock Base.require_lock begin
        push!(Base.loaded_modules_order, mod)
        push!(get!(Vector{Module}, Base.loaded_precompiles, key), mod)
    end
    return nothing
end

# A holder, a copy of the process that made the file of changes of `folder` with a compiler
# child: it loads the file, it evaluates no definition and compiles nothing, and it measures
# copies of itself. `next(io)` then runs in the holder, which is frozen with `--frozen`.
function measure_after_load(path::String, folder::String, spec::String, names::Vector{String},
                            runners::Vector{Any}, handle::Cint, buffer::Ptr{Int64}, limit::Int, next = nothing)
    server = COMPILER_SERVER[]
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    facts["leaf_entries_before"] = count_leaf_entries()
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    started = time_ns()
    restored = Base.invokelatest(server.changes_restore, folder)
    restored === nothing && error("the folder ", folder, " has no file of changes")
    counts = Base.invokelatest(server.changes_install_restored!, restored)
    seconds = (time_ns() - started) / 1e9
    register_changes_module!((restored[1]::Vector{Any})[end]::Module)
    facts["load_us"] = round(Int, seconds * 1e6)
    facts["load_compile_ms"] = round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6)
    facts["file_code"], facts["file_code_valid"], facts["file_methods"] = counts.code, counts.valid, counts.methods
    add_memory!(facts, "loaded_")
    if FROZEN[]
        frozen = freeze_parent!()
        facts["frozen_bytes"], facts["freeze_ms"] = frozen["frozen_bytes"], frozen["freeze_ms"]
    else
        collect_parent!()
    end
    add_memory!(facts, "after_")
    label, no_full = FROZEN[] ? ("load_frozen", false) : ("load_collected_no_full", true)
    open(path, "w") do io
        write_counts(io, "load", "(holder)", facts, Dict{String, Int}())
        println(rpad("load", 30), spec, ": the load took ", round(seconds * 1000; digits = 1), " ms, ", counts.valid, " of ",
                counts.code, " code instances are valid; the holder has alone ", facts["loaded_Private_Dirty_kb"],
                " kB after the load and ", facts["after_Private_Dirty_kb"], " kB after its freeze; the leaf cache had ",
                facts["leaf_entries_before"], " entries before the load")
        for (name, runner) in zip(names, runners)
            settle_parent!()
            counts, fields = measure(runner, no_full, handle, buffer, limit)
            write_counts(io, label, name, counts, fields)
            print_alone(label, name, counts)
        end
        next === nothing || next(io)
    end
    return nothing
end

# One edit on the program of this process: a compiler child, a copy of this process, writes the
# file of changes into `folder`; a new process links it; a copy that only loads it is measured;
# and a holder, a copy of this process, loads it and measures a copy for each part into `path`.
# The rows of this process get labels that start with `prefix`. Answers whether the file is there.
function measure_load_of_edit(io::IO, folder::String, path::String, prefix::String, way::String, setting::String, spec::String,
                              names::Vector{String}, runners::Vector{Any}, handle::Cint, buffer::Ptr{Int64}, limit::Int,
                              next = nothing)
    rm(folder; force = true, recursive = true)
    mkpath(folder)
    settle_parent!()
    resident = get(self_memory(), "Rss", 0)
    usage = in_child_with_usage(handle, 3600, string("the compiler child of ", spec)) do
        write_changes_of_edit!(folder, spec, joinpath(folder, "child.tsv"))
    end
    link_seconds = link_changes(folder)
    facts = Dict{String, Int}("status" => usage.status, "child_ms" => round(Int, usage.seconds * 1000),
                              "child_processor_ms" => round(Int, usage.processor_seconds * 1000), "child_peak_kb" => usage.peak_kb,
                              "parent_resident_kb" => resident, "link_ms" => round(Int, link_seconds * 1000))
    for file in ("Changes.ji", "Changes.o.a", "Changes.so")
        facts[string("bytes_", file)] = isfile(joinpath(folder, file)) ? filesize(joinpath(folder, file)) : 0
    end
    write_counts(io, string(prefix, "_child_", way), spec, facts, Dict{String, Int}())
    println(rpad(string(prefix, "_child_", way), 30), "the compiler child took ", round(usage.seconds; digits = 1),
            " s, its largest memory is ", usage.peak_kb, " kB (the parent has ", resident, " kB resident); the link took ",
            round(link_seconds; digits = 2), " s; the file has ", facts["bytes_Changes.so"], " bytes")
    flush(stdout)
    (usage.status == 0 && link_seconds >= 0 && isfile(joinpath(folder, "Changes.ji"))) || return false
    settle_parent!()
    counts, fields = measure(LoadRunner(folder), true, handle, buffer, limit)
    label = string(prefix, "_", way, "_", setting)
    write_counts(io, label, spec, counts, fields)
    print_alone(label, spec, counts)
    in_middle_process(handle, 2 * (length(names) * limit + 3600), string("the holder of ", spec)) do
        measure_after_load(path, folder, spec, names, runners, handle, buffer, limit, next)
    end
    return true
end

# For each edit: a compiler child writes the file of changes, a new process links it, a copy
# that only loads it is measured, and a holder loads it and measures a copy for each part.
# With `--chain`, that holder then does the same for the next edit, on its own program. With
# `--pairs`, this process then measures two copies of itself that each load a file.
function measure_loads(io::IO, out::String, way::String, setting::String, edits::Vector{String}, names::Vector{String},
                       runners::Vector{Any}, handle::Cint, buffer::Ptr{Int64}, limit::Int)
    prepare_load!()
    folders = String[]
    for (index, spec) in enumerate(edits)
        folder = joinpath(out, string("changes-", way, "-", index))
        next = nothing
        if CHAIN[] && index < length(edits)
            next = function (holder_io)
                measure_load_of_edit(holder_io, joinpath(out, string("changes-chain-", way, "-", index)),
                                     joinpath(out, string("chain-", way, "-", index, ".tsv")), "chain", way, setting,
                                     edits[index + 1], names, runners, handle, buffer, limit)
                return nothing
            end
        end
        written = measure_load_of_edit(io, folder, joinpath(out, string("load-", way, "-", index, ".tsv")), "load", way,
                                       setting, spec, names, runners, handle, buffer, limit, next)
        push!(folders, written ? folder : "")
    end
    PAIRS[] || return nothing
    for first in eachindex(folders), second in first:length(folders)
        (isempty(folders[first]) || isempty(folders[second])) && continue
        settle_parent!()
        counts = measure_pair(LoadRunner(folders[first]), LoadRunner(folders[second]), true, handle, buffer, limit)
        label, name = string("pair_", way, "_", setting), string(first, "+", second)
        write_counts(io, label, name, counts, Dict{String, Int}())
        print_pair(label, name, counts)
    end
    return nothing
end

# With `--frozen`, the parent of the ways `all_*` and each edit process freeze their heap with
# `jl_gc_freeze`, a function of a changed Julia: the collector then frees no object that was live
# at the freeze, and writes none of them. The copies keep the automatic full collection.
const FROZEN = Ref(false)
const EMPTY_LEAF = Ref(false)

# The count of entries in the leaf cache of the dispatch. The cache is a `Memory{Any}`: its
# first slot is the index, and each other slot is a list of entries.
function count_leaf_entries()
    memory = getfield(getfield(Core.methodtable, :cache), :leafcache, :monotonic)::Memory{Any}
    count = 0
    for index in 2:length(memory)
        isassigned(memory, index) || continue
        entry = memory[index]
        while entry isa Core.TypeMapEntry
            count += 1
            entry = getfield(entry, :next, :monotonic)
        end
    end
    return count
end

# Empty the leaf cache of the dispatch with the stock insert of a method: the new method shadows
# a cached method instance of a method that only this function defines, so Julia ends each entry
# of the cache and empties it.
function empty_leaf_cache!()
    facts = add_memory!(Dict{String, Int}(), "before_")
    facts["leaf_entries_before"] = count_leaf_entries()
    space = Module(:LeafCacheEmptier)
    Core.eval(space, :(probe(value) = 1))
    Base.invokelatest(Core.eval(space, :probe), 1)
    seconds = @elapsed Core.eval(space, :(probe(value::Int) = 2))
    facts["leaf_entries_after"] = count_leaf_entries()
    facts["empty_us"] = round(Int, seconds * 1e6)
    add_memory!(facts, "after_")
    return facts
end

function freeze_parent!()
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    seconds = @elapsed bytes = ccall(:jl_gc_freeze, Csize_t, ())
    GC.enable(false)
    add_memory!(facts, "after_")
    facts["frozen_bytes"] = Int(bytes)
    facts["frozen_total_bytes"] = Int(ccall(:jl_gc_frozen_bytes, Csize_t, ()))
    facts["freeze_ms"] = round(Int, seconds * 1000)
    return facts
end

# With `--trim`, the frozen parent A then also gives the free pages of its heap of `malloc` back
# to the system before each copy (`malloc_trim(0)`), and measures a copy for each part again.
const TRIM = Ref(false)

trim_parent!() = ccall(:malloc_trim, Cint, (Csize_t,), 0)

# With `--hold`, the frozen parent A then gives the free pages of its heap of `malloc` back, and
# takes each free chunk with a `malloc` of its exact size, before each copy. The chunks stay
# taken, so the lists of glibc are empty and a copy takes its new memory from the end of the
# heap, on new pages. A `malloc` writes no byte of the chunk that it gives, so the pages that the
# trim gave back stay with the system.
const HOLD = Ref(false)
const HELD = Ptr{Cvoid}[]
const SIZES = UInt[]
const HEAP_LOW = Ref(UInt(0))

# The sizes of the free chunks of the heap of `malloc` of this process, without the last chunk,
# into `SIZES`. The heap goes from its first region to the end that `sbrk(0)` gives. The walk
# allocates nothing, so it leaves no garbage that a copy would free.
function find_free_chunk_sizes!()
    if HEAP_LOW[] == 0
        HEAP_LOW[] = minimum(region.low for region in read_regions(getpid()) if region.path == "[heap]")
        sizehint!(SIZES, 1_000_000)
        sizehint!(HELD, 4_000_000)
    end
    high = UInt(ccall(:sbrk, Ptr{Cvoid}, (Int,), 0))
    resize!(SIZES, 0)
    chunk = HEAP_LOW[]
    while chunk + 32 <= high && length(SIZES) < 1_000_000
        size = unsafe_load(Ptr{UInt}(chunk + 8)) & ~UInt(7)
        (size >= 32 && size % 16 == 0 && chunk + size <= high) || break
        next = chunk + size
        next + 16 > high && break
        (unsafe_load(Ptr{UInt}(next + 8)) & 1) == 0 && push!(SIZES, size)
        chunk = next
    end
    return SIZES
end

# A `malloc` of n bytes gives a chunk of (n + 8) rounded up to 16 bytes, so n = size - 8 asks
# for a chunk of exactly `size`. The largest go first, so that a small request finds its own
# size and does not cut a larger chunk. A request can get a chunk of the cache of the thread
# in place of the free chunk; the next pass takes the rest.
function hold_free_chunks!()
    trim_parent!()
    held, bytes, passes, left = 0, UInt(0), 0, 0
    for pass in 1:10
        sizes = sort!(find_free_chunk_sizes!(); alg = QuickSort, rev = true)
        left = length(sizes)
        isempty(sizes) && break
        passes = pass
        for size in sizes
            length(HELD) < 4_000_000 || break
            push!(HELD, Libc.malloc(size - 8))
            held += 1
            bytes += size
        end
    end
    info = ccall(:mallinfo2, NTuple{10, Csize_t}, ())
    return held, Int(bytes >> 10), passes, left, Int(info[2])
end

function has_freeze()
    try
        cglobal(:jl_gc_freeze)
        return true
    catch
        return false
    end
end

# The parent A for all parts, a copy of the loaded program: it gets the code of each part by
# the way `traced` or `list`, then it measures a copy of itself for each part, then it measures
# each edit in a copy of itself.
function prepare_all_and_measure(out::String, names::Vector{String}, runners::Vector{Any}, handle::Cint,
                                 buffer::Ptr{Int64}, limit::Int, way::String, edits::Vector{String})
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    open(joinpath(out, string("all-", way, ".tsv")), "w") do io
        traced_seconds = 0.0
        calls = if way == "traced"
            seen = Set{String}()
            for (name, runner) in zip(names, runners)
                startswith(name, "(") && continue
                seconds = @elapsed found = trace_part(runner, joinpath(out, "all.trace"), handle, limit)
                traced_seconds += seconds
                union!(seen, found)
                write_counts(io, "trace", name, Dict("calls" => length(found), "trace_ms" => round(Int, seconds * 1000)), Dict{String, Int}())
                println(rpad("trace", 30), rpad(first(name, 40), 42), lpad(length(found), 7), " calls  ", round(seconds; digits = 1), " s")
                flush(stdout)
            end
            sort!(collect(seen))
        else
            list_calls(PACKAGE[])
        end
        resolved, seconds, compile_seconds = compile_calls!(calls, PACKAGE[])
        collect_parent!()
        add_memory!(facts, "after_")
        facts["calls"], facts["calls_resolved"] = length(calls), resolved
        facts["trace_ms"] = round(Int, traced_seconds * 1000)
        facts["prepare_ms"], facts["prepare_compile_ms"] = round(Int, seconds * 1000), round(Int, compile_seconds * 1000)
        write_counts(io, string("all_", way), "(parent)", facts, Dict{String, Int}())
        println(rpad(string("all_", way), 30), length(calls), " calls, ", resolved, " resolve; compile ",
                round(compile_seconds; digits = 1), " s; the parent grew from ", facts["before_Private_Dirty_kb"], " to ",
                facts["after_Private_Dirty_kb"], " kB of its own")
        flush(stdout)
        settings = [(setting, no_full) for (setting, _, no_full) in SETTINGS[2:3]]
        FROZEN[] && push!(settings, ("frozen", false))
        FROZEN[] && TRIM[] && push!(settings, ("frozen_trimmed", false))
        FROZEN[] && HOLD[] && push!(settings, ("frozen_held", false))
        for (setting, no_full) in settings
            if setting == "frozen"
                if EMPTY_LEAF[]
                    emptied = empty_leaf_cache!()
                    write_counts(io, string("all_", way, "_empty_leaf"), "(parent)", emptied, Dict{String, Int}())
                    println(rpad(string("all_", way, "_empty_leaf"), 30), "the leaf cache went from ", emptied["leaf_entries_before"],
                            " to ", emptied["leaf_entries_after"], " entries in ", emptied["empty_us"], " us; the parent has ",
                            emptied["before_Private_Dirty_kb"], " -> ", emptied["after_Private_Dirty_kb"], " kB of its own")
                    flush(stdout)
                end
                frozen = freeze_parent!()
                write_counts(io, string("all_", way, "_freeze"), "(parent)", frozen, Dict{String, Int}())
                println(rpad(string("all_", way, "_freeze"), 30), "froze ", frozen["frozen_bytes"] >> 20, " MB in ",
                        frozen["freeze_ms"], " ms; the parent has ", frozen["after_Private_Dirty_kb"], " kB of its own")
                flush(stdout)
            elseif setting == "frozen_trimmed"
                settle_parent!()
                trimmed = add_memory!(Dict{String, Int}(), "before_")
                trimmed["trim_ms"] = round(Int, 1000 * @elapsed trim_parent!())
                add_memory!(trimmed, "after_")
                write_counts(io, string("all_", way, "_trim"), "(parent)", trimmed, Dict{String, Int}())
                println(rpad(string("all_", way, "_trim"), 30), "trimmed in ", trimmed["trim_ms"], " ms; the parent has ",
                        trimmed["before_Private_Dirty_kb"], " -> ", trimmed["after_Private_Dirty_kb"], " kB of its own, its heap ",
                        trimmed["before_heap_Private_Dirty_kb"], " -> ", trimmed["after_heap_Private_Dirty_kb"], " kB")
                flush(stdout)
            elseif setting == "frozen_held"
                settle_parent!()
                held = add_memory!(Dict{String, Int}(), "before_")
                seconds = @elapsed found = hold_free_chunks!()
                held["held_chunks"], held["held_kb"], held["hold_rounds"], held["free_chunks_left"], held["malloc_free_chunks_left"] = found
                held["hold_ms"] = round(Int, seconds * 1000)
                add_memory!(held, "after_")
                write_counts(io, string("all_", way, "_hold"), "(parent)", held, Dict{String, Int}())
                println(rpad(string("all_", way, "_hold"), 30), "took ", held["held_chunks"], " chunks (", held["held_kb"] >> 10,
                        " MB) in ", held["hold_rounds"], " rounds, ", held["hold_ms"], " ms; ", held["free_chunks_left"],
                        " free chunks left; the parent has ", held["before_Private_Dirty_kb"], " -> ", held["after_Private_Dirty_kb"],
                        " kB of its own")
                flush(stdout)
            end
            for (name, runner) in zip(names, runners)
                settle_parent!()
                setting == "frozen_trimmed" && trim_parent!()
                setting == "frozen_held" && hold_free_chunks!()
                counts, fields = measure(runner, no_full, handle, buffer, limit)
                label = string("all_", way, "_", setting)
                write_counts(io, label, name, counts, fields)
                print_alone(label, name, counts)
            end
            # A copy that only applies an edit: what the apply writes, with no compile after it.
            for spec in edits
                runner = make_apply_runner(spec)
                settle_parent!()
                counts, fields = measure(runner, true, handle, buffer, limit)
                label = string("apply_", way, "_", setting)
                write_counts(io, label, spec, counts, fields)
                print_alone(label, spec, counts)
            end
        end
        precompile(apply_edit!, (String,))
        LOAD[] && measure_loads(io, out, way, last(settings)[1], edits, names, runners, handle, buffer, limit)
        for (index, spec) in enumerate(edits)
            in_middle_process(handle, length(names) * limit + 3600, string("the edit ", spec)) do
                measure_after_edit(joinpath(out, string("edit-", way, "-", index, ".tsv")), spec, calls, names, runners,
                                   handle, buffer, limit)
            end
        end
    end
    return nothing
end

function collect_parent!()
    GC.enable(true)
    full = Base.gc_num().full_sweep
    GC.gc(true)
    Base.gc_num().full_sweep == full && GC.gc(true)
    GC.gc(false)
    GC.gc(false)
    GC.enable(false)
    return nothing
end

function settle_parent!()
    GC.enable(true)
    GC.gc(false)
    GC.gc(false)
    GC.enable(false)
    return nothing
end

# plain: the parent takes no care, and its collector works as always.
# collected: the parent collects before each copy until each live object is old and marked.
# collected_no_full: the same, and the copy turns the automatic full collection off.
const SETTINGS = (("plain", false, false), ("collected", true, false), ("collected_no_full", true, true))

function median_of(values::Vector{Int})
    isempty(values) && return 0
    sorted = sort(values)
    return sorted[(length(sorted) + 1) ÷ 2]
end

function run_all(out::String, names::Vector{String}, runners::Vector{Any}, null_runner, limit::Int, warm::Bool = false, cold = nothing;
                 ways::Vector{String} = String[], edits::Vector{String} = String[])
    cold_settings = filter(setting -> cold === nothing || setting[1] == cold, collect(SETTINGS))
    handle = jit_handle()
    println("the handle of the JIT: ", handle, "; threads: ", Threads.nthreads(), "; buffer tag: ", repr(BUFFER_TAG))
    buffer = Ptr{Int64}(Libc.malloc(64 * 8))
    warm!(null_runner, buffer)
    measure(null_runner, false, handle, buffer, limit)
    isempty(cold_settings) || run_cold(out, names, runners, null_runner, limit, handle, buffer, cold_settings)
    GC.enable(true)
    (warm || "each_ran" in ways) && run_prepared_each(out, names, runners, handle, buffer, limit, "ran")
    "each_traced" in ways && run_prepared_each(out, names, runners, handle, buffer, limit, "traced")
    for way in ("list", "traced")
        string("all_", way) in ways || continue
        in_middle_process(handle, 6 * 3600, string("the parent for all parts, ", way)) do
            prepare_all_and_measure(out, names, runners, handle, buffer, limit, way, edits)
        end
    end
    return nothing
end

function run_cold(out::String, names::Vector{String}, runners::Vector{Any}, null_runner, limit::Int, handle::Cint,
                  buffer::Ptr{Int64}, cold_settings)
    rows = Tuple{String, String, Dict{String, Int}}[]
    all_fields = Dict{String, Dict{String, Int}}()
    start = Base.gc_num()
    println("the parent before the first copy: ", start.pause, " collections, ", start.full_sweep, " full; resident ",
            Sys.maxrss() >> 20, " MB at most")
    for (setting, collected, no_full) in cold_settings
        collected && collect_parent!()
        fields_of_setting = get!(all_fields, setting, Dict{String, Int}())
        for (name, runner) in zip(vcat("(nothing)", names), vcat(Any[null_runner], runners))
            collected && settle_parent!()
            seconds = @elapsed ((counts, fields) = measure(runner, no_full, handle, buffer, limit))
            push!(rows, (setting, name, counts))
            name == "(nothing)" || for (key, value) in fields
                bump!(fields_of_setting, key, value)
            end
            alone = sum(value for (key, value) in counts if startswith(key, "pages_copied_") || startswith(key, "pages_new_"); init = 0)
            println(rpad(setting, 18), rpad(first(name, 44), 46), "ended ", counts["ended"], "  alone ", lpad(alone * 4, 8), " kB  ",
                    round(seconds; digits = 1), " s")
            flush(stdout)
        end
    end
    GC.enable(true)
    open(joinpath(out, "fields.tsv"), "w") do io
        for (setting, found) in all_fields, (key, value) in found
            println(io, setting, '\t', key, '\t', value)
        end
    end
    keys_sorted = sort!(collect(reduce(union, (keys(row[3]) for row in rows); init = Set{String}())))
    open(joinpath(out, "rows.tsv"), "w") do io
        println(io, join(vcat(["setting", "part"], keys_sorted), '\t'))
        for (setting, name, counts) in rows
            println(io, join(vcat([setting, name], [string(get(counts, key, 0)) for key in keys_sorted]), '\t'))
        end
    end
    open(joinpath(out, "summary.txt"), "w") do io
        for target in (io, stdout)
            println(target, "\n== For each setting: the middle value and the sum over the parts (the part \"(nothing)\" apart) ==")
            for key in keys_sorted
                println(target, key)
                for (setting, _, _) in cold_settings
                    values = [get(counts, key, 0) for (s, name, counts) in rows if s == setting && name != "(nothing)"]
                    nothing_value = first([get(counts, key, 0) for (s, name, counts) in rows if s == setting && name == "(nothing)"])
                    println(target, "    ", rpad(setting, 18), " middle ", lpad(median_of(values), 12), "   sum ", lpad(sum(values; init = 0), 14),
                            "   (nothing) ", lpad(nothing_value, 10))
                end
            end
            println(target, "\n== Words that changed inside an object that existed at the copy, by type and field ==")
            for (setting, _, _) in cold_settings
                println(target, setting)
                found = sort!(collect(all_fields[setting]); by = last, rev = true)
                for (key, value) in first(found, 30)
                    println(target, "    ", lpad(value, 10), "  ", key)
                end
            end
        end
    end
    return nothing
end

# ---------------------------------------------------------------- the two kinds of run

const TOY_KEEP = Any[]
const TOY_TABLE = Dict{Int, Any}()

function toy_parts()
    names = String[]
    runners = Any[]
    add(name, f) = (push!(names, name); push!(runners, () -> (f(); (Int64(1), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0)))))
    add("allocate and keep 40 MB", () -> (kept = Any[]; for i in 1:400_000; push!(kept, (i, string(i), [i])); end; push!(TOY_KEEP, kept)))
    add("garbage, 3 GB", () -> (total = 0; for i in 1:30_000_000; total += length(string(i, "-", i)); end; total))
    add("compile new code", () -> begin
        f = Core.eval(Main, :(x -> sum(abs2, sort!(rand(x)))))
        Base.invokelatest(f, 1000)
        Base.invokelatest(Core.eval(Main, :(d -> join(sort!(collect(keys(d))), ","))), Dict("a" => 1, "b" => 2))
        match(r"(\d+)-(\d+)", "12-34")
    end)
    add("a full collection", () -> GC.gc(true))
    add("change old objects", () -> (for i in 1:50_000; TOY_TABLE[i] = (i, i); end))
    return names, runners
end

function main(arguments::Vector{String})
    address_of(T) = UInt(pointer_from_objref(T))
    (is_concrete_at(address_of(Int)) && is_concrete_at(address_of(Vector{Any})) &&
     !is_concrete_at(address_of(AbstractVector{Int})) && !is_concrete_at(address_of(Integer))) ||
        error("the concrete flag of a DataType is not at the expected place")
    out = arguments[1]
    mkpath(out)
    if arguments[2] == "toy"
        for i in 1:1_500_000
            push!(TOY_KEEP, (i, string("item ", i), Ref(i)))
        end
        for i in 1:200_000
            TOY_TABLE[i] = (i, string(i))
        end
        names, runners = toy_parts()
        null_runner = () -> (Int64(0), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
        Base.invokelatest(run_all, out, names, runners, null_runner, 600)
        return nothing
    end
    package, suite_name = arguments[3], arguments[4]
    limit = 0
    only = nothing
    skip = nothing
    warm = "--warm" in arguments
    warm && (arguments = filter(!=("--warm"), arguments))
    FROZEN[] = "--frozen" in arguments
    FROZEN[] && (arguments = filter(!=("--frozen"), arguments))
    FROZEN[] && !has_freeze() && error("--frozen needs a Julia with `jl_gc_freeze`")
    TRIM[] = "--trim" in arguments
    TRIM[] && (arguments = filter(!=("--trim"), arguments))
    TRIM[] && !FROZEN[] && error("--trim needs --frozen")
    HOLD[] = "--hold" in arguments
    HOLD[] && (arguments = filter(!=("--hold"), arguments))
    HOLD[] && !FROZEN[] && error("--hold needs --frozen")
    LOAD[] = "--load" in arguments
    LOAD[] && (arguments = filter(!=("--load"), arguments))
    CHAIN[] = "--chain" in arguments
    CHAIN[] && (arguments = filter(!=("--chain"), arguments))
    CHAIN[] && !LOAD[] && error("--chain needs --load")
    PAIRS[] = "--pairs" in arguments
    PAIRS[] && (arguments = filter(!=("--pairs"), arguments))
    PAIRS[] && !LOAD[] && error("--pairs needs --load")
    EMPTY_LEAF[] = "--empty-leaf" in arguments
    EMPTY_LEAF[] && (arguments = filter(!=("--empty-leaf"), arguments))
    EMPTY_LEAF[] && !FROZEN[] && error("--empty-leaf needs --frozen")
    cold = nothing
    ways = String[]
    edits = String[]
    i = 5
    while i <= length(arguments)
        arguments[i] == "--cold" && (cold = arguments[i + 1])
        arguments[i] == "--limit" && (limit = parse(Int, arguments[i + 1]))
        arguments[i] == "--only" && (only = Regex(arguments[i + 1]))
        arguments[i] == "--skip" && (skip = Regex(arguments[i + 1]))
        arguments[i] == "--ways" && append!(ways, split(arguments[i + 1], ','))
        arguments[i] == "--edit" && push!(edits, arguments[i + 1])
        i += 2
    end
    seconds = @elapsed Core.eval(Main, Expr(:using, Expr(:., Symbol(package))))
    println("the load of ", package, " took ", round(seconds; digits = 1), " s")
    if LOAD[]
        seconds = @elapsed Core.eval(Main, :(using CompilerServer))
        COMPILER_SERVER[] = Base.invokelatest(getglobal, Main, :CompilerServer)::Module
        println("the load of CompilerServer took ", round(seconds; digits = 1), " s")
    end
    Base.invokelatest(run_suite_parts, out, package, suite_name, limit, only, skip, warm, cold, ways, edits)
    return nothing
end

function run_suite_parts(out, package, suite_name, limit, only, skip, warm, cold, ways, edits)
    tests = getglobal(Main, Symbol(package))
    PACKAGE[] = tests
    suite = getglobal(tests, Symbol(suite_name))
    listed = tests.list_parts(suite; level = :fast)
    only === nothing || filter!(entry -> occursin(only, entry.part.name), listed)
    skip === nothing || filter!(entry -> !occursin(skip, entry.part.name), listed)
    if limit > 0 && length(listed) > limit
        step = length(listed) / limit
        listed = [listed[floor(Int, (k - 1) * step) + 1] for k in 1:limit]
    end
    println(length(listed), " parts")
    run_one = function (part, path)
        record = tests.run_part(part; suite = path)
        return (Int64(record.pass), Int64(record.fail), Int64(record.error), Int64(record.broken),
                round(Int64, record.compile_seconds * 1000), Int64(record.allocated_bytes))
    end
    names = String[entry.part.name for entry in listed]
    runners = Any[let entry = entry; () -> run_one(entry.part, entry.suite); end for entry in listed]
    null_part = tests.TestPart(() -> nothing; name = "nothing")
    null_runner = () -> run_one(null_part, "probe")
    quick_part = tests.TestPart(() -> GC.gc(false); name = "quick")
    full_part = tests.TestPart(() -> GC.gc(true); name = "full")
    pushfirst!(names, "(one quick collection)", "(one full collection)")
    pushfirst!(runners, () -> run_one(quick_part, "probe"), () -> run_one(full_part, "probe"))
    run_all(out, names, runners, null_runner, 900, warm, cold; ways, edits)
    return nothing
end

main(ARGS)
