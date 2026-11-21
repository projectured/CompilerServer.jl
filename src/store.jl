# A store of parts on the file system. A writer writes the files of a part as soon
# as it has the part, and keeps only what the table of a writer of an image needs;
# a reader reads the index and the records that it needs, and the writer of an
# image reads each object only when it writes the image. So the peak of memory
# does not grow with the count of the parts.
#
#   <store>/index                  the format, the settings, the types, the records
#                                  of the code of other images, and the names of
#                                  the parts
#   <store>/parts/<name>.o         the object of a part
#   <store>/parts/<name>.record    its record: its name, the keys of its slots, its
#                                  entries (each with the globals that its code
#                                  reads, by value) and its calls
#   <store>/last                   the counts of the last write of a writer

const APART_STORE_FORMAT = 1

apart_index_file(store::String) = joinpath(store, "index")
apart_object_file(store::String, name::String) = joinpath(store, "parts", name * ".o")
apart_record_file(store::String, name::String) = joinpath(store, "parts", name * ".record")
apart_last_file(store::String) = joinpath(store, "last")

# The index of the store, or `nothing` when there is no store of this format.
function apart_read_index(store::String)
    file = apart_index_file(store)
    isfile(file) || return nothing
    index = open(deserialize, file)
    index isa NamedTuple && get(index, :format, nothing) == APART_STORE_FORMAT || return nothing
    return index
end

apart_read_record(store::String, name::String) = open(deserialize, apart_record_file(store, name))

# The counts of the last write of a writer.
apart_read_last(store::String) = open(deserialize, apart_last_file(store))

# Write a file whole: to a file beside it first, so that a reader never sees half
# of one.
function apart_write_file(file::String, bytes)
    temporary = file * ".writing"
    write(temporary, bytes)
    mv(temporary, file; force = true)
    return file
end

apart_serialized(x) = (io = IOBuffer(); serialize(io, x); take!(io))

# Write the index of `store`, then remove the files of each part that it does not
# name. The index holds `settings`, `types`, `existing` and `names`.
function apart_write_index(store::String, index::NamedTuple)
    mkpath(joinpath(store, "parts"))
    apart_write_file(apart_index_file(store), apart_serialized(merge(index, (format = APART_STORE_FORMAT,))))
    names = Set{String}(index.names)
    for f in readdir(joinpath(store, "parts"))
        first(splitext(f)) in names || rm(joinpath(store, "parts", f); force = true)
    end
    return store
end

# Check the record of the part `part` (its name, keys, entries, calls and object)
# by a round trip, and write the files of its object and of its record. Answer the
# count of the changes of the check.
function apart_store_part!(store::String, part)
    record = (name = part.name, keys = part.keys, entries = part.entries, calls = part.calls)
    changed, bytes = apart_check_record!(record)
    mkpath(joinpath(store, "parts"))
    apart_write_file(apart_object_file(store, part.name), part.object)
    apart_write_file(apart_record_file(store, part.name), bytes)
    return changed
end

# What the table of a writer of an image needs of a part: its name, the path of
# its object, its calls, and the names and the calling convention of each of its
# functions; with the counts of its slots and of its bytes.
function apart_part_summary(store::String, part; bytes::Int = length(part.object))
    return (name = part.name, path = apart_object_file(store, part.name), calls = part.calls,
            entries = Any[(api = e.api, invoke = e.invoke, specptr = e.specptr) for e in part.entries],
            slots = length(part.keys), keyless = count(isnothing, part.keys), bytes = bytes)
end

# Whether the global `(path, name, print)`, which code read, still has its print.
# `memo` keeps the answer by the module path and the name.
function apart_global_holds(memo::Dict{Tuple{Tuple, Symbol}, Bool}, read::Tuple)
    path, name, print = read
    return get!(memo, (path, name)) do
        mod = apart_module(path)
        mod isa Module && apart_binding_print(mod, name) == print
    end
end
