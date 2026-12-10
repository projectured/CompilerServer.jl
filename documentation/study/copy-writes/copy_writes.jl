# What a copy of a process by `fork` writes, by kind.
#
#     julia --startup-file=no --threads=1 --gcthreads=1,0 copy_writes.jl OUT toy
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=ENV copy_writes.jl OUT suite PACKAGE SUITE
#           [--limit N] [--only REGEX] [--skip REGEX] [--cold SETTING] [--warm]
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
# The mode `toy` needs no project: it measures five small actions in a process with about
# 200 MB of small objects. The mode `suite` measures the fast parts of a test suite that
# gives `list_parts`, `run_part` and `TestPart`, as the test packages of projectured-julia do.
#
# Outputs in OUT: `rows.tsv` (one row for each setting and part), `fields.tsv` (the words that
# changed inside an object of the parent, by type and field), `summary.txt`, and with `--warm`
# one file `warm-N.tsv` for each part. `report.py` makes the tables from them.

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

# Compare one page that existed at the copy.
function compare_page!(counts, fields, twin::Side, copy::Side, kind::String, address::UInt,
                       before::Vector{UInt}, after::Vector{UInt})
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
    for i in 1:512
        x, y = before[i], after[i]
        x == y && continue
        differ += 1
        word = address + 8 * (i - 1)
        if kind != "pool"
            (x ⊻ y) <= 3 ? (bits += 1) : (data += 1)
            kind == "image" && label_image_word!(counts, fields, twin, word, address, before, y)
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
                    compare_page!(counts, fields, twin, copy, page_kind, address, before, after)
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

# The middle process: it runs the part one time, so that it holds the compiled code and the
# state of the part. Then it measures a copy of itself that runs the part again.
function measure_from_warm_parent(path::String, name::String, @nospecialize(runner), handle::Cint, buffer::Ptr{Int64}, limit::Int)
    GC.enable(true)
    SELF_MEMORY[] = Cint(-1)
    started = time_ns()
    first_result = try
        Base.invokelatest(runner)::NTuple{6, Int64}
    catch
        (Int64(-1), Int64(0), Int64(0), Int64(0), Int64(0), Int64(0))
    end
    first_ns = Int(time_ns() - started)
    open(path, "w") do io
        for (setting, collected, no_full) in SETTINGS
            collected && (collect_parent!(); settle_parent!())
            counts, fields = measure(runner, no_full, handle, buffer, limit)
            GC.enable(true)
            counts["first_pass"], counts["first_fail"], counts["first_error"] = first_result[1], first_result[2], first_result[3]
            counts["first_compile_ms"], counts["first_allocated_bytes"], counts["first_time_ns"] = first_result[5], first_result[6], first_ns
            for (key, value) in counts
                println(io, "warm_", setting, '\t', name, '\t', key, '\t', value)
            end
            for (key, value) in fields
                println(io, "warm_", setting, '\t', name, '\t', "field:", key, '\t', value)
            end
            flush(io)
            alone = sum(value for (key, value) in counts if startswith(key, "pages_copied_") || startswith(key, "pages_new_"); init = 0)
            println(rpad("warm_" * setting, 24), rpad(first(name, 40), 42), "ended ", counts["ended"], "  alone ", lpad(alone * 4, 8), " kB")
            flush(stdout)
        end
    end
    return nothing
end

function run_warm(out::String, names::Vector{String}, runners::Vector{Any}, handle::Cint, buffer::Ptr{Int64}, limit::Int)
    for (index, (name, runner)) in enumerate(zip(names, runners))
        startswith(name, "(") && continue
        path = joinpath(out, string("warm-", index, ".tsv"))
        parent = ccall(:getpid, Cint, ())
        flush(stdout)
        pid = ccall(:fork, Cint, ())
        if pid == 0
            code = Cint(0)
            try
                copy_start!(handle, parent)
                measure_from_warm_parent(path, name, runner, handle, buffer, limit)
            catch failure
                println("  the warm run of ", name, " failed: ", sprint(showerror, failure))
                code = Cint(1)
            end
            flush(stdout)
            ccall(:_exit, Cvoid, (Cint,), code)
        end
        pid > 0 || error("the process can not make a copy of itself")
        status = Ref{Cint}(0)
        waited = 0.0
        while ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 1) == 0
            Libc.systemsleep(0.05)
            waited += 0.05
            waited > 600 && ccall(:kill, Cint, (Cint, Cint), pid, 9)
        end
        status[] == 0 || println("  the middle process of ", name, " ended with the status ", status[])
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

function run_all(out::String, names::Vector{String}, runners::Vector{Any}, null_runner, limit::Int, warm::Bool = false, cold = nothing)
    cold_settings = filter(setting -> cold === nothing || setting[1] == cold, collect(SETTINGS))
    handle = jit_handle()
    println("the handle of the JIT: ", handle, "; threads: ", Threads.nthreads(), "; buffer tag: ", repr(BUFFER_TAG))
    buffer = Ptr{Int64}(Libc.malloc(64 * 8))
    warm!(null_runner, buffer)
    measure(null_runner, false, handle, buffer, limit)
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
    warm && run_warm(out, names, runners, handle, buffer, limit)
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
    cold = nothing
    i = 5
    while i <= length(arguments)
        arguments[i] == "--cold" && (cold = arguments[i + 1])
        arguments[i] == "--limit" && (limit = parse(Int, arguments[i + 1]))
        arguments[i] == "--only" && (only = Regex(arguments[i + 1]))
        arguments[i] == "--skip" && (skip = Regex(arguments[i + 1]))
        i += 2
    end
    seconds = @elapsed Core.eval(Main, Expr(:using, Expr(:., Symbol(package))))
    println("the load of ", package, " took ", round(seconds; digits = 1), " s")
    Base.invokelatest(run_suite_parts, out, package, suite_name, limit, only, skip, warm, cold)
    return nothing
end

function run_suite_parts(out, package, suite_name, limit, only, skip, warm, cold)
    tests = getglobal(Main, Symbol(package))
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
    run_all(out, names, runners, null_runner, 900, warm, cold)
    return nothing
end

main(ARGS)
