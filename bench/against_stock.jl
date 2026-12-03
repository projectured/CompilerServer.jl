# The package files of parts against those of stock for the same sources (Step
# S2 of the plan test-project-builds.md): the newest files of each package in the
# depot of the first worktree of a run of `run.jl`, where the last step takes
# back the last edit, so both versions built the base sources.
#
#   julia bench/against_stock.jl <work dir of run.jl>
#
# The report gives:
# - the bytes of the `.ji` files and of each ELF section of the `.so` files;
# - the functions with machine code in the images: the method instances that
#   have code in one version only, and for the others whether the machine code
#   has the same bytes, the same size, or another size. A process of each
#   version loads the packages and gives the address of the code of each code
#   instance in an image (`specptr`); the symbol table of the image gives the
#   size of the function at that address.

using Libdl
include(joinpath(@__DIR__, "description.jl"))

# In a process of one version: a line for each code instance with machine code
# in an image of the packages: the package, the address of the function in the
# image, and the types of the method instance.
if length(ARGS) >= 1 && ARGS[1] == "functions"
    loaded_names = gen_package_names(gen_read_description(ARGS[2]))
    foreach(name -> Base.require(Main, Symbol(name)), loaded_names)
    images = Tuple{String, UInt, UInt, UInt}[]
    maps = readlines("/proc/self/maps")
    for p in loaded_names
        ji = Base.pkgorigins[Base.identify_package(p)].cachepath
        so = chopsuffix(ji, ".ji") * "." * Libdl.dlext
        # glibc: the handle is a `link_map`, whose first field is the load bias.
        bias = unsafe_load(Ptr{UInt}(Libdl.dlopen(so, Libdl.RTLD_NOLOAD)))
        ranges = [parse.(UInt, split(split(l)[1], "-"); base = 16) for l in maps if endswith(l, so)]
        push!(images, (p, bias, minimum(first, ranges), maximum(last, ranges)))
    end
    Base.visit(Core.methodtable) do m
        for mi in Base.specializations(m)
            ci = isdefined(mi, :cache) ? mi.cache : nothing
            while ci !== nothing
                ptr = UInt(ci.specptr)
                for (p, bias, lo, hi) in images
                    lo <= ptr < hi && println("FUNC ", p, " ", ptr - bias, " ", mi.specTypes)
                end
                ci = isdefined(ci, :next) ? ci.next : nothing
            end
        end
    end
    exit(0)
end

work = abspath(ARGS[1])
tree(version) = joinpath(work, version, "worktree-a")
# The packages of the project, in load order.
const PACKAGES = gen_package_names(gen_read_description(tree("stock")))
depot(version) = joinpath(work, version, "depot-a")
compiled(version, p) = joinpath(depot(version), "compiled", "v$(VERSION.major).$(VERSION.minor)", p)

function newest(version, p)
    files = filter(endswith(".ji"), readdir(compiled(version, p); join = true))
    ji = last(sort(files; by = mtime))
    return ji, chopsuffix(ji, ".ji") * "." * Libdl.dlext
end

# The sections of an ELF file: name => (size, address, offset).
function sections(file)
    out = Dict{String, Tuple{Int, UInt, Int}}()
    for l in readlines(`readelf -S -W $file`)
        m = match(r"\]\s+(\S+)\s+\S+\s+([0-9a-f]+)\s+([0-9a-f]+)\s+([0-9a-f]+)", l)
        m === nothing && continue
        out[m[1]] = (parse(Int, m[4]; base = 16), parse(UInt, m[2]; base = 16), parse(Int, m[3]; base = 16))
    end
    return out
end

# The functions of the symbol table of an image: address => (name, size).
function symbols(file)
    out = Dict{UInt, Tuple{String, Int}}()
    for l in readlines(`nm -S --defined-only $file`)
        f = split(l)
        length(f) == 4 && f[3] in ("t", "T") || continue
        out[parse(UInt, f[1]; base = 16)] = (f[4], parse(Int, f[2]; base = 16))
    end
    return out
end

# The machine code of each method instance in the images of a version:
# (package, types) => bytes.
function functions(version)
    env = copy(ENV)
    # The load path of the harness: the name of a package file depends on it.
    env["JULIA_LOAD_PATH"] = join(version == "parts" ? [tree(version), dirname(@__DIR__), "@stdlib"] :
                                  [tree(version), "@stdlib"], ':')
    env["JULIA_DEPOT_PATH"] = join([depot(version), DEPOT_PATH...], ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    lines = readlines(setenv(`$(Base.julia_cmd()) --startup-file=no --compiled-modules=existing $(@__FILE__) functions $(tree(version))`, env))
    code = Dict{Tuple{String, String}, Vector{UInt8}}()
    for p in PACKAGES
        so = newest(version, p)[2]
        bytes = read(so)
        syms = symbols(so)
        text = sections(so)[".text"]
        for l in lines
            f = split(l, " "; limit = 4)
            f[1] == "FUNC" && f[2] == p || continue
            address = parse(UInt, f[3])
            haskey(syms, address) || continue
            name, size = syms[address]
            offset = Int(address - text[2]) + text[3]
            code[(p, f[4])] = bytes[offset+1:offset+size]
        end
    end
    return code
end

println(rpad("file", 22), lpad("stock", 12), lpad("parts", 12), lpad("parts-stock", 13))
row(name, a, b) = println(rpad(name, 22), lpad(a, 12), lpad(b, 12), lpad(b - a, 13))
for p in PACKAGES
    row("$p.ji", filesize(newest("stock", p)[1]), filesize(newest("parts", p)[1]))
end
# The sections of the three `.so` files, summed.
stock_sections, parts_sections = Dict{String, Int}(), Dict{String, Int}()
for p in PACKAGES
    for (d, version) in ((stock_sections, "stock"), (parts_sections, "parts"))
        for (name, (size, _, _)) in sections(newest(version, p)[2])
            d[name] = get(d, name, 0) + size
        end
    end
end
for name in sort!(collect(union(keys(stock_sections), keys(parts_sections))))
    a, b = get(stock_sections, name, 0), get(parts_sections, name, 0)
    (a == 0 && b == 0) && continue
    row(".so $name", a, b)
end
row(".so (files)", sum(filesize(newest("stock", p)[2]) for p in PACKAGES), sum(filesize(newest("parts", p)[2]) for p in PACKAGES))

stock, parts = functions("stock"), functions("parts")
both = intersect(keys(stock), keys(parts))
same = count(k -> stock[k] == parts[k], both)
same_size = count(k -> stock[k] != parts[k] && length(stock[k]) == length(parts[k]), both)
larger = [k for k in both if length(parts[k]) > length(stock[k])]
smaller = [k for k in both if length(parts[k]) < length(stock[k])]
println()
println("functions with machine code: stock ", length(stock), ", parts ", length(parts), ", both ", length(both))
println("  only in stock: ", length(setdiff(keys(stock), keys(parts))), ", only in parts: ", length(setdiff(keys(parts), keys(stock))))
println("  in both: the same bytes ", same, ", the same size ", same_size, ", larger with parts ", length(larger),
        " (", sum((length(parts[k]) - length(stock[k]) for k in larger); init = 0), " bytes), smaller with parts ",
        length(smaller), " (", sum((length(stock[k]) - length(parts[k]) for k in smaller); init = 0), " bytes)")
println("  the bytes of the machine code: stock ", sum(length, values(stock); init = 0), ", parts ", sum(length, values(parts); init = 0))
for (title, ks) in (("only in stock", setdiff(keys(stock), keys(parts))), ("only in parts", setdiff(keys(parts), keys(stock))))
    isempty(ks) && continue
    println("  ", title, ", the first 5:")
    foreach(k -> println("    ", k[1], " ", k[2]), first(sort!(collect(ks)), 5))
end
