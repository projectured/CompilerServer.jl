# The check of the written pages: the proof that a file of changes carries each
# write of an evaluation that the apply does again (`documentation/design/architecture.md`,
# section 11.6).
#
# A file of changes holds what the looks of `changes.jl` find: methods, names,
# exports, used modules, docstrings and new code. A statement that the apply
# evaluates again can write each object of the program, and no look finds a
# write into the data of a global. So the process of the changes checks each
# word of its image that differs after the evaluations of its apply:
#
#   - Before the evaluations, the process makes a copy of itself (`fork`),
#     which keeps each page as it was, and it clears the soft-dirty bits of
#     Linux. After them, the bits name each page of the image that the process
#     wrote, and the copy answers the content of before of these pages.
#   - Each word that differs gets a class from the owner map of the image. The
#     results process makes the map one time for each image, by a walk over the
#     tables of the runtime through their typed fields (`pages_owner_map`).
#   - A word of a cache of the compiler, of the table of the global roots of
#     the runtime, or of a table that a look reads, is accepted. Each other
#     word gives the whole image.
#
# The map names no wrong owner: the walk reads only real fields of real
# objects, and it gives a class only to the lists that the runtime owns alone.
# A word that the map does not name is not accepted. So a fault of the map
# makes a build slow, and not wrong.

const PAGES_WORD = UInt(8)
# The bit of an entry of `/proc/self/pagemap` for a page that the process wrote
# since the last clear of the bits.
const PAGES_SOFT_DIRTY = UInt64(1) << 55
# The file of the owner map of an image, in its base folder.
const PAGES_MAP = "owners.map"
# The ids of the change catalog whose evaluation the check covers: a statement
# that the edit changed (X), an expression whose result changed (D2), and an
# expression that read a file with another content (E1).
const PAGES_CHECKED_IDS = ("X", "D2", "E1")

# The classes of a word of the image, four bits for each word in the map:
#   none      no owner that the rule accepts
#   accepted  a cache or an edge list of the compiler, the table of the
#             global roots of the runtime, or a table that a look reads
#   header    the header of an object of the map: only the bits of the garbage
#             collector can differ
#   counter   only the low 32 bits of the word can differ: the counter of the
#             generated names of a module of the program, whose value a file
#             of changes carries, and the most arguments of a method for a
#             type name, which the load of a method sets
#   scanned   the word of a method that holds the marks of the scan of its
#             source: only the byte of the marks can differ
#   own       the state of this package: the apply writes its own ledgers, and
#             the program does not read them
#   mark      only the second byte of the word can differ: the mark of a module
#             of the program for an export after its load, and the count of
#             the entries of a type name in the type map
const PAGES_NONE = 0x00
const PAGES_ACCEPTED = 0x01
const PAGES_HEADER = 0x02
const PAGES_COUNTER = 0x03
const PAGES_SCANNED = 0x04
const PAGES_OWN = 0x05
const PAGES_MARK = 0x06
const PAGES_CLASS_NAMES = ("no owner", "accepted", "header", "counter", "scan marks", "state of this package", "mark byte")

pages_address(@nospecialize(x)) = UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), x))
pages_word(address::UInt) = unsafe_load(Ptr{UInt}(address))
pages_page_size() = UInt(ccall(:jl_getpagesize, Clong, ()))

# The bits of a word of the class `class` that can differ.
function pages_accepted_bits(class::UInt8)
    (class == PAGES_ACCEPTED || class == PAGES_OWN) && return typemax(UInt)
    class == PAGES_HEADER && return UInt(15)
    class == PAGES_COUNTER && return UInt(typemax(UInt32))
    class == PAGES_MARK && return UInt(0xff) << 8
    if class == PAGES_SCANNED
        index = findfirst(==(:did_scan_source), fieldnames(Method))
        index === nothing && return UInt(0)
        return UInt(0xff) << (8 * (fieldoffset(Method, index) % 8))
    end
    return UInt(0)
end

# Whether the Julia of this process reads an image by object
# (`jl_object_image_offset`).
function pages_has_image_reader()
    handle = unsafe_load(cglobal(:jl_libjulia_internal_handle, Ptr{Cvoid}))
    return Base.Libc.Libdl.dlsym(handle, :jl_object_image_offset; throw_error = false) !== nothing
end

"""
    pages_image_range(x = Core) -> (first, stop), or nothing

The heap of the image that holds the object `x`: its first address, and the
address after its last word. `nothing` when no image holds `x`.
"""
function pages_image_range(@nospecialize(x = Core))
    pages_has_image_reader() || return nothing
    at = ccall(:jl_object_image_offset, Any, (Any,), x)
    at isa Core.SimpleVector || return nothing
    image = UInt(at[1]::Integer)
    address = pages_address(x)
    first = address - UInt(at[2]::Integer) * PAGES_WORD
    inside(place::UInt) = UInt(ccall(:jl_external_blob_index, Csize_t, (Ptr{Cvoid},), Ptr{Cvoid}(place))) == image
    # The last word of the heap: steps that double, then halves.
    low, step = address, PAGES_WORD
    while inside(low + step)
        low += step
        step *= 2
    end
    high = low + step
    while high - low > PAGES_WORD
        middle = low + (((high - low) ÷ 2) & ~(PAGES_WORD - 1))
        inside(middle) ? (low = middle) : (high = middle)
    end
    return (first, high)
end

# ── the counter of the generated names of a module ─────────────────────────

# The words of a module (`jl_module_t` in `src/julia.h`), which Julia code does
# not see: the tables `bindings` and `bindingkeyset` (2, 3), the edge lists
# `usings_backedges` and `scanned_methods` (6, 7), the used modules (8 to 39:
# the count, the room, the place of the items, and the room for 29 items in the
# module), the counter of the generated names (the 32 bits at the byte 352),
# the mark for an export after the load (the byte 369), the mark for a used
# module that gives its names on (the byte 370) and the lock (47, 48). A used
# module takes four items: the module, its first and its last world, and its
# flags. The word of the two marks also holds the limit of the methods that the
# inference looks at (the byte 368), which no file of changes carries.
const PAGES_MODULE_TABLES = (2, 3)
const PAGES_MODULE_EDGES = (6, 7)
const PAGES_MODULE_USINGS = 8:39
const PAGES_MODULE_USING_WORDS = 4
const PAGES_MODULE_MARK = 369
const PAGES_MODULE_REEXPORTS = 370
const PAGES_MODULE_LOCK = (47, 48)
const PAGES_MODULE_COUNTER = 352
const PAGES_MODULE_BYTES = 400

# The byte offset of the counter of the generated names in a module, or -1 when
# this Julia has another layout of a module than the one above. The check: a
# new module has its name and its parent in its first two words, no name in
# its table, no edge list, and the items of its used modules in its own room;
# a call of `jl_module_next_counter` adds one to the 32 bits at the offset; and
# a used module that gives its names on takes four items with its flags last,
# and sets the mark at the byte `PAGES_MODULE_REEXPORTS` and no other byte of
# that word.
const PAGES_COUNTER_OFFSET = Ref(-2)
function pages_counter_offset()
    PAGES_COUNTER_OFFSET[] == -2 || return PAGES_COUNTER_OFFSET[]
    found = -1
    try
        probe = Module(:PagesProbe, false, false)
        address = pages_address(probe)
        word(k) = pages_word(address + UInt(k) * PAGES_WORD)
        place = Ptr{UInt32}(address + PAGES_MODULE_COUNTER)
        if word(0) == pages_address(nameof(probe)) && word(1) == pages_address(parentmodule(probe)) &&
           word(PAGES_MODULE_TABLES[1]) == pages_address(Core.svec()) &&
           all(k -> word(k) == pages_address(nothing), PAGES_MODULE_EDGES) &&
           word(first(PAGES_MODULE_USINGS)) == 0 && word(first(PAGES_MODULE_USINGS) + 2) == address + UInt(first(PAGES_MODULE_USINGS) + 3) * PAGES_WORD
            before = unsafe_load(place)
            given = ccall(:jl_module_next_counter, UInt32, (Any,), probe)
            counted = given == before && unsafe_load(place) == before + UInt32(1)
            marks = PAGES_MODULE_MARK ÷ 8
            marks_before = word(marks)
            ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), probe, Base.Order, 1)
            items = first(PAGES_MODULE_USINGS) + 3
            used = word(first(PAGES_MODULE_USINGS)) == PAGES_MODULE_USING_WORDS && word(items) == pages_address(Base.Order) &&
                   word(items + PAGES_MODULE_USING_WORDS - 1) == 1
            marked = PAGES_MODULE_REEXPORTS ÷ 8 == marks && PAGES_MODULE_MARK % 8 == 1 &&
                     word(marks) == marks_before | (UInt(1) << (8 * (PAGES_MODULE_REEXPORTS % 8)))
            counted && used && marked && (found = PAGES_MODULE_COUNTER)
        end
    catch
    end
    return PAGES_COUNTER_OFFSET[] = found
end

"""
    pages_using_flags(mod::Module) -> Vector{UInt}, or nothing

The flags of each used module of `mod`, in the order in which the module got
them, or `nothing` when this Julia has another layout of a module. The bit 1
is set for a used module that gives its names on
(`Base.Experimental.@reexport`).
"""
function pages_using_flags(mod::Module)
    pages_counter_offset() < 0 && return nothing
    address = pages_address(mod)
    count = Int(pages_word(address + UInt(first(PAGES_MODULE_USINGS)) * PAGES_WORD)) ÷ PAGES_MODULE_USING_WORDS
    items = pages_word(address + UInt(first(PAGES_MODULE_USINGS) + 2) * PAGES_WORD)
    return UInt[pages_word(items + UInt(PAGES_MODULE_USING_WORDS * k - 1) * PAGES_WORD) for k in 1:count]
end

"The counter of the generated names of the module `mod`, or `nothing` when this Julia has another layout of a module."
function pages_module_counter(mod::Module)
    offset = pages_counter_offset()
    offset < 0 && return nothing
    return unsafe_load(Ptr{UInt32}(pages_address(mod) + offset))
end

# Move the counter of the generated names of `mod` forward to `value`: a file
# of changes holds functions with generated names up to that number.
function pages_advance_counter!(mod::Module, value::UInt32)
    offset = pages_counter_offset()
    offset < 0 && return nothing
    place = Ptr{UInt32}(pages_address(mod) + offset)
    unsafe_load(place) < value && unsafe_store!(place, value)
    return nothing
end

# ── the owner map ──────────────────────────────────────────────────────────

# The owner map of an image while the walk makes it: the heap of the image,
# four bits for each of its words, the class that an accepted word gets now
# (`own` while the walk is in the state of this package), the objects outside
# the image that the walk reached, the queues of the walk, the modules of the
# program and of this package, and what the walk could not read.
mutable struct PagesMap
    first::UInt
    stop::UInt
    classes::Vector{UInt8}
    accepted::UInt8
    outside::Set{UInt}
    types::Vector{Any}
    modules::Vector{Module}
    program::Base.IdSet{Module}
    own::Base.IdSet{Module}
    layout::Bool
    problems::Vector{String}
end

pages_inside(map::PagesMap, address::UInt) = map.first <= address < map.stop

function pages_class(map::PagesMap, address::UInt)
    index = (address - map.first) >> 3
    return (map.classes[(index >> 1) + 1] >> (4 * (index & 1))) & 0x0f
end

function pages_set_class!(map::PagesMap, address::UInt, class::UInt8)
    pages_inside(map, address) || return nothing
    class == PAGES_ACCEPTED && (class = map.accepted)
    index = (address - map.first) >> 3
    at = (index >> 1) + 1
    shift = 4 * (index & 1)
    map.classes[at] = (map.classes[at] & ~(0x0f << shift)) | (class << shift)
    return nothing
end

# Give the class to each word of the `bytes` bytes at `first`. A block that
# does not start at a word gets none.
function pages_set_classes!(map::PagesMap, first::UInt, bytes::Integer, class::UInt8)
    first % PAGES_WORD == 0 || return nothing
    address, stop = first, first + UInt(bytes)
    while address < stop
        pages_set_class!(map, address, class)
        address += PAGES_WORD
    end
    return nothing
end

# Whether the walk reaches the object at `address` for the first time. An
# object of the image has the class of a header in the word before it from
# then on.
function pages_reach!(map::PagesMap, address::UInt)
    header = address - PAGES_WORD
    if pages_inside(map, address) && pages_inside(map, header)
        pages_class(map, header) == PAGES_HEADER && return false
        pages_set_class!(map, header, PAGES_HEADER)
        return true
    end
    address in map.outside && return false
    push!(map.outside, address)
    return true
end

pages_field(@nospecialize(x), name::Symbol) = isdefined(x, name) ? getfield(x, name) : nothing

# The class of each word of an object of the type `T`: `accepted` for a word
# whose fields are all in `fields`, or for each word when `fields` is
# `nothing`.
function pages_word_classes(T::DataType, fields::Union{Nothing, Tuple})
    words = (sizeof(T) + 7) ÷ 8
    classes = fill(PAGES_ACCEPTED, words)
    fields === nothing && return classes
    for i in 1:fieldcount(T)
        fieldname(T, i) in fields && continue
        stop = i == fieldcount(T) ? sizeof(T) : fieldoffset(T, i + 1)
        for word in (fieldoffset(T, i) ÷ 8):((max(Int(stop), Int(fieldoffset(T, i)) + 1) - 1) ÷ 8)
            classes[word + 1] = PAGES_NONE
        end
    end
    return classes
end

# The words of a method: its caches and its edge lists, and the fields that the
# looks of a file of changes read (its place, and its state in the table). The
# word of the marks of the scan of its source has a class of its own.
function pages_method_classes()
    classes = pages_word_classes(Method, (:file, :line, :dispatch_status, :interferences, :primary_world, :specializations, :speckeyset,
                                          :unspecialized, :roots, :root_blocks, :nroots_sysimg, :invokes))
    index = findfirst(==(:did_scan_source), fieldnames(Method))
    index === nothing || (classes[fieldoffset(Method, index) ÷ 8 + 1] = PAGES_SCANNED)
    return classes
end

const PAGES_ALL = Dict{DataType, Vector{UInt8}}()
pages_all(T::DataType) = get!(() -> pages_word_classes(T, nothing), PAGES_ALL, T)

# Give the object `x` its classes, one for each of its words. Answer whether
# the walk reached it for the first time.
function pages_object!(map::PagesMap, @nospecialize(x), classes::Vector{UInt8})
    address = pages_address(x)
    pages_reach!(map, address) || return false
    pages_inside(map, address) || return true
    for (k, class) in enumerate(classes)
        class == PAGES_NONE || pages_set_class!(map, address + UInt(k - 1) * PAGES_WORD, class)
    end
    return true
end

# The words of a memory object of the runtime, and of its data. With `indexed`,
# the memory is a list with a hash index: its first item is a memory object of
# small numbers (`src/typemap.c`, `src/idset.c`).
function pages_memory!(map::PagesMap, memory::GenericMemory, indexed::Bool = false)
    address = pages_address(memory)
    pages_reach!(map, address) || return nothing
    pages_set_classes!(map, address, 2 * PAGES_WORD, PAGES_ACCEPTED)
    count = length(memory)
    count == 0 && return nothing
    T = typeof(memory)
    bytes = count * Base.elsize(T) + (Base.isbitsunion(eltype(T)) ? count : 0)
    pages_set_classes!(map, UInt(getfield(memory, :ptr)), bytes, PAGES_ACCEPTED)
    if indexed && memory isa Memory{Any} && isassigned(memory, 1)
        index = memory[1]
        (index isa Memory{UInt8} || index isa Memory{UInt16} || index isa Memory{UInt32}) && pages_memory!(map, index)
    end
    return nothing
end

# The words of a list that the runtime owns alone: a simple vector, a vector
# with its memory, or a memory object. The caller names only such a list: a
# value that the program can also hold (the constant result of a function, a
# value in the source of a method) is no list of the runtime.
function pages_list!(map::PagesMap, @nospecialize(value), indexed::Bool = false)
    if value isa Core.SimpleVector
        address = pages_address(value)
        pages_reach!(map, address) && pages_set_classes!(map, address, PAGES_WORD * (1 + length(value)), PAGES_ACCEPTED)
    elseif value isa GenericMemory
        pages_memory!(map, value, indexed)
    elseif value isa Array
        address = pages_address(value)
        if pages_reach!(map, address)
            pages_set_classes!(map, address, sizeof(typeof(value)), PAGES_ACCEPTED)
            pages_memory!(map, getfield(getfield(value, :ref), :mem), indexed)
        end
    end
    return nothing
end

# ── the table of the global roots ──

"""
    pages_global_roots() -> (list, keys), or nothing

The table of the global roots of the runtime, as the process has it now: its
list, and the hash index of the list (`jl_global_roots_list` and
`jl_global_roots_keyset` in `src/staticdata.c`). `nothing` when the Julia of
this process does not export the two variables.
"""
function pages_global_roots()
    handle = unsafe_load(cglobal(:jl_libjulia_internal_handle, Ptr{Cvoid}))
    list = Base.Libc.Libdl.dlsym(handle, :jl_global_roots_list; throw_error = false)
    keys = Base.Libc.Libdl.dlsym(handle, :jl_global_roots_keyset; throw_error = false)
    (list === nothing || keys === nothing) && return nothing
    return (list = unsafe_load(Ptr{Any}(list))::GenericMemory, keys = unsafe_load(Ptr{Any}(keys))::GenericMemory)
end

# The words of the table of the global roots. The runtime owns the table alone:
# `jl_as_global_root` gives one object for each value, and it keeps the object
# alive. The definition of a method adds each string of its body, the compile of
# code adds each value that the code holds, and a new type adds a parameter that
# is a value. A program reads no word of the table: a value of the table that
# the program uses has a holder of its own (the roots of its method, the code
# of a file of changes, its type), and the runtime writes an image with no value
# that only the table holds. So a write into the table changes no result of the
# program, and a file of changes does not carry it.
#
# The walk reads the table at its start, when the two memory objects are those
# of the image. The runtime packs a full list in place, or it copies the list to
# a new memory object (`jl_idset_put_key` in `src/idset.c`). A new memory object
# is outside the image, and the process then writes no word of the image for
# that part of the table. A part that left the image before the walk gets no
# class: a process that still writes that part in the image gives the whole
# image.
function pages_global_roots!(map::PagesMap)
    roots = pages_global_roots()
    roots === nothing && return nothing
    pages_memory!(map, roots.list)
    pages_memory!(map, roots.keys)
    return nothing
end

# ── the types ──

function pages_type!(map::PagesMap, @nospecialize(x))
    (x isa DataType || x isa UnionAll || x isa Union || x isa Core.TypeofVararg) && push!(map.types, x)
    return nothing
end

# The words of a type name: its caches, the most arguments of a method for it
# (the low 32 bits of their word), and the count of its entries in the type map
# (the second byte of its word). The limits that the inference reads from a
# type name (`max_methods` and the fields after it) are in no file of changes,
# so their bytes get no class.
function pages_typename_classes()
    T = Core.TypeName
    classes = pages_word_classes(T, (:Typeofwrapper, :cache, :linearcache))
    names = fieldnames(T)
    index = findfirst(==(:max_args), names)
    index === nothing || fieldoffset(T, index) % 8 != 0 || fieldtype(T, index) !== Int32 ||
        (classes[fieldoffset(T, index) ÷ 8 + 1] = PAGES_COUNTER)
    index = findfirst(==(:cache_entry_count), names)
    index === nothing || fieldoffset(T, index) % 8 != 1 || (classes[fieldoffset(T, index) ÷ 8 + 1] = PAGES_MARK)
    return classes
end

# A queue, and no recursion: the cache of a type name leads to types whose
# parameters lead to other type names.
function pages_drain_types!(map::PagesMap)
    while !isempty(map.types)
        x = pop!(map.types)
        while x isa UnionAll
            x = x.body
        end
        if x isa DataType
            pages_object!(map, x, pages_all(DataType)) || continue
            name = getfield(x, :name)
            if pages_object!(map, name, pages_typename_classes())
                for cache_name in (:cache, :linearcache)
                    cache = pages_field(name, cache_name)
                    cache isa Core.SimpleVector || continue
                    pages_list!(map, cache)
                    for i in 1:length(cache)
                        isassigned(cache, i) && pages_type!(map, cache[i])
                    end
                end
                pages_type!(map, pages_field(name, :wrapper))
            end
            foreach(p -> pages_type!(map, p), getfield(x, :parameters))
            isdefined(x, :super) && pages_type!(map, getfield(x, :super))
            isdefined(x, :types) && foreach(t -> pages_type!(map, t), getfield(x, :types))
        elseif x isa Union
            pages_type!(map, x.a)
            pages_type!(map, x.b)
        elseif x isa Core.TypeofVararg
            isdefined(x, :T) && pages_type!(map, x.T)
        end
    end
    return nothing
end

# ── the methods ──

function pages_instance!(map::PagesMap, instance::Core.MethodInstance)
    pages_object!(map, instance, pages_all(Core.MethodInstance)) || return nothing
    pages_list!(map, pages_field(instance, :backedges))
    code = pages_field(instance, :cache)
    while code isa Core.CodeInstance
        pages_object!(map, code, pages_all(Core.CodeInstance)) || break
        pages_list!(map, pages_field(code, :edges))
        code = pages_field(code, :next)
    end
    return nothing
end

# A table of a level of a type map (`src/typemap.c`): its first item is the
# hash index of its keys, and then it holds a key and a value for each entry. A
# value is an entry, a level, or one more table: the runtime splits a table of
# type names by the type again.
function pages_typemap_table!(visit, map::PagesMap, @nospecialize(table))
    table isa GenericMemory || return nothing
    pages_memory!(map, table, true)
    table isa Memory{Any} || return nothing
    # The values are the items 3, 5, 7 and so on.
    for i in 3:2:length(table)
        isassigned(table, i) || continue
        item = table[i]
        if item isa Core.TypeMapEntry || item isa Core.TypeMapLevel
            pages_typemap!(visit, map, item)
        elseif item isa Memory{Any}
            pages_typemap_table!(visit, map, item)
        end
    end
    return nothing
end

# The entries and the levels of a type map, with the tables of each level.
# `visit` gets the function of each entry.
function pages_typemap!(visit, map::PagesMap, @nospecialize(x))
    while x isa Core.TypeMapEntry
        pages_object!(map, x, pages_all(Core.TypeMapEntry)) || return nothing
        visit(pages_field(x, :func))
        x = pages_field(x, :next)
    end
    x isa Core.TypeMapLevel || return nothing
    pages_object!(map, x, pages_all(Core.TypeMapLevel)) || return nothing
    for name in (:arg1, :targ, :name1, :tname)
        pages_typemap_table!(visit, map, pages_field(x, name))
    end
    pages_typemap!(visit, map, pages_field(x, :list))
    pages_typemap!(visit, map, pages_field(x, :any))
    return nothing
end

function pages_method!(map::PagesMap, @nospecialize(method), classes::Vector{UInt8})
    method isa Method || return nothing
    pages_object!(map, method, classes) || return nothing
    pages_type!(map, getfield(method, :sig))
    specializations = pages_field(method, :specializations)
    if specializations isa Core.MethodInstance
        pages_instance!(map, specializations)
    elseif specializations isa Core.SimpleVector
        pages_list!(map, specializations)
        for i in 1:length(specializations)
            isassigned(specializations, i) || continue
            item = specializations[i]
            item isa Core.MethodInstance && pages_instance!(map, item)
        end
    end
    pages_list!(map, pages_field(method, :speckeyset))
    pages_list!(map, pages_field(method, :roots))
    pages_list!(map, pages_field(method, :root_blocks))
    pages_list!(map, pages_field(method, :interferences), true)
    unspecialized = pages_field(method, :unspecialized)
    unspecialized isa Core.MethodInstance && pages_instance!(map, unspecialized)
    pages_typemap!(_ -> nothing, map, pages_field(method, :invokes))
    return nothing
end

function pages_method_table!(map::PagesMap, table::Core.MethodTable)
    pages_object!(map, table, pages_all(Core.MethodTable)) || return nothing
    pages_list!(map, pages_field(table, :backedges))
    classes = pages_method_classes()
    pages_typemap!(method -> pages_method!(map, method, classes), map, pages_field(table, :defs))
    cache = pages_field(table, :cache)
    cache === nothing && return nothing
    T = typeof(cache)
    T isa DataType && isconcretetype(T) || return nothing
    pages_object!(map, cache, pages_all(T))
    for i in 1:fieldcount(T)
        isdefined(cache, i) || continue
        value = getfield(cache, i)
        if value isa GenericMemory
            pages_memory!(map, value, true)
            value isa Memory{Any} || continue
            for j in 1:length(value)
                isassigned(value, j) || continue
                item = value[j]
                (item isa Core.TypeMapEntry || item isa Core.TypeMapLevel) && pages_typemap!(_ -> nothing, map, item)
            end
        elseif value isa Core.TypeMapEntry || value isa Core.TypeMapLevel
            pages_typemap!(_ -> nothing, map, value)
        end
    end
    return nothing
end

# ── the modules ──

function pages_dict!(map::PagesMap, @nospecialize(dict))
    if dict isa IdDict
        pages_object!(map, dict, pages_all(typeof(dict))) && pages_memory!(map, getfield(dict, :ht))
    elseif dict isa Dict
        if pages_object!(map, dict, pages_all(typeof(dict)))
            pages_memory!(map, getfield(dict, :slots))
            pages_memory!(map, getfield(dict, :keys))
            pages_memory!(map, getfield(dict, :vals))
        end
    end
    return nothing
end

# The store of the docstrings of a module of the program.
function pages_docs!(map::PagesMap, mod::Module)
    isdefinedglobal(mod, Base.Docs.META) || return nothing
    meta = getglobal(mod, Base.Docs.META)
    typeof(meta) === IdDict{Any, Any} || return nothing
    pages_dict!(map, meta)
    for (_, multidoc) in meta
        multidoc isa Base.Docs.MultiDoc || continue
        pages_object!(map, multidoc, pages_all(Base.Docs.MultiDoc)) || continue
        pages_list!(map, multidoc.order)
        pages_dict!(map, multidoc.docs)
        for (_, docstring) in multidoc.docs
            docstring isa Base.Docs.DocStr || continue
            pages_object!(map, docstring, pages_all(Base.Docs.DocStr)) || continue
            pages_list!(map, docstring.text)
            pages_dict!(map, docstring.data)
        end
    end
    return nothing
end

# The state of this package that a global of its modules holds: the apply
# writes its own ledgers, and the program does not read them. A reference, a
# vector, a dictionary and a set give their own words, and not their items.
function pages_own_value!(map::PagesMap, @nospecialize(value))
    map.accepted = PAGES_OWN
    try
        if value isa Base.RefValue
            pages_object!(map, value, pages_all(typeof(value)))
        elseif value isa Array
            pages_list!(map, value)
        elseif value isa Dict || value isa IdDict
            pages_dict!(map, value)
        elseif value isa Set
            pages_object!(map, value, pages_all(typeof(value))) && pages_dict!(map, getfield(value, :dict))
        elseif value isa Base.IdSet
            if pages_object!(map, value, pages_all(typeof(value)))
                pages_memory!(map, getfield(value, :list))
                pages_memory!(map, getfield(value, :idxs))
            end
        end
    finally
        map.accepted = PAGES_ACCEPTED
    end
    return nothing
end

function pages_binding!(map::PagesMap, binding::Core.Binding, mod::Module, kind::Symbol)
    classes = kind === :program ? pages_word_classes(Core.Binding, (:globalref, :partitions, :backedges, :flags)) :
              kind === :own ? pages_word_classes(Core.Binding, (:value, :backedges)) :
              pages_word_classes(Core.Binding, (:backedges,))
    pages_object!(map, binding, classes) || return nothing
    pages_list!(map, pages_field(binding, :backedges))
    if kind === :own
        value_index = findfirst(==(:value), fieldnames(Core.Binding))
        value_index === nothing || pages_set_class!(map, pages_address(binding) + fieldoffset(Core.Binding, value_index), PAGES_OWN)
        isdefined(binding, :value) && pages_own_value!(map, getfield(binding, :value))
    end
    partition = pages_field(binding, :partitions)
    newest = true
    while partition isa Core.BindingPartition
        pages_object!(map, partition, kind === :program ? pages_all(Core.BindingPartition) : UInt8[]) || break
        if newest
            newest = false
            code = getfield(partition, :kind) & 0xf
            # A constant: its value can be a module of this module, a type, or a value with a type.
            if (code == Base.PARTITION_KIND_CONST || code == Base.PARTITION_KIND_CONST_IMPORT ||
                code == Base.PARTITION_KIND_BACKDATED_CONST) && isdefined(partition, :restriction)
                value = getfield(partition, :restriction)
                if value isa Module
                    parentmodule(value) === mod && value !== mod && push!(map.modules, value)
                else
                    pages_type!(map, value isa Type ? value : typeof(value))
                    kind === :own && pages_own_value!(map, value)
                end
            end
        end
        partition = pages_field(partition, :next)
    end
    return nothing
end

function pages_module!(map::PagesMap, mod::Module)
    address = pages_address(mod)
    pages_reach!(map, address) || return nothing
    map.layout || return nothing
    kind = mod in map.program ? :program : mod in map.own ? :own : :other
    word(k) = address + UInt(k) * PAGES_WORD
    for k in (PAGES_MODULE_EDGES..., PAGES_MODULE_LOCK...)
        pages_set_class!(map, word(k), PAGES_ACCEPTED)
    end
    if kind === :program
        # The flags of a used module get no class: the last of its four items,
        # after the count, the room and the place of the items.
        for k in (PAGES_MODULE_TABLES..., PAGES_MODULE_USINGS...)
            k >= first(PAGES_MODULE_USINGS) + 3 && (k - first(PAGES_MODULE_USINGS) - 3) % PAGES_MODULE_USING_WORDS == PAGES_MODULE_USING_WORDS - 1 && continue
            pages_set_class!(map, word(k), PAGES_ACCEPTED)
        end
        pages_set_class!(map, address + UInt(PAGES_MODULE_MARK ÷ 8) * PAGES_WORD, PAGES_MARK)
        pages_set_class!(map, address + UInt(PAGES_MODULE_COUNTER), PAGES_COUNTER)
    end
    bindings = nothing
    for k in (PAGES_MODULE_TABLES..., PAGES_MODULE_EDGES...)
        pointer = pages_word(word(k))
        pointer == 0 && continue
        value = unsafe_pointer_to_objref(Ptr{Cvoid}(pointer))
        k == first(PAGES_MODULE_TABLES) && (bindings = value)
        (kind === :program || k in PAGES_MODULE_EDGES) && pages_list!(map, value)
    end
    if bindings isa Core.SimpleVector
        for i in 1:length(bindings)
            isassigned(bindings, i) || continue
            binding = bindings[i]
            binding isa Core.Binding && pages_binding!(map, binding, mod, kind)
        end
    end
    kind === :program && pages_docs!(map, mod)
    return nothing
end

# ── the walk ──

function pages_guarded(f, map::PagesMap, what::String)
    try
        f()
    catch e
        length(map.problems) < 20 && push!(map.problems, string(what, ": ", sprint(showerror, e)))
    end
    return nothing
end

"""
    pages_owner_map(program) -> PagesMap, or nothing

The owner map of the image of this process: the class of each word of its heap,
by a walk over the table of the global roots, the method table, the types and
the modules, in the state that the process has now. `program` holds the modules
of the program. `nothing` when the Julia of this process does not read an image
by object.
"""
function pages_owner_map(program)
    range = pages_image_range()
    range === nothing && return nothing
    words = (range[2] - range[1]) ÷ PAGES_WORD
    own = Base.IdSet{Module}()
    function add_own(mod::Module)
        mod in own && return nothing
        push!(own, mod)
        for name in names(mod; all = true)
            isdefinedglobal(mod, name) || continue
            value = getglobal(mod, name)
            value isa Module && parentmodule(value) === mod && value !== mod && add_own(value)
        end
        return nothing
    end
    add_own(@__MODULE__)
    map = PagesMap(range[1], range[2], zeros(UInt8, (words + 1) ÷ 2), PAGES_ACCEPTED, Set{UInt}(), Any[], Module[],
                   Base.IdSet{Module}(program), own, pages_counter_offset() == PAGES_MODULE_COUNTER, String[])
    pages_guarded(() -> pages_global_roots!(map), map, "the table of the global roots")
    pages_guarded(() -> pages_method_table!(map, Core.methodtable), map, "the method table")
    # The registry of the log ids: the apply gives it its content back after
    # the evaluations (`rc_with_fresh_log_ids`).
    pages_guarded(() -> pages_own_value!(map, Base.CoreLogging._log_record_ids), map, "the registry of the log ids")
    pages_guarded(() -> pages_drain_types!(map), map, "the types")
    append!(map.modules, Base.loaded_modules_array())
    while !isempty(map.modules)
        mod = pop!(map.modules)
        pages_guarded(() -> pages_module!(map, mod), map, string("the module ", mod))
        pages_guarded(() -> pages_drain_types!(map), map, "the types")
    end
    return map
end

"""
    pages_write_owner_map(base::String, program, identity::String) -> NamedTuple

Make the owner map of the image of this process and write it into the base
folder `base` (`$PAGES_MAP`): one line with the identity of the image, the
count of the words of its heap and the count of the classes for each byte, then
the classes. Answer `written`, the count of the `words` with a class, the
`seconds` of the walk, and the `problems` of the walk.
"""
function pages_write_owner_map(base::String, program, identity::String)
    file = joinpath(base, PAGES_MAP)
    rm(file; force = true)
    map = nothing
    seconds = @elapsed map = pages_owner_map(program)
    map === nothing && return (written = false, words = 0, seconds = seconds, problems = String["this Julia does not read an image by object"])
    named = 0
    for byte in map.classes
        named += (byte & 0x0f != 0) + (byte >> 4 != 0)
    end
    draft = file * ".draft"
    open(draft, "w") do io
        println(io, "owners ", identity, " ", (map.stop - map.first) ÷ PAGES_WORD, " 2")
        write(io, map.classes)
    end
    mv(draft, file; force = true)
    return (written = true, words = named, seconds = seconds, problems = map.problems)
end

# ── the check ──────────────────────────────────────────────────────────────

# The file of the owner map that the process of the changes checks with, or
# `nothing`: each other process applies an edit with no check.
const PAGES_ARMED = Ref{Union{Nothing, String}}(nothing)

# A word of the image that differs after the evaluations and that the check
# does not accept: its offset in the heap of the image, its value before and
# now, and its class.
struct PagesWord
    offset::UInt
    before::UInt
    now::UInt
    class::UInt8
end

# What a check found: whether each word that differs is accepted, the reason
# when it is not or when the check did not run, the count of the written pages
# and of the words that differ, the words that are not accepted, and the time
# from the start of the check to its end.
struct PagesVerdict
    accepted::Bool
    reason::String
    pages::Int
    words::Int
    refused::Vector{PagesWord}
    seconds::Float64
end
const PAGES_VERDICT = Ref{Union{Nothing, PagesVerdict}}(nothing)

# A check that runs: the file of the map with the place of its first class,
# the heap of the image, the copy of before with its two pipes, the buffers,
# which exist before the copy, the time of the start, and the seconds of the
# wait for the tasks and of the collection before the copy.
mutable struct PagesCheck
    map::IOStream
    classes_at::Int
    first::UInt
    stop::UInt
    pid::Cint
    request::Cint
    answer::Cint
    addresses::Vector{UInt}
    count::Vector{UInt}
    bits::Vector{UInt64}
    page::Vector{UInt8}
    started::UInt64
    collection::Float64
end

function pages_read_all(fd::Cint, to::Ptr{UInt8}, bytes::Integer)
    done = 0
    while done < bytes
        count = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, to + done, bytes - done)
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || return false
        done += count
    end
    return true
end

function pages_write_all(fd::Cint, from::Ptr{UInt8}, bytes::Integer)
    done = 0
    while done < bytes
        count = ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, from + done, bytes - done)
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || return false
        done += count
    end
    return true
end

# The work of the copy of before: read a count and that many addresses of
# pages, and answer the content of each page. Answer the exit code of the copy.
function pages_serve(request::Cint, answer::Cint, addresses::Vector{UInt}, count::Vector{UInt}, page::UInt)
    pages_read_all(request, Ptr{UInt8}(pointer(count)), 8) || return Cint(1)
    count[1] <= length(addresses) || return Cint(2)
    pages_read_all(request, Ptr{UInt8}(pointer(addresses)), 8 * count[1]) || return Cint(2)
    for i in 1:Int(count[1])
        pages_write_all(answer, Ptr{UInt8}(addresses[i]), page) || return Cint(3)
    end
    return Cint(0)
end

const PAGES_O_WRONLY = Cint(0o1)
const PAGES_O_RDONLY = Cint(0o0)

# Clear the soft-dirty bit of each page of this process. Answer whether the
# system took the request.
function pages_clear_bits!()
    fd = @ccall open("/proc/self/clear_refs"::Cstring, (PAGES_O_WRONLY | RC_O_CLOEXEC)::Cint; 0::Cint)::Cint
    fd >= 0 || return false
    request = "4"
    ok = GC.@preserve request ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, pointer(request), 1) == 1
    ccall(:close, Cint, (Cint,), fd)
    return ok
end

# Read the entries of `/proc/self/pagemap` for the pages from `first` on, one
# for each item of `bits`. Answer whether the read gave each entry.
function pages_read_bits!(bits::Vector{UInt64}, first::UInt)
    fd = @ccall open("/proc/self/pagemap"::Cstring, (PAGES_O_RDONLY | RC_O_CLOEXEC)::Cint; 0::Cint)::Cint
    fd >= 0 || return false
    bytes = 8 * length(bits)
    offset = Int64((first ÷ pages_page_size()) * 8)
    done = 0
    while done < bytes
        count = ccall(:pread, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Int64), fd, Ptr{UInt8}(pointer(bits)) + done, bytes - done, offset + done)
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || break
        done += count
    end
    ccall(:close, Cint, (Cint,), fd)
    return done == bytes
end

# Whether the system names the pages that this process writes: after a clear
# of the bits, a page that the process writes has the bit, and a page that it
# does not write has none. `nothing` until the first check of the process.
const PAGES_HAS_BITS = Ref{Union{Nothing, Bool}}(nothing)
function pages_has_bits()
    PAGES_HAS_BITS[] === nothing || return PAGES_HAS_BITS[]::Bool
    page = pages_page_size()
    block = Vector{UInt8}(undef, 4 * page)
    fill!(block, 0x00)
    written = (UInt(pointer(block)) + page + page - 1) & ~(page - 1)
    bits = zeros(UInt64, 2)
    ok = pages_clear_bits!()
    if ok
        unsafe_store!(Ptr{UInt8}(written), 0x01)
        ok = GC.@preserve block pages_read_bits!(bits, written)
    end
    return PAGES_HAS_BITS[] = ok && bits[1] & PAGES_SOFT_DIRTY != 0 && bits[2] & PAGES_SOFT_DIRTY == 0
end

function pages_pipe()
    ends = zeros(Cint, 2)
    ccall(:pipe, Cint, (Ptr{Cint},), ends) == 0 || return nothing
    return ends
end

# The first line of the file of an owner map: the identity of its image, the
# count of the words, and the place of the first class. `nothing` for a file
# of another form.
function pages_read_header(io::IO)
    line = readline(io)
    parts = split(line, ' ')
    length(parts) == 4 && parts[1] == "owners" && parts[4] == "2" || return nothing
    words = tryparse(UInt, parts[3])
    words === nothing && return nothing
    return (identity = String(parts[2]), words = words, classes_at = sizeof(line) + 1)
end

pages_skip_check(reason::String) = (PAGES_VERDICT[] = PagesVerdict(false, reason, 0, 0, PagesWord[], 0.0); nothing)

"""
    pages_begin!(changes, next::Int) -> PagesCheck, or nothing

Start the check of the written pages before the evaluation of the change
`changes[next]` of an apply, when the process is armed (`PAGES_ARMED`), the
change has an id of `PAGES_CHECKED_IDS`, and each change of the queue is one
that a file of changes carries or that the check covers. Make the copy of
before and clear the soft-dirty bits. `nothing` when no check starts;
`PAGES_VERDICT` then holds the reason, or `nothing` for a change that needs no
check.
"""
function pages_begin!(changes, next::Int)
    PAGES_ARMED[] === nothing && return nothing
    # A check that could not start does not start for a later change.
    PAGES_VERDICT[] === nothing || return nothing
    changes[next].id in PAGES_CHECKED_IDS || return nothing
    # Another change that a file does not carry gives the whole image, with or with no check.
    all(change -> changes_carries(change.id) || change.id in PAGES_CHECKED_IDS, changes) || return nothing
    return pages_start!()
end

"""
    pages_start!() -> PagesCheck, or nothing

Start a check of the written pages in a process that is armed (`PAGES_ARMED`):
make the copy of before and clear the soft-dirty bits. `nothing` when no check
starts; `PAGES_VERDICT` then holds the reason, or `nothing` in a process that is
not armed.
"""
function pages_start!()
    file = PAGES_ARMED[]
    file === nothing && return nothing
    started = time_ns()
    isfile(file) || return pages_skip_check("the base folder has no owner map")
    range = pages_image_range()
    range === nothing && return pages_skip_check("this Julia does not read an image by object")
    handle = rc_fork_handle()
    handle < 0 && return pages_skip_check("this process can not make a copy of itself")
    pages_has_bits() || return pages_skip_check("the system does not name the pages that a process writes")
    io = open(file, "r")
    header = pages_read_header(io)
    if header === nothing || header.identity != CHANGES_IMAGE[] || header.words != (range[2] - range[1]) ÷ PAGES_WORD
        close(io)
        return pages_skip_check("the owner map is not that of the image of this process")
    end
    if filesize(file) < header.classes_at + (header.words + 1) ÷ 2
        close(io)
        return pages_skip_check("the owner map is not whole")
    end
    page = pages_page_size()
    low = range[1] & ~(page - 1)
    pages = Int((((range[2] + page - 1) & ~(page - 1)) - low) ÷ page)
    check = PagesCheck(io, header.classes_at, range[1], range[2], Cint(-1), Cint(-1), Cint(-1), Vector{UInt}(undef, pages), UInt[0],
                       Vector{UInt64}(undef, pages), Vector{UInt8}(undef, page), started, 0.0)
    request, answer = pages_pipe(), pages_pipe()
    if request === nothing || answer === nothing
        close(io)
        return pages_skip_check("the process can not make a pipe")
    end
    precompile(pages_serve, (Cint, Cint, Vector{UInt}, Vector{UInt}, UInt))
    check.collection = @elapsed begin
        # Each task that waits for its first run gets it before the copy: the
        # end of the check waits for the tasks, and a task of before the check
        # is no work of the evaluations. Julia starts such a task in each
        # process (the listener for a profile), and its first run stores into
        # the table of the open handles, which is an object of the image.
        ccall(:jl_task_wait_empty, Cvoid, ())
        flush(stdout)
        flush(stderr)
        # A full collection is the last work before the copy: a write to a
        # pipe after it stores into the table of the open handles too. An
        # object of the image that holds a pointer to a new object waits in the
        # remembered set of the collector, with other bits in its header, and
        # a later collection takes it out. After a full collection no object
        # waits. So from here to the end of the check, the header of an object
        # of the image changes only when the process stores a pointer into the
        # object, and when the collection at the end of the check takes such
        # an object out of the set again. Julia counts the start of a process
        # as a full collection, so the first request for a full collection
        # gives a quick one, and the objects that the start of the process
        # wrote still wait after it. The check then asks again.
        full = Base.gc_num().full_sweep
        GC.gc(true)
        Base.gc_num().full_sweep == full && GC.gc(true)
    end
    parent = ccall(:getpid, Cint, ())
    pid = ccall(:fork, Cint, ())
    if pid == 0
        # The copy collects no garbage: it does not have the threads of the collector.
        GC.enable(false)
        rc_own_jit_memory!(handle)
        rc_end_with_parent!(parent)
        ccall(:close, Cint, (Cint,), request[2])
        ccall(:close, Cint, (Cint,), answer[1])
        ccall(:_exit, Cvoid, (Cint,), pages_serve(request[1], answer[2], check.addresses, check.count, page))
    end
    ccall(:close, Cint, (Cint,), request[1])
    ccall(:close, Cint, (Cint,), answer[2])
    check.pid, check.request, check.answer = pid, request[2], answer[1]
    if pid < 0 || !pages_clear_bits!()
        pages_close!(check)
        return pages_skip_check(pid < 0 ? "the process can not make a copy of itself" : "the system does not clear the bits of the written pages")
    end
    return check
end

# The class of the word at `address`, from the file of the map.
function pages_stored_class(check::PagesCheck, address::UInt)
    index = (address - check.first) >> 3
    seek(check.map, check.classes_at + Int(index >> 1))
    return (read(check.map, UInt8) >> (4 * (index & 1))) & 0x0f
end

"""
    pages_finish!(check) -> PagesVerdict

End the check after the evaluations of the apply: read the soft-dirty bits,
get the content of before of each written page of the image from the copy,
and give each word that differs its class. The verdict is in `PAGES_VERDICT`
too. Does nothing for `nothing`.
"""
function pages_finish!(check::PagesCheck)
    page = pages_page_size()
    low = check.first & ~(page - 1)
    failed(reason) = PAGES_VERDICT[] = PagesVerdict(false, reason, 0, 0, PagesWord[], (time_ns() - check.started) / 1e9)
    # What the evaluations left to run is in the check too. A statement can
    # start a task or a timer, and it can leave an object with a finalizer.
    # Before Julia writes a file of changes, it waits for each task and each
    # timer, and it runs a full collection with the finalizers
    # (`jl_write_compiler_output`). The check does the same here, before it
    # reads the bits.
    settle = @elapsed begin
        ccall(:jl_task_wait_empty, Cvoid, ())
        GC.gc(true)
        GC.gc(false)
        ccall(:jl_task_wait_empty, Cvoid, ())
    end
    pages_read_bits!(check.bits, low) || return failed("the system gives no bits of the written pages")
    found = 0
    for index in eachindex(check.bits)
        check.bits[index] & PAGES_SOFT_DIRTY == 0 && continue
        found += 1
        check.addresses[found] = low + UInt(index - 1) * page
    end
    check.count[1] = found
    (pages_write_all(check.request, Ptr{UInt8}(pointer(check.count)), 8) &&
     pages_write_all(check.request, Ptr{UInt8}(pointer(check.addresses)), 8 * found)) || return failed("the copy of before takes no request")
    words = 0
    classes = zeros(Int, 16)
    refused = PagesWord[]
    for i in 1:found
        pages_read_all(check.answer, pointer(check.page), page) || return failed("the copy of before gives no answer")
        start = check.addresses[i]
        for k in 0:(Int(page ÷ PAGES_WORD) - 1)
            address = start + UInt(k) * PAGES_WORD
            check.first <= address < check.stop || continue
            before = unsafe_load(Ptr{UInt}(pointer(check.page)), k + 1)
            now = pages_word(address)
            before == now && continue
            words += 1
            class = pages_stored_class(check, address)
            classes[class + 1] += 1
            (before ⊻ now) & ~pages_accepted_bits(class) == 0 || push!(refused, PagesWord(address - check.first, before, now, class))
        end
    end
    counts = join((string(classes[k], " ", PAGES_CLASS_NAMES[k]) for k in eachindex(PAGES_CLASS_NAMES) if classes[k] > 0), ", ")
    seconds = (time_ns() - check.started) / 1e9
    println("rc: pages: ", found, " pages written, ", words, " words differ (", isempty(counts) ? "none" : counts, "), ", length(refused),
            " not accepted; ", round(1e3 * seconds; digits = 1), " ms from the start of the check to its end, with the evaluations, ",
            round(1e3 * check.collection; digits = 1), " ms of the wait for the tasks and of the collection before the copy, and ",
            round(1e3 * settle; digits = 1), " ms of the same after the evaluations")
    reason = ""
    if !isempty(refused)
        owners = pages_owner_texts(UInt[check.first + word.offset for word in first(refused, PAGES_REPORT_LIMIT)])
        for (word, owner) in zip(refused, owners)
            println("rc: pages: not accepted: the word +", string(word.offset; base = 16), " (", PAGES_CLASS_NAMES[word.class + 1], "): ",
                    string(word.before; base = 16), " -> ", string(word.now; base = 16), "; ", owner)
        end
        reason = string("an evaluation wrote the word +", string(refused[1].offset; base = 16), " of the image, ", owners[1],
                        length(refused) > 1 ? string(", and ", length(refused) - 1, " more words") : "")
    end
    return PAGES_VERDICT[] = PagesVerdict(isempty(refused), reason, found, words, refused, seconds)
end
pages_finish!(::Nothing) = nothing

# End the copy of before and close the files of the check.
function pages_close!(check::PagesCheck)
    check.request >= 0 && ccall(:close, Cint, (Cint,), check.request)
    check.answer >= 0 && ccall(:close, Cint, (Cint,), check.answer)
    check.request = check.answer = Cint(-1)
    if check.pid > 0
        status = Ref{Cint}(0)
        ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), check.pid, status, 0)
        check.pid = Cint(-1)
    end
    isopen(check.map) && close(check.map)
    return nothing
end
pages_close!(::Nothing) = nothing

# ── the owner of a word, for the text of a reason ──────────────────────────

# The bytes of the object `x` and of the data that it owns, as ranges with a
# name: the object, and the memory of a vector, a memory object or a
# dictionary.
function pages_extents(@nospecialize(x))
    extents = Tuple{UInt, UInt, String}[]
    address = pages_address(x)
    function memory!(memory::GenericMemory, what::String)
        start = pages_address(memory)
        push!(extents, (start - PAGES_WORD, start + 2 * PAGES_WORD, what))
        T = typeof(memory)
        bytes = length(memory) * Base.elsize(T) + (Base.isbitsunion(eltype(T)) ? length(memory) : 0)
        data = UInt(getfield(memory, :ptr))
        bytes > 0 && push!(extents, (data, data + UInt(bytes), string("the data of ", what)))
    end
    if x isa GenericMemory
        memory!(x, "the memory")
    elseif x isa Array
        push!(extents, (address - PAGES_WORD, address + UInt(sizeof(typeof(x))), "the vector"))
        memory!(getfield(getfield(x, :ref), :mem), "the memory of the vector")
    elseif x isa Core.SimpleVector
        push!(extents, (address - PAGES_WORD, address + PAGES_WORD * (1 + length(x)), "the simple vector"))
    elseif x isa String
        push!(extents, (address - PAGES_WORD, address + PAGES_WORD + UInt(sizeof(x)) + 1, "the string"))
    elseif x isa Module
        push!(extents, (address - PAGES_WORD, address + UInt(PAGES_MODULE_BYTES), "the module"))
    else
        T = typeof(x)
        if T isa DataType && isconcretetype(T) && !(x isa Symbol)
            push!(extents, (address - PAGES_WORD, address + UInt(max(sizeof(T), 8)), string("the object of the type ", T)))
        end
    end
    return extents
end

# Call `visit` with each item of the object `x` that the search for an owner
# goes into, and with its number: each field that holds a reference, and each
# item of a list of references. The search does not go into a type, a method
# and its code, a module and a task: their owners are the tables of the runtime.
function pages_children(visit, @nospecialize(x))
    if x isa Array || x isa GenericMemory || x isa Core.SimpleVector
        (x isa Core.SimpleVector || !Base.allocatedinline(eltype(x))) || return nothing
        for i in 1:length(x)
            isassigned(x, i) && visit(x[i], i)
        end
    elseif !(x isa String || x isa Type || x isa Method || x isa Core.MethodInstance || x isa Core.CodeInstance || x isa Task ||
             x isa Core.TypeName || x isa Core.MethodTable || x isa Core.Binding)
        T = typeof(x)
        T isa DataType && isconcretetype(T) || return nothing
        for i in 1:fieldcount(T)
            Base.allocatedinline(fieldtype(T, i)) && continue
            isdefined(x, i) && visit(getfield(x, i), i)
        end
    end
    return nothing
end

# The most objects that the search for the owner of a word looks at, and the
# most words that are not accepted whose owner the log of a check names.
const PAGES_SEARCH_LIMIT = 4_000_000
const PAGES_REPORT_LIMIT = 40

"""
    pages_owner_texts(addresses::Vector{UInt}) -> Vector{String}

The text of the owner of each word of the image at `addresses`, for the reason
of a build: the global of a loaded module whose value holds the word, with the
shortest way from the global to the object. The search goes from the globals
of each module through the fields of each object and the items of each list,
and it reads real fields of real objects. It ends after `PAGES_SEARCH_LIMIT`
objects.
"""
function pages_owner_texts(addresses::Vector{UInt})
    unknown = "whose owner a search from the globals did not find"
    texts = fill(unknown, length(addresses))
    open_count = Ref(length(addresses))
    function settle!(start::UInt, stop::UInt, text)
        for (k, address) in enumerate(addresses)
            texts[k] === unknown && start <= address < stop || continue
            texts[k] = text()
            open_count[] -= 1
        end
    end
    # The objects of the search in the order in which it found them, each with
    # the object that led to it and with the step from that object: the number
    # of a field or of an item, or the number of the text of a root.
    objects, parents, steps = Any[], Int32[], Int32[]
    roots = String[]
    seen = Set{UInt}()
    function add!(@nospecialize(x), parent::Int, step::Int)
        (x isa Number || x isa Symbol || x isa Module || x === nothing || isbitstype(typeof(x))) && return nothing
        place = pages_address(x)
        place in seen && return nothing
        push!(seen, place)
        push!(objects, x)
        push!(parents, Int32(parent))
        push!(steps, Int32(step))
        return nothing
    end
    function path(index::Int)
        parts = String[]
        while parents[index] != 0
            parent = objects[parents[index]]
            pushfirst!(parts, parent isa Array || parent isa GenericMemory || parent isa Core.SimpleVector ? string("[", steps[index], "]") :
                              string(".", fieldname(typeof(parent), Int(steps[index]))))
            index = Int(parents[index])
        end
        return string(roots[steps[index]], join(parts))
    end
    try
        mods = Module[]
        function add_module(mod::Module)
            mod in mods && return nothing
            push!(mods, mod)
            for name in names(mod; all = true)
                isdefinedglobal(mod, name) || continue
                value = getglobal(mod, name)
                value isa Module && parentmodule(value) === mod && value !== mod && add_module(value)
            end
            return nothing
        end
        foreach(add_module, Base.loaded_modules_array())
        for mod in mods
            place = pages_address(mod)
            settle!(place - PAGES_WORD, place + UInt(PAGES_MODULE_BYTES), () -> string("a field of the module ", mod))
            for name in names(mod; all = true, imported = false)
                binding = ccall(:jl_get_module_binding_or_nothing, Any, (Any, Any), mod, name)
                binding isa Core.Binding || continue
                at = pages_address(binding)
                settle!(at - PAGES_WORD, at + UInt(sizeof(Core.Binding)), () -> string("the binding of the global ", mod, ".", name))
                isdefinedglobal(mod, name) || continue
                push!(roots, string("the global ", mod, ".", name))
                add!(getglobal(mod, name), 0, length(roots))
            end
        end
        index = 0
        while index < length(objects) && index < PAGES_SEARCH_LIMIT && open_count[] > 0
            index += 1
            x = objects[index]
            for (start, stop, what) in pages_extents(x)
                settle!(start, stop, () -> string(what, " at ", path(index)))
            end
            pages_children(x) do child, step
                add!(child, index, step)
            end
        end
    catch
    end
    return texts
end

# The functions of the check, compiled in the loaded process that writes the
# first image (`changes_warm`): the process of the changes and its copy of
# before then start with their machine code.
function pages_warm()
    precompile(pages_begin!, (Vector{RcChange}, Int))
    precompile(pages_start!, ())
    precompile(pages_finish!, (PagesCheck,))
    precompile(pages_close!, (PagesCheck,))
    precompile(pages_serve, (Cint, Cint, Vector{UInt}, Vector{UInt}, UInt))
    precompile(pages_image_range, ())
    precompile(pages_has_bits, ())
    precompile(pages_clear_bits!, ())
    precompile(pages_read_bits!, (Vector{UInt64}, UInt))
    precompile(pages_stored_class, (PagesCheck, UInt))
    precompile(pages_accepted_bits, (UInt8,))
    precompile(pages_module_counter, (Module,))
    precompile(pages_advance_counter!, (Module, UInt32))
    precompile(pages_counter_offset, ())
    precompile(pages_using_flags, (Module,))
    return nothing
end
