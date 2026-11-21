# The gate of the cascade by a link of references (step D, the first
# prototype): LinkB depends on LinkA. After an edit of LinkA, the old file of
# LinkB is linked against the new file of LinkA with no run of LinkB; it must
# load and run, and give the same bytes as a stock write of LinkB on the new
# LinkA, once both have the same build id from content.
#
#   julia --project=<CompilerServer.jl> test/gates/link_cascade.jl <work dir>
using CompilerServer, Serialization
const CS = CompilerServer

const EDITS = [
    "no change" => ("module LinkA" => "module LinkA"),
    "a new function at the end of LinkA" => ("# LinkB does not call it.\n" => "added(x) = 2x\n\n# LinkB does not call it.\n"),
    "another body of a function that LinkB does not call" => ("helper(x) = x + 1" => "helper(x) = x + 2"),
]

cachefiles(pkg) = sort(readdir(joinpath(DEPOT_PATH[1], "compiled", "v$(VERSION.major).$(VERSION.minor)", pkg); join = true))

# Whether the writer stores an object id before `x` (`sd.c:1659-1665`).
has_object_id(@nospecialize(x)) = ismutable(x) && !(x isa Union{DataType, Core.TypeName, String, Core.SimpleVector, Module})

# The object ids of the objects of LinkA that the file of LinkB names, by their offset.
function object_ids(offsets)
    A = Base.root_module(Base.identify_package("LinkA"))
    ids = Dict{UInt64, UInt}()
    for off in offsets
        obj = ccall(:jl_image_object_at, Any, (Any, Csize_t), A, off)
        has_object_id(obj) && (ids[off] = objectid(obj))
    end
    return ids
end

# The object ids of all objects of LinkA with an object id, by the print of their
# key; an object that the loader replaced has `0xba` bytes in its header.
function all_object_ids()
    A = Base.root_module(Base.identify_package("LinkA"))
    f = CS.read_package_file(only(filter(endswith(".ji"), cachefiles("LinkA"))))
    globals = CS.apart_globals()
    small = cglobal(:jl_small_typeof, Ptr{Cvoid})
    ids = Dict{String, UInt}()
    keyless = Pair{String, UInt}[]
    for pos in f.gctags
        addr = ccall(:jl_image_object_at, Ptr{UInt64}, (Any, Csize_t), A, (pos + 8) ÷ 8)
        t = unsafe_load(addr - 8) & ~UInt64(15)
        t == 0xbababababababab0 && continue
        t < 0x400 && (t = UInt64(unsafe_load(small, t ÷ 8 + 1)))
        obj = unsafe_pointer_to_objref(Ptr{Cvoid}(addr))
        has_object_id(obj) || continue
        key = CS.apart_key(obj, globals)
        key === nothing ? push!(keyless, string(typeof(obj)) => objectid(obj)) : (ids[repr(key)] = objectid(obj))
    end
    return ids, keyless
end

function child(mode, args)
    if mode == "objectids"
        @eval using LinkA
        open(io -> serialize(io, Base.invokelatest(all_object_ids)), args[1], "w")
        print("")
    elseif mode == "write"
        Base.compilecache(Base.identify_package(args[1]))
    elseif mode == "keys"
        @eval using LinkB
        keys = Base.invokelatest(CS.link_keys, only(filter(endswith(".ji"), cachefiles("LinkB"))), Base.identify_package("LinkA"))
        keyless = count(isnothing, values(keys))
        open(io -> serialize(io, (keys, Base.invokelatest(object_ids, collect(Base.keys(keys))))), args[1], "w")
        print(length(keys), " objects of LinkA, ", keyless, " with no key")
    elseif mode == "offsets"
        @eval using LinkA
        keys, old_ids = open(deserialize, args[1])
        offsets, id = Base.invokelatest(CS.link_offsets, keys, Base.identify_package("LinkA"),
                                        only(filter(endswith(".ji"), cachefiles("LinkA"))))
        open(io -> serialize(io, (offsets, id)), args[2], "w")
        moved = count(((old, new),) -> new !== nothing && new != old, offsets)
        new_ids = Base.invokelatest(object_ids, [offsets[old] for old in Base.keys(old_ids) if offsets[old] !== nothing])
        kept = count(old -> offsets[old] !== nothing && get(new_ids, offsets[old], nothing) == old_ids[old], Base.keys(old_ids))
        print(count(isnothing, values(offsets)), " with no new offset, ", moved, " moved; ",
              kept, " of ", length(old_ids), " objects with an object id keep it")
    elseif mode == "link"
        offsets, id = open(deserialize, args[1])
        ji = only(filter(endswith(".ji"), cachefiles("LinkB")))
        so = only(filter(endswith(".so"), cachefiles("LinkB")))
        print(CS.link_package_file!(ji, so, Base.identify_package("LinkA"), offsets, id), " references changed")
    elseif mode == "run"
        @eval using LinkB
        mod = Base.invokelatest(getglobal, Main, :LinkB)
        print(Base.invokelatest(Base.invokelatest(getproperty, mod, :main)), "|",
              Base.pkgorigins[Base.identify_package("LinkB")].cachepath)
    elseif mode == "buildid"
        ji = only(filter(endswith(".ji"), cachefiles("LinkB")))
        so = only(filter(endswith(".so"), cachefiles("LinkB")))
        CS.link_build_id!(ji, so, 0x0123456789abcdef)
        print(ji, "|", so)
    end
end

if ARGS[1] in ("write", "keys", "offsets", "link", "run", "buildid", "objectids")
    child(ARGS[1], ARGS[2:end])
    exit(0)
end

work = abspath(ARGS[1])
println("object ids: ", Base.JLOptions().deterministic_object_ids == 1 ? "deterministic" : "from addresses")
rm(work; recursive = true, force = true)
packages = mkpath(joinpath(work, "packages"))
for pkg in ("LinkA", "LinkB")
    cp(joinpath(@__DIR__, "..", "packages", pkg), joinpath(packages, pkg))
end
file = joinpath(packages, "LinkA", "src", "LinkA.jl")
source = read(file, String)
separator = Sys.iswindows() ? ';' : ':'
function run_child(depot, args...)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join([packages, dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
    env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
    return readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no $(@__FILE__) $(collect(args))`, env))
end
compiled(depot, pkg) = joinpath(depot, "compiled", "v$(VERSION.major).$(VERSION.minor)", pkg)
differing(a, b) = filesize(a) == filesize(b) ? count(i -> i[1] != i[2], zip(read(a), read(b))) : -1

# The words in which two package files of the same size differ, by their place:
# the checksum of the header, the object id that the writer puts before each
# mutable object (`jl_object_id`), the record of the slots, the record of the
# functions, the checksums at the end, and any other word.
function differing_words(a, b)
    fa, fb = CS.read_package_file(a), CS.read_package_file(b)
    length(fa.bytes) == length(fb.bytes) || return "files of other sizes"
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
    return isempty(classes) ? "none" : join(("$v $k" for (k, v) in sort!(collect(classes); by = last, rev = true)), ", ")
end

# The bytes that still differ when a copy of the linked files takes each word of
# the stock write at the place of an object id and gets new checksums: zero
# proves that the object ids are the only other choice of the two writes.
function with_object_ids(a_ji, a_so, b_ji, b_so)
    dir = mktempdir()
    ji, so = joinpath(dir, "linked.ji"), joinpath(dir, "linked.so")
    cp(a_ji, ji)
    cp(a_so, so)
    f, g = CS.read_package_file(ji), CS.read_package_file(b_ji)
    for pos in f.gctags
        at = f.datastart + pos - 8
        copyto!(f.bytes, at + 1, g.bytes, at + 1, 8)
    end
    CS.link_finish!(ji, so, f.bytes, f)
    result = string(".ji ", differing(ji, b_ji), ", .so ", differing(so, b_so))
    rm(dir; recursive = true)
    return result
end

for (name, (from, to)) in EDITS
    println("EDIT ", name)
    write(file, source)
    old = mkpath(joinpath(work, "old-depot"))
    rm(old; recursive = true, force = true)
    run_child(old, "write", "LinkA")
    run_child(old, "write", "LinkB")
    expected_old = split(run_child(old, "run"), "|")[1]
    keys = joinpath(work, "keys")
    println("  keys: ", run_child(old, "keys", keys))
    run_child(old, "objectids", joinpath(work, "old-ids"))
    write(file, replace(source, from => to))
    try
        linked = joinpath(work, "linked-depot")
        rm(linked; recursive = true, force = true)
        run_child(linked, "write", "LinkA")
        offsets = joinpath(work, "offsets")
        println("  offsets: ", run_child(linked, "offsets", keys, offsets))
        run_child(linked, "objectids", joinpath(work, "new-ids"))
        (old_ids, old_keyless), (new_ids, new_keyless) = open.(deserialize, joinpath.(work, ("old-ids", "new-ids")))
        both = intersect(Base.keys(old_ids), Base.keys(new_ids))
        println("  all objects of LinkA with an object id: ", count(k -> old_ids[k] == new_ids[k], both), " of ", length(both),
                " with the same key keep their id; ", length(old_ids) - length(both), " keys only before, ",
                length(new_ids) - length(both), " only after")
        kept_keyless = intersect(Set(last.(old_keyless)), Set(last.(new_keyless)))
        println("  objects of LinkA with an object id and no key: ", length(kept_keyless), " of ", length(old_keyless),
                " ids before are also after; ", length(new_keyless), " after; kinds ", unique(first.(new_keyless)))
        cp(compiled(old, "LinkB"), compiled(linked, "LinkB"))
        t = @elapsed result = run_child(linked, "link", offsets)
        println("  link: ", result, " in ", round(t; digits = 2), " s")
        output, cachepath = split(run_child(linked, "run"), "|")
        println("  run: ", output == expected_old ? "the same output" : "OTHER OUTPUT: $output",
                startswith(cachepath, compiled(linked, "LinkB")) ? ", from the linked file" : ", NOT FROM THE LINKED FILE: $cachepath")
        # The stock write of LinkB on the new LinkA, and the comparison.
        stock = joinpath(work, "stock-depot")
        rm(stock; recursive = true, force = true)
        mkpath(dirname(compiled(stock, "LinkA")))
        cp(compiled(linked, "LinkA"), compiled(stock, "LinkA"))
        t = @elapsed run_child(stock, "write", "LinkB")
        println("  stock write of LinkB: ", round(t; digits = 2), " s; output ",
                split(run_child(stock, "run"), "|")[1] == expected_old ? "the same" : "OTHER")
        a_ji, a_so = split(run_child(linked, "buildid"), "|")
        b_ji, b_so = split(run_child(stock, "buildid"), "|")
        println("  bytes that differ from the stock write: .ji ", differing(a_ji, b_ji), " of ", filesize(a_ji),
                ", .so ", differing(a_so, b_so), " of ", filesize(a_so))
        println("  words of the .ji that differ: ", differing_words(a_ji, b_ji))
        println("  bytes that differ with the object ids of the stock write: ", with_object_ids(a_ji, a_so, b_ji, b_so))
        # A second whole build of LinkB on the new LinkA.
        again = joinpath(work, "again-depot")
        rm(again; recursive = true, force = true)
        mkpath(dirname(compiled(again, "LinkA")))
        cp(compiled(linked, "LinkA"), compiled(again, "LinkA"))
        run_child(again, "write", "LinkB")
        c_ji, c_so = split(run_child(again, "buildid"), "|")
        println("  bytes that differ between two whole builds of LinkB: .ji ", differing(b_ji, c_ji),
                ", .so ", differing(b_so, c_so), "; words of the .ji: ", differing_words(b_ji, c_ji))
    finally
        write(file, source)
    end
end
