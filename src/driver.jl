# The driver of a store: a whole build, a rebuild through the server, the
# status and the watch. It comes from the driver of the reactive compiler in
# the PackageCompiler fork (`src/reactive.jl` of the branch `reactive`), with
# no part that serves the image of the fork: on stock Julia, each product comes
# from a whole build with stock PackageCompiler.

using TOML
using Libdl
using SHA: sha256

# PackageCompiler, loaded when a function needs it: the writer of a package file
# with parts loads this package, and PackageCompiler loads Pkg, which costs that
# writer a quarter of a second.
package_compiler() = Base.require(Base.PkgId(Base.UUID("9b87118b-4619-50d2-8e1e-99f35a4d4d9d"), "PackageCompiler"))

const REACTIVE_STORE_DIR = "reactive-store"
const REACTIVE_STORE_FILE = "store.toml"
const REACTIVE_TRACE_FILE = "trace.jl"

_reactive_store_dir(app_dir) = joinpath(abspath(app_dir), REACTIVE_STORE_DIR)
_reactive_snapshot_dir(store, id) = joinpath(store, "s$id")
_reactive_sysimage(app_dir) = joinpath(abspath(app_dir), "lib", "julia", "sys." * Libdl.dlext)
_reactive_trace(store) = joinpath(store, REACTIVE_TRACE_FILE)

# The record of the builds of a store: one line for each build, which the
# build appends at its end. The fields of a line have a tab between them: the
# time, the kind, and then fields of the form `name=value`. The kinds:
#   whole     a whole build made the store: cause, seconds, statements,
#             image_bytes
#   rebuild   a rebuild made a snapshot: snapshot, form, seconds, changes,
#             overlay_bytes, code_percent, growth_percent, lost
#   base      the base of an overlay store moved forward: as a rebuild
#   refused   the apply refused the edit: reasons
#   stopped   an input of the store changed: inputs
#   recorded  `refresh_trace` recorded the workload again: statements, kept,
#             dropped, added
# A build with no change and a build that fails have no line. A whole build
# takes the record of the store that it replaces.
const REACTIVE_RECORD_FILE = "builds.txt"
_reactive_record(store) = joinpath(store, REACTIVE_RECORD_FILE)

function _reactive_record!(store, kind::String, fields::Pair{String}...)
    clean(value) = replace(string(value), r"[\t\r\n]+" => " ")
    line = String[Libc.strftime("%Y-%m-%d %H:%M:%S", time()), kind]
    for (name, value) in fields
        push!(line, string(name, "=", clean(value)))
    end
    open(_reactive_record(store), "a") do io
        println(io, join(line, '\t'))
    end
    return nothing
end

# The count of the changes of each id of the change catalog in the apply of a
# snapshot, as `A2:14,C1:3`, from the listing that the harness writes beside
# the read listing. An apply of a harness with no such listing has no counts.
# The apply of a child of an overlay store holds each change since the base.
function _reactive_change_counts(snapshot)
    listing = joinpath(snapshot, "changes.txt")
    isfile(listing) || return ""
    counts = Dict{String, Int}()
    for line in eachline(listing)
        isempty(line) && continue
        id = String(first(split(line, '\t')))
        counts[id] = get(counts, id, 0) + 1
    end
    return join(("$id:$(counts[id])" for id in sort!(collect(keys(counts)))), ",")
end

# The reasons of a refusal on one line.
_reactive_reasons_line(reasons) = join(filter(!isempty, strip.(split(reasons, '\n'))), " | ")

# The inputs of a store outside its tracked sources, each by its name with a
# print: the build of Julia, the project file, the Manifest entry of each
# package, the preferences files, the workload, the statements files, and the
# source files that the walk of the includes does not track (`untracked`, see
# `_reactive_untracked_sources`). A whole build reads them, and a rebuild
# reads none of them, so a rebuild whose input differs would keep the input of
# before in its image.
function _reactive_inputs(package_dir::String, workload::String, statements_files::Vector{String},
                          untracked::Vector{String} = String[])
    inputs = Dict{String, String}()
    print_of(text) = string(hash(text); base = 16)
    inputs["the build of Julia"] = string(VERSION, " ", Base.GIT_VERSION_INFO.commit)
    project = Base.env_project_file(package_dir)
    if project isa String
        inputs["the project file"] = print_of(read(project, String))
        manifest = Base.project_file_manifest_path(project)
        if manifest !== nothing && isfile(manifest)
            for (name, entries) in get(TOML.parsefile(manifest), "deps", Dict{String, Any}())
                entry = sprint(io -> TOML.print(io, Dict{String, Any}(name => entries); sorted = true))
                inputs[string("the Manifest entry of ", name)] = print_of(entry)
            end
        end
        for name in ("LocalPreferences.toml", "JuliaLocalPreferences.toml")
            file = joinpath(dirname(project), name)
            isfile(file) && (inputs[string("the preferences file ", name)] = print_of(read(file, String)))
        end
    end
    isempty(workload) || (inputs["the workload"] = isfile(workload) ? print_of(read(workload, String)) : "no file")
    for file in statements_files
        inputs[string("the statements file ", file)] = isfile(file) ? print_of(read(file, String)) : "no file"
    end
    for file in untracked
        inputs[_reactive_untracked_name(file)] =
            isfile(file) ? _reactive_source_print(filesize(file), open(Base._crc32c, file, "r")) : "no file"
    end
    return inputs
end

_reactive_untracked_name(file) = string("the source file ", file, ", which the build does not track")

# The print of a source file as the cache of its package holds it: the size
# and the checksum of the text that Julia loaded.
_reactive_source_print(size, checksum) = string(size, " ", string(checksum; base = 16))

# The folders of the packages whose sources a person edits: the package of the
# build, and each package that its Manifest names by a path.
function _reactive_path_package_dirs(package_dir::String)
    dirs = String[rstrip(normpath(abspath(package_dir)), '/')]
    project = Base.env_project_file(package_dir)
    manifest = project isa String ? Base.project_file_manifest_path(project) : nothing
    manifest !== nothing && isfile(manifest) || return dirs
    for (_, entries) in get(TOML.parsefile(manifest), "deps", Dict{String, Any}()), entry in entries
        path = get(entry, "path", nothing)
        path isa String && push!(dirs, rstrip(normpath(joinpath(dirname(manifest), path)), '/'))
    end
    return unique!(dirs)
end

# The names of the inputs that differ from those of the whole build of the
# store, in order. A store of before the record has none.
function _reactive_changed_inputs(config)
    recorded = get(config, "inputs", nothing)
    recorded === nothing && return String[]
    now = _reactive_inputs(String(config["package_dir"]), String(get(config, "workload", "")),
                           String[String(file) for file in get(config, "statements_files", String[])],
                           String[String(file) for file in get(config, "untracked", String[])])
    return sort!(String[name for name in union(keys(recorded), keys(now))
                        if get(recorded, name, "") != get(now, name, "")])
end

# The print of the trace of the store, which a snapshot records: a rebuild
# precompiles the trace, so a new recording (`refresh_trace`) is a change.
_reactive_trace_print(store) = (trace = _reactive_trace(store);
                                isfile(trace) ? string(hash(read(trace, String)); base = 16) : "")

# The id of the last snapshot of the store when the sources are those of it:
# the same tracked files with the same roots and texts, each file that a
# top-level expression of them reads with the same content, and the same
# trace; else `nothing`. A snapshot of before the record of the trace answers
# `nothing`.
function _reactive_unchanged_since(store, tracked::Vector{Pair{String, String}}, config)
    data = TOML.parsefile(joinpath(store, REACTIVE_STORE_FILE))
    last = sort(Vector{Any}(data["snapshot"]); by = entry -> entry["id"])[end]
    get(last, "trace", nothing) == _reactive_trace_print(store) || return nothing
    snapshot = _reactive_snapshot_dir(store, last["id"])
    isfile(joinpath(snapshot, "tracked.toml")) || return nothing
    old_files, old_roots, old_copies = _reactive_read_sources(snapshot)
    files = isempty(tracked) ? String[entry["file"] for entry in config["tracked"]] : String[abspath(file) for (file, _) in tracked]
    roots = isempty(tracked) ? String[entry["root"] for entry in config["tracked"]] : String[root for (_, root) in tracked]
    files == old_files && roots == old_roots || return nothing
    for (file, copy) in zip(files, old_copies)
        isfile(file) && isfile(copy) && read(file) == read(copy) || return nothing
    end
    for (path, print) in _reactive_read_reads(joinpath(snapshot, "reads.txt"))
        _reactive_read_print(path) == print || return nothing
    end
    return last["id"]
end

_reactive_statements(file) = String[line for line in eachline(file) if startswith(line, "precompile(")]

# The roots among the statements of a trace: each once, none of `Main`, and
# none of a harness that the trace process loads from its sources. A workload
# script runs in the Main of the trace process, so its own functions and
# closures are traced there; no rebuild child can precompile them, and the
# binary never calls them. A harness from its sources (`_reactive_harness_load`)
# is compiled in the trace process too, in the module `ReactiveHarness`, and
# it is no part of the program.
_reactive_roots(statements) = unique!(filter(line -> !occursin(r"\b(Main|ReactiveHarness)\.", line), statements))

# The count of the lines of a file, 0 for no file.
_reactive_count_lines(path) = isfile(path) ? count(!isempty, eachline(path)) : 0

# The module path of a dotted root: the empty path for the root file.
_reactive_paths(roots) = Vector{Symbol}[isempty(root) ? Symbol[] : Symbol.(split(root, '.')) for root in roots]

# The files that the top-level expressions of the tracked sources read, each
# with the print of its content, from the listing that the harness writes for
# a snapshot (`rc_write_reads`): a line holds the print, the line and the
# source file of the expression, and the path, with a tab between them.
function _reactive_read_reads(listing)
    reads = Tuple{String, String}[]
    isfile(listing) || return reads
    for line in eachline(listing)
        parts = split(line, '\t')
        length(parts) == 4 && push!(reads, (String(parts[4]), String(parts[1])))
    end
    return reads
end

# The print of the content of a read file now, as the harness takes it
# (`rc_read_changed`). The print of a file that changed while its reader was
# evaluated equals none.
_reactive_read_print(path) = isfile(path) ? string(hash(read(path, String)); base = 16) : "absent"

# ── the compiler server ──────────────────────────────────────────────────────

_reactive_server_session(store) = joinpath(store, "server.toml")

# A Unix socket path holds 107 bytes; a store path can be longer. The socket
# sits in the temp directory under a name derived from the store.
_reactive_server_socket(store) = joinpath(tempdir(), "jlrc-" * bytes2hex(sha256(store))[1:16] * ".sock")

function _reactive_sockaddr(path::String)
    length(path) < 108 || error("CompilerServer: the socket path is too long: ", path)
    addr = zeros(UInt8, 110)
    addr[1] = 0x01   # AF_UNIX
    copyto!(addr, 3, codeunits(path), 1, length(path))
    return addr
end

# One request to the server: connect, one line, the reply line, close. An
# empty reply when the socket does not answer and `quiet` is set.
function _reactive_request(socket::String, line::String; quiet::Bool = false)
    fd = ccall(:socket, Cint, (Cint, Cint, Cint), 1, 1, 0)
    fd < 0 && error("CompilerServer: socket: ", Libc.strerror())
    addr = _reactive_sockaddr(socket)
    if ccall(:connect, Cint, (Cint, Ptr{UInt8}, UInt32), fd, addr, length(addr)) != 0
        reason = Libc.strerror()
        ccall(:close, Cint, (Cint,), fd)
        quiet && return ""
        error("CompilerServer: cannot connect to the server socket ", socket, ": ", reason)
    end
    data = codeunits(line * "\n")
    offset = 0
    while offset < length(data)
        n = ccall(:write, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, pointer(data, offset + 1), length(data) - offset)
        n > 0 || (ccall(:close, Cint, (Cint,), fd); error("CompilerServer: write to the server: ", Libc.strerror()))
        offset += n
    end
    reply = UInt8[]
    buffer = Vector{UInt8}(undef, 4096)
    while true
        n = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, buffer, length(buffer))
        n > 0 || break
        append!(reply, view(buffer, 1:n))
    end
    ccall(:close, Cint, (Cint,), fd)
    return String(strip(String(reply)))
end

function _reactive_write_spec(spec, old_files, old_roots, old_copies, files, roots, old_reads, reads, refusal, trace)
    open(spec, "w") do io
        TOML.print(io, Dict{String, Any}(
            "old_files" => old_files, "old_roots" => old_roots, "old_copies" => old_copies,
            "files" => files, "roots" => roots, "old_reads" => old_reads,
            "reads_out" => reads, "refusal_out" => refusal, "trace" => trace, "check_reach" => RC_REACH_CHECK[]))
    end
    return nothing
end

# Write the session file of the server of the store. The file is complete at
# each moment: the text goes to a file beside it, which then takes its name.
function _reactive_write_session(store, session)
    session_file = _reactive_server_session(store)
    draft = session_file * ".draft"
    open(io -> TOML.print(io, session), draft, "w")
    mv(draft, session_file; force = true)
    return nothing
end


"""
    store_status(app_dir) -> NamedTuple, or nothing

What the reactive store of `app_dir` holds: `founding_size`, `snapshots` (the
ids), `chain` (the overlays of the bundle, as `name => size`), `session` (the
server's session as a `Dict`, or `nothing`), `growth` (the fraction the image
grew since the founding), `tracked` (the files), `workload`. Nothing without
a store.
"""
function store_status(app_dir::String)
    store = _reactive_store_dir(app_dir)
    isfile(joinpath(store, REACTIVE_STORE_FILE)) || return nothing
    data = TOML.parsefile(joinpath(store, REACTIVE_STORE_FILE))
    config = data["config"]
    snapshots = sort(Int[s["id"] for s in data["snapshot"]])
    lib = dirname(_reactive_sysimage(app_dir))
    # On stock Julia a store has no chain of overlays.
    chain = Pair{String, Int}[]
    session_file = _reactive_server_session(store)
    session = nothing
    if isfile(session_file)
        session = TOML.parsefile(session_file)
        session["alive"] = startswith(_reactive_request(session["socket"], "status"; quiet = true), "ok")
    end
    return (founding_size = get(config, "founding_size", 0),
            image_size = filesize(_reactive_sysimage(app_dir)),
            snapshots = snapshots, chain = chain, session = session,
            growth = (size = get(config, "founding_size", 0); size == 0 ? 0.0 :
                      (filesize(_reactive_sysimage(app_dir)) - size) / size),
            tracked = String[e["file"] for e in config["tracked"]],
            workload = get(config, "workload", ""))
end

"""
    build_record(app_dir) -> Vector{NamedTuple}

The record of the builds of the reactive store of `app_dir`, oldest first:
for each build its `time`, its `kind` and its `fields`, a `Dict` from the name
of a field to its text. The kinds are `whole`, `rebuild`, `base`, `refused`,
`stopped` and `recorded`. A build with no change and a build that fails have
no line. An empty list without a store or without a record.
"""
function build_record(app_dir::String)
    lines = NamedTuple{(:time, :kind, :fields), Tuple{String, String, Dict{String, String}}}[]
    record = _reactive_record(_reactive_store_dir(app_dir))
    isfile(record) || return lines
    for line in eachline(record)
        parts = split(line, '\t')
        length(parts) >= 2 || continue
        fields = Dict{String, String}()
        for part in parts[3:end]
            name, value = (split(part, '='; limit = 2)..., "")[1:2]
            fields[String(name)] = String(value)
        end
        push!(lines, (time = String(parts[1]), kind = String(parts[2]), fields = fields))
    end
    return lines
end

"""
    stop_server(app_dir)

Stop the compiler server of the store of `app_dir`, if one runs.
"""
function stop_server(app_dir::String)
    store = _reactive_store_dir(app_dir)
    session_file = _reactive_server_session(store)
    isfile(session_file) || return false
    session = TOML.parsefile(session_file)
    reply = _reactive_request(session["socket"], "quit"; quiet = true)
    rm(session_file; force = true)
    rm(session["socket"]; force = true)
    return startswith(reply, "ok")
end

"""
    server_status(app_dir) -> String

The status line of the compiler server of the store of `app_dir`: the world,
the saves and the resident size; an empty string without a server.
"""
function server_status(app_dir::String)
    store = _reactive_store_dir(app_dir)
    isfile(_reactive_server_session(store)) || return ""
    session = TOML.parsefile(_reactive_server_session(store))
    return _reactive_request(session["socket"], "status"; quiet = true)
end

# The sources of a snapshot: a copy of each tracked file, and `tracked.toml`,
# the list of the tracked files with their roots. They are the old side of an
# edit that starts from the snapshot.
function _reactive_copy_sources(files, roots, snapshot)
    source = joinpath(snapshot, "source")
    mkpath(source)
    for (index, file) in enumerate(files)
        cp(file, _reactive_source_copy(snapshot, index, file); force = true)
    end
    open(joinpath(snapshot, "tracked.toml"), "w") do io
        TOML.print(io, Dict{String, Any}("tracked" => [Dict{String, Any}("file" => file, "root" => root)
                                                      for (file, root) in zip(files, roots)]))
    end
    return nothing
end

_reactive_source_copy(snapshot, index, file) = joinpath(snapshot, "source", string(index, "-", basename(file)))

# The tracked files of a snapshot, their roots, and their copies.
function _reactive_read_sources(snapshot)
    list = joinpath(snapshot, "tracked.toml")
    isfile(list) || error("CompilerServer: the snapshot $snapshot has no tracked.toml; found the store again")
    tracked = TOML.parsefile(list)["tracked"]
    files = String[entry["file"] for entry in tracked]
    roots = String[entry["root"] for entry in tracked]
    copies = String[_reactive_source_copy(snapshot, index, file) for (index, file) in enumerate(files)]
    return files, roots, copies
end

_reactive_entry(id) = Dict{String, Any}(
    "id" => id,
    "created" => Libc.strftime("%Y-%m-%d %H:%M:%S", time()))

function _reactive_save(store, data)
    open(joinpath(store, REACTIVE_STORE_FILE), "w") do io
        TOML.print(io, data)
    end
    return nothing
end

# ── the tracked sources of a package ────────────────────────────────────────

"""
    tracked_sources(package_dir) -> Vector{Pair{String,String}}

The source files of the package at `package_dir`, each with the dotted name
of the module whose `include` loads it — the `tracked` list that
`build` takes, and the default of a founding.

Read from the package's root file: every `include` at the top level of a
module is a tracked file, evaluated in that module, and a `module` block
names a deeper module for what it includes. The walk follows the included
files too. The path of an `include` is a string literal, or a path that the
walk computes without running the package: `@__DIR__`, `@__FILE__`, a
string, and `joinpath`, `normpath`, `abspath` and `dirname` of those, or
the name of a `const` of the same module that holds such a path.

The root file comes first, with the empty module path: its top level is the
`module Pkg … end` block itself, so an `include` or a `using` that joins the
module body is an edit of a tracked file, and the rebuild applies it or
refuses it with a reason. An `include` of another path, and one inside a
function, are not tracked: the walk names them and tracks nothing for them.

With `dependencies = true` the list also holds the sources of every path
package of the Manifest of `package_dir`, each in the modules of its own
package. A file that two modules include is an error: a rebuild could apply
its edit to one of them only.
"""
function tracked_sources(package_dir::AbstractString; dependencies::Bool = false)
    dependencies && return _merge_tracked(tracked_sources(package_dir), _dependency_sources(package_dir))
    project = joinpath(package_dir, "Project.toml")
    isfile(project) || error("tracked_sources: no Project.toml under $package_dir")
    name = get(TOML.parsefile(project), "name", nothing)
    name isa String || error("tracked_sources: the project under $package_dir has no name")
    root = joinpath(package_dir, "src", name * ".jl")
    isfile(root) || error("tracked_sources: no root file $root")
    tracked = Pair{String,String}[root => ""]
    _walk_includes(_parse_file(root), root, "", tracked)
    return tracked
end

_parse_file(file) = Meta.parseall(read(file, String); filename = file)

# The blocks whose `include` runs when the module loads. An `include` anywhere
# else — a function body, a macro — runs later or never, and is not tracked.
const _TOPLEVEL_HEADS = (:toplevel, :block, :if, :elseif, :macrocall, :module)

# `paths` holds the path constants of the module that the walk is in: the
# included files of a module share them, and a `module` block starts its own.
function _walk_includes(expr, file, module_path, tracked, paths = Dict{Symbol, String}())
    expr isa Expr || return
    if expr.head === :call && !isempty(expr.args) && expr.args[1] === :include
        path = length(expr.args) == 2 ? _static_path(expr.args[2], file, paths) : nothing
        if path !== nothing
            included = normpath(joinpath(dirname(file), path))
            isfile(included) || error("tracked_sources: $file includes $included, " *
                                      "which does not exist")
            if isempty(module_path)
                @warn "tracked_sources: an include outside every module is not tracked" file included
            else
                push!(tracked, included => module_path)
                _walk_includes(_parse_file(included), included, module_path, tracked, paths)
            end
        else
            @warn "tracked_sources: an include of a path that the walk cannot compute is not tracked" file expr
        end
        return
    end
    if expr.head === :const
        _record_path_constant!(paths, expr.args[1], file)
        return
    end
    expr.head in _TOPLEVEL_HEADS || return
    if expr.head === :module
        name = String(expr.args[2]::Symbol)
        module_path = isempty(module_path) ? name : module_path * "." * name
        paths = Dict{Symbol, String}()
    end
    for argument in expr.args
        _walk_includes(argument, file, module_path, tracked, paths)
    end
end

const _PATH_FUNCTIONS = Dict{Symbol, Function}(:joinpath => joinpath, :normpath => normpath,
                                               :abspath => abspath, :dirname => dirname)

# The path that `x` gives in `file` without running it, or nothing.
function _static_path(x, file, paths)
    x isa AbstractString && return String(x)
    x isa Symbol && return get(paths, x, nothing)
    x isa Expr || return nothing
    if x.head === :macrocall
        x.args[1] === Symbol("@__DIR__") && return dirname(file)
        x.args[1] === Symbol("@__FILE__") && return file
        return nothing
    end
    x.head === :call && !isempty(x.args) || return nothing
    f = get(_PATH_FUNCTIONS, x.args[1], nothing)
    f === nothing && return nothing
    parts = String[]
    for argument in x.args[2:end]
        part = _static_path(argument, file, paths)
        part === nothing && return nothing
        push!(parts, part)
    end
    try
        return f(parts...)::String
    catch
        return nothing
    end
end

function _record_path_constant!(paths, assignment, file)
    assignment isa Expr && assignment.head === :(=) && assignment.args[1] isa Symbol || return
    path = _static_path(assignment.args[2], file, paths)
    path === nothing || (paths[assignment.args[1]] = path)
end

# The tracked sources of the path packages of the Manifest of `package_dir`,
# except the package itself.
function _dependency_sources(package_dir)
    package_dir = normpath(abspath(package_dir))
    manifest = nothing
    for name in ("JuliaManifest.toml", "Manifest.toml")
        isfile(joinpath(package_dir, name)) && (manifest = joinpath(package_dir, name); break)
    end
    manifest === nothing &&
        error("tracked_sources: no Manifest.toml under $package_dir; instantiate the package first")
    data = TOML.parsefile(manifest)
    haskey(data, "deps") ||
        error("tracked_sources: $manifest is not of manifest format 2; resolve it with this Julia")
    found = Pair{String, String}[]
    for (_, entries) in sort!(collect(data["deps"]); by = first)
        for entry in entries
            path = get(entry, "path", nothing)
            path isa String || continue
            dir = normpath(joinpath(package_dir, path))
            rstrip(dir, '/') == rstrip(package_dir, '/') && continue
            append!(found, tracked_sources(dir))
        end
    end
    return found
end

# `tracked`, then each pair of `added` whose file `tracked` does not hold.
function _merge_tracked(tracked, added)
    merged = Pair{String, String}[tracked...]
    roots = Dict{String, String}(abspath(file) => root for (file, root) in tracked)
    for (file, root) in added
        known = get(roots, abspath(file), nothing)
        if known === nothing
            push!(merged, file => root)
            roots[abspath(file)] = root
        elseif known != root
            error("tracked_sources: $file is included by two modules, $(repr(known)) and " *
                  "$(repr(root)); a rebuild could apply its edit to one of them only")
        end
    end
    return merged
end

# ── the status and the watch ─────────────────────────────────────────────────

# How often each text occurs in `texts`: the pairs of a text and its count,
# the most frequent first.
function _reactive_tally(texts::Vector{String})
    counts = Dict{String, Int}()
    for text in texts
        counts[text] = get(counts, text, 0) + 1
    end
    return sort!(collect(counts); by = pair -> (-pair.second, pair.first))
end

"""
    print_store_status(io, app_dir) -> Bool

Print what the reactive store under `app_dir` holds — the founding, the
snapshots, the chain of overlays of the bundle, the server, the growth, and
how often each kind of build occurs in its record (`build_record`) — and
answer whether there is one.
"""
function print_store_status(io::IO, app_dir::AbstractString)
    status = store_status(String(app_dir))
    if status === nothing
        println(io, "no reactive store under $app_dir")
        return false
    end
    mb(bytes) = string(round(bytes / 2^20; digits = 1), " MB")
    println(io, "reactive store of $app_dir")
    println(io, "  founding:   image $(mb(status.founding_size)), $(length(status.tracked)) tracked files",
            isempty(status.workload) ? "" : ", workload $(status.workload)")
    println(io, "  snapshots:  $(length(status.snapshots)) (s$(first(status.snapshots)) to s$(last(status.snapshots)))")
    println(io, "  image:      $(mb(status.image_size))",
            isempty(status.chain) ? "" : " + " * join(["$name $(mb(size))" for (name, size) in status.chain], ", "))
    println(io, "  growth:     $(round(100 * status.growth; digits = 1)) % since the founding")
    session = status.session
    if session === nothing
        println(io, "  server:     none")
    else
        println(io, "  server:     pid $(session["pid"]) ", session["alive"] ? "answers" : "does not answer",
                ", started from s$(session["base"]) on $(session["started"]), last s$(get(session, "last", session["base"]))",
                ", image $(get(session, "image", "whole"))")
    end
    # How often each kind of build occurs, with the causes of the whole
    # builds, the ids of the refusals and the inputs of the stops.
    record = build_record(String(app_dir))
    if !isempty(record)
        count_of(kind) = count(line -> line.kind == kind, record)
        kinds = String["whole", "rebuild", "base", "refused", "stopped", "recorded"]
        println(io, "  builds:     ", join(("$(count_of(kind)) $kind" for kind in kinds), ", "), ", since ", first(record).time)
        for (cause, n) in _reactive_tally(String[get(line.fields, "cause", "") for line in record if line.kind == "whole"])
            println(io, "    whole build, $n times: ", cause)
        end
        ids = String[String(first(split(reason, ' '))) for line in record if line.kind == "refused"
                     for reason in split(get(line.fields, "reasons", ""), " | ") if !isempty(reason)]
        for (id, n) in _reactive_tally(ids)
            println(io, "    refused, $n times: ", id)
        end
        for (inputs, n) in _reactive_tally(String[get(line.fields, "inputs", "") for line in record if line.kind == "stopped"])
            println(io, "    stopped, $n times: ", inputs)
        end
    end
    return true
end

"""
    watch_app(app_dir, build; io = stdout, settle = 0.5)

Rebuild on every change of a tracked file of the store under `app_dir`,
until Ctrl-C. `build` is a function of no argument that runs the build. A
change is a new modification time of a tracked file (the store's list); the
watch waits until the files stayed still for `settle` seconds, then calls
`build` and prints the seconds. A build that fails — a refused edit, a syntax
error — prints its error, and the watch goes on. Ctrl-C stops the watch and
the compiler server.
"""
function watch_app(app_dir::AbstractString, build; io::IO = stdout, settle::Real = 0.5)
    status = store_status(String(app_dir))
    status === nothing &&
        error("watch_app: no reactive store under $app_dir; found one first")
    stamps = Dict{String,Float64}(file => (isfile(file) ? mtime(file) : 0.0) for file in status.tracked)
    # A line is flushed as it is printed: `stdout` to a file is buffered, and
    # the watch runs for hours.
    say(parts...) = (println(io, parts...); flush(io); flush(stderr))
    say("watch: $(length(stamps)) tracked files of $app_dir; Ctrl-C stops the watch and the server")
    # A script exits on Ctrl-C by default; the watch catches it to stop the
    # server, and gives the default back when it ends.
    Base.exit_on_sigint(false)
    try
        while true
            changed = _changed_files!(stamps)
            if isempty(changed)
                sleep(settle)
                continue
            end
            # An editor writes a file in steps, and a person saves several: wait
            # until nothing changed for a settle time.
            while true
                sleep(settle)
                more = _changed_files!(stamps)
                isempty(more) && break
                union!(changed, more)
            end
            say("watch: ", join(basename.(sort!(collect(changed))), ", "), " changed; rebuild")
            started = time()
            try
                build()
                say("watch: rebuilt in $(round(time() - started; digits = 1)) s")
            catch error
                error isa InterruptException && rethrow()
                say("watch: the rebuild failed after $(round(time() - started; digits = 1)) s: ",
                    sprint(showerror, error))
                say("watch: the watch goes on; fix the edit and save")
            end
        end
    catch error
        error isa InterruptException || rethrow()
        say("\nwatch: stopped")
        stop_server(String(app_dir)) && say("watch: the compiler server was stopped")
    finally
        Base.exit_on_sigint(true)
    end
    return nothing
end

# The files of `stamps` whose modification time is not the recorded one; the
# record is updated, so a file is answered once per change.
function _changed_files!(stamps::Dict{String,Float64})
    changed = Set{String}()
    for (file, stamp) in stamps
        now = isfile(file) ? mtime(file) : 0.0
        now == stamp && continue
        stamps[file] = now
        push!(changed, file)
    end
    return changed
end

# ── the builds on stock Julia ───────────────────────────────────────────────

"""
    build(package_dir, app_dir; tracked, workload = nothing, found = false,
          track_dependencies = false, rebuild_unchanged = false, kwargs...)

Build the application of `package_dir` into `app_dir`, and keep a store of its
tracked sources in `app_dir/reactive-store`.

- With no store, or with `found = true`: a whole build. A throwaway process
  runs `workload` under `--trace-compile`, stock `create_app` builds the
  application with the statements of the trace, and the store takes the inputs
  and a copy of the tracked sources as its first snapshot.
- With a store: an input that changed stops the build with its name. When no
  tracked file changed, the build ends. Else the server of the store applies
  the edit, and stock `create_app` builds the application again with the trace
  of the store. An edit that the server refuses raises with the reasons, and
  `found = true` makes a whole build of it.

`tracked` is a vector of `file => module` pairs, `tracked_sources(package_dir)`
when empty. The other keywords go to `create_app`, and the store records them
for the next builds.
"""
function build(package_dir::AbstractString, app_dir::AbstractString;
               tracked::Vector{Pair{String, String}} = Pair{String, String}[],
               workload::Union{Nothing, String} = nothing, found::Bool = false,
               track_dependencies::Bool = false, rebuild_unchanged::Bool = false, kwargs...)
    package_dir = String(abspath(package_dir))
    app_dir = String(abspath(app_dir))
    store = _reactive_store_dir(app_dir)
    if !found && isfile(joinpath(store, REACTIVE_STORE_FILE)) && isfile(_reactive_sysimage(app_dir))
        track_dependencies &&
            (tracked = _merge_tracked(isempty(tracked) ? tracked_sources(package_dir) : tracked,
                                      _dependency_sources(package_dir)))
        _cs_rebuild(app_dir, store, tracked; rebuild_unchanged)
        return app_dir
    end
    isempty(tracked) && (tracked = tracked_sources(package_dir))
    track_dependencies && (tracked = _merge_tracked(tracked, _dependency_sources(package_dir)))
    _cs_whole_build(package_dir, app_dir, store, tracked, workload, found ? "found" : "no store"; kwargs...)
    return app_dir
end

# The keywords of `create_app` that a store records for its later builds, in a
# form that TOML holds.
function _cs_record_keywords(kwargs)
    recorded = Dict{String, Any}()
    for (name, value) in kwargs
        if value isa Union{Bool, Integer, AbstractString} || value isa AbstractVector{<:AbstractString}
            recorded[String(name)] = value
        elseif value isa Cmd
            recorded[String(name)] = Dict{String, Any}("cmd" => collect(value.exec))
        elseif value isa AbstractVector{<:Pair}
            recorded[String(name)] = Dict{String, Any}("pairs" => [Any[String(a), String(b)] for (a, b) in value])
        else
            error("CompilerServer: the store can not record the keyword ", name, " = ", repr(value))
        end
    end
    return recorded
end

function _cs_keywords(recorded)
    kwargs = Pair{Symbol, Any}[]
    for (name, value) in recorded
        if value isa Dict
            haskey(value, "cmd") && push!(kwargs, Symbol(name) => Cmd(String.(value["cmd"])))
            haskey(value, "pairs") && push!(kwargs, Symbol(name) => [String(a) => String(b) for (a, b) in value["pairs"]])
        else
            push!(kwargs, Symbol(name) => value)
        end
    end
    return kwargs
end

# Run `workload` once in a throwaway process of the environment of
# `package_dir`, under `--trace-compile=trace`, and write to `includes` the
# files that the cache file of each loaded package holds: its includes and its
# files of `include_dependency`, each with the folder of its package, its size
# and its checksum.
function _cs_trace(package_dir::String, name::String, workload::Union{Nothing, String}, trace::String,
                   includes::String)
    code = """
        using $name
        $(workload === nothing ? "" : "include($(repr(abspath(workload))))")
        open($(repr(includes)), "w") do io
            for (id, origin) in Base.pkgorigins
                root, cache = origin.path, origin.cachepath
                root isa String && cache isa String && isfile(cache) || continue
                for file in Base.parse_cache_header(cache)[2][1]
                    println(io, root, '\\t', file.filename, '\\t', file.fsize, '\\t', file.hash)
                end
            end
        end
        """
    run(`$(Base.julia_cmd()) --startup-file=no --project=$package_dir --trace-compile=$trace -e $code`)
    return nothing
end

# The files of `includes` (`_cs_trace`) that a package of `package_dir` or of
# one of its path packages holds and that the build does not track, each with
# its print. A change of one of them stops a rebuild.
function _cs_untracked(includes::String, package_dir::String, tracked_files::Vector{String})
    dirs = _reactive_path_package_dirs(package_dir)
    tracked = Set{String}(realpath(file) for file in tracked_files)
    untracked = Dict{String, String}()
    for line in eachline(includes)
        parts = split(line, '\t')
        length(parts) == 4 || continue
        root, file = String(parts[1]), String(parts[2])
        any(dir -> startswith(root, dir * "/"), dirs) || continue
        ispath(file) && realpath(file) in tracked && continue
        untracked[file] = _reactive_source_print(parse(UInt64, parts[3]), parse(UInt32, parts[4]))
    end
    return untracked
end

# Make `app_dir` again, from scratch, with a new store: the trace, the
# application, the inputs and the first snapshot. The record of the builds of
# the store before stays, with a line for this build.
function _cs_whole_build(package_dir::String, app_dir::String, store::String,
                         tracked::Vector{Pair{String, String}}, workload, cause::String;
                         precompile_statements_file::Union{String, Vector{String}} = String[], kwargs...)
    for (file, _) in tracked
        isfile(file) || error("CompilerServer: no tracked file ", abspath(file))
    end
    workload === nothing || isfile(workload) || error("CompilerServer: no workload file ", workload)
    statements_files = String[abspath(file) for file in vcat(precompile_statements_file)]
    name = String(TOML.parsefile(joinpath(package_dir, "Project.toml"))["name"])
    files = String[abspath(file) for (file, _) in tracked]
    roots = String[root for (_, root) in tracked]
    started = time()
    staging = app_dir * ".whole"
    rm(staging; recursive = true, force = true)
    work = mktempdir()
    try
        trace = joinpath(work, REACTIVE_TRACE_FILE)
        includes = joinpath(work, "includes.txt")
        _cs_trace(package_dir, name, workload, trace, includes)
        statements = _reactive_roots(vcat(_reactive_statements(trace), map(_reactive_statements, statements_files)...))
        write(trace, join(statements, '\n') * "\n")
        # The default processor target of stock PackageCompiler (2.4.5) starts
        # with `generic`, which lacks the CX16 instruction that Julia master
        # needs, so the default here is the processor of this machine.
        keywords = Dict{Symbol, Any}(:incremental => true, :cpu_target => "native")
        for (key, value) in kwargs
            keywords[key] = value
        end
        Base.invokelatest(package_compiler().create_app, package_dir, staging; precompile_statements_file = [trace],
                          force = true, keywords...)
        new_store = _reactive_store_dir(staging)
        snapshot = _reactive_snapshot_dir(new_store, 1)
        _reactive_copy_sources(files, roots, snapshot)
        touch(joinpath(snapshot, "reads.txt"))
        mv(trace, _reactive_trace(new_store))
        inputs = _reactive_inputs(package_dir, workload === nothing ? "" : abspath(workload), statements_files)
        untracked = _cs_untracked(includes, package_dir, files)
        for (file, print) in untracked
            inputs[_reactive_untracked_name(file)] = print
        end
        isempty(untracked) ||
            @info "CompilerServer: the build does not track some files of the packages; a rebuild stops when one of them changes" files = sort!(collect(keys(untracked)))
        config = Dict{String, Any}(
            "package_dir" => package_dir,
            "tracked" => [Dict{String, Any}("file" => file, "root" => root) for (file, root) in zip(files, roots)],
            "workload" => workload === nothing ? "" : abspath(workload),
            "statements_files" => statements_files,
            "untracked" => sort!(collect(keys(untracked))),
            "inputs" => inputs,
            "create_app" => _cs_record_keywords(keywords),
            "founding_size" => filesize(_reactive_sysimage(staging)))
        entry = _reactive_entry(1)
        entry["trace"] = _reactive_trace_print(new_store)
        _reactive_save(new_store, Dict{String, Any}("config" => config, "snapshot" => Any[entry]))
        isfile(_reactive_record(store)) && cp(_reactive_record(store), _reactive_record(new_store); force = true)
        _reactive_record!(new_store, "whole", "cause" => cause, "seconds" => round(time() - started; digits = 1),
                          "statements" => length(statements), "image_bytes" => filesize(_reactive_sysimage(staging)))
    finally
        rm(work; recursive = true, force = true)
    end
    stop_server(app_dir)
    old = app_dir * ".old"
    rm(old; recursive = true, force = true)
    ispath(app_dir) && mv(app_dir, old)
    mv(staging, app_dir)
    rm(old; recursive = true, force = true)
    @info "CompilerServer: the whole build made the store" store
    return nothing
end

# A rebuild: the check of the inputs, the early end, the apply of the edit in
# the server, and on stock Julia a whole build of the application with the
# trace of the store. The store moves into the new application.
function _cs_rebuild(app_dir::String, store::String, tracked::Vector{Pair{String, String}};
                     rebuild_unchanged::Bool = false)
    data = TOML.parsefile(joinpath(store, REACTIVE_STORE_FILE))
    config = data["config"]::Dict{String, Any}
    changed = _reactive_changed_inputs(config)
    if !isempty(changed)
        _reactive_record!(store, "stopped", "inputs" => join(changed, ", "))
        error("CompilerServer: an input of the store changed: ", join(changed, ", "),
              ". A rebuild applies the tracked sources only. Pass `found = true` for a whole build.")
    end
    if !rebuild_unchanged
        last = _reactive_unchanged_since(store, tracked, config)
        if last !== nothing
            @info "CompilerServer: no tracked file and no statement of the trace changed since snapshot s$last; the application stays"
            return nothing
        end
    end
    started = time()
    snapshots = sort(Vector{Any}(data["snapshot"]); by = s -> s["id"])
    id = snapshots[end]["id"] + 1
    parent = _reactive_snapshot_dir(store, snapshots[end]["id"])
    snapshot = _reactive_snapshot_dir(store, id)
    old_files, old_roots, old_copies = _reactive_read_sources(parent)
    files = isempty(tracked) ? String[e["file"] for e in config["tracked"]] : String[abspath(file) for (file, _) in tracked]
    roots = isempty(tracked) ? String[e["root"] for e in config["tracked"]] : String[root for (_, root) in tracked]
    for file in files
        isfile(file) || error("CompilerServer: no tracked file ", file)
    end
    mkpath(snapshot)
    _reactive_copy_sources(files, roots, snapshot)
    reads = joinpath(snapshot, "reads.txt")
    refusal = joinpath(snapshot, "refusal.txt")
    spec = joinpath(snapshot, "spec.toml")
    _reactive_write_spec(spec, old_files, old_roots, old_copies, files, roots, joinpath(parent, "reads.txt"),
                         reads, refusal, _reactive_trace(store))
    session = _cs_server_ensure(store, config, snapshots)
    session["pending"] = id
    _reactive_write_session(store, session)
    reply = _reactive_request(session["socket"], "apply " * spec)
    if startswith(reply, "refused")
        delete!(session, "pending")
        _reactive_write_session(store, session)
        reasons = isfile(refusal) ? read(refusal, String) : reply
        rm(snapshot; recursive = true, force = true)
        _reactive_record!(store, "refused", "reasons" => _reactive_reasons_line(reasons))
        error("CompilerServer: the rebuild is refused; `found = true` makes a whole build of the change:\n", reasons)
    end
    startswith(reply, "ok") || error("CompilerServer: the server answered `", reply, "`; see ", joinpath(store, "server.log"))
    # The product. Stock Julia writes no image from the program of the server,
    # so the application is built again from its sources, with the trace.
    staging = app_dir * ".next"
    rm(staging; recursive = true, force = true)
    Base.invokelatest(package_compiler().create_app, config["package_dir"], staging;
                      precompile_statements_file = [_reactive_trace(store)], force = true,
                      _cs_keywords(get(config, "create_app", Dict{String, Any}()))...)
    config["tracked"] = [Dict{String, Any}("file" => file, "root" => root) for (file, root) in zip(files, roots)]
    entry = _reactive_entry(id)
    entry["trace"] = _reactive_trace_print(store)
    push!(data["snapshot"], entry)
    _reactive_save(store, data)
    _reactive_record!(store, "rebuild", "snapshot" => id, "form" => "whole", "seconds" => round(time() - started; digits = 1),
                      "changes" => _reactive_change_counts(snapshot))
    mv(store, _reactive_store_dir(staging))
    old = app_dir * ".old"
    rm(old; recursive = true, force = true)
    mv(app_dir, old)
    mv(staging, app_dir)
    rm(old; recursive = true, force = true)
    session["last"] = id
    delete!(session, "pending")
    _reactive_write_session(store, session)
    @info "CompilerServer: the rebuild made snapshot s$id" seconds = round(time() - started; digits = 1)
    return nothing
end

# The server of the store: the one of the session when it answers and holds
# the last snapshot, else a new one. A new server runs in the environment of
# the package, with the environment of this process behind it, so it loads
# CompilerServer.jl too. It loads the program at its first apply.
function _cs_server_ensure(store::String, config, snapshots)
    session_file = _reactive_server_session(store)
    socket = _reactive_server_socket(store)
    quitting = false
    if isfile(session_file)
        session = TOML.parsefile(session_file)
        status = _reactive_request(session["socket"], "status"; quiet = true)
        if startswith(status, "ok")
            applies = parse(Int, something(match(r"applies=(\d+)", status), ["0"])[1])
            rss_kb = parse(Int, something(match(r"rss_kb=(\d+)", status), ["0"])[1])
            max_applies = parse(Int, get(ENV, "COMPILER_SERVER_APPLIES", "200"))
            max_rss_kb = parse(Int, get(ENV, "COMPILER_SERVER_RSS_KB", string(16 * 1024 * 1024)))
            last = get(session, "last", session["base"])
            pending = get(session, "pending", nothing)
            if applies < max_applies && rss_kb < max_rss_kb && last == snapshots[end]["id"] && pending === nothing
                return session
            end
            @info "CompilerServer: the server restarts" applies rss_kb last latest = snapshots[end]["id"] pending
            _reactive_request(session["socket"], "quit"; quiet = true)
            quitting = true
        else
            @warn "CompilerServer: the server of the store does not answer; a new one starts" session
        end
        rm(session_file; force = true)
    end
    if startswith(_reactive_request(socket, "status"; quiet = true), "ok")
        @warn "CompilerServer: a server outside the session answers on the socket of the store; it quits" socket
        _reactive_request(socket, "quit"; quiet = true)
        quitting = true
    end
    deadline = time() + 10
    while quitting && ispath(socket) && time() < deadline
        sleep(0.1)
    end
    rm(socket; force = true)
    base = snapshots[end]["id"]
    log = joinpath(store, "server.log")
    separator = Sys.iswindows() ? ';' : ':'
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join(vcat("@", something(Base.active_project(), "@."), "@stdlib"), separator)
    env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, separator)
    script = "using CompilerServer; CompilerServer.serve($(repr(socket)))"
    cmd = setenv(`$(Base.julia_cmd()) --startup-file=no --project=$(config["package_dir"]) --threads=1 -e $script`, env)
    process = open(log, "w") do io
        run(pipeline(detach(cmd); stdout = io, stderr = io); wait = false)
    end
    deadline = time() + 300
    while time() < deadline
        ispath(socket) && startswith(_reactive_request(socket, "status"; quiet = true), "ok") && break
        process_exited(process) && error("CompilerServer: the server exited at its start; see ", log)
        sleep(0.5)
    end
    time() < deadline || error("CompilerServer: the server did not answer within 300 s; see ", log)
    session = Dict{String, Any}("socket" => socket, "base" => base, "last" => base, "pid" => getpid(process),
                                "started" => Libc.strftime("%Y-%m-%d %H:%M:%S", time()))
    _reactive_write_session(store, session)
    @info "CompilerServer: the server started" pid = session["pid"] base
    return session
end
