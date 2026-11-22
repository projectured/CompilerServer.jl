# Compare two system images with the logs of their objects
# (`--trace-image-objects=<file>` of the Julia branch): why two writes of an image
# differ.
#
#   julia bench/image_log.jl objects <log 1> <log 2> [rows]
#       The objects that only one image saves, by type. An object matches by its
#       type and its name; a vector or a memory has no name. Then, for each type
#       with a name, one such object with the chain of its referrers.
#
#   julia bench/image_log.jl bytes <image 1> <image 2> <log 1>
#       The bytes that differ between two images of the same size, each range with
#       the object that holds it and the chain of its referrers.
#
# A line of a log has five fields between tabs: the index of the object; `h` for
# the heap or `c` for the constant data, and its offset there; its type; the
# index of its referrer (`-` for a root of the write); its name.

struct LogRow
    heap::Bool
    offset::Int
    type::String
    referrer::Int       # -1 for a root of the write
    name::String
end

function read_log(file)
    rows = LogRow[]
    for line in eachline(file)
        f = split(line, '\t')
        length(f) >= 4 || continue
        place = split(f[2], ' ')
        name = length(f) >= 5 ? String(f[5]) : ""
        type = String(f[3])
        # The length of a vector or of a memory is no name.
        (startswith(type, "Memory{") || startswith(type, "Array{") || type == "Core.SimpleVector") && (name = "")
        push!(rows, LogRow(place[1] == "h", parse(Int, place[2]), type, f[4] == "-" ? -1 : parse(Int, f[4]), name))
    end
    return rows
end

# The chain of the referrers of the object `i` (indexes from 0), as text.
function chain(rows, i; depth = 5)
    parts = String[]
    while depth > 0
        r = rows[i + 1]
        push!(parts, strip(string(first(r.type, 30), " ", first(r.name, 70))))
        r.referrer < 0 && (push!(parts, "(a root of the write)"); break)
        i = r.referrer
        depth -= 1
    end
    return join(parts, " <- ")
end

function counts(rows)
    c = Dict{Tuple{String, String}, Int}()
    for r in rows
        k = (r.type, r.name)
        c[k] = get(c, k, 0) + 1
    end
    return c
end

function compare_objects(file1, file2, shown)
    a, b = read_log(file1), read_log(file2)
    ca, cb = counts(a), counts(b)
    only(c, other) = Dict(k => v - get(other, k, 0) for (k, v) in c if v > get(other, k, 0))
    oa, ob = only(ca, cb), only(cb, ca)
    by_type(o) = (d = Dict{String, Int}(); for ((t, _), v) in o; d[t] = get(d, t, 0) + v; end; d)
    ta, tb = by_type(oa), by_type(ob)
    println("objects: ", length(a), " and ", length(b), "; only in the first: ", sum(values(oa); init = 0),
            "; only in the second: ", sum(values(ob); init = 0))
    types = sort!(collect(union(keys(ta), keys(tb))); by = t -> -(get(ta, t, 0) + get(tb, t, 0)))
    println(rpad("type", 46), lpad("only first", 11), lpad("only second", 12))
    for t in first(types, shown)
        println(rpad(first(t, 45), 46), lpad(get(ta, t, 0), 11), lpad(get(tb, t, 0), 12))
    end
    # One object of each type with a name, with its chain.
    for (label, rows, o) in (("first", a, oa), ("second", b, ob))
        seen = Set{String}()
        left = copy(o)
        for (i, r) in enumerate(rows)
            k = (r.type, r.name)
            get(left, k, 0) > 0 || continue
            left[k] -= 1
            (isempty(r.name) || r.type in seen || length(seen) >= shown) && continue
            push!(seen, r.type)
            println("only in the ", label, ": ", chain(rows, i - 1))
        end
    end
end

# The offset in the file `image` of the heap of the image (`jl_system_image_data`),
# and its size.
function heap_place(image)
    address = size = 0
    for line in eachline(`nm -S $image`)
        f = split(line)
        length(f) == 4 && f[4] == "jl_system_image_data" || continue
        address, size = parse(Int, f[1]; base = 16), parse(Int, f[2]; base = 16)
    end
    for line in eachline(`readelf -S -W $image`)
        m = match(r"\]\s+\S+\s+\S+\s+([0-9a-f]+)\s+([0-9a-f]+)\s+([0-9a-f]+)", line)
        m === nothing && continue
        start, offset, len = parse.(Int, (m[1], m[2], m[3]); base = 16)
        start <= address < start + len && return address - start + offset, size
    end
    error("no heap in $image")
end

function compare_bytes(image1, image2, logfile)
    x, y = read(image1), read(image2)
    length(x) == length(y) || return println("the sizes differ: ", length(x), " and ", length(y), " bytes")
    rows = read_log(logfile)
    heap = sort!([(r.offset, i - 1) for (i, r) in enumerate(rows) if r.heap])
    offsets = first.(heap)
    start, size = heap_place(image1)
    # The objects start after the header of the heap.
    objects = start + 128
    ranges = Tuple{Int, Int}[]
    for i in eachindex(x)
        x[i] == y[i] && continue
        if !isempty(ranges) && i - 1 <= ranges[end][2] + 16
            ranges[end] = (ranges[end][1], i - 1)
        else
            push!(ranges, (i - 1, i - 1))
        end
    end
    println(count(i -> x[i] != y[i], eachindex(x)), " bytes differ, in ", length(ranges), " ranges")
    for (lo, hi) in ranges
        at = lo - objects
        where = if start <= lo < start + size && 0 <= at <= offsets[end] + 4096
            # The header of an object (its id and its type) is before its offset.
            k = searchsortedlast(offsets, at + 16)
            k == 0 ? "before the objects" : string("at ", at - offsets[k], " of ", chain(rows, heap[k][2]; depth = 4))
        elseif start <= lo < start + size
            "in the heap, after the objects (constant data, symbols, tables)"
        else
            "outside the heap"
        end
        text = String([32 <= c < 127 ? c : UInt8('.') for c in x[max(1, lo - 27):min(end, hi + 9)]])
        println("  ", lo, "..", hi, " (", hi - lo + 1, "): ", first(where, 230), "  |", text, "|")
    end
end

if abspath(PROGRAM_FILE) == @__FILE__
    if length(ARGS) >= 3 && ARGS[1] == "objects"
        compare_objects(ARGS[2], ARGS[3], length(ARGS) >= 4 ? parse(Int, ARGS[4]) : 16)
    elseif length(ARGS) == 4 && ARGS[1] == "bytes"
        compare_bytes(ARGS[2], ARGS[3], ARGS[4])
    else
        error("usage: image_log.jl objects <log 1> <log 2> [rows] | bytes <image 1> <image 2> <log 1>")
    end
end
