# pg_owner.jl <case> <pattern> [path of KernelModule.jl]: a strict way to the owner of each word of the image that
# one statement changes. Part Y6 of step SY of the plan `test-project-builds.md`.
#
# `pg_probe.jl` names the owner of a word by a search for the words that point to it. Such a search can name a
# wrong owner: raw data can look like a pointer, and an object that no word points to gets the owner of its
# neighbour. So a build can not accept a word by it.
#
# This script goes the other way. Before the statement, it walks the tables of the runtime through their typed
# fields: the method table, each method, each method instance and code instance, each type and type name, each
# module with its bindings and their partitions, and the docstrings. Each object that it reaches gives one address
# range (a span) with a label, and so does each list that a field of such an object holds. The walk reads only real
# fields of real objects, so a span never names a wrong owner. After the statement, each word that differs is in a
# span or in none. A word in no span has no owner that the walk knows.
#
# `<pattern>` is a regular expression for the names of the root modules of the program, for example `^Gen`.
# The cases are those of `pg_probe.jl`.
include(joinpath(@__DIR__, "pg_probe.jl"))

# One address range: `base` is the address of its object, or 0 for the data of a memory object.
struct Span
    first::UInt
    stop::UInt
    base::UInt
    label::Int32
end

const SPANS = Span[]
const LABELS = String[]
const LABEL_TYPES = Any[]
const LABEL_COUNTS = Int[]
const LABEL_OF = Dict{String, Int32}()
const SEEN = Set{UInt}()
const TYPE_QUEUE = Any[]
const MODULE_QUEUE = Tuple{Module, Bool}[]
const PROBLEMS = String[]

function label_of(name::String, @nospecialize(T = nothing))
    index = get(LABEL_OF, name, Int32(0))
    index == 0 || return index
    push!(LABELS, name)
    push!(LABEL_TYPES, T)
    push!(LABEL_COUNTS, 0)
    return LABEL_OF[name] = Int32(length(LABELS))
end

in_image(address::UInt) = RANGE[1] <= address < RANGE[2]
seen!(address::UInt) = address in SEEN ? false : (push!(SEEN, address); true)

function span!(first::UInt, bytes::Integer, label::Int32, base::UInt)
    in_image(first) || return nothing
    push!(SPANS, Span(first, first + UInt(bytes), base, label))
    LABEL_COUNTS[label] += 1
    return nothing
end

field(@nospecialize(x), name::Symbol) = isdefined(x, name) ? getfield(x, name) : nothing

# The labels of a list that the place `name` holds: a simple vector, a vector, a memory object, and its data.
list_labels(name::String) = (label_of(name * ": SimpleVector"), label_of(name * ": Vector"), label_of(name * ": Memory"),
                             label_of(name * ": Memory data"))

# A kind of typed object: its type, its label, the fields that hold a reference, and the labels of the list that
# each such field can hold.
struct Kind
    type::DataType
    label::Int32
    fields::Vector{Int}
    lists::Vector{NTuple{4, Int32}}
end
function Kind(T::DataType, name::String)
    fields = Int[i for i in 1:fieldcount(T) if !Base.allocatedinline(fieldtype(T, i))]
    return Kind(T, label_of(name, T), fields, NTuple{4, Int32}[list_labels(string(name, ".", fieldname(T, i))) for i in fields])
end

# The labels of the hash index of a list, by the label of the list.
const INDEX_LABELS = Dict{Int32, NTuple{2, Int32}}()
index_of(label::Int32) = get!(() -> (label_of(LABELS[label] * ", its index"), label_of(LABELS[label] * ", its index data")), INDEX_LABELS, label)

function memory!(memory::GenericMemory, label::Int32, data_label::Int32)
    address = value_address(memory)
    seen!(address) || return nothing
    span!(address - WORD, 3 * WORD, label, address)
    count = length(memory)
    count == 0 && return nothing
    T = typeof(memory)
    bytes = count * Base.elsize(T) + (Base.isbitsunion(eltype(T)) ? count : 0)
    span!(UInt(getfield(memory, :ptr)), bytes, data_label, UInt(0))
    # A list of the runtime with a hash index holds the index as its first item: a memory object of small
    # numbers (`src/typemap.c`, "Slot [0] holds a `smallintset`"; `src/idset.c`).
    if memory isa Memory{Any} && isassigned(memory, 1)
        index = memory[1]
        if index isa Memory{UInt8} || index isa Memory{UInt16} || index isa Memory{UInt32}
            labels = index_of(label)
            memory!(index, labels[1], labels[2])
        end
    end
    return nothing
end

# The spans of the list `value`, when it is one.
function list!(@nospecialize(value), labels::NTuple{4, Int32})
    if value isa Core.SimpleVector
        address = value_address(value)
        seen!(address) && span!(address - WORD, WORD * (2 + length(value)), labels[1], address)
    elseif value isa GenericMemory
        memory!(value, labels[3], labels[4])
    elseif value isa Array
        address = value_address(value)
        if seen!(address)
            span!(address - WORD, sizeof(typeof(value)) + WORD, labels[2], address)
            memory!(getfield(getfield(value, :ref), :mem), labels[3], labels[4])
        end
    end
    return nothing
end

# The span of the typed object `x`, and the spans of the lists that its fields hold. Answer `false` for an object
# that the walk reached before.
function object!(@nospecialize(x), kind::Kind)
    address = value_address(x)
    seen!(address) || return false
    span!(address - WORD, sizeof(kind.type) + WORD, kind.label, address)
    for (k, i) in enumerate(kind.fields)
        isdefined(x, i) || continue
        list!(getfield(x, i), kind.lists[k])
    end
    return true
end

# ── the types ───────────────────────────────────────────────────────────────

const K_DATATYPE = Kind(DataType, "DataType")
const K_TYPENAME = Kind(Core.TypeName, "TypeName")

function type!(@nospecialize(x))
    if x isa DataType
        value_address(x) in SEEN || push!(TYPE_QUEUE, x)
    elseif x isa UnionAll || x isa Union || x isa Core.TypeofVararg
        push!(TYPE_QUEUE, x)
    end
    return nothing
end

# A queue, and no recursion: the cache of a type name leads to types whose parameters lead to other type names.
function drain_types!()
    while !isempty(TYPE_QUEUE)
        x = pop!(TYPE_QUEUE)
        while x isa UnionAll
            x = x.body
        end
        if x isa DataType
            object!(x, K_DATATYPE) || continue
            name = getfield(x, :name)
            if object!(name, K_TYPENAME)
                for cache_name in (:cache, :linearcache)
                    cache = field(name, cache_name)
                    cache isa Core.SimpleVector || continue
                    for i in 1:length(cache)
                        isassigned(cache, i) || continue
                        type!(cache[i])
                    end
                end
                type!(field(name, :wrapper))
            end
            foreach(type!, getfield(x, :parameters))
            isdefined(x, :super) && type!(getfield(x, :super))
            isdefined(x, :types) && foreach(type!, getfield(x, :types))
        elseif x isa Union
            type!(x.a)
            type!(x.b)
        elseif x isa Core.TypeofVararg
            isdefined(x, :T) && type!(x.T)
        end
    end
    return nothing
end

# ── the methods ─────────────────────────────────────────────────────────────

const K_METHOD = Kind(Method, "Method")
const K_INSTANCE = Kind(Core.MethodInstance, "MethodInstance")
const K_CODE = Kind(Core.CodeInstance, "CodeInstance")
const K_TABLE = Kind(Core.MethodTable, "MethodTable")
const K_DEFS = (Kind(Core.TypeMapEntry, "MethodTable.defs entry"), Kind(Core.TypeMapLevel, "MethodTable.defs level"))
const K_INVOKES = (Kind(Core.TypeMapEntry, "Method.invokes entry"), Kind(Core.TypeMapLevel, "Method.invokes level"))
const K_CACHE_MAP = (Kind(Core.TypeMapEntry, "MethodCache entry"), Kind(Core.TypeMapLevel, "MethodCache level"))
# A table of the type map holds its hash index as its first item: a memory object of small numbers
# (`src/typemap.c`, "Slot [0] holds a `smallintset`").
const INDEX_DEFS = (label_of("MethodTable.defs level: index of a table"), label_of("MethodTable.defs level: index of a table, data"))
const INDEX_INVOKES = (label_of("Method.invokes level: index of a table"), label_of("Method.invokes level: index of a table, data"))
const INDEX_CACHE = (label_of("MethodCache: index of a table"), label_of("MethodCache: index of a table, data"))
index_labels(kinds::Tuple{Kind, Kind}) = kinds === K_DEFS ? INDEX_DEFS : kinds === K_INVOKES ? INDEX_INVOKES : INDEX_CACHE

function instance!(instance::Core.MethodInstance)
    object!(instance, K_INSTANCE) || return nothing
    code = field(instance, :cache)
    while code isa Core.CodeInstance
        object!(code, K_CODE) || break
        code = field(code, :next)
    end
    return nothing
end

function typemap!(@nospecialize(x), kinds::Tuple{Kind, Kind}, visit)
    while x isa Core.TypeMapEntry
        object!(x, kinds[1]) || return nothing
        visit(field(x, :func))
        x = field(x, :next)
    end
    x isa Core.TypeMapLevel || return nothing
    object!(x, kinds[2]) || return nothing
    for name in (:arg1, :targ, :name1, :tname)
        table = field(x, name)
        table isa GenericMemory || continue
        index = index_labels(kinds)
        for i in 1:length(table)
            isassigned(table, i) || continue
            item = table[i]
            if item isa Core.TypeMapEntry || item isa Core.TypeMapLevel
                typemap!(item, kinds, visit)
            elseif item isa GenericMemory
                memory!(item, index[1], index[2])
            end
        end
    end
    typemap!(field(x, :list), kinds, visit)
    typemap!(field(x, :any), kinds, visit)
    return nothing
end

function method!(@nospecialize(method))
    method isa Method || return nothing
    object!(method, K_METHOD) || return nothing
    type!(getfield(method, :sig))
    specializations = field(method, :specializations)
    if specializations isa Core.MethodInstance
        instance!(specializations)
    elseif specializations isa Core.SimpleVector
        for i in 1:length(specializations)
            isassigned(specializations, i) || continue
            item = specializations[i]
            item isa Core.MethodInstance && instance!(item)
        end
    end
    unspecialized = field(method, :unspecialized)
    unspecialized isa Core.MethodInstance && instance!(unspecialized)
    typemap!(field(method, :invokes), K_INVOKES, _ -> nothing)
    return nothing
end

function method_table!(table::Core.MethodTable)
    object!(table, K_TABLE) || return nothing
    typemap!(field(table, :defs), K_DEFS, method!)
    cache = field(table, :cache)
    cache === nothing && return nothing
    kind = Kind(typeof(cache), "MethodCache")
    object!(cache, kind)
    for i in 1:fieldcount(typeof(cache))
        isdefined(cache, i) || continue
        value = getfield(cache, i)
        if value isa GenericMemory
            for j in 1:length(value)
                isassigned(value, j) || continue
                item = value[j]
                if item isa Core.TypeMapEntry || item isa Core.TypeMapLevel
                    typemap!(item, K_CACHE_MAP, _ -> nothing)
                elseif item isa GenericMemory
                    memory!(item, INDEX_CACHE[1], INDEX_CACHE[2])
                end
            end
        elseif value isa Core.TypeMapEntry || value isa Core.TypeMapLevel
            typemap!(value, K_CACHE_MAP, _ -> nothing)
        end
    end
    return nothing
end

# ── the modules ─────────────────────────────────────────────────────────────

# Index 1 is a module of the program, index 2 each other module.
const OF = ("program", "other")
const MODULE_BYTES = let bytes = try sizeof(Module) catch; 0 end
    bytes >= 392 ? bytes : 400
end
const MODULE_LABEL = Tuple(label_of("Module ($of)", Module) for of in OF)
const MODULE_LISTS = Tuple((list_labels("Module ($of).bindings"), list_labels("Module ($of).bindingkeyset"),
                            list_labels("Module ($of).usings_backedges"), list_labels("Module ($of).scanned_methods")) for of in OF)
const MODULE_USINGS = Tuple(label_of("Module ($of).usings: items") for of in OF)
const K_BINDING = Tuple(Kind(Core.Binding, "Binding ($of)") for of in OF)
const K_PARTITION = Tuple(Kind(Core.BindingPartition, "BindingPartition ($of)") for of in OF)
const K_DOCS = Tuple(Kind(IdDict{Any, Any}, "docs ($of)") for of in OF)
const K_MULTIDOC = Tuple(Kind(Base.Docs.MultiDoc, "docs ($of) MultiDoc") for of in OF)
const K_MULTIDOC_DOCS = Tuple(Kind(IdDict{Any, Any}, "docs ($of) MultiDoc.docs") for of in OF)
const K_DOCSTR = Tuple(Kind(Base.Docs.DocStr, "docs ($of) DocStr") for of in OF)
const K_DOCSTR_DATA = Tuple(Kind(Dict{Symbol, Any}, "docs ($of) DocStr.data") for of in OF)

# The part of a module at a byte offset: the fields of `jl_module_t` (`src/julia.h`), which Julia code does not see.
function module_part(offset::Int)
    offset < 16 && return "name, parent"
    offset == 16 && return "bindings"
    offset == 24 && return "bindingkeyset"
    offset < 48 && return "file, line"
    offset == 48 && return "usings_backedges"
    offset == 56 && return "scanned_methods"
    offset < 320 && return "usings"
    offset < 352 && return "build_id, uuid"
    offset == 352 && return "counter, edition"
    offset == 360 && return "nospecialize, optlevel, compile, infer"
    offset == 368 && return "max_methods, export_set_changed, has_reexports"
    offset < 392 && return "lock"
    return "hash"
end

function binding!(binding::Core.Binding, k::Int, mod::Module, program::Bool)
    object!(binding, K_BINDING[k]) || return nothing
    partition = field(binding, :partitions)
    newest = true
    while partition isa Core.BindingPartition
        object!(partition, K_PARTITION[k]) || break
        if newest
            newest = false
            code = getfield(partition, :kind) & 0xf
            # A constant: its value can be a module of this module, a type, or a value with a type.
            if (code == 0x0 || code == 0x1 || code == 0xb) && isdefined(partition, :restriction)
                value = getfield(partition, :restriction)
                if value isa Module
                    parentmodule(value) === mod && value !== mod && push!(MODULE_QUEUE, (value, program))
                else
                    type!(value isa Type ? value : typeof(value))
                end
            end
        end
        partition = field(partition, :next)
    end
    return nothing
end

function docs!(mod::Module, k::Int)
    isdefinedglobal(mod, Base.Docs.META) || return nothing
    meta = getglobal(mod, Base.Docs.META)
    typeof(meta) === IdDict{Any, Any} || return nothing
    object!(meta, K_DOCS[k]) || return nothing
    for (_, multidoc) in meta
        multidoc isa Base.Docs.MultiDoc || continue
        object!(multidoc, K_MULTIDOC[k]) || continue
        object!(multidoc.docs, K_MULTIDOC_DOCS[k])
        for (_, docstring) in multidoc.docs
            docstring isa Base.Docs.DocStr || continue
            object!(docstring, K_DOCSTR[k])
            object!(docstring.data, K_DOCSTR_DATA[k])
        end
    end
    return nothing
end

function module!(mod::Module, program::Bool)
    address = value_address(mod)
    seen!(address) || return nothing
    k = program ? 1 : 2
    span!(address - WORD, MODULE_BYTES + WORD, MODULE_LABEL[k], address)
    bindings = nothing
    for (index, offset) in enumerate((2, 3, 6, 7))
        word = word_at(address + offset * WORD)
        word == 0 && continue
        value = unsafe_pointer_to_objref(Ptr{Cvoid}(word))
        index == 1 && (bindings = value)
        list!(value, MODULE_LISTS[k][index])
    end
    # The used modules: a list of the C runtime, in the module or in a block of its own.
    count, items = word_at(address + 8 * WORD), word_at(address + 10 * WORD)
    address <= items < address + MODULE_BYTES || span!(items, count * WORD, MODULE_USINGS[k], UInt(0))
    if bindings isa Core.SimpleVector
        for i in 1:length(bindings)
            isassigned(bindings, i) || continue
            binding = bindings[i]
            binding isa Core.Binding && binding!(binding, k, mod, program)
        end
    end
    docs!(mod, k)
    return nothing
end

# ── the walk ────────────────────────────────────────────────────────────────

function guarded(f, what::String)
    try
        f()
    catch e
        length(PROBLEMS) < 20 && push!(PROBLEMS, string(what, ": ", sprint(showerror, e)))
    end
    return nothing
end

function walk!(pattern::Regex)
    guarded(() -> method_table!(Core.methodtable), "the method table")
    guarded(drain_types!, "the types")
    for mod in Base.loaded_modules_array()
        push!(MODULE_QUEUE, (mod, occursin(pattern, String(nameof(mod)))))
    end
    while !isempty(MODULE_QUEUE)
        mod, program = pop!(MODULE_QUEUE)
        guarded(() -> module!(mod, program), string("the module ", mod))
        guarded(drain_types!, "the types")
    end
    return nothing
end

const STARTS = UInt[]

function span_of(address::UInt)
    index = searchsortedlast(STARTS, address)
    for j in index:-1:max(1, index - 8)
        span = SPANS[j]
        span.first <= address < span.stop && return span
    end
    return nothing
end

function part_of(span::Span, address::UInt)
    span.base == 0 && return ""
    offset = Int(address) - Int(span.base)
    offset < 0 && return "header"
    T = LABEL_TYPES[span.label]
    T === nothing && return ""
    T === Module && return module_part(offset)
    for i in fieldcount(T):-1:1
        offset >= fieldoffset(T, i) && return String(fieldname(T, i))
    end
    return string("+", offset)
end

# The class of a word in the span with the label `name`, at the part `part`:
#   :cache    a cache or an edge list of the compiler
#   :table    a table that a look of the file of changes reads
#   :counter  the counter of the generated names of a module
#   :data     the value of a global of the program
#   :other    a table of a module that is not of the program
#   :unknown  a part that this list does not name
function class_of(name::String, part::String)
    # An edge list of the compiler is a cache in each module: the loader makes the edges of loaded code again.
    for of in OF
        (startswith(name, "Binding ($of).backedges") || startswith(name, "Module ($of).scanned_methods") ||
         startswith(name, "Module ($of).usings_backedges")) && return :cache
        name == "Binding ($of)" && part == "backedges" && return :cache
        name == "Module ($of)" && part in ("scanned_methods", "usings_backedges", "lock") && return :cache
    end
    occursin("(other)", name) && return :other
    startswith(name, "Method.invokes") && return :cache
    if name == "Method"
        part in ("specializations", "speckeyset", "roots", "root_blocks", "nroots_sysimg", "invokes", "unspecialized",
                 "interferences", "did_scan_source") && return :cache
        part in ("dispatch_status", "primary_world", "file", "line") && return :table
        return :unknown
    end
    if startswith(name, "Method.")
        any(f -> startswith(name, string("Method.", f, ":")), ("specializations", "speckeyset", "roots", "root_blocks", "interferences")) &&
            return :cache
        return :unknown
    end
    (startswith(name, "MethodInstance") || startswith(name, "CodeInstance") || startswith(name, "TypeName") ||
     startswith(name, "DataType") || startswith(name, "MethodCache")) && return :cache
    startswith(name, "MethodTable.defs level: index") && return :table
    name == "MethodTable" && return part == "defs" ? :table : :cache
    startswith(name, "MethodTable.defs") && return :table
    startswith(name, "MethodTable") && return :cache
    if name == "Module (program)"
        part in ("bindings", "bindingkeyset", "usings", "max_methods, export_set_changed, has_reexports") && return :table
        part == "counter, edition" && return :counter
        part in ("scanned_methods", "usings_backedges", "lock") && return :cache
        return :unknown
    end
    (startswith(name, "Module (program).scanned_methods") || startswith(name, "Module (program).usings_backedges")) && return :cache
    startswith(name, "Module (program).") && return :table
    name == "Binding (program)" && return part == "value" ? :data : part == "backedges" ? :cache : :table
    startswith(name, "Binding (program).backedges") && return :cache
    startswith(name, "Binding (program).") && return :data
    name == "BindingPartition (program)" && return :table
    startswith(name, "BindingPartition (program).") && return :data
    startswith(name, "docs (program)") && return :table
    return :unknown
end

function owner_main(case::String, pattern::String, arguments::Vector{String})
    start, stop = RANGE[1], RANGE[2]
    pages = Int((stop - start) ÷ PAGE)
    copy = Vector{UInt8}(undef, stop - start)
    bits = Vector{UInt64}(undef, pages)
    G, statement, after = startswith(case, "kernel") ? kernel_case(case, arguments[1]) : test_project_case(case)
    for _ in 1:2
        measure(() -> Core.eval(G, :(nothing)), copy, bits)
        compare(copy, bits)
    end
    # The walk, in the state of before the statement. The first walk also compiles its code, so the walk runs
    # again for its time alone.
    first_seconds = @elapsed walk!(Regex(pattern))
    empty!(SPANS)
    empty!(SEEN)
    fill!(LABEL_COUNTS, 0)
    walk_seconds = @elapsed walk!(Regex(pattern))
    sort_seconds = @elapsed begin
        sort!(SPANS; by = span -> span.first)
        append!(STARTS, (span.first for span in SPANS))
    end
    span_of(start)
    times = measure(() -> Core.eval(G, statement), copy, bits)
    result = compare(copy, bits)
    println("CASE ", case, ": image mapping ", round((stop - start) / 2^20; digits = 1), " MB, ", pages, " pages")
    println("  pages with the soft-dirty bit: ", result.dirty, "; pages whose bytes differ: ", result.differ,
            "; pages whose bytes differ and that have no bit: ", result.differ_not_dirty)
    line = after()
    isempty(line) || println("  ", line)
    covered = sum((span.stop - span.first for span in SPANS); init = UInt(0))
    println("  the walk: ", length(SPANS), " spans of ", length(SEEN), " objects and lists, ", round(covered / 2^20; digits = 1),
            " MB of the image, in ", round(walk_seconds; digits = 2), " s (", round(first_seconds; digits = 2),
            " s the first time, with its compile); the sort ", round(sort_seconds; digits = 2), " s; ",
            length(PROBLEMS), " problems")
    foreach(problem -> println("    problem: ", problem), PROBLEMS)
    println("  the spans by label:")
    for index in sort!(collect(1:length(LABELS)); by = i -> -LABEL_COUNTS[i])
        LABEL_COUNTS[index] == 0 && break
        println("    ", lpad(LABEL_COUNTS[index], 9), "  ", LABELS[index])
    end
    # The class of each word that differs.
    classes = Dict{Symbol, Int}()
    lines = Dict{String, Int}()
    open_words = Tuple{UInt, UInt, UInt, String}[]
    for address in result.words
        before = unsafe_load(Ptr{UInt}(pointer(copy) + (address - start)))
        now = word_at(address)
        span = span_of(address)
        if span === nothing
            class, line = :none, "no span"
        else
            name, part = LABELS[span.label], part_of(span, address)
            class = part == "header" && (before ⊻ now) & ~FLAGS == 0 ? :gc : class_of(name, part)
            line = string(name, isempty(part) ? "" : string(" at ", part))
        end
        classes[class] = get(classes, class, 0) + 1
        key = string(rpad(class, 8), " ", line)
        lines[key] = get(lines, key, 0) + 1
        class in (:cache, :table, :gc) || push!(open_words, (address, before, now, key))
    end
    println("  words that differ: ", length(result.words), "; by class: ",
            join((string(class, " ", count) for (class, count) in sort!(collect(classes); by = first)), ", "))
    for (key, count) in sort!(collect(lines); by = first)
        println("    ", lpad(count, 4), " w  ", key)
    end
    isempty(open_words) && return nothing
    # The words that the rule does not accept, with the owner that the search for pointers names.
    copy = UInt8[]
    GC.gc()
    image_pointers!(PACKED)
    println("  the words that the rule does not accept:")
    for (address, before, now, key) in open_words
        found = thing_at(address)
        chain = found === nothing ? "nothing points below it" :
                found[1] === :object ? string(describe(found[3]), ".", part_name(found[3], Int(address) - Int(found[2])),
                                              is_named(found[3]) ? "" : string("  <- ", join(owners(found[2]), " <- "))) :
                string(found[1] === :raw ? "raw data" : string("after ", describe(found[3])), "  <- ", join(owners(found[2]), " <- "))
        println("    +", string(address - start; base = 16), "  ", string(before; base = 16), " -> ", string(now; base = 16), "  ", key,
                "  |  by the search: ", chain)
    end
    return nothing
end

owner_main(ARGS[1], ARGS[2], ARGS[3:end])
