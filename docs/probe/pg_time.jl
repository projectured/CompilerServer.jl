# pg_time.jl: the times of the steps of the page check for 1 GiB of memory (the size of the image of projectured).
# The memory is a plain array with words of the form of pointers into itself, and a copy of it.
const PAGE = 4096
const N = 1 << 30
function fill_words!(a::Vector{UInt}, base::UInt)
    x = UInt(88172645463325252)
    for i in eachindex(a)
        x ⊻= x << 13; x ⊻= x >> 7; x ⊻= x << 17
        a[i] = isodd(i) ? base + (x % UInt(N)) & ~UInt(7) : x
    end
end
function compare_pages(a::Ptr{UInt8}, b::Ptr{UInt8}, pages::Int, bits::Vector{UInt64}, only_dirty::Bool)
    differ = 0
    for page in 0:(pages - 1)
        only_dirty && bits[page + 1] & (UInt64(1) << 55) == 0 && continue
        differ += ccall(:memcmp, Cint, (Ptr{UInt8}, Ptr{UInt8}, Csize_t), a + page * PAGE, b + page * PAGE, PAGE) != 0
    end
    return differ
end
function checksum_pages(a::Ptr{UInt8}, pages::Int)
    total = UInt32(0)
    for page in 0:(pages - 1)
        total ⊻= ccall(:jl_crc32c, UInt32, (UInt32, Ptr{UInt8}, Csize_t), UInt32(0), a + page * PAGE, PAGE)
    end
    return total
end
# One pass over the words: the count of the words that hold one of the sorted addresses `targets`.
function find_holders(a::Vector{UInt}, targets::Vector{UInt})
    low, high = first(targets), last(targets)
    found = 0
    @inbounds for word in a
        low <= word <= high || continue
        found += !isempty(searchsorted(targets, word))
    end
    return found
end
# The same with a table of one bit for each 16 bytes of the memory: a word is looked up only when its bit is set.
function find_holders_table(a::Vector{UInt}, targets::Vector{UInt}, base::UInt)
    table = falses(N >> 4)
    for target in targets
        table[((target - base) >> 4) + 1] = true
    end
    found = 0
    @inbounds for word in a
        offset = word - base
        offset < UInt(N) || continue
        table[(offset >> 4) + 1] || continue
        found += !isempty(searchsorted(targets, word))
    end
    return found
end
function main()
    a = Vector{UInt}(undef, N ÷ 8)
    base = UInt(pointer(a))
    fill_words!(a, base)
    b = copy(a)
    pages = N ÷ PAGE
    bits = Vector{UInt64}(undef, pages)
    targets = sort!(UInt[a[2i - 1] for i in 1:500])
    for pass in 1:2
        t0 = time_ns()
        open(io -> write(io, "4"), "/proc/self/clear_refs", "w")
        t1 = time_ns()
        for i in 1:100
            a[(i * 2617) * 512 + 7] += 1
        end
        t2 = time_ns()
        open("/proc/self/pagemap", "r") do io
            seek(io, (base ÷ PAGE) * 8)
            read!(io, bits)
        end
        t3 = time_ns()
        dirty = count(x -> x & (UInt64(1) << 55) != 0, bits)
        all_differ = compare_pages(Ptr{UInt8}(pointer(a)), Ptr{UInt8}(pointer(b)), pages, bits, false)
        t4 = time_ns()
        dirty_differ = compare_pages(Ptr{UInt8}(pointer(a)), Ptr{UInt8}(pointer(b)), pages, bits, true)
        t5 = time_ns()
        checksum_pages(Ptr{UInt8}(pointer(a)), pages)
        t6 = time_ns()
        holders = find_holders(a, targets)
        t7 = time_ns()
        copyto!(b, a)
        t8 = time_ns()
        holders_table = find_holders_table(a, targets, base)
        t9 = time_ns()
        ms(x, y) = round((y - x) / 1e6; digits = 1)
        pass == 2 && println(VERSION, ", 1 GiB, ", pages, " pages, 100 pages written; the process has ",
                              round(Sys.maxrss() / 2^30; digits = 1), " GiB resident\n",
                              "  clear of the soft-dirty bits: ", ms(t0, t1), " ms\n",
                              "  the 100 writes after the clear: ", ms(t1, t2), " ms\n",
                              "  read of the bits: ", ms(t2, t3), " ms (", dirty, " pages have the bit)\n",
                              "  compare of each page with a copy: ", ms(t3, t4), " ms (", all_differ, " differ)\n",
                              "  compare of the pages with the bit only: ", ms(t4, t5), " ms (", dirty_differ, " differ)\n",
                              "  a checksum of each page (crc32c): ", ms(t5, t6), " ms\n",
                              "  one pass that finds the words that hold one of 500 addresses: ", ms(t6, t7), " ms (", holders, " found)\n",
                              "  a copy of the memory: ", ms(t7, t8), " ms\n",
                              "  the same pass with a bit table: ", ms(t8, t9), " ms (", holders_table, " found)")
    end
end
main()
