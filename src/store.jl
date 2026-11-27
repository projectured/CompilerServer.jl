# A store of parts on the file system, which many builds share: the builds of
# each worktree, of each package and of each system image. A writer writes the
# files of a part as soon as it has the part, and keeps only what the table of a
# writer of an image needs; a reader reads the records that it needs, and the
# writer of an image reads each object only when it writes the image. So the peak
# of memory does not grow with the count of the parts.
#
#   <store>/pool/<name>/<version>.o        the object of a part
#   <store>/pool/<name>/<version>.record   its record: its name, the keys of its
#                                          slots, its entries (each with the
#                                          globals that its code reads, by value),
#                                          its calls with their callees, and the
#                                          definitions of the types that it names
#   <store>/products/<product>             the manifest of one product: its
#                                          settings, its root, the parts that its
#                                          last build took, and the counts of that
#                                          build
#   <store>/preludes/<hash>.jl             the prelude of the build of a system
#                                          image of one product, named by its
#                                          text (`apart_image_prelude`)
#
# The name of a part comes from the inputs that a build knows before it compiles:
# the settings, the method with its file inside its package, the hash of the
# source, the types and the return type (`apart_part_name`). So each worktree of
# the same code names a part the same. The code of a function also depends on
# what it inlines and on the definitions that it reads, which its record holds:
# one name can have more than one version, and the version is a hash of the
# record. A writer looks up each name in the pool and takes the first version
# whose record holds.
#
# Each file has the format of `codec.jl`, which only this package writes and
# reads. A file is written whole by a rename, and a version never changes: two builds
# that write one version write the same record. Nothing removes a part that a
# manifest names; the cleanup (`apart_clean_store`) removes a part that no
# manifest names and that no build took for a grace time.

const APART_STORE_FORMAT = 5

apart_pool(store::String) = joinpath(store, "pool")
apart_object_file(store::String, name::String, version::String) = joinpath(store, "pool", name, version * ".o")
apart_record_file(store::String, name::String, version::String) = joinpath(store, "pool", name, version * ".record")
apart_manifest_file(store::String, product::String) = joinpath(store, "products", product)

# The versions of the part `name` in the pool of `store`: the newest first.
function apart_versions(store::String, name::String)
    folder = joinpath(store, "pool", name)
    ispath(folder) || return String[]
    files = String[f for f in readdir(folder) if endswith(f, ".record")]
    length(files) > 1 && sort!(files; by = f -> mtime(joinpath(folder, f)), rev = true)
    return String[chopsuffix(f, ".record") for f in files]
end

# The record of a version of a part, or `nothing` when it can not be read (a
# cleanup removed it, or another format wrote it).
function apart_read_record(store::String, name::String, version::String)
    record = try
        apart_decode(read(apart_record_file(store, name, version)))
    catch
        return nothing
    end
    record isa NamedTuple && get(record, :format, nothing) == APART_STORE_FORMAT || return nothing
    return record
end

# The manifest of the product `product`, or `nothing` when there is none of this
# format.
function apart_read_manifest(store::String, product::String)
    manifest = try
        apart_decode(read(apart_manifest_file(store, product)))
    catch
        return nothing
    end
    manifest isa NamedTuple && get(manifest, :format, nothing) == APART_STORE_FORMAT || return nothing
    return manifest
end

# The products of the store, by their manifests.
function apart_products(store::String)
    folder = joinpath(store, "products")
    return isdir(folder) ? String[f for f in readdir(folder) if !occursin(".writing", f)] : String[]
end

# The counts of the last build of `product`; with no product, of the manifest
# that was written last.
function apart_read_last(store::String, product::Union{String, Nothing} = nothing)
    if product === nothing
        products = apart_products(store)
        isempty(products) && error("the store $store has no product")
        product = products[argmax([mtime(apart_manifest_file(store, p)) for p in products])]
    end
    manifest = apart_read_manifest(store, product)
    manifest === nothing && error("the store $store has no manifest of $product")
    return manifest.counts
end

# Write a file whole: to a file of this process beside it first, then by a
# rename, so that a reader never sees half of one and another writer of the same
# file never mixes its bytes in.
function apart_write_file(file::String, bytes)
    mkpath(dirname(file))
    temporary = string(file, ".", getpid(), ".", time_ns(), ".writing")
    write(temporary, bytes)
    Base.Filesystem.rename(temporary, file)
    return file
end

# The bytes of a record or of a manifest in a file of the store.
apart_serialized(@nospecialize(x)) = apart_encode(x)

# The version of a record: a hash of its bytes. The hash of a string reads each
# byte, which the hash of a large array does not.
apart_version(bytes::Vector{UInt8}) = string(hash(String(copy(bytes))); base = 16, pad = 16)

# Write the manifest of `product`: its settings, its root (a folder whose removal
# ends the product, or `nothing`), the parts `(name, version)` that its build
# took, the counts of that build, and the identity of the image that the writer
# of the manifest writes (`image`, empty for a writer with no identity). A
# process that starts from the image with that identity takes the parts of the
# manifest for the code of its image (`image_resume!`).
function apart_write_manifest(store::String, product::String; settings, root, parts, counts, image::String = "")
    manifest = (format = APART_STORE_FORMAT, product = product, settings = settings, root = root,
                written = time(), parts = collect(Tuple{String, String}, parts), counts = counts, image = image)
    apart_write_file(apart_manifest_file(store, product), apart_serialized(manifest))
    return manifest
end

# Check the record of the part `part` (its name, keys, entries, calls, callees,
# types, and the identity of the code of its function) by a round trip, and write
# the files of its object and of its record into the pool, unless the pool has
# that version. Answer the count of the changes of the check and the version.
function apart_store_part!(store::String, part)
    record = (format = APART_STORE_FORMAT, name = part.name, keys = part.keys, entries = part.entries,
              calls = part.calls, callees = part.callees, types = part.types, identity = part.identity)
    changed, bytes = apart_check_record!(record)
    version = apart_version(bytes)
    if !isfile(apart_record_file(store, part.name, version))
        # The object first: a reader finds a version by its record.
        apart_write_file(apart_object_file(store, part.name, version), part.object)
        apart_write_file(apart_record_file(store, part.name, version), bytes)
    end
    return changed, version
end

# Mark that a build took a version: the cleanup keeps a version that a build took
# in the grace time, even when no manifest names it yet.
apart_touch(store::String, name::String, version::String) =
    try touch(apart_record_file(store, name, version)) catch end

# What the table of a writer of an image needs of a part: its name, its version,
# the path of its object, its calls with their callees, and the names and the
# calling convention of each of its functions; with the counts of its slots and of
# its bytes.
function apart_part_summary(store::String, @nospecialize(part), version::String; bytes::Int = length(part.object))
    return (name = part.name, version = version, path = apart_object_file(store, part.name, version),
            calls = part.calls, callees = part.callees,
            entries = Any[(api = e.api, invoke = e.invoke, specptr = e.specptr) for e in part.entries],
            slots = length(part.keys), keyless = count(isnothing, part.keys), bytes = bytes)
end

# The prints of the globals of this process, by the module path and the name.
const ApartGlobalPrints = Dict{Tuple{Tuple, Symbol}, Union{String, Nothing}}

# Whether the global `(path, name, print)`, which code read, still has its print.
# A global of Core or Base holds: the system image of the settings fixes it.
# `memo` keeps the print of each global in this process, which many records
# read, each with the print of its own compile.
function apart_global_holds(memo::ApartGlobalPrints, @nospecialize(read::Tuple))
    path, name, print = read
    (path[1] === :Base || path[1] === :Core) && return true
    current = get!(memo, (path, name)) do
        mod = apart_module(path)
        mod isa Module ? apart_binding_print(mod, name) : nothing
    end
    return current == print
end

"""
    apart_clean_store(store; grace = 7 * 24 * 3600) -> NamedTuple

Remove from `store` what no build needs: each manifest whose root folder no
longer exists, and each version of a part that no manifest names and that no
build took for `grace` seconds. A build that runs at the same time keeps what it
took and what it wrote: both are newer than the grace time. Answer the counts of
the manifests and the versions removed, of the versions kept, and of the bytes
removed.
"""
function apart_clean_store(store::String; grace::Real = 7 * 24 * 3600, now::Real = time())
    removed_products = 0
    live = Set{Tuple{String, String}}()
    for product in apart_products(store)
        file = apart_manifest_file(store, product)
        manifest = apart_read_manifest(store, product)
        if manifest === nothing
            # A manifest of another format.
            mtime(file) < now - grace || continue
        elseif manifest.root === nothing || ispath(manifest.root)
            union!(live, manifest.parts)
            continue
        end
        rm(file; force = true)
        removed_products += 1
    end
    removed = kept = 0
    bytes = 0
    pool = apart_pool(store)
    isdir(pool) || return (products = removed_products, removed = 0, kept = 0, bytes = 0)
    old(path) = mtime(path) < now - grace
    for name in readdir(pool)
        folder = joinpath(pool, name)
        isdir(folder) || continue
        for f in readdir(folder)
            path = joinpath(folder, f)
            if occursin(".writing", f)
                # A file of a writer that stopped.
                old(path) && (bytes += filesize(path); rm(path; force = true))
                continue
            end
            endswith(f, ".record") || continue
            version = chopsuffix(f, ".record")
            if (name, version) in live || !old(path)
                kept += 1
                continue
            end
            # The record first: a reader finds a version by its record.
            object = joinpath(folder, version * ".o")
            bytes += filesize(path) + filesize(object)
            rm(path; force = true)
            rm(object; force = true)
            removed += 1
        end
        # An object with no record: a writer that stopped between the two files.
        for f in readdir(folder)
            endswith(f, ".o") || continue
            path = joinpath(folder, f)
            isfile(joinpath(folder, chopsuffix(f, ".o") * ".record")) || !old(path) ||
                (bytes += filesize(path); rm(path; force = true))
        end
        isempty(readdir(folder)) && try rm(folder) catch end
    end
    return (products = removed_products, removed = removed, kept = kept, bytes = bytes)
end
