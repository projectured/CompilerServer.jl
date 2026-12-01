# pg_probe.jl <case>: the pages of the image that one statement writes, in a process that starts from the image.
#
# The probe of step SY of the plan `test-project-builds.md`. It finds the written pages in two ways: by the
# soft-dirty bits of Linux (`/proc/self/clear_refs`, `/proc/self/pagemap`), and by a compare of the bytes of the
# image with a copy that it makes before the statement. Then it names the object of each word that differs.
#
# The cases, each in a process of its own:
#   empty        the statement `nothing`
#   gc           a run of the garbage collector
#   loop-same    the loop of the form of projectured runs again, and no name is new
#   loop-export  an `export` line of a package gets a name, then the loop runs again
#   loop-push    the same, and the loop also pushes each new name into a list of the image
#   setindex     a store into an element of a list of the image
#   first-call   the first call of a function with a new argument type
#   method       a new function
#   docstring    a new function with a docstring
#   global       a new global variable, then another value of it
#
# How it names the object of a word. The image has no index of its objects. But each object and each block of raw
# data (the data of a memory object, a table of the runtime) has a word of the image that points to its start. So
# the start of the thing that holds an address is the greatest pointer of the image that is not above the address.
# The word before that start is the header of an object, or the thing is raw data and the object that holds the
# pointer owns it.
const PAGE = UInt(4096)
const WORD = UInt(8)
const FLAGS = UInt(15)

value_address(@nospecialize(x)) = UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), x))
word_at(address::UInt) = unsafe_load(Ptr{UInt}(address))

# The mapping of the process that holds the heap of the image: its first and its last address.
function image_range()
    at = ccall(:jl_object_image_offset, Any, (Any,), Core)::Core.SimpleVector
    base = value_address(Core) - UInt(at[2]) * WORD
    for line in eachline("/proc/self/maps")
        fields = split(line; limit = 6)
        first_address, last_address = parse.(UInt, split(fields[1], '-'); base = 16)
        first_address <= base < last_address && return (first_address, last_address)
    end
    error("no mapping holds the image")
end

const RANGE = image_range()
const DATATYPE_TAG = word_at(value_address(Int) - WORD) & ~FLAGS
const SMALL_TAGS = UInt(64) << 4
const SMALL_TYPES = cglobal(:jl_small_typeof, Ptr{Cvoid})

# Each word of the image that holds an address of the image, as one packed word: the offset of the address that it
# holds in the high half, the offset of its place in the low half. The list is in rising order of the address.
function image_pointers!(packed::Vector{UInt64})
    at = (RANGE[1] + WORD - 1) & ~(WORD - 1)
    while at < RANGE[2]
        word = word_at(at) & ~UInt(7)
        RANGE[1] <= word < RANGE[2] && push!(packed, ((word - RANGE[1]) << 32) | (at - RANGE[1]))
        at += WORD
    end
    return sort!(packed)
end

const PACKED = UInt64[]
target_of(index::Int) = RANGE[1] + (PACKED[index] >> 32)
holder_of(index::Int) = RANGE[1] + (PACKED[index] & 0xffffffff)
# The index of the last pointer that is not above `address`, and the indexes of the pointers to `address`.
last_not_above(address::UInt) = searchsortedlast(PACKED, ((address - RANGE[1]) << 32) | 0xffffffff)
pointers_to(address::UInt) = searchsortedfirst(PACKED, (address - RANGE[1]) << 32):last_not_above(address)

# Is the word at `address` the header of an object of the image? Its type is a small tag of the table of Julia, or
# a data type of the image.
function is_header(address::UInt)
    RANGE[1] <= address < RANGE[2] - WORD || return false
    word = word_at(address)
    word & 3 == 0 && return false
    tag = word & ~FLAGS
    tag == 0 && return false
    tag < SMALL_TAGS && return unsafe_load(SMALL_TYPES, tag ÷ WORD + 1) != C_NULL
    (RANGE[1] + WORD <= tag < RANGE[2] && tag % 16 == 0) || return false
    return word_at(tag - WORD) & ~FLAGS == DATATYPE_TAG
end

# The size in bytes of the object `x` at `address`.
function object_size(address::UInt, @nospecialize(x))
    T = typeof(x)
    T === String && return Int(WORD) + sizeof(x::String) + 1
    T === Core.SimpleVector && return Int(WORD) * (1 + length(x::Core.SimpleVector))
    T === Symbol && return 3 * Int(WORD) + Int(ccall(:strlen, Csize_t, (Ptr{UInt8},), Ptr{UInt8}(address + 3 * WORD))) + 1
    T === Module && return 512
    if x isa GenericMemory
        data = word_at(address + WORD)
        return data == address + 2 * WORD ? 2 * Int(WORD) + Int(word_at(address)) * max(1, Base.elsize(T)) : 2 * Int(WORD)
    end
    isconcretetype(T) || return 256
    return try
        max(sizeof(T), Int(WORD))
    catch
        256
    end
end

# What holds the address `address`: `(:object, start, object)`, `(:raw, start, nothing)` for a block of raw data
# that a word of the image points to, `(:after, start, object)` for a word after the end of an object, or `nothing`.
function thing_at(address::UInt)
    # The header of an object belongs to the object.
    if address % 16 == 8
        !isempty(pointers_to(address + WORD)) && is_header(address) && return (:object, address + WORD, unsafe_pointer_to_objref(Ptr{Cvoid}(address + WORD)))
    end
    RANGE[1] <= address < RANGE[2] || return nothing
    index = last_not_above(address)
    index > 0 || return nothing
    start = target_of(index)
    address - start > UInt(1) << 24 && return nothing
    if start % 16 == 0 && is_header(start - WORD)
        x = unsafe_pointer_to_objref(Ptr{Cvoid}(start))
        return (address < start + UInt(object_size(start, x)) ? :object : :after, start, x)
    end
    return (:raw, start, nothing)
end

# The part of the object `x` at the byte offset `offset`: the name of a field, or the offset.
function part_name(@nospecialize(x), offset::Int)
    offset < 0 && return "header"
    T = typeof(x)
    if x isa GenericMemory || x isa Core.SimpleVector
        return offset < (x isa GenericMemory ? 16 : 8) ? "length" : "element"
    end
    (T === Module || T === String || T === Symbol) && return "+$offset"
    isconcretetype(T) && fieldcount(T) > 0 || return "+$offset"
    for i in fieldcount(T):-1:1
        offset >= fieldoffset(T, i) && return String(fieldname(T, i))
    end
    return "+$offset"
end

# A short name for the object `x` of a report.
function describe(@nospecialize(x))
    x isa Module && return string("Module ", x)
    x isa Core.Binding && return string("Binding ", x.globalref.mod, ".", x.globalref.name)
    x isa Method && return string("Method ", x.module, ".", x.name)
    x isa Core.MethodInstance && return string("MethodInstance of ", x.def isa Method ? x.def.name : x.def)
    x isa Core.CodeInstance && return "CodeInstance"
    x isa Core.TypeName && return string("TypeName ", x.name)
    x isa DataType && return string("DataType ", x)
    x isa GenericMemory && return string(typeof(x), " of ", length(x))
    x isa Core.SimpleVector && return string("SimpleVector of ", length(x))
    return string(typeof(x))
end

is_named(@nospecialize(x)) = x isa Union{Module, Core.Binding, Method, Core.TypeName, DataType, Core.MethodInstance}

# The chain of the owners of the thing that starts at `start`: a thing of the image that points to it, and so on up
# to an object with a name. An owner is an object (with the field that holds the pointer), a place after the end
# of an object (a part of the object that Julia code does not see), or raw data.
function owners(start::UInt, depth::Int = 6)
    chain = String[]
    seen = Set{UInt}((start,))
    for _ in 1:depth
        range = pointers_to(start)
        next = nothing
        # An object is the best owner; then a place after an object; then raw data.
        for wanted in (:object, :after, :raw), index in range
            found = thing_at(holder_of(index))
            found === nothing && continue
            found[1] === wanted || continue
            found[2] in seen && continue
            next = (found, holder_of(index))
            break
        end
        next === nothing && break
        (kind, owner_start, owner), place = next
        more = length(range) > 1 ? " (+$(length(range) - 1))" : ""
        if kind === :object
            push!(chain, string(describe(owner), ".", part_name(owner, Int(place) - Int(owner_start)), more))
            is_named(owner) && break
        elseif kind === :after
            push!(chain, string("after ", describe(owner), " +", Int(place) - Int(owner_start), more))
            is_named(owner) && break
        else
            push!(chain, string("raw data +", Int(place) - Int(owner_start), more))
        end
        push!(seen, owner_start)
        start = owner_start
    end
    return chain
end

# One measure: clear the soft-dirty bits, copy the image, run `f`, read the bits. No collection runs in it.
function measure(f, copy::Vector{UInt8}, bits::Vector{UInt64})
    start, stop = RANGE[1], RANGE[2]
    was = GC.enable(false)
    t0 = time_ns()
    open(io -> write(io, "4"), "/proc/self/clear_refs", "w")
    t1 = time_ns()
    unsafe_copyto!(pointer(copy), Ptr{UInt8}(start), stop - start)
    t2 = time_ns()
    f()
    t3 = time_ns()
    open("/proc/self/pagemap", "r") do io
        seek(io, (start ÷ PAGE) * 8)
        read!(io, bits)
    end
    t4 = time_ns()
    GC.enable(was)
    return (clear = (t1 - t0) / 1e6, copy = (t2 - t1) / 1e6, run = (t3 - t2) / 1e6, read = (t4 - t3) / 1e6)
end

# The words of the image that differ from the copy: their addresses, and the counts of the pages.
function compare(copy::Vector{UInt8}, bits::Vector{UInt64})
    start = RANGE[1]
    words = UInt[]
    dirty = differ = differ_not_dirty = 0
    t0 = time_ns()
    for page in 0:(length(bits) - 1)
        is_dirty = bits[page + 1] & (UInt64(1) << 55) != 0
        dirty += is_dirty
        now = Ptr{UInt8}(start + page * PAGE)
        before = pointer(copy) + page * PAGE
        ccall(:memcmp, Cint, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), now, before, PAGE) == 0 && continue
        differ += 1
        is_dirty || (differ_not_dirty += 1)
        for offset in 0:8:(PAGE - 8)
            unsafe_load(Ptr{UInt}(now + offset)) == unsafe_load(Ptr{UInt}(before + offset)) || push!(words, start + page * PAGE + offset)
        end
    end
    return (words = words, dirty = dirty, differ = differ, differ_not_dirty = differ_not_dirty, compare = (time_ns() - t0) / 1e6)
end

const LOOP = quote
    for _n in (:GenLow, :GenMid)
        _m = getfield(@__MODULE__, _n)
        Core.eval(@__MODULE__, Expr(:using, Expr(:., :., _n)))
        Core.eval(@__MODULE__, Expr(:export, _n, (s for s in names(_m) if s !== _n)...))
    end
end
const LOOP_PUSH = quote
    for _n in (:GenLow, :GenMid)
        _m = getfield(@__MODULE__, _n)
        Core.eval(@__MODULE__, Expr(:using, Expr(:., :., _n)))
        Core.eval(@__MODULE__, Expr(:export, _n, (s for s in names(_m) if s !== _n)...))
        for s in names(_m)
            s in PAINTERS || push!(PAINTERS, s)
        end
    end
end

# A case of the small test project: the module of the statement, the statement, and a line for the report.
function test_project_case(case::String)
    G = first(m for (k, m) in Base.loaded_modules if k.name == "GenApp")
    # The state before the statement: the loop ran, as it did when the image loaded its sources.
    if startswith(case, "loop")
        Core.eval(G, case == "loop-push" ? LOOP_PUSH : LOOP)
        case == "loop-same" || Core.eval(G.GenLow, :(export leaf2))
    end
    statement = case == "empty" ? :(nothing) :
                case == "gc" ? :(GC.enable(true); GC.gc(); GC.enable(false)) :
                case == "loop-same" || case == "loop-export" ? LOOP :
                case == "loop-push" ? LOOP_PUSH :
                case == "setindex" ? :(PAINTERS[1] = PAINTERS[2]) :
                case == "first-call" ? :(GenLow.leaf1(0x03)) :
                case == "method" ? :(probe_added(x) = x + 1) :
                case == "docstring" ? Meta.parse("\"A docstring of the probe.\"\nprobe_documented(x) = x + 2") :
                case == "global" ? :(probe_global = 2) : error("no such case: $case")
    case == "global" && Core.eval(G, :(probe_global = 1))
    after = case == "loop-export" ? () -> string("GenApp exports leaf2 now: ", Base.invokelatest(Base.isexported, G, :leaf2)) :
            case == "loop-push" ? () -> string("PAINTERS has ", length(G.PAINTERS), " items") : () -> ""
    return G, statement, after
end

# A case of projectured: the loop of `KernelModule.jl`, from the file `source`, in the module `KernelModule` of the
# image. `kernel-loop-same` runs it as it is. `kernel-loop-export` first gives a module of the kernel an `export`
# of one of its functions. `kernel-loop-push` also pushes into a list of the image, as an edit of the loop can do.
function kernel_case(case::String, source::String)
    kernel = first(getglobal(m, :KernelModule) for (k, m) in Base.loaded_modules if isdefined(m, :KernelModule))
    parent = parentmodule(kernel)
    tree = Meta.parseall(read(source, String); filename = source)
    loops = Any[]
    walk(x) = x isa Expr && (x.head === :for ? push!(loops, x) : foreach(walk, x.args))
    walk(tree)
    loop = only(loops)
    line = ""
    if case != "kernel-loop-same"
        for name in names(parent; all = true)
            isdefined(parent, name) || continue
            mod = getfield(parent, name)
            (mod isa Module && parentmodule(mod) === parent && mod !== kernel && mod !== parent) || continue
            hidden = [s for s in names(mod; all = true) if isdefined(mod, s) && !Base.isexported(mod, s) && !startswith(String(s), "#") &&
                      getfield(mod, s) isa Function && parentmodule(getfield(mod, s)) === mod && !isdefined(kernel, s)]
            isempty(hidden) && continue
            Core.eval(mod, Expr(:export, first(hidden)))
            exported = first(hidden)
            line = string("the module ", mod, " exports ", exported, " now; ")
            after = () -> string(line, "KernelModule exports it after the loop: ", Base.invokelatest(Base.isexported, kernel, exported),
                                 "; KernelModule has ", length(Base.invokelatest(names, kernel)), " exported names")
            if case == "kernel-loop-push"
                # A list of the image that the loop writes: a global of a module of the kernel that is a vector with
                # an item, or a reference to a number.
                target = nothing
                for other in names(parent; all = true)
                    isdefined(parent, other) || continue
                    m2 = getfield(parent, other)
                    m2 isa Module && parentmodule(m2) === parent || continue
                    for s in names(m2; all = true)
                        isdefined(m2, s) || continue
                        value = getfield(m2, s)
                        ccall(:jl_object_image_offset, Any, (Any,), value) === nothing && continue
                        if (value isa Vector && !isempty(value)) || value isa Base.RefValue{Int} || value isa Base.RefValue{Bool}
                            target = (m2, s, value)
                            break
                        end
                    end
                    target === nothing || break
                end
                target === nothing && error("the kernel has no global that is a vector with an item or a reference to a number")
                place = GlobalRef(target[1], target[2])
                write = target[3] isa Vector ? :(push!($place, $place[1])) : target[3] isa Base.RefValue{Bool} ? :($place[] = !$place[]) : :($place[] += 1)
                line = string(line, "the loop also writes ", target[1], ".", target[2], " (", typeof(target[3]), "); ")
                loop = Expr(:block, loop, write)
            end
            return kernel, loop, after
        end
        error("no module of the kernel has a function to export")
    end
    return kernel, loop, () -> string("KernelModule has ", length(Base.invokelatest(names, kernel)), " exported names")
end

function main(case::String, arguments::Vector{String})
    start, stop = RANGE[1], RANGE[2]
    pages = Int((stop - start) ÷ PAGE)
    copy = Vector{UInt8}(undef, stop - start)
    bits = Vector{UInt64}(undef, pages)
    G, statement, after = startswith(case, "kernel") ? kernel_case(case, arguments[1]) : test_project_case(case)
    # Two measures with no statement compile the code of the measure and of the compare.
    for _ in 1:2
        measure(() -> Core.eval(G, :(nothing)), copy, bits)
        compare(copy, bits)
    end
    times = measure(() -> Core.eval(G, statement), copy, bits)
    result = compare(copy, bits)
    println("CASE ", case, ": image mapping ", round((stop - start) / 2^20; digits = 1), " MB, ", pages, " pages")
    println("  pages with the soft-dirty bit: ", result.dirty, "; pages whose bytes differ: ", result.differ,
            "; pages whose bytes differ and that have no bit: ", result.differ_not_dirty)
    println("  times in ms: clear of the bits ", round(times.clear; digits = 2), ", copy of the image ", round(times.copy; digits = 1),
            ", the statement ", round(times.run; digits = 2), ", read of the bits ", round(times.read; digits = 2),
            ", compare of each page ", round(result.compare; digits = 1))
    line = after()
    isempty(line) || println("  ", line)
    # The copy is no more needed: the list of the pointers takes its memory.
    words_that_differ = result.words
    copy = UInt8[]
    GC.gc()
    # The pointers of the image as they are now, for the names of the report.
    seconds = @elapsed image_pointers!(PACKED)
    println("  the image holds ", length(PACKED), " pointers into itself (", round(seconds; digits = 1), " s to list them)")
    # The thing of each word that differs: an object with the part, or a block of raw data with its owner.
    things = Dict{UInt, Tuple{Symbol, Any, Vector{String}}}()
    lost = 0
    for address in words_that_differ
        found = thing_at(address)
        found === nothing && (lost += 1; continue)
        kind, thing_start, x = found
        entry = get!(() -> (kind, x, String[]), things, kind === :after ? address | UInt(1) : thing_start)
        push!(entry[3], kind === :object ? part_name(x, Int(address) - Int(thing_start)) : string("+", Int(address) - Int(thing_start)))
    end
    count(kind) = sum((length(parts) for (_, (k, _, parts)) in things if k === kind); init = 0)
    println("  words that differ: ", length(words_that_differ), "; in an object: ", count(:object), "; in raw data: ", count(:raw),
            "; after an object: ", count(:after), "; with no pointer below: ", lost)
    lines = Dict{String, Int}()
    for (thing_start, (kind, x, parts)) in things
        line = if kind === :object
            chain = is_named(x) ? String[] : owners(thing_start)
            string(describe(x), ": ", join(sort!(unique(parts)), ", "), isempty(chain) ? "" : string("  <- ", join(chain, " <- ")))
        elseif kind === :raw
            chain = owners(thing_start)
            string("raw data", isempty(chain) ? " with no owner found" : string("  <- ", join(chain, " <- ")))
        else
            string("after ", describe(x), " ", join(parts, ", "))
        end
        lines[line] = get(lines, line, 0) + length(parts)
    end
    shown = 0
    for (line, words) in sort!(collect(lines); by = first)
        shown += 1
        shown > 400 && (println("    ..."); break)
        println("    ", words, " w  ", line)
    end
end

# A script that includes this file calls `main` or its parts itself.
abspath(PROGRAM_FILE) == (@__FILE__) && main(ARGS[1], ARGS[2:end])
