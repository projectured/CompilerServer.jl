# The cascade by a link of references (step D, the first prototype, design in
# `documentation/design/linked-products.md`). The file of a package B names each object of a
# package A by the index of A among the required modules of B and the word
# offset of the object in the heap of A (`add_external_linkage` of
# `src/staticdata.c`). After A is written again, its objects move: a link of B
# maps each such reference to the new offset of its object, by the key of the
# object, and writes the file of B with no run of B.
#
# The layout that this reader follows is that of `jl_save_system_image_to_stream`
# and `write_header` of Julia 1.14 (format version 18), with an uncompressed heap.

const LINK_TAG_SHIFT = 61               # RELOC_TAG_OFFSET
const LINK_DEPS_SHIFT = 40              # DEPS_IDX_OFFSET
const LINK_SYSIMAGE_LINKAGE = 0x5       # the index is in the reference
const LINK_EXTERNAL_LINKAGE = 0x6       # the index is in a list of link ids
const LINK_CACHE_ALIGNMENT = Sys.ARCH === :aarch64 && Sys.isapple() || Sys.ARCH === :powerpc64le ? 128 : 64
const LINK_FORMAT_VERSION = 18          # JI_FORMAT_VERSION
# The special roots of a package file: the worklist, the order of the module
# initialization, the methods of other modules and their records, the new
# external code, and the roots of the methods.
const LINK_SPECIAL_ROOTS = 6

link_u16(b, i) = reinterpret(UInt16, b[i+1:i+2])[1]
link_u32(b, i) = reinterpret(UInt32, b[i+1:i+4])[1]
link_u64(b, i) = reinterpret(UInt64, b[i+1:i+8])[1]
function link_put!(b, i, v::Union{UInt32, UInt64})
    copyto!(b, i + 1, reinterpret(UInt8, [v]))
    return b
end
link_align(i, a) = (i + a - 1) & ~(a - 1)

# The positions of a bitmap with one bit for each word of the heap, in the order
# of the addresses (`jl_write_relocbitmap`). The bitmap has `words` words.
function link_read_bitmap(b, i, words)
    positions = Int[]
    for w in 0:words-1
        bits = link_u64(b, i + 8w)
        while bits != 0
            push!(positions, 8 * (64w + trailing_zeros(bits)))
            bits &= bits - 1
        end
    end
    return positions, i + 8words
end

"""
    PackageFile

A package file (`.ji`) read at the level of its sections and references: the
place of its checksum, the start and the end of its heap, the words of the type
tags and of the references, the records of its slots and of its functions, and
the lists of link ids.
All places are 0-based offsets into `bytes`.
"""
struct PackageFile
    bytes::Vector{UInt8}
    checksum_at::Int
    datastart::Int
    dataend::Int
    gctags::Vector{Int}
    relocs::Vector{Int}
    gvars_at::Int
    ngvars::Int
    fptrs_at::Int
    nfptrs::Int
    link_ids::NamedTuple{(:gctags, :relocs, :gvars, :fnvars), NTuple{4, Vector{UInt32}}}
    external_fns_begin::Int
    build_id_lo::UInt64
end

function read_package_file(path::AbstractString)
    b = read(path)
    String(b[1:8]) == "\373jli\r\n\032\n" || error("$path is no package file")
    version = Int(link_u16(b, 8))
    version == LINK_FORMAT_VERSION ||
        error("$path has the format version $version, and this reader follows the version $LINK_FORMAT_VERSION")
    i = 8 + 2 + 2 + 1                         # magic, version, BOM, size of a pointer
    for _ in 1:4                              # uname, arch, version, GC ABI
        i = findnext(==(0x00), b, i + 1)
    end
    flags = link_u32(b, i)
    i += 4
    if flags & 0x1 != 0                       # a package image: the git branch and commit
        for _ in 1:2
            i = findnext(==(0x00), b, i + 1)
        end
    end
    checksum_at = i
    datastart = Int(link_u64(b, i + 4))
    dataend = Int(link_u64(b, i + 12))
    # The first worklist entry of the header: three bytes of flags, then a name,
    # the uuid, and the low half of the build id.
    j = i + 20 + 3
    namelen = Int(link_u32(b, j))
    build_id_lo = link_u64(b, j + 4 + namelen + 16)
    # The sections of the heap: the objects (whose size word is at the base),
    # then each section as a length, padding and its bytes.
    q = datastart + 8 + Int(link_u64(b, datastart))
    function section(q, align)
        len = Int(link_u64(b, q))
        start = link_align(q + 8, align)
        return start, len, start + len
    end
    _, _, q = section(q, LINK_CACHE_ALIGNMENT)          # const_data
    _, _, q = section(q, 8)                             # symbols
    relocs_at, _, q = section(q, 8)
    gvars_at, gvars_len, q = section(q, 8)
    fptrs_at, fptrs_len, q = section(q, 8)
    q = link_align(q, 8) + LINK_SPECIAL_ROOTS * 8
    lists = Vector{UInt32}[]
    for _ in 1:4
        n = Int(link_u32(b, q))
        push!(lists, UInt32[link_u32(b, q + 4 + 4k) for k in 0:n-1])
        q += 4 + 4n
    end
    external_fns_begin = Int(link_u32(b, q))
    # The data of a file with an uncompressed heap ends after that word.
    q + 4 == dataend ||
        error("$path does not have the layout that this reader follows: its sections end at $(q + 4), and its data ends at $dataend")
    # The two bitmaps cover the heap with its size word, one bit for each word.
    words = ((Int(link_u64(b, datastart)) + 8) ÷ 8 + 63) ÷ 64
    gctags, r = link_read_bitmap(b, relocs_at, words)
    relocs, _ = link_read_bitmap(b, r, words)
    return PackageFile(b, checksum_at, datastart, dataend, gctags, relocs, gvars_at, gvars_len ÷ 8,
                       fptrs_at, fptrs_len ÷ 8,
                       (gctags = lists[1], relocs = lists[2], gvars = lists[3], fnvars = lists[4]),
                       external_fns_begin, build_id_lo)
end

"""
    ImageReference

A word of a package file that names an object of another image: its place in
the file, the index of the image among the required modules (0 for the system
image), and the word offset of the object in the heap of that image.
"""
struct ImageReference
    at::Int
    depsidx::Int
    offset::UInt64
end

# The references of `f` to other images: the type tags, the references, and the
# records of the slots, each kind with its list of link ids.
function image_references(f::PackageFile)
    refs = ImageReference[]
    b = f.bytes
    function add(at, ids, k)
        w = link_u64(b, at)
        tag = w >> LINK_TAG_SHIFT
        if tag == LINK_SYSIMAGE_LINKAGE
            push!(refs, ImageReference(at, Int((w >> LINK_DEPS_SHIFT) & ((UInt64(1) << (LINK_TAG_SHIFT - LINK_DEPS_SHIFT)) - 1)),
                                       w & ((UInt64(1) << LINK_DEPS_SHIFT) - 1)))
        elseif tag == LINK_EXTERNAL_LINKAGE
            k[] += 1
            push!(refs, ImageReference(at, Int(ids[k[]]), w & ((UInt64(1) << LINK_TAG_SHIFT) - 1)))
        end
    end
    for (positions, ids) in ((f.gctags, f.link_ids.gctags), (f.relocs, f.link_ids.relocs))
        k = Ref(0)
        for pos in positions
            add(f.datastart + pos, ids, k)
        end
    end
    kg, kf = Ref(0), Ref(0)
    for i in 0:f.ngvars-1
        i < f.external_fns_begin ? add(f.gvars_at + 8i, f.link_ids.gvars, kg) :
                                   add(f.gvars_at + 8i, f.link_ids.fnvars, kf)
    end
    return refs
end

# The index of `pkg` among the required modules of the package file `path`, as a
# reference names it: 1 for the first one (0 is the system image).
function link_depsidx(path::String, pkg::Base.PkgId)
    _, _, required, _ = Base.parse_cache_header(path)
    k = findfirst(r -> r.first == pkg, required)
    k === nothing && error("$pkg is no required module of $path")
    return k
end

"""
    link_keys(path, pkg) -> Dict{UInt64, Any}

In a process that has loaded the package file `path` and its required module
`pkg`: the key of each object of `pkg` that the file names, by its word offset.
An object with no key maps to `nothing`.
"""
function link_keys(path::String, pkg::Base.PkgId)
    f = read_package_file(path)
    depsidx = link_depsidx(path, pkg)
    mod = Base.root_module(pkg)
    globals = apart_globals()
    keys = Dict{UInt64, Any}()
    for r in image_references(f)
        r.depsidx == depsidx && !haskey(keys, r.offset) || continue
        obj = ccall(:jl_image_object_at, Any, (Any, Csize_t), mod, r.offset)
        keys[r.offset] = apart_key(obj, globals)
    end
    return keys
end

"""
    link_offsets(keys, pkg, ji) -> (offsets, build_id)

In a process that has loaded the new package file `ji` of `pkg`: the new word
offset of the object of each key of `keys`, by its old offset, and the build id
of the new file. A key of a value (an immutable object, such as the debug info
of an inlined callee) takes an equal object (`===`) of the image of `pkg`; the
objects of the image are the places of the type tags of `ji`. An object that is
not in the image of `pkg` maps to `nothing`.
"""
function link_offsets(keys::Dict{UInt64, Any}, pkg::Base.PkgId, ji::String)
    mod = Base.root_module(pkg)
    image = ccall(:jl_object_image_offset, Any, (Any,), mod)[1]
    # The objects of the image by their type, for a key of a value.
    f = read_package_file(ji)
    by_type = IdDict{Any, Vector{Tuple{Any, UInt64}}}()
    for pos in f.gctags
        offset = UInt64((pos + 8) ÷ 8)
        obj = ccall(:jl_image_object_at, Any, (Any, Csize_t), mod, offset)
        push!(get!(() -> Tuple{Any, UInt64}[], by_type, typeof(obj)), (obj, offset))
    end
    offsets = Dict{UInt64, Union{UInt64, Nothing}}()
    for (old, key) in keys
        obj = key === nothing ? nothing : apart_value(key)
        at = obj === nothing ? nothing : ccall(:jl_object_image_offset, Any, (Any,), obj)
        if at isa Core.SimpleVector && at[1] == image
            offsets[old] = UInt64(at[2])
        elseif key isa ApartKey && key.kind === :value && obj !== nothing
            same = [offset for (other, offset) in get(by_type, typeof(obj), Tuple{Any, UInt64}[]) if other === obj]
            offsets[old] = length(same) == 1 ? same[1] : nothing
        else
            offsets[old] = nothing
        end
    end
    return offsets, Base.module_build_id(mod)
end

"""
    link_package_file!(ji, so, pkg, offsets, build_id)

Link the package file `ji` (with its native code `so`) against a new file of
its required module `pkg`: each reference into `pkg` gets the new offset of its
object (`offsets`, from `link_offsets`), the header the new build id of `pkg`,
and both files new checksums. Answer the count of references that changed, or
throw when a reference has no new offset.
"""
function link_package_file!(ji::String, so::String, pkg::Base.PkgId, offsets, build_id::UInt128)
    f = read_package_file(ji)
    depsidx = link_depsidx(ji, pkg)
    b = f.bytes
    changed = 0
    for r in image_references(f)
        r.depsidx == depsidx || continue
        new = get(offsets, r.offset, nothing)
        new === nothing && error("no new offset for the object at the word offset $(r.offset) of $pkg")
        w = link_u64(b, r.at)
        tag = w >> LINK_TAG_SHIFT
        word = tag == LINK_SYSIMAGE_LINKAGE ?
            (tag << LINK_TAG_SHIFT) | (UInt64(depsidx) << LINK_DEPS_SHIFT) | new :
            (tag << LINK_TAG_SHIFT) | new
        word != w && (changed += 1)
        link_put!(b, r.at, word)
    end
    # The required module in the header: its uuid, then its build id.
    _, _, required, _ = Base.parse_cache_header(ji)
    old_id = required[depsidx].second
    uuid = UInt128(pkg.uuid)
    needle = reinterpret(UInt8, [UInt64(uuid >> 64), UInt64(uuid & typemax(UInt64)),
                                 UInt64(old_id >> 64), UInt64(old_id & typemax(UInt64))])
    at = findfirst(needle, view(b, 1:f.datastart))
    at === nothing && error("the build id of $pkg is not in the header of $ji")
    link_put!(b, first(at) - 1 + 16, UInt64(build_id >> 64))
    # The low half of the build id of `pkg` is also the key of the roots of its
    # methods: a compressed source in this file of a code instance of a method of
    # `pkg` names a root by that key. It is a random number, so each place of its
    # eight bytes is such a key.
    old_lo = reinterpret(UInt8, [UInt64(old_id & typemax(UInt64))])
    new_lo = reinterpret(UInt8, [UInt64(build_id & typemax(UInt64))])
    keys = findall(old_lo, b)
    for p in keys
        copyto!(b, first(p), new_lo)
    end
    link_finish!(ji, so, b, f)
    return changed
end

# The BLAKE3 hash of `data` in `n` bytes, by the hasher of LLVM.
function link_blake3(data::AbstractVector{UInt8}, n::Int)
    hasher = zeros(UInt8, 4096)                 # more than `sizeof(llvm_blake3_hasher)`
    out = zeros(UInt8, n)
    llvm = Libc.Libdl.dlopen(Base.libllvm_path())
    init, update, finalize = (Libc.Libdl.dlsym(llvm, f) for f in
                              (:llvm_blake3_hasher_init, :llvm_blake3_hasher_update, :llvm_blake3_hasher_finalize))
    GC.@preserve hasher data out begin
        ccall(init, Cvoid, (Ptr{UInt8},), hasher)
        ccall(update, Cvoid, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), hasher, data, length(data))
        ccall(finalize, Cvoid, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), hasher, out, n)
    end
    return out
end

# Write again the GNU build id note of the ELF shared object `native` after a
# change of its bytes, as `lld --build-id` writes it: the hash of the hashes of
# each MiB of the file, with the note set to zeros. lld makes a hash of the size
# of SHA-1 with BLAKE3. A file of another format keeps its bytes.
function link_build_id_note!(native::Vector{UInt8})
    native[1:4] == b"\x7fELF" && native[5] == 0x02 || return native
    shoff = Int(link_u64(native, 0x28))
    shentsize = Int(reinterpret(UInt16, native[0x3a+1:0x3a+2])[1])
    shnum = Int(reinterpret(UInt16, native[0x3c+1:0x3c+2])[1])
    for k in 0:shnum-1
        sh = shoff + k * shentsize
        link_u32(native, sh + 4) == 7 || continue                 # SHT_NOTE
        i = Int(link_u64(native, sh + 24))
        stop = i + Int(link_u64(native, sh + 32))
        while i + 12 <= stop
            namesz, descsz, type = link_u32(native, i), link_u32(native, i + 4), link_u32(native, i + 8)
            name_at = i + 12
            desc_at = name_at + link_align(Int(namesz), 4)
            if type == 3 && native[name_at+1:name_at+Int(namesz)] == b"GNU\0"   # NT_GNU_BUILD_ID
                n = Int(descsz)
                native[desc_at+1:desc_at+n] .= 0x00
                chunks = [link_blake3(view(native, s:min(s + 2^20 - 1, length(native))), n)
                          for s in 1:2^20:length(native)]
                copyto!(native, desc_at + 1, link_blake3(reduce(vcat, chunks), n))
                return native
            end
            i = desc_at + link_align(Int(descsz), 4)
        end
    end
    return native
end

# Write the new checksums of a package file with the heap of `b`: the checksum
# of the heap in the header and in the native code, the build id note of the
# native code, and the two checksums at the end of the `.ji` file.
function link_finish!(ji::String, so::String, b::Vector{UInt8}, f::PackageFile)
    old = link_u32(b, f.checksum_at)
    checksum = Base._crc32c(view(b, f.datastart+1:f.dataend))
    link_put!(b, f.checksum_at, checksum)
    # A package file with no machine code has no native code file: `so` is then
    # `ji`, and the checksum of the native code in the file stays 0.
    if so != ji
        native = read(so)
        places = findall(reinterpret(UInt8, [old]), native)
        length(places) == 1 || error("the checksum of the heap is not once in $so")
        link_put!(native, first(places[1]) - 1, checksum)
        link_build_id_note!(native)
        write(so, native)
        link_put!(b, length(b) - 8, Base._crc32c(native))
    end
    link_put!(b, length(b) - 4, Base._crc32c(view(b, 1:length(b)-4)))
    write(ji, b)
    return checksum
end

"""
    link_differences(a, b) -> Dict{String, Int} or nothing

The words in which the package files `a` and `b` differ, by their place: the
checksum of the header, another word of the header, the object id that the
writer puts before each mutable object (`jl_object_id`), the record of the
slots, the record of the functions, the checksums at the end, and any other
word. `nothing` when the files have other sizes.
"""
function link_differences(a::AbstractString, b::AbstractString)
    fa, fb = read_package_file(a), read_package_file(b)
    length(fa.bytes) == length(fb.bytes) || return nothing
    tags = Set(fa.gctags)
    classes = Dict{String, Int}()
    for w in unique(i - 1 - (i - 1) % 8 for i in eachindex(fa.bytes) if fa.bytes[i] != fb.bytes[i])
        class = w < fa.datastart ? (w <= fa.checksum_at < w + 8 ? "header checksum" : "header") :
                w >= fa.dataend ? "end checksums" :
                (w - fa.datastart + 8) in tags ? "object ids" :
                fa.gvars_at <= w < fa.gvars_at + 8fa.ngvars ? "slot record" :
                fa.fptrs_at <= w < fa.fptrs_at + 8fa.nfptrs ? "function record" : "other"
        classes[class] = get(classes, class, 0) + 1
    end
    return classes
end

# The places of the low half of the build id and of the hash in the object of a
# module (`jl_module_t`), from a module of this process.
function link_module_offsets()
    m = Base
    lo = UInt64(Base.module_build_id(m) & typemax(UInt64))
    h = UInt64(objectid(m))
    GC.@preserve m begin
        p = Ptr{UInt64}(pointer_from_objref(m))
        words = [unsafe_load(p, k) for k in 1:64]
    end
    at(x) = 8 * (only(findall(==(x), words)) - 1)
    return at(lo), at(h)
end

"""
    link_build_id!(ji, so, lo)

Our writer's choice from content: the low half of the build id of the package
of `ji` becomes `lo` in each place of the file, the low half of the build id of
each of its submodules becomes a hash of `lo` and of the hash of the submodule,
and both files get new checksums. Two writes of the same sources then differ in
no build id. A submodule has its build id only in the object of its module,
which has the same type tag as the object of the top module.
"""
function link_build_id!(ji::String, so::String, lo::UInt64)
    f = read_package_file(ji)
    b = f.bytes
    lo_at, hash_at = link_module_offsets()
    starts = [f.datastart + pos + 8 for pos in f.gctags]
    inside(st) = st + max(lo_at, hash_at) + 8 <= f.dataend
    top = findfirst(st -> inside(st) && link_u64(b, st + lo_at) == f.build_id_lo, starts)
    submodules = 0
    if top !== nothing
        tag = link_u64(b, starts[top] - 8)
        for st in starts
            st != starts[top] && inside(st) && link_u64(b, st - 8) == tag || continue
            sub = UInt64(hash((lo, link_u64(b, st + hash_at))))
            link_put!(b, st + lo_at, sub == 0 ? one(UInt64) : sub)
            submodules += 1
        end
    end
    old = reinterpret(UInt8, [f.build_id_lo])
    new = reinterpret(UInt8, [lo])
    places = findall(old, b)
    for p in places
        copyto!(b, first(p), new)
    end
    link_finish!(ji, so, b, f)
    return length(places) + submodules
end

# The writer of package files with parts sets the build id of each file from its
# content (`apart_content_build_id!`): its package file holds this code.
precompile(read_package_file, (String,))
precompile(link_build_id!, (String, String, UInt64))
