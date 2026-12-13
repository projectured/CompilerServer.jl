# The probe H6 of the plan `the-probes-show-whether-a-tree-of-holders-holds.md`: a tree of holders
# for worktrees of projectured-julia that start at different points of its history.
#
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all holder_tree.jl reach OUT [--jobs N] [--trace PLACES]
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all holder_tree.jl serve SOCKET [--prepare parts --calls DIR]
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all holder_tree.jl record OUT [--jobs N]
#     julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all holder_tree.jl list OUT
#
# Each mode takes the options `--package NAME` (the test package, default ProjecturedKernelTest),
# `--suite NAME` (its suite, default test_kernel), `--parts-file PATH` (the parts to run, one name
# on each line, default the ten kernel parts of H1 to H5) and `--warm PART` (the part that the root
# holder runs before its freeze, default test_inversion). `list` writes the name of each fast part
# of the suite into OUT, one on each line, in the order of the suite.
#
# Both modes need the Julia of the branch `fork-threads`, in a worktree of projectured-julia that
# `julia-worktree run` gives the neutral path, with an environment on the load path that gives the
# kernel test package its recorded calls (the runs H1 to H5 have the same). The process loads the
# kernel test package and CompilerServer.jl, and compiles the recorded calls of the test package.
#
# `reach` measures, for each method definition of the kernel, the code that an edit of it makes
# stale. A copy of the process evaluates the definition again, with the same text, and counts the
# specializations whose code in an image is stale then (`changes_stale` of CompilerServer.jl).
# `--jobs N` runs N copies at a time. With `--trace PLACES`, a list `file:line,file:line`, the copy
# evaluates only those definitions, and then runs the parts of `PARTS` with a trace of the
# compile: the count of the compiled calls is the code that the parts need again.
#
# `record` (the probe H7) needs images of the kernel test package with no recorded calls. It
# forks one copy for each part of `PARTS`, all at one time, and each copy runs its part with a
# trace of the compile into OUT/PART.jl: the calls that the part needs.
#
# With `--prepare parts`, a compiler child does not compile with the JIT (the probe H7). It
# selects the changes and gives them to Julia first, which sets the mode of a build. Then it
# marks each call of the records in DIR (`record`) whose method instance has no valid code, and
# Julia infers and compiles the marked instances one time, when the exit writes the file. With
# `--infer-threads N` too, the child infers the marked instances on N threads before its exit, and
# the exit only makes their machine code. A compile request whose BASE and TARGET are one folder
# prepares the code of the parts in a holder that has none: its file holds each call of the records.
# `--opt-level N` makes the machine code of a child with the level N of Julia, `--infer-gc off`
# infers with the collector off, `--image-timings` prints the times of the steps of LLVM, and
# `--count-cone` counts the code that a stop at an equal summary keeps new. A child of the way
# `parts` also writes OUT/reached.tsv: for each part, the count of its recorded calls whose code
# the change ended. A part with the count 0 has the code that it had before the change.
#
# `serve` makes the root holder: it empties its leaf cache, freezes its heap and waits at the
# socket SOCKET. Each request is one line of words that tabs separate, and the answer is one line
# of `key=value` words:
#
#     holder SOCKET NAME          fork a holder that waits at SOCKET
#     compile OUT BASE TARGET     fork a compiler child: it evaluates each top-level expression
#                                 of the kernel that differs between the folders BASE and
#                                 TARGET, compiles again the code that this ends, and writes a
#                                 file of changes into OUT; then link the file
#     load OUT                    load the file of changes of OUT in this holder, empty the leaf
#                                 cache and freeze
#     run PART RESULT LOG         fork a part with 2 + 1 threads; its output goes to LOG, its
#                                 record to RESULT
#     memory                      the memory of this holder
#     stop                        end this holder
#
# A compiler child reads the text of BASE and TARGET at their folders, and evaluates each changed
# expression with the place of the file at the neutral path: the code of each holder names the
# files there.

const AF_UNIX = Cint(1)
const SOCK_STREAM = Cint(1)
const SOCK_CLOEXEC = Cint(0o2000000)
const O_WRONLY = Cint(1)
const O_CREAT = Cint(0o100)
const O_TRUNC = Cint(0o1000)
const O_CLOEXEC = Cint(0o2000000)
const F_DUPFD_CLOEXEC = Cint(1030)
const WNOHANG = Cint(1)
const PR_SET_PDEATHSIG = Cint(1)
const SIGKILL = Culong(9)

# The test package, its suite and the parts to run: by default the ten kernel parts of the runs H1
# to H5. The root holder runs the part `WARM` one time before its freeze.
const PACKAGE = Ref(:ProjecturedKernelTest)
const SUITE = Ref(:test_kernel)
const PARTS = ["test_cell_example", "test_editor_feeds", "test_fault_cascade", "test_frame_guard", "test_gesture_binding",
               "test_introduced_path", "test_inversion", "test_kernel_layering", "test_reference_builder", "test_search_query"]
const WARM = Ref("test_inversion")
# With `--infer-threads N`, a compiler child of the way `parts` infers the marked instances on N
# threads before its exit (C3 of H7).
const INFER_THREADS = Ref(0)
# With `--image-threads N`, the exit of a compiler child makes the machine code on N threads.
const IMAGE_THREADS = Ref(0)
# With `--opt-level N`, the exit of a compiler child makes the machine code with the level N of
# Julia; by default with the level of the process.
const OPT_LEVEL = Ref(-1)
# With `--infer-gc off`, a compiler child infers with the collector off, and collects one time
# after the inference.
const INFER_GC = Ref(true)
# With `--image-timings`, the exit of a compiler child prints the times of the steps of LLVM
# (`JULIA_IMAGE_TIMINGS`) into the log of the holders.
const IMAGE_TIMINGS = Ref(false)
# With `--count-cone`, a compiler child also counts, over each code instance that its apply ended,
# the method instances that need new code when a change stops at an equal summary (`count_cone!`).
const COUNT_CONE = Ref(false)
# The world before the apply of a compiler child: its apply ended the code instances whose last
# valid world is not before it.
const WORLD_BEFORE = Ref{UInt}(0)
const FORK_THREADS = (2, 1)

const REINIT = Ref{Ptr{Cvoid}}(C_NULL)
const ADD_THREADS = Ref{Ptr{Cvoid}}(C_NULL)
const TESTS = Ref{Module}(Main)
const DRIVER = Ref{Module}(Main)   # ProjecturedKernelTest: `list_parts` and `run_part`
const SERVER = Ref{Module}(Main)
const KERNEL = Ref{Module}(Main)
const ENTRIES = Dict{String, Any}()
const NAME = Ref("R")
const NEUTRAL = Ref("")
const NO_BUFFER = Ref{Cint}(-1)
const TRACE_FIELD = findfirst(==(:trace_compile), fieldnames(Base.JLOptions))
# The compile requests whose child runs, by the pid of the child: the connection that waits for
# the answer, the start, and the folder of the file of changes. The holder serves other requests
# while a compiler child runs.
const PENDING = Dict{Cint, Tuple{Cint, UInt64, String}}()
# How a compiler child makes the code of a change: `stale`, the JIT compile of each stale method
# instance (H6), or `parts`, the marks of the calls of the parts (H7). With `parts`, the resolved
# calls of the record of each part.
const PREPARE = Ref("stale")
const PART_CALLS = Dict{String, Vector{Any}}()
# A process of `record` compiles no recorded call: it must compile what each part needs.
const RECORDING = Ref(false)

struct TrackedFile
    path::String              # from the folder of the repository
    modpath::Vector{Symbol}   # the module that includes the file, from the kernel down
    top::Bool                 # the package file: its entries name the kernel module first
end

const FILES = TrackedFile[]

find_loaded(name::Symbol) = first(m for m in values(Base.loaded_modules) if nameof(m) === name)

# ── the system ──────────────────────────────────────────────────────────────

function find_fork_functions!()
    library = Base.Libc.Libdl.dlopen("libjulia-internal")
    for (place, name) in ((REINIT, :jl_reinit_forked_child), (ADD_THREADS, :jl_start_more_threads))
        found = Base.Libc.Libdl.dlsym(library, name; throw_error = false)
        place[] = found === nothing ? C_NULL : found
    end
    (REINIT[] != C_NULL && ADD_THREADS[] != C_NULL) || error("this Julia can not start a fork: use the branch fork-threads")
    return nothing
end

# The first work of each fork: it becomes a process of its own, and it ends when its parent ends.
function start_fork!(closed::Cint...)
    answer = ccall(REINIT[], Cint, ())
    answer == 0 || ccall(:_exit, Cvoid, (Cint,), 3)
    @ccall prctl(PR_SET_PDEATHSIG::Cint; SIGKILL::Culong)::Cint
    for fd in closed
        fd >= 0 && ccall(:close, Cint, (Cint,), fd)
    end
    for (connection, _, _) in values(PENDING)
        ccall(:close, Cint, (Cint,), connection)
    end
    empty!(PENDING)
    return nothing
end

function listen_at(path::String)
    ncodeunits(path) < 108 || error("the path of the socket is too long: ", path)
    listener = ccall(:socket, Cint, (Cint, Cint, Cint), AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0)
    address = zeros(UInt8, 110)   # `struct sockaddr_un`: the family in two bytes, then the path
    address[1] = UInt8(AF_UNIX)
    copyto!(address, 3, codeunits(path), 1, ncodeunits(path))
    rm(path; force = true)
    (listener >= 0 && ccall(:bind, Cint, (Cint, Ptr{UInt8}, Cuint), listener, address, 110) == 0 &&
     ccall(:listen, Cint, (Cint, Cint), listener, 16) == 0) || error("the holder can not listen at ", path)
    return listener
end

# Wait at most `milliseconds` until `fd` can be read.
function wait_readable(fd::Cint, milliseconds::Integer)
    poll = Int32[fd, 1]   # `struct pollfd`: the file, then the events POLLIN and the answer in two half words
    return ccall(:poll, Cint, (Ptr{Int32}, Culong, Cint), poll, 1, milliseconds) > 0
end

function read_line(fd::Cint)
    bytes = UInt8[]
    byte = Ref{UInt8}(0)
    while ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), fd, byte, 1) == 1
        byte[] == UInt8('\n') && break
        push!(bytes, byte[])
    end
    return String(bytes)
end

function write_text(fd::Cint, text::String)
    ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), fd, text, ncodeunits(text))
    return nothing
end

find_no_buffer_mode() = (stream = fdio(2); GC.@preserve stream unsafe_load(Ptr{Cint}(pointer(stream.ios) + 16)))

# A stream of Julia for the standard file `fd` that writes each output at once with a system call,
# and uses no event loop, on a copy of the descriptor (the probe H4 found why).
function open_standard(fd::Integer)
    copy = @ccall fcntl(fd::Cint, F_DUPFD_CLOEXEC::Cint; 3::Cint)::Cint
    copy >= 0 || error("the fork can not copy its standard file $(fd)")
    stream = fdio(copy, true)
    ccall(:ios_bufmode, Cint, (Ptr{Cvoid}, Cint), stream.ios, NO_BUFFER[])
    return stream
end

# The memory of this process from the system, in kB, by the names of `/proc/self/smaps_rollup`.
function self_memory()
    found = Dict{String, Int}()
    for line in eachline("/proc/self/smaps_rollup")
        words = split(line)
        (length(words) == 3 && words[3] == "kB") || continue
        found[String(rstrip(words[1], ':'))] = parse(Int, words[2])
    end
    return found
end

function add_memory!(facts::Dict{String, Int}, prefix::String)
    memory = self_memory()
    for key in ("Rss", "Pss", "Private_Clean", "Private_Dirty", "Shared_Clean", "Shared_Dirty", "Anonymous")
        facts[prefix * key * "_kb"] = get(memory, key, 0)
    end
    facts[prefix * "alone_kb"] = get(memory, "Private_Clean", 0) + get(memory, "Private_Dirty", 0)
    return facts
end

facts_line(facts::Dict) = join((string(key, "=", facts[key]) for key in sort!(collect(keys(facts)))), '\t')

function write_atomic(path::String, text::String)
    write(path * ".tmp", text)
    mv(path * ".tmp", path; force = true)
    return nothing
end

# Reap each child that ended. A compiler child gets the answer of its request: its status, and
# from the rusage words (two times of two words, then the largest resident memory in kB) its
# processor time and its peak.
function reap_children!()
    status = Ref{Cint}(0)
    usage = zeros(Int, 18)
    while true
        pid = ccall(:wait4, Cint, (Cint, Ptr{Cint}, Cint, Ptr{Int}), -1, status, WNOHANG, usage)
        pid > 0 || break
        haskey(PENDING, pid) && Base.invokelatest(answer_compile!, pid, status[], usage)
    end
    return nothing
end

function answer_compile!(pid::Cint, status::Cint, usage::Vector{Int})
    connection, started, out = pop!(PENDING, pid)
    child_ms = round(Int, (time_ns() - started) / 1e6)
    link = link_changes(out)
    facts = isfile(joinpath(out, "facts.tsv")) ? strip(read(joinpath(out, "facts.tsv"), String)) : ""
    answer = string("status=", status == 0 ? "ok" : "failed", "\tchild_status=", status, "\tchild_pid=", pid, "\tchild_ms=", child_ms,
                    "\tchild_peak_kb=", usage[5], "\tchild_cpu_ms=", round(Int, 1000 * (usage[1] + usage[3]) + (usage[2] + usage[4]) / 1000),
                    "\tlink_ms=", round(Int, link * 1000), isempty(facts) ? "" : "\t" * facts)
    write_text(connection, answer * "\n")
    ccall(:close, Cint, (Cint,), connection)
    println(NAME[], ": compile ", out, " -> ", first(answer, 300))
    flush(stdout)
    return nothing
end

# ── the heap ────────────────────────────────────────────────────────────────

function count_leaf_entries()
    memory = getfield(getfield(Core.methodtable, :cache), :leafcache, :monotonic)::Memory{Any}
    count = 0
    for index in 2:length(memory)
        isassigned(memory, index) || continue
        entry = memory[index]
        while entry isa Core.TypeMapEntry
            count += 1
            entry = getfield(entry, :next, :monotonic)
        end
    end
    return count
end

# The stock way to empty the leaf cache of the dispatch (probe H5): a new method that shadows a
# cached method instance ends each entry and empties the cache.
function empty_leaf_cache!()
    space = Module(:LeafCacheEmptier)
    Core.eval(space, :(probe(value) = 1))
    Base.invokelatest(Core.eval(space, :probe), 1)
    Core.eval(space, :(probe(value::Int) = 2))
    return nothing
end

function freeze!(facts::Dict{String, Int})
    facts["leaf_entries_before_empty"] = count_leaf_entries()
    facts["empty_us"] = round(Int, 1e6 * @elapsed Base.invokelatest(empty_leaf_cache!))
    GC.enable(true)
    seconds = @elapsed bytes = ccall(:jl_gc_freeze, Csize_t, ())
    GC.enable(false)
    facts["frozen_bytes"] = Int(bytes)
    facts["freeze_ms"] = round(Int, seconds * 1000)
    return facts
end

# ── the program ─────────────────────────────────────────────────────────────

# The calls of the recorded lists of the test package (`precompile/*.txt` in its folder).
function list_calls(package::Module)
    tool = find_loaded(:ProjecturedPrecompile)
    lists = joinpath(pkgdir(package), "precompile")
    calls = String[]
    isdir(lists) || return calls
    for file in sort!(readdir(lists; join = true))
        endswith(file, ".txt") && append!(calls, tool.read_recorded_calls(file))
    end
    return calls
end

function compile_calls!(calls::Vector{String}, package::Module)
    tool = find_loaded(:ProjecturedPrecompile).PrecompileModule
    modules = Dict{Symbol, Module}(nameof(loaded) => loaded for loaded in values(Base.loaded_modules))
    modules[nameof(package)] = package
    resolved = 0
    for call in calls
        tool._compile_recorded_call(package, modules, call) && (resolved += 1)
    end
    return resolved
end

# The source files of the kernel, from the header of its package file: each with the module that
# includes it.
function list_kernel_files!(kernel::Module)
    origin = Base.pkgorigins[Base.PkgId(kernel)]
    cachepath = origin.cachepath::String
    header = Base.parse_cache_header(cachepath)
    repository = dirname(dirname(pkgdir(kernel)))
    NEUTRAL[] = repository
    empty!(FILES)
    for include in header[2][1]
        file = include.filename
        (endswith(file, ".jl") && startswith(file, repository)) || continue
        # The module path counts from the module of `id`: the package file has no module.
        if isempty(include.id.name)
            push!(FILES, TrackedFile(relpath(file, repository), Symbol[], true))
        elseif include.id.name == String(nameof(kernel))
            push!(FILES, TrackedFile(relpath(file, repository), Symbol.(include.modpath), false))
        end
    end
    unique!(file -> file.path, FILES)
    return FILES
end

module_of(modpath) = foldl((m, name) -> getglobal(m, name), modpath; init = KERNEL[])

# The module of an entry of the differ: its module path counts from the module that includes the
# file, and in the package file from the top, where the first name is the kernel.
function module_of_entry(file::TrackedFile, module_path::Vector{Symbol})
    if file.top
        (!isempty(module_path) && first(module_path) === nameof(KERNEL[])) || error("an entry of ", file.path, " outside the kernel module")
        return module_of(module_path[2:end])
    end
    return module_of(vcat(file.modpath, module_path))
end

function prepare!()
    find_fork_functions!()
    seconds = @elapsed Core.eval(Main, Expr(:using, Expr(:., PACKAGE[])))
    println(NAME[], ": the load of ", PACKAGE[], " took ", round(seconds; digits = 1), " s")
    seconds = @elapsed Core.eval(Main, :(using CompilerServer))
    println(NAME[], ": the load of CompilerServer took ", round(seconds; digits = 1), " s")
    Base.invokelatest(prepare_program!)
    return nothing
end

function prepare_program!()
    TESTS[] = getglobal(Main, PACKAGE[])
    DRIVER[] = find_loaded(:ProjecturedKernelTest)
    SERVER[] = getglobal(Main, :CompilerServer)
    KERNEL[] = find_loaded(:ProjecturedKernel)
    if !RECORDING[]
        calls = list_calls(TESTS[])
        seconds = @elapsed resolved = compile_calls!(calls, TESTS[])
        println(NAME[], ": ", length(calls), " recorded calls, ", resolved, " resolve, in ", round(seconds; digits = 1), " s")
    end
    for entry in DRIVER[].list_parts(getglobal(TESTS[], SUITE[]); level = :fast)
        entry.part.name in PARTS && (ENTRIES[entry.part.name] = entry)
    end
    length(ENTRIES) == length(PARTS) || error("the suite ", SUITE[], " lacks the parts ", setdiff(PARTS, keys(ENTRIES)))
    list_kernel_files!(KERNEL[])
    println(NAME[], ": ", length(FILES), " source files of the kernel at ", NEUTRAL[])
    NO_BUFFER[] = find_no_buffer_mode()
    flush(stdout)
    return nothing
end

# ── the apply of a difference ───────────────────────────────────────────────

# Evaluate each top-level expression of the kernel that differs between the folders `base` and
# `target`, in its module, with the place of its file at the neutral path. Answers the counts.
function apply_difference!(base::String, target::String)
    differ = SERVER[].SourceDiff
    files = changed = removed = 0
    for file in FILES
        old = read(joinpath(base, file.path), String)
        new = read(joinpath(target, file.path), String)
        old == new && continue
        files += 1
        found = differ.changed_expressions(old, new, joinpath(NEUTRAL[], file.path))
        removed += length(found.removed)
        for (module_path, expression) in found.changed
            Core.eval(module_of_entry(file, module_path), expression)
            changed += 1
        end
    end
    return (files = files, changed = changed, removed = removed)
end

# The work of a compiler child: apply the difference, compile again the code that it ended, select
# the changes of the session and give them to Julia. Its exit writes the file of changes into
# `out`. It writes its facts to `out/facts.tsv` first.
function write_changes!(out::String, base::String, target::String)
    server = SERVER[]
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    server.changes_begin!(out)
    seconds = @elapsed before = server.changes_stale()
    facts["stale_before"] = length(before)
    facts["stale_scan_ms"] = round(Int, seconds * 1000)
    replaced = PREPARE[] == "parts" ? Base.invokelatest(find_replaced) : Base.IdSet{Any}()
    lacking = PREPARE[] == "parts" ? Base.invokelatest(find_lacking!, facts, out) : Base.IdSet{Any}()
    WORLD_BEFORE[] = Base.get_world_counter()
    seconds = @elapsed applied = Base.invokelatest(apply_difference!, base, target)
    base == target && Base.invokelatest(add_marker!)
    facts["apply_ms"] = round(Int, seconds * 1000)
    facts["files"], facts["changed"], facts["removed"] = applied.files, applied.changed, applied.removed
    add_memory!(facts, "applied_")
    PREPARE[] == "parts" && return write_marked_changes!(out, facts, before, replaced, lacking)
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    seconds = @elapsed again = Base.invokelatest(server.changes_compile_again!, before)
    facts["compile_again_ms"] = round(Int, seconds * 1000)
    facts["compile_ms"] = round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6)
    facts["stale_found"], facts["stale_compiled"] = again.found, again.compiled
    add_memory!(facts, "compiled_")
    modules = Base.invokelatest(server.changes_modules, Any[KERNEL[], TESTS[]])
    seconds = @elapsed selection = Base.invokelatest(server.changes_select, modules, before)
    facts["select_ms"] = round(Int, seconds * 1000)
    facts["file_methods"], facts["file_code"] = length(selection.methods), length(selection.code)
    wrote = Base.invokelatest(server.changes_write!, out, selection)::Bool
    facts["wrote"] = wrote ? 1 : 0
    add_memory!(facts, "selected_")
    write_atomic(joinpath(out, "facts.tsv"), facts_line(facts) * "\n")
    flush(stdout)
    wrote && exit(0)   # the exit of Julia writes the package file of the changes
    ccall(:_exit, Cvoid, (Cint,), 10)
end

# The calls of the records whose method instance has no valid code now: before the apply, the
# calls that the holder has no code for. The facts say why: the instance has no code instance
# (`lacking_no_code`), a valid one with no entry point (`lacking_no_entry`), or only ended ones
# (`lacking_ended`). OUT/lacking.txt lists the calls of the second kind.
function find_lacking!(facts::Dict{String, Int}, out::String)
    world = Base.get_world_counter()
    seen = Base.IdSet{Any}()
    lacking = Base.IdSet{Any}()
    no_entry = String[]
    facts["lacking_no_code"] = facts["lacking_no_entry"] = facts["lacking_ended"] = 0
    for part in PARTS, sig in PART_CALLS[part]
        sig in seen && continue
        push!(seen, sig)
        mi = ccall(:jl_get_compile_hint_specialization, Any, (Any, Csize_t), sig, world)
        (mi isa Core.MethodInstance && !has_valid_code(mi)) || continue
        push!(lacking, sig)
        if !isdefined(mi, :cache)
            facts["lacking_no_code"] += 1
            continue
        end
        ci = mi.cache
        valid = false
        while true
            ci.owner === nothing && ci.max_world == typemax(UInt) && (valid = true)
            isdefined(ci, :next) || break
            ci = ci.next
        end
        facts[valid ? "lacking_no_entry" : "lacking_ended"] += 1
        valid && push!(no_entry, string(mi.def.module, '\t', mi.def.name, '\t', sig))
    end
    write_atomic(joinpath(out, "lacking.txt"), join(no_entry, '\n') * "\n")
    facts["lacking_before"] = length(lacking)
    return lacking
end

# Whether the method instance `mi` has valid code: a code instance of the native compiler for
# the newest world, with an entry point.
function has_valid_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == typemax(UInt) && getfield(ci, :invoke) != C_NULL && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# The way `parts` of a compiler child, after the apply: find each call of the parts whose method
# instance has no valid code, select the changes, and with `--infer-threads` infer these instances.
# Then give the changes to Julia, which sets the mode of a build, and mark the calls. In the mode
# of a build, `precompile` only marks: the exit infers each marked instance that has no inferred
# source in the cache, makes the machine code and writes them into the file. Outside the mode of a
# build, inference keeps the source only with the flag `jl_set_type_infer_preserve_ir`. A check
# with the inference in the mode of a build gave the same time and memory.
function write_marked_changes!(out::String, facts::Dict{String, Int}, before::Vector{Any}, replaced::Base.IdSet{Any},
                               lacking::Base.IdSet{Any})
    server = SERVER[]
    started = time_ns()
    world = Base.get_world_counter()
    lost = Base.IdDict{Any, Bool}()   # each call of the records: whether its instance has no valid code
    stale = Any[]
    marked = Core.MethodInstance[]
    reached = String[]
    facts["reached_parts"] = 0
    for part in PARTS
        count = 0
        for sig in PART_CALLS[part]
            state = get(lost, sig, nothing)
            if state === nothing
                mi = ccall(:jl_get_compile_hint_specialization, Any, (Any, Csize_t), sig, world)
                state = mi isa Core.MethodInstance && !has_valid_code(mi)
                lost[sig] = state
                state && (push!(stale, sig); push!(marked, mi))
            end
            state && !(sig in lacking) && (count += 1)   # the change ended the code of this call
        end
        push!(reached, string(part, '\t', count, '\t', length(PART_CALLS[part])))
        count > 0 && (facts["reached_parts"] += 1)
    end
    write_atomic(joinpath(out, "reached.tsv"), join(reached, '\n') * "\n")
    facts["find_ms"] = round(Int, (time_ns() - started) / 1e6)
    facts["roots"], facts["stale_found"] = length(lost), length(stale)
    facts["count_ms"] = round(Int, 1000 * @elapsed Base.invokelatest(count_ended!, facts, before, replaced))
    COUNT_CONE[] && (facts["cone_ms"] = round(Int, 1000 * @elapsed Base.invokelatest(count_cone!, facts, before, replaced)))
    # The stop: the reached parts above are those of the state after the apply. The child keeps
    # code, and then compiles the calls with no valid code and the members of the list.
    stop = nothing
    if STOP[] || CHECK_STOP[]
        INFER_THREADS[] > 0 || error("--stop and --check-stop need --infer-threads")
        facts["stale_found_before_keep"] = length(stale)
        if STOP[]
            stop, stale, marked = Base.invokelatest(stop_in_child!, facts, replaced)
            facts["stale_found"] = length(stale)
        else
            stop = Base.invokelatest(compute_stop, WORLD_BEFORE[], Base.invokelatest(find_changed, replaced))
            marked = Base.invokelatest(list_cone_to_check, stop, marked)
        end
    end
    modules = Base.invokelatest(server.changes_modules, Any[KERNEL[], TESTS[]])
    seconds = @elapsed selection = Base.invokelatest(server.changes_select, modules, before)
    facts["select_ms"] = round(Int, seconds * 1000)
    facts["file_methods"], facts["file_code"] = length(selection.methods), length(selection.code)
    # the code of old method instances that the selection takes: old bodies that the file carries
    facts["select_old_code"] = Base.invokelatest(count_old_selected, selection.code)
    if INFER_THREADS[] > 0 && !isempty(marked)
        collector = Base.gc_num()
        INFER_GC[] || GC.enable(false)
        started = time_ns()
        ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 1)
        facts["infer_threads_used"] = Base.invokelatest(infer_marked!, marked, INFER_THREADS[])
        ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 0)
        facts["infer_ms"] = round(Int, (time_ns() - started) / 1e6)
        if !INFER_GC[]
            add_memory!(facts, "uncollected_")
            GC.enable(true)
            facts["infer_collect_ms"] = round(Int, 1000 * @elapsed GC.gc())
        end
        facts["infer_gc_ms"] = round(Int, (Base.gc_num().total_time - collector.total_time) / 1e6)
        facts["infer_gc_pauses"] = Base.gc_num().pause - collector.pause
        add_memory!(facts, "inferred_")
    end
    if STOP[]
        started = time_ns()
        more_stale, more = Base.invokelatest(stop_after_inference!, stop, marked, out)
        facts["stop_test_ms"] = round(Int, (time_ns() - started) / 1e6)
        facts["stop_infer_again"] = length(more)
        if !isempty(more)
            append!(stale, more_stale)
            started = time_ns()
            ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 1)
            Base.invokelatest(infer_marked!, more, INFER_THREADS[])
            ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 0)
            facts["stop_infer_again_ms"] = round(Int, (time_ns() - started) / 1e6)
        end
        merge!(facts, stop.counts)
    elseif CHECK_STOP[]
        facts["check_ms"] = round(Int, 1000 * @elapsed Base.invokelatest(check_kept!, facts, stop, out))
    end
    OPT_LEVEL[] >= 0 && server.changes_set_option!(:opt_level, OPT_LEVEL[])
    # The exit makes the machine code on `JULIA_IMAGE_THREADS` threads, by default one for each
    # core of the job; each thread needs memory of its own.
    IMAGE_THREADS[] > 0 && (ENV["JULIA_IMAGE_THREADS"] = string(IMAGE_THREADS[]))
    IMAGE_TIMINGS[] && (ENV["JULIA_IMAGE_TIMINGS"] = "1")
    wrote = Base.invokelatest(server.changes_write!, out, selection)::Bool
    facts["wrote"] = wrote ? 1 : 0
    started = time_ns()
    marks = 0
    for sig in stale
        wrote && precompile(sig) && (marks += 1)
    end
    facts["mark_ms"] = round(Int, (time_ns() - started) / 1e6)
    facts["marked"] = marks
    add_memory!(facts, "selected_")
    write_atomic(joinpath(out, "facts.tsv"), facts_line(facts) * "\n")
    flush(stdout)
    wrote && exit(0)   # the exit of Julia infers the marked instances and writes the file
    ccall(:_exit, Cvoid, (Cint,), 10)
end

# The methods that an edit replaced: dispatch finds another method with the same signature.
function find_replaced()
    found = Base.IdSet{Any}()
    state = SERVER[].changes_method_state
    Base.visit(Core.methodtable) do m
        state(m) === :replaced && push!(found, m)
    end
    return found
end

# The count for a stop of a change at an equal summary: of the method instances whose code the
# apply ended, those of a changed method (`ended_direct`) and those whose ended code holds inlined
# code of a changed method (`ended_inlined`). With a stop, a change that keeps the result type and
# the effects of its methods leaves only these to compile. The count is a lower limit: it does not
# find a caller that got a result from the body of a changed method by constant arguments.
#
# The `edges` of the ended code give an upper limit for one level. Of the ended instances that are
# not of a changed method: `ended_names` name a changed method in any form, `ended_names_instance`
# name a method instance or a code instance of one, so their inference read its result or its
# body, and `ended_names_inlined` are those of them with inlined code of a changed method.
function count_ended!(facts::Dict{String, Int}, before::Vector{Any}, replaced::Base.IdSet{Any})
    known = Base.IdSet{Any}(before)
    changed = Base.IdSet{Any}()
    for m in find_replaced()
        m in replaced || push!(changed, m)
    end
    named = Base.IdDict{Any, Bool}()
    ended = direct = inlined = with_inlined = 0
    names = names_instance = names_inlined = 0
    for mi in SERVER[].changes_stale()
        mi in known && continue
        ended += 1
        has_inlined(mi) && (with_inlined += 1)
        if mi.def in changed
            direct += 1
            continue
        end
        copied = holds_inlined(mi, changed, named)
        copied && (inlined += 1)
        kind = compute_named_kind(mi, changed)
        kind > 0 && (names += 1)
        kind == 2 && (names_instance += 1)
        kind == 2 && copied && (names_inlined += 1)
    end
    facts["changed_methods"] = length(changed)
    facts["ended"], facts["ended_direct"], facts["ended_inlined"] = ended, direct, inlined
    facts["ended_names"], facts["ended_names_instance"], facts["ended_names_inlined"] = names, names_instance, names_inlined
    facts["ended_with_inlined_code"] = with_inlined   # the instances whose ended code holds inlined code of any method
    return nothing
end

# How the `edges` of the ended code of `mi` name a method of `changed`: 2 when an entry is a method
# instance or a code instance of such a method, 1 when an entry is only the method, 0 when no entry
# names one.
function compute_named_kind(mi::Core.MethodInstance, changed::Base.IdSet{Any})
    isdefined(mi, :cache) || return 0
    kind = 0
    ci = mi.cache
    while true
        if ci.owner === nothing && ci.max_world != typemax(UInt) && isdefined(ci, :edges)
            for edge in ci.edges
                edge isa Core.CodeInstance && (edge = Base.get_ci_mi(edge))
                if edge isa Core.MethodInstance
                    edge.def in changed && return 2
                elseif edge isa Method
                    edge in changed && (kind = 1)
                end
            end
        end
        isdefined(ci, :next) || return kind
        ci = ci.next
    end
end

# The count for a stop of a change at an equal summary, over the whole cone: each code instance of
# the native compiler that the apply ended, with or without machine code. It reads only what Julia
# stores now, and it takes each summary as equal. A method instance of the cone needs new code when
# its ended code
#
# - names a method instance or a code instance of a changed method (`cone_names_changed`), or
# - names code of the cone, or of a changed method, that the compiler can run at compile time
#   (`cone_names_foldable`): the value of such a run can be in the caller, and each function of the
#   cone can give another value now, or
# - holds a copy of code of a method instance that needs new code.
#
# The first two give `cone_first`. Three limits follow for the third rule. `cone_needs` takes a copy
# from the debug information, with a method instance as it is named and a method only when it is a
# changed method. `cone_needs_by_method` takes a named method as each of its instances.
# `cone_needs_by_source` does not read the debug information: a caller holds a copy when it names a
# method instance that needs new code and that has stored source. The facts `ended_needs...` are the
# same three numbers over the method instances of `count_ended!` only.
function count_cone!(facts::Dict{String, Int}, before::Vector{Any}, replaced::Base.IdSet{Any})
    first = WORLD_BEFORE[]
    changed = Base.IdSet{Any}()
    for m in find_replaced()
        m in replaced || push!(changed, m)
    end
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    code = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    callers = Core.MethodInstance[]
    foldable = Base.IdSet{Any}()   # the code that the compiler can run, and its method instances
    sourced = Base.IdSet{Any}()    # the method instances with stored source
    cone_code = cone_foldable = cone_changed = 0
    for m in methods
        of_changed = m in changed
        for mi in Base.specializations(m)
            list = list_code(mi, first, of_changed)
            isempty(list) && continue
            code[mi] = list
            if of_changed
                cone_changed += 1
            else
                push!(callers, mi)
                cone_code += length(list)
            end
            for ci in list
                if can_fold(ci)
                    push!(foldable, ci)
                    push!(foldable, mi)
                    of_changed || (cone_foldable += 1)
                end
                has_source(ci) && push!(sourced, mi)
            end
        end
    end
    targets = Base.IdDict{Any, Vector{Any}}()   # the method instances that each caller names
    needs = Base.IdSet{Any}()
    names_changed = names_foldable = 0
    for mi in callers
        list = Any[]
        of_changed = of_foldable = false
        for ci in code[mi]
            isdefined(ci, :edges) || continue
            for edge in ci.edges
                if edge isa Core.CodeInstance
                    edge in foldable && (of_foldable = true)
                    edge = Base.get_ci_mi(edge)
                elseif edge isa Core.MethodInstance
                    edge in foldable && (of_foldable = true)
                else
                    continue
                end
                edge.def in changed && (of_changed = true)
                push!(list, edge)
            end
        end
        targets[mi] = list
        of_changed && (names_changed += 1)
        of_foldable && (names_foldable += 1)
        (of_changed || of_foldable) && push!(needs, mi)
    end
    facts["cone_code"], facts["cone_instances"], facts["cone_changed"] = cone_code, length(callers), cone_changed
    facts["cone_foldable"] = cone_foldable
    facts["cone_names_changed"], facts["cone_names_foldable"], facts["cone_first"] = names_changed, names_foldable, length(needs)
    exact = close_copies!(copy(needs), callers, code, changed, false)
    by_method = close_copies!(copy(needs), callers, code, changed, true)
    by_source = close_sources!(copy(needs), callers, targets, sourced)
    facts["cone_needs"], facts["cone_needs_by_method"], facts["cone_needs_by_source"] = length(exact), length(by_method), length(by_source)
    known = Base.IdSet{Any}(before)
    ended_exact = ended_by_method = ended_by_source = 0
    for mi in SERVER[].changes_stale()
        (mi in known || mi.def in changed) && continue
        mi in exact && (ended_exact += 1)
        mi in by_method && (ended_by_method += 1)
        mi in by_source && (ended_by_source += 1)
    end
    facts["ended_needs"], facts["ended_needs_by_method"], facts["ended_needs_by_source"] = ended_exact, ended_by_method, ended_by_source
    return nothing
end

# The code instances of the native compiler of `mi`: each one when `each`, or only those whose last
# valid world is `first` or later and not open.
function list_code(mi::Core.MethodInstance, first::UInt, each::Bool)
    found = Core.CodeInstance[]
    isdefined(mi, :cache) || return found
    ci = mi.cache
    while true
        ci.owner === nothing && (each || first <= ci.max_world < typemax(UInt)) && push!(found, ci)
        isdefined(ci, :next) || return found
        ci = ci.next
    end
end

# Whether the effects of `ci` let the compiler run it, or interpret its code, at compile time: the
# test of `_concrete_eval_eligible` of the compiler.
can_fold(ci::Core.CodeInstance) = Base.Compiler.is_foldable(Base.Compiler.decode_effects(ci.ipo_purity_bits), true)

# Whether `ci` has stored source, which a caller can copy.
function has_source(ci::Core.CodeInstance)
    isdefined(ci, :inferred) || return false
    inferred = ci.inferred
    return inferred isa String || inferred isa Core.CodeInfo
end

# Add to `needs` each method instance of `callers` whose ended code holds inlined code of a method
# instance of `needs` or of a method of `changed`, until no one joins. With `by_method`, inlined
# code that names a method counts for each instance of that method in `needs`.
function close_copies!(needs::Base.IdSet{Any}, callers::Vector{Core.MethodInstance}, code::Base.IdDict{Any, Vector{Core.CodeInstance}},
                       changed::Base.IdSet{Any}, by_method::Bool)
    methods = Base.IdSet{Any}(changed)
    if by_method
        for mi in needs
            push!(methods, mi.def)
        end
    end
    while true
        memo = Base.IdDict{Any, Bool}()
        added = 0
        for mi in callers
            mi in needs && continue
            holds_copy(code[mi], needs, changed, methods, memo) || continue
            push!(needs, mi)
            by_method && push!(methods, mi.def)
            added += 1
        end
        added == 0 && return needs
    end
end

function holds_copy(list::Vector{Core.CodeInstance}, needs::Base.IdSet{Any}, changed::Base.IdSet{Any}, methods::Base.IdSet{Any},
                    memo::Base.IdDict{Any, Bool})
    for ci in list
        isdefined(ci, :debuginfo) || continue
        for edge in ci.debuginfo.edges
            edge isa Core.DebugInfo && names_needed(edge, needs, changed, methods, memo) && return true
        end
    end
    return false
end

# Whether the debug information `info`, or that of code inlined into it, is of a method instance of
# `needs`, of an instance of a method of `changed`, or of a method of `methods`. `memo` keeps the
# answer for each object.
function names_needed(info::Core.DebugInfo, needs::Base.IdSet{Any}, changed::Base.IdSet{Any}, methods::Base.IdSet{Any},
                      memo::Base.IdDict{Any, Bool})
    known = get(memo, info, nothing)
    known === nothing || return known
    memo[info] = false   # a cycle ends here
    def = info.def
    found = def isa Core.MethodInstance ? (def in needs || def.def in changed) : def in methods
    found || (info.linetable isa Core.DebugInfo && (found = names_needed(info.linetable, needs, changed, methods, memo)))
    if !found
        for edge in info.edges
            edge isa Core.DebugInfo && names_needed(edge, needs, changed, methods, memo) && (found = true; break)
        end
    end
    memo[info] = found
    return found
end

# Add to `needs` each method instance of `callers` that names a method instance of `needs` with
# stored source, until no one joins.
function close_sources!(needs::Base.IdSet{Any}, callers::Vector{Core.MethodInstance}, targets::Base.IdDict{Any, Vector{Any}},
                        sourced::Base.IdSet{Any})
    while true
        added = 0
        for mi in callers
            mi in needs && continue
            for target in targets[mi]
                target in needs && target in sourced || continue
                push!(needs, mi)
                added += 1
                break
            end
        end
        added == 0 && return needs
    end
end

# Whether an ended code instance of `mi` holds inlined code of any method.
function has_inlined(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world != typemax(UInt) && isdefined(ci, :debuginfo) && !isempty(ci.debuginfo.edges) && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# Whether an ended code instance of `mi` holds inlined code of a method of `changed`.
function holds_inlined(mi::Core.MethodInstance, changed::Base.IdSet{Any}, named::Base.IdDict{Any, Bool})
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world != typemax(UInt) && isdefined(ci, :debuginfo) &&
            names_method(ci.debuginfo, changed, named) && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# Whether the debug information `info`, or that of code inlined into it, is of a method of
# `changed`. `named` keeps the answer for each object: inlined code shares its debug information.
function names_method(info::Core.DebugInfo, changed::Base.IdSet{Any}, named::Base.IdDict{Any, Bool})
    known = get(named, info, nothing)
    known === nothing || return known
    named[info] = false   # a cycle ends here
    def = info.def
    def isa Core.MethodInstance && (def = def.def)
    found = def in changed
    found || (info.linetable isa Core.DebugInfo && (found = names_method(info.linetable, changed, named)))
    if !found
        for edge in info.edges
            edge isa Core.DebugInfo && names_method(edge, changed, named) && (found = true; break)
        end
    end
    named[info] = found
    return found
end

# C3 of the probe H7: infer the marked method instances on `count` threads of this process before
# its exit. In the mode of a build, inference keeps the source of each instance in the cache, so
# the exit finds it there and only makes the machine code. Answers the count of the threads that
# inferred. The work of a thread is a value of `InferWork`, not a closure: the file of a child holds
# the closures that the child runs, and the load refuses a closure whose source names the type of
# another closure, because Julia makes that type after the last `require`.
function infer_marked!(marked::Vector{Core.MethodInstance}, count::Int)
    if Threads.nthreads() == 1
        answer = ccall(ADD_THREADS[], Cint, (Int16, Int16), count, 0)
        answer == 0 || error("jl_start_more_threads answers $(answer)")
    end
    work = InferWork(marked, Threads.Atomic{Int}(1), Threads.Atomic{Int}(0), Base.get_world_counter())
    tasks = Task[]
    for _ in 1:count
        task = Task(work)
        task.sticky = false
        schedule(task)
        push!(tasks, task)
    end
    for task in tasks
        wait(task)
    end
    return work.used[]
end

struct InferWork
    marked::Vector{Core.MethodInstance}
    next::Threads.Atomic{Int}
    used::Threads.Atomic{Int}
    world::UInt
end

# One interpreter for each instance, as the JIT has: an interpreter keeps the local results of
# each inference that it ran.
function (work::InferWork)()
    counted = false
    while true
        index = Threads.atomic_add!(work.next, 1)
        index > length(work.marked) && break
        counted || (Threads.atomic_add!(work.used, 1); counted = true)
        interpreter = Base.Compiler.NativeInterpreter(work.world)
        Base.Compiler.typeinf_ext(interpreter, work.marked[index], Base.Compiler.SOURCE_MODE_GET_SOURCE)
    end
    return nothing
end

# A compiler child whose base and target are one folder prepares the code of the parts in its
# holder: it marks the calls of the records. A file of changes needs one changed method, so the
# child adds this one to the test package. Its body names no global name: the load of a file
# refuses a method of the file whose source names a binding that changed after the last `require`.
add_marker!() = Core.eval(TESTS[], :(holder_tree_prepared() = 0))

# Resolve the calls of the record of each part: the lines `precompile(Tuple{...})` of DIR/PART.jl.
function read_part_calls!(folder::String)
    tool = find_loaded(:ProjecturedPrecompile).PrecompileModule
    modules = Dict{Symbol, Module}(nameof(loaded) => loaded for loaded in values(Base.loaded_modules))
    modules[nameof(TESTS[])] = TESTS[]
    failed = 0
    for part in PARTS
        calls = PART_CALLS[part] = Any[]
        for line in eachline(joinpath(folder, part * ".jl"))
            at = findfirst("precompile(", line)
            at === nothing && continue
            try
                expression = Meta.parse(line[first(at):end])
                push!(calls, Core.eval(TESTS[], tool._insert_call_modules(expression.args[2], modules)))
            catch
                failed += 1
            end
        end
    end
    println(NAME[], ": the records of the parts have ", sum(length, values(PART_CALLS)), " calls; ", failed, " do not resolve")
    flush(stdout)
    return nothing
end

# ── the record of the calls of each part (the probe H7) ─────────────────────

function record_part_child(name::String, out::String)
    code = Cint(1)
    try
        ccall(:jl_gc_enable, Cint, (Cint,), 1)
        ccall(ADD_THREADS[], Cint, (Int16, Int16), FORK_THREADS[1], FORK_THREADS[2])
        redirect_stdout(open("/dev/null", "w"))
        redirect_stderr(open("/dev/null", "w"))
        trace = joinpath(out, name * ".jl")
        start_trace!(trace)
        Base.cumulative_compile_timing(true)
        compile_before = Base.cumulative_compile_time_ns()[1]
        started = time_ns()
        entry = ENTRIES[name]
        record = DRIVER[].run_part(entry.part; suite = entry.suite)
        facts = Dict{String, Int}("part_ms" => round(Int, (time_ns() - started) / 1e6),
                                  "compile_ms" => round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6),
                                  "pass" => record.pass, "fail" => record.fail, "error" => record.error)
        facts["traced"] = isfile(trace) ? count(line -> occursin("precompile(", line), eachline(trace)) : -1
        add_memory!(facts, "end_")
        write_atomic(joinpath(out, name * ".tsv"), string("part=", name, "\tresult=", record.result, "\t", facts_line(facts), "\n"))
        code = Cint(0)
    catch failure
        try
            write_atomic(joinpath(out, name * ".tsv"), string("part=", name, "\tresult=failed\treason=",
                                                              replace(sprint(showerror, failure), r"\s+" => " "), "\n"))
        catch
        end
    end
    ccall(:_exit, Cvoid, (Cint,), code)
end

function run_record(out::String, jobs::Int)
    mkpath(out)
    GC.gc(true)
    GC.enable(false)
    started = time()
    running = Set{Cint}()
    status = Ref{Cint}(0)
    for name in PARTS
        while length(running) >= jobs
            pid = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), -1, status, 0)
            pid > 0 && delete!(running, pid)
        end
        flush(stdout)
        pid = ccall(:fork, Cint, ())
        if pid == 0
            start_fork!()
            record_part_child(name, out)
        end
        push!(running, pid)
    end
    while !isempty(running)
        pid = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), -1, status, 0)
        pid > 0 && delete!(running, pid)
    end
    println("the record of ", length(PARTS), " parts took ", round(time() - started; digits = 1), " s")
    for name in PARTS
        path = joinpath(out, name * ".tsv")
        println(isfile(path) ? strip(read(path, String)) : string("part=", name, "\tno record"))
    end
    return nothing
end

# Link the objects of the file of changes in `out` in a new Julia process. Answers the seconds.
function link_changes(out::String)
    objects = joinpath(out, "Changes.o.a")
    isfile(objects) || return 0.0
    julia = joinpath(Sys.BINDIR, "julia")
    code = "Base.Linking.link_image(ARGS[1], ARGS[2])"
    command = string(Base.shell_escape(julia), " --startup-file=no -e ", Base.shell_escape(code), " ",
                     Base.shell_escape(objects), " ", Base.shell_escape(joinpath(out, "Changes.so")))
    seconds = @elapsed status = ccall(:system, Cint, (Cstring,), command)
    return status == 0 ? seconds : -1.0
end

# The stock loader puts the root module of each package file that it restores into the list of the
# loaded modules, so a later package file can name it as a requirement. A holder does it for the
# file of changes that it loads (the run H2).
function register_changes_module!(mod::Module)
    key = Base.PkgId(mod, String(nameof(mod)))
    @lock Base.require_lock begin
        push!(Base.loaded_modules_order, mod)
        push!(get!(Vector{Module}, Base.loaded_precompiles, key), mod)
    end
    return nothing
end

function load_changes!(out::String)
    server = SERVER[]
    GC.enable(true)
    facts = add_memory!(Dict{String, Int}(), "before_")
    Base.cumulative_compile_timing(true)
    compile_before = Base.cumulative_compile_time_ns()[1]
    started = time_ns()
    # Julia refuses a package file whose level of optimization is not the level of the process. A
    # file that a child made with `--opt-level` loads with that level set for the time of the load.
    level = Int(Base.JLOptions().opt_level)
    OPT_LEVEL[] >= 0 && server.changes_set_option!(:opt_level, OPT_LEVEL[])
    world = Base.get_world_counter()
    replaced = STOP[] ? Base.invokelatest(find_replaced) : Base.IdSet{Any}()
    restored = try
        Base.invokelatest(server.changes_restore, out)
    finally
        OPT_LEVEL[] >= 0 && server.changes_set_option!(:opt_level, level)
    end
    restored === nothing && error("the folder ", out, " has no file of changes")
    counts = if STOP[]
        Base.invokelatest(install_with_stop!, facts, restored, world, replaced, out)
    else
        Base.invokelatest(server.changes_install_restored!, restored)
    end
    facts["load_us"] = round(Int, (time_ns() - started) / 1000)
    register_changes_module!((restored[1]::Vector{Any})[end]::Module)
    facts["load_compile_ms"] = round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6)
    facts["file_code"], facts["file_code_valid"], facts["file_methods"] = counts.code, counts.valid, counts.methods
    facts["file_code_traced"] = Base.invokelatest(count_traced, restored[3]::Vector{Any})
    Base.invokelatest(note_old_code!, facts)
    facts["file_old_code"] = Base.invokelatest(count_old_file_code, world)
    add_memory!(facts, "loaded_")
    freeze!(facts)
    add_memory!(facts, "after_")
    return facts
end

# ── the count of old bodies ─────────────────────────────────────────────────
#
# An old method instance is a method instance of a method that an edit replaced: dispatch finds
# another method with the same signature. Ended code is a code instance whose last world is closed.
# Both hold a body from before an edit. A change of the sample changes no result, so a test part
# can not tell an old body from a new body: these counts find one. At the end of each load, a
# holder notes each code instance of each old method instance, and each ended code instance with no
# pointer of the call, with its pointer of the call and its entry. A part counts at its end the
# noted code instances that got another pointer or entry, and the code instances of old method
# instances that it made. A holder counts the code instances of old method instances that a loaded
# file carries.

const OLD_METHODS = Ref(Base.IdSet{Any}())
const OLD_CODE = Ref(Base.IdDict{Any, Tuple{UInt, UInt}}())   # each noted code instance: its pointer of the call and its entry

# The pointer of the call of a code instance with a constant result: a call of it returns the
# constant and compiles no body.
get_constant_call() = UInt(unsafe_load(cglobal(:jl_fptr_const_return_addr, Ptr{Cvoid})))

get_call_and_entry(ci::Core.CodeInstance) = (UInt(getfield(ci, :invoke)), UInt(getfield(ci, :specptr)))

# The note of one method: whether it is old, and the code instances to note.
struct NoteOldCode
    state::Any   # `changes_method_state` of the server
    methods::Base.IdSet{Any}
    code::Base.IdDict{Any, Tuple{UInt, UInt}}
end

function (note::NoteOldCode)(m::Method)
    old = note.state(m) === :replaced
    old && push!(note.methods, m)
    for mi in Base.specializations(m)
        isdefined(mi, :cache) || continue
        ci = mi.cache
        while true
            if ci.owner === nothing && (old || (ci.max_world != typemax(UInt) && getfield(ci, :invoke) == C_NULL))
                note.code[ci] = get_call_and_entry(ci)
            end
            isdefined(ci, :next) || break
            ci = ci.next
        end
    end
    return nothing
end

# Note the old methods, each code instance of their method instances, and each ended code instance
# with no pointer of the call.
function note_old_code!(facts::Dict{String, Int})
    started = time_ns()
    note = NoteOldCode(SERVER[].changes_method_state, Base.IdSet{Any}(), Base.IdDict{Any, Tuple{UInt, UInt}}())
    Base.visit(note, Core.methodtable)
    OLD_METHODS[], OLD_CODE[] = note.methods, note.code
    facts["old_methods"], facts["old_code"] = length(note.methods), length(note.code)
    facts["old_note_us"] = round(Int, (time_ns() - started) / 1000)
    return nothing
end

# The old bodies that this process made or compiled after the note:
# - `old_code_new`: code instances of old method instances that it made, with a pointer of the call;
# - `old_code_inferred`: those that it made with no pointer of the call: an inference took the old
#   method as a callee, and no call ran the code;
# - `old_code_compiled`: noted code instances that got another pointer of the call or entry;
# - `old_code_constant`: those of them that got the call of a constant result.
# `old_code_new` and `old_code_compiled` count an old body that this process compiled.
function count_old_bodies!(facts::Dict{String, Int})
    new = inferred = 0
    for m in OLD_METHODS[], mi in Base.specializations(m), ci in list_code(mi, UInt(0), true)
        haskey(OLD_CODE[], ci) && continue
        if get_call_and_entry(ci) == (UInt(0), UInt(0))
            inferred += 1
        else
            new += 1
            describe_old_body("new", ci)
        end
    end
    constant = get_constant_call()
    compiled = constants = 0
    for (ci, noted) in OLD_CODE[]
        now = get_call_and_entry(ci)
        now == noted && continue
        if now[1] == constant
            constants += 1
        else
            compiled += 1
            describe_old_body("compiled", ci)
        end
    end
    facts["old_code_new"], facts["old_code_inferred"] = new, inferred
    facts["old_code_compiled"], facts["old_code_constant"] = compiled, constants
    return nothing
end

# A line in the log of the part on an old body that the part compiled: its method instance, its
# worlds, the world of the process, its result type, and whether it has a constant result, source
# and machine code.
function describe_old_body(kind::String, ci::Core.CodeInstance)
    println("old body\t", kind, "\t", Base.get_ci_mi(ci), "\t", ci.min_world, ":",
            ci.max_world == typemax(UInt) ? "open" : string(ci.max_world), "\tworld ", Base.get_world_counter(),
            "\t", ci.rettype, isdefined(ci, :rettype_const) ? " constant" : "", has_source(ci) ? " source" : "",
            UInt(getfield(ci, :specptr)) != 0 ? " machine" : "")
    return nothing
end

# The code instances of `code` whose method instance is of a method that an edit replaced.
function count_old_selected(code)
    old = find_replaced()
    count = 0
    for x in code
        (x isa Core.CodeInstance && Base.get_ci_mi(x).def in old) && (count += 1)
    end
    return count
end

# The code instances of old method instances that a load added: their first world is after `world`,
# the world before the load. These are old bodies that the loaded file carries. The list of the
# restore holds only the code of the method instances of the file, so the count walks the old
# method instances, which also finds code of a method instance of another image.
function count_old_file_code(world::UInt)
    count = 0
    for m in OLD_METHODS[], mi in Base.specializations(m), ci in list_code(mi, UInt(0), true)
        ci.min_world > world || continue
        count += 1
        println(NAME[], ": old code of the file\t", mi, "\t", ci.min_world, ":",
                ci.max_world == typemax(UInt) ? "open" : string(ci.max_world), "\t", ci.rettype,
                isdefined(ci, :rettype_const) ? " constant" : "", has_source(ci) ? " source" : "",
                UInt(getfield(ci, :specptr)) != 0 ? " machine" : "")
    end
    return count
end

# ── a part ──────────────────────────────────────────────────────────────────

# The work of the fork of a part. It does not return.
function run_part_child(name::String, result::String, log::String)
    code = Cint(1)
    try
        fd = @ccall open(log::Cstring, (O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC)::Cint; 0o644::Cint)::Cint
        fd >= 0 || error("the part can not open ", log)
        ccall(:dup2, Cint, (Cint, Cint), fd, 1)
        ccall(:dup2, Cint, (Cint, Cint), fd, 2)
        ccall(:close, Cint, (Cint,), fd)
        redirect_stdout(open_standard(1))
        redirect_stderr(open_standard(2))
        ccall(:jl_gc_enable, Cint, (Cint,), 1)
        answer = ccall(ADD_THREADS[], Cint, (Int16, Int16), FORK_THREADS[1], FORK_THREADS[2])
        answer == 0 || error("jl_start_more_threads answers $(answer)")
        entry = ENTRIES[name]
        started = time_ns()
        record = DRIVER[].run_part(entry.part; suite = entry.suite)
        ended = time_ns()
        facts = add_memory!(Dict{String, Int}(), "end_")
        facts["pid"] = Int(getpid())
        facts["started_ns"], facts["ended_ns"] = Int(started), Int(ended)
        facts["pass"], facts["fail"], facts["error"], facts["broken"] = record.pass, record.fail, record.error, record.broken
        facts["compile_ms"] = round(Int, record.compile_seconds * 1000)
        facts["gc_ms"] = round(Int, record.gc_seconds * 1000)
        facts["seconds_ms"] = round(Int, record.seconds * 1000)
        facts["peak_bytes"] = record.peak_bytes
        count_old_bodies!(facts)
        write_atomic(result, string("part=", name, "\tholder=", NAME[], "\tresult=", record.result, "\t", facts_line(facts), "\n"))
        code = Cint(0)
    catch failure
        text = string("the part failed: ", sprint(showerror, failure, catch_backtrace()), "\n")
        ccall(:write, Cssize_t, (Cint, Cstring, Csize_t), 2, text, ncodeunits(text))
        try
            write_atomic(result, string("part=", name, "\tholder=", NAME[], "\tresult=failed\n"))
        catch
        end
    end
    ccall(:_exit, Cvoid, (Cint,), code)
end

# Run the part `name` one time in this process, with standard streams of the type that a fork
# has, so that this process has the code of the output of a fork (the probe H3).
function warm_output!(name::String)
    streams = (open("/dev/null", "w"), open("/dev/null", "w"))
    before = (stdout, stderr)
    Base._redirect_io_global(streams[1], 1)
    Base._redirect_io_global(streams[2], 2)
    try
        entry = ENTRIES[name]
        DRIVER[].run_part(entry.part; suite = entry.suite)
    finally
        Base._redirect_io_global(before[1], 1)
        Base._redirect_io_global(before[2], 2)
        foreach(close, streams)
    end
    return nothing
end

# ── the holder ──────────────────────────────────────────────────────────────

function handle_request(words::Vector{String}, listener::Cint, connection::Cint)
    kind = words[1]
    if kind == "holder"
        socket, name = words[2], words[3]
        below = listen_at(socket)
        flush(stdout)
        pid = ccall(:fork, Cint, ())
        if pid == 0
            start_fork!(listener, connection)
            NAME[] = name
            serve_requests(below)
            ccall(:_exit, Cvoid, (Cint,), 0)
        end
        ccall(:close, Cint, (Cint,), below)
        return string("status=ok\tpid=", pid)
    elseif kind == "compile"
        out, base, target = words[2], words[3], words[4]
        mkpath(out)
        flush(stdout)
        started = time_ns()
        pid = ccall(:fork, Cint, ())
        if pid == 0
            start_fork!(listener, connection)
            try
                write_changes!(out, base, target)
            catch failure
                println("compiler child of ", NAME[], " failed: ", sprint(showerror, failure, catch_backtrace()))
                flush(stdout)
            end
            ccall(:_exit, Cvoid, (Cint,), 1)
        end
        PENDING[pid] = (connection, started, out)
        return ""                                    # the answer comes when the child ends
    elseif kind == "load"
        facts = Base.invokelatest(load_changes!, words[2])
        return string("status=ok\t", facts_line(facts))
    elseif kind == "run"
        name, result, log = words[2], words[3], words[4]
        haskey(ENTRIES, name) || return string("status=failed\treason=no part ", name)
        flush(stdout)
        pid = ccall(:fork, Cint, ())
        if pid == 0
            start_fork!(listener, connection)
            run_part_child(name, result, log)
        end
        return string("status=ok\tpid=", pid)
    elseif kind == "memory"
        return string("status=ok\tpid=", getpid(), "\t", facts_line(add_memory!(Dict{String, Int}(), "")))
    elseif kind == "stop"
        return "status=ok"
    end
    return string("status=failed\treason=the request ", kind, " is not known")
end

function serve_requests(listener::Cint)
    println(NAME[], ": the holder ", getpid(), " waits")
    flush(stdout)
    while true
        reap_children!()
        wait_readable(listener, isempty(PENDING) ? 200 : 10) || continue
        connection = ccall(:accept4, Cint, (Cint, Ptr{Cvoid}, Ptr{Cvoid}, Cint), listener, C_NULL, C_NULL, SOCK_CLOEXEC)
        connection < 0 && continue
        words = String.(split(read_line(connection), '\t'))
        answer = try
            Base.invokelatest(handle_request, words, listener, connection)::String
        catch failure
            string("status=failed\treason=", replace(sprint(showerror, failure), r"\s+" => " "))
        end
        isempty(answer) && continue                  # a compiler child runs: its end answers
        write_text(connection, answer * "\n")
        ccall(:close, Cint, (Cint,), connection)
        println(NAME[], ": ", join(words, ' '), " -> ", first(answer, 300))
        flush(stdout)
        words[1] == "stop" && break
    end
    return nothing
end

function serve(socket::String)
    for signature in (Tuple{typeof(run_part_child), String, String, String}, Tuple{typeof(handle_request), Vector{String}, Cint, Cint},
                      Tuple{typeof(serve_requests), Cint}, Tuple{typeof(load_changes!), String},
                      Tuple{typeof(write_changes!), String, String, String}, Tuple{typeof(apply_difference!), String, String},
                      Tuple{typeof(start_fork!), Cint, Cint}, Tuple{typeof(open_standard), Int}, Tuple{typeof(add_memory!), Dict{String, Int}, String},
                      Tuple{typeof(facts_line), Dict{String, Int}}, Tuple{typeof(write_atomic), String, String},
                      Tuple{typeof(register_changes_module!), Module}, Tuple{typeof(link_changes), String},
                      Tuple{typeof(empty_leaf_cache!)}, Tuple{typeof(count_leaf_entries)},
                      Tuple{typeof(reap_children!)}, Tuple{typeof(answer_compile!), Cint, Cint, Vector{Int}},
                      Tuple{typeof(write_marked_changes!), String, Dict{String, Int}, Vector{Any}, Base.IdSet{Any}, Base.IdSet{Any}},
                      Tuple{typeof(find_lacking!), Dict{String, Int}, String},
                      Tuple{typeof(count_ended!), Dict{String, Int}, Vector{Any}, Base.IdSet{Any}}, Tuple{typeof(find_replaced)},
                      Tuple{typeof(has_valid_code), Core.MethodInstance}, Tuple{typeof(count_traced), Vector{Any}},
                      Tuple{typeof(note_old_code!), Dict{String, Int}}, Tuple{typeof(count_old_bodies!), Dict{String, Int}},
                      Tuple{typeof(count_old_file_code), UInt})
        precompile(signature)
    end
    if STOP[]
        for signature in HOLDER_STOP_CALLS
            precompile(signature)
        end
    end
    server = SERVER[]
    precompile(server.changes_restore, (String,))
    precompile(server.changes_install_restored!, (Core.SimpleVector,))
    precompile(server.changes_install!, (Module,))
    seconds = @elapsed warm_output!(WARM[])
    println(NAME[], ": the holder ran ", WARM[], " with the streams of a fork in ", round(seconds; digits = 2), " s")
    facts = add_memory!(Dict{String, Int}(), "before_")
    note_old_code!(facts)
    GC.gc(true)
    freeze!(facts)
    add_memory!(facts, "after_")
    println(NAME[], ": ", facts_line(facts))
    listener = listen_at(socket)
    serve_requests(listener)
    return nothing
end

# ── the trial of the reach ──────────────────────────────────────────────────

struct Candidate
    file::Int
    lines::UnitRange{Int}
    module_path::Vector{Symbol}
    name::String
    body_line::Int          # the line of the first statement of the body, or 0
    body_head::String       # the head of that statement
    expression::Any
end

function list_candidates()
    differ = SERVER[].SourceDiff
    found = Candidate[]
    for (index, file) in enumerate(FILES)
        place = joinpath(NEUTRAL[], file.path)
        for entry in differ.file_entries(read(place, String), place)
            differ.entry_kind(entry.expr) === :method || continue
            file.top && (isempty(entry.module_path) || first(entry.module_path) !== nameof(KERNEL[])) && continue
            definition = differ.definition(entry.expr)
            body_line, body_head = 0, ""
            if definition isa Expr && definition.head in (:function, :(=)) && length(definition.args) >= 2 &&
               definition.args[2] isa Expr && definition.args[2].head === :block
                # The body starts with the line of the signature: the first statement has the last
                # line node before it.
                body = definition.args[2].args
                at = findfirst(a -> !(a isa LineNumberNode), body)
                if at !== nothing && at > 1 && body[at - 1] isa LineNumberNode
                    body_line = body[at - 1].line
                    statement = body[at]
                    body_head = statement isa Expr ? string(statement.head) : string(typeof(statement))
                end
            end
            name = something(differ.defined_name(entry.expr), Symbol("?"))
            push!(found, Candidate(index, entry.lines, entry.module_path, string(name), body_line, body_head, entry.expr))
        end
    end
    return found
end

function start_trace!(path::String)
    text = Ptr{UInt8}(Libc.malloc(sizeof(path) + 1))
    unsafe_copyto!(text, pointer(path), sizeof(path))
    unsafe_store!(text + sizeof(path), 0x00)
    unsafe_store!(Ptr{Ptr{UInt8}}(Ptr{UInt8}(cglobal(:jl_options)) + fieldoffset(Base.JLOptions, TRACE_FIELD)), text)
    return nothing
end

# The work of the copy for one candidate. It does not return.
function measure_reach(candidate::Candidate, before::Base.IdSet{Any}, result::String, trace::String)
    code = Cint(1)
    try
        file = FILES[candidate.file]
        # The candidate `none` evaluates nothing: the base of the trace.
        eval_us = candidate.name == "none" ? 0 :
                  round(Int, 1e6 * @elapsed Core.eval(module_of_entry(file, candidate.module_path), candidate.expression))
        stale = count(mi -> !(mi in before), Base.invokelatest(SERVER[].changes_stale))
        text = string(file.path, "\t", first(candidate.lines), "\t", last(candidate.lines), "\t", join(vcat(file.modpath, candidate.module_path), '.'),
                      "\t", candidate.name, "\t", candidate.body_line, "\t", candidate.body_head, "\t", stale, "\t", eval_us)
        if !isempty(trace)
            ccall(:jl_gc_enable, Cint, (Cint,), 1)
            ccall(ADD_THREADS[], Cint, (Int16, Int16), FORK_THREADS[1], FORK_THREADS[2])
            redirect_stdout(open("/dev/null", "w"))
            redirect_stderr(open("/dev/null", "w"))
            start_trace!(trace)
            Base.cumulative_compile_timing(true)
            compile_before = Base.cumulative_compile_time_ns()[1]
            started = time_ns()
            counts = [0, 0, 0]
            for name in PARTS
                entry = ENTRIES[name]
                record = DRIVER[].run_part(entry.part; suite = entry.suite)
                counts .+= (record.pass, record.fail, record.error)
            end
            parts_ms = round(Int, (time_ns() - started) / 1e6)
            compile_ms = round(Int, (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e6)
            traced = isfile(trace) ? count(line -> startswith(line, "precompile("), eachline(trace)) : -1
            text = string(text, "\t", counts[1], "\t", counts[2], "\t", counts[3], "\t", traced, "\t", compile_ms, "\t", parts_ms)
        end
        write_atomic(result, text * "\n")
        code = Cint(0)
    catch failure
        try
            write_atomic(result, string(FILES[candidate.file].path, "\t", first(candidate.lines), "\tfailed\t",
                                        replace(sprint(showerror, failure), r"\s+" => " "), "\n"))
        catch
        end
    end
    ccall(:_exit, Cvoid, (Cint,), code)
end

function run_reach(out::String, jobs::Int, places::Vector{String})
    mkpath(out)
    candidates = list_candidates()
    if !isempty(places)
        wanted = Set(places)
        filter!(c -> string(FILES[c.file].path, ":", first(c.lines)) in wanted, candidates)
        "none" in wanted && pushfirst!(candidates, Candidate(1, 0:0, Symbol[], "none", 0, "", nothing))
    end
    println(length(candidates), " method definitions")
    before = Base.IdSet{Any}(SERVER[].changes_stale())
    println(length(before), " specializations are stale before the trial")
    GC.gc(true)
    GC.enable(false)
    trace = !isempty(places)
    running = Dict{Cint, Int}()
    next = 1
    done = 0
    started = time()
    flush(stdout)
    while next <= length(candidates) || !isempty(running)
        while next <= length(candidates) && length(running) < jobs
            result = joinpath(out, string("candidate-", next, ".tsv"))
            trace_path = trace ? joinpath(out, string("trace-", next, ".jl")) : ""
            pid = ccall(:fork, Cint, ())
            if pid == 0
                start_fork!()
                measure_reach(candidates[next], before, result, trace_path)
            end
            running[pid] = next
            next += 1
        end
        status = Ref{Cint}(0)
        pid = ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), -1, status, 0)
        pid > 0 && pop!(running, pid, 0)
        done += 1
        done % 100 == 0 && (println(done, " done in ", round(Int, time() - started), " s"); flush(stdout))
    end
    open(joinpath(out, trace ? "trace.tsv" : "reach.tsv"), "w") do io
        println(io, "file\tfirst\tlast\tmodule\tname\tbody_line\tbody_head\tstale\teval_us",
                trace ? "\tpass\tfail\terror\ttraced\tcompile_ms\tparts_ms" : "")
        for index in eachindex(candidates)
            path = joinpath(out, string("candidate-", index, ".tsv"))
            isfile(path) && (write(io, read(path, String)); rm(path))
        end
    end
    println("the trial took ", round(Int, time() - started), " s")
    return nothing
end

# ── the start ───────────────────────────────────────────────────────────────

# The name of each fast part of the suite, in its order.
function run_list(out::String)
    names = [entry.part.name for entry in DRIVER[].list_parts(getglobal(TESTS[], SUITE[]); level = :fast)]
    write_atomic(out, join(names, '\n') * "\n")
    println(length(names), " fast parts of ", SUITE[], " in ", out)
    return nothing
end

function main(arguments::Vector{String})
    mode = arguments[1]
    option(name) = (at = findfirst(==(name), arguments); at === nothing ? nothing : arguments[at + 1])
    RECORDING[] = mode == "record"
    option("--prepare") === nothing || (PREPARE[] = option("--prepare"))
    option("--package") === nothing || (PACKAGE[] = Symbol(option("--package")))
    option("--suite") === nothing || (SUITE[] = Symbol(option("--suite")))
    option("--warm") === nothing || (WARM[] = option("--warm"))
    option("--infer-threads") === nothing || (INFER_THREADS[] = parse(Int, option("--infer-threads")))
    option("--image-threads") === nothing || (IMAGE_THREADS[] = parse(Int, option("--image-threads")))
    option("--opt-level") === nothing || (OPT_LEVEL[] = parse(Int, option("--opt-level")))
    option("--infer-gc") === nothing || (INFER_GC[] = option("--infer-gc") != "off")
    IMAGE_TIMINGS[] = "--image-timings" in arguments
    COUNT_CONE[] = "--count-cone" in arguments
    STOP[] = "--stop" in arguments
    CHECK_STOP[] = "--check-stop" in arguments
    COUNT_RULES[] = "--count-rules" in arguments
    if option("--parts-file") !== nothing
        append!(empty!(PARTS), filter(!isempty, String.(strip.(readlines(option("--parts-file"))))))
    end
    mode == "list" && empty!(PARTS)
    prepare!()
    if PREPARE[] == "parts"
        option("--calls") === nothing && error("--prepare parts needs --calls DIR")
        Base.invokelatest(read_part_calls!, option("--calls"))
    end
    if mode == "reach"
        jobs = something(option("--jobs"), "8")
        places = (at = findfirst(==("--trace"), arguments); at === nothing ? String[] : String.(split(arguments[at + 1], ',')))
        Base.invokelatest(run_reach, arguments[2], parse(Int, jobs), places)
    elseif mode == "serve"
        Base.invokelatest(serve, arguments[2])
    elseif mode == "record"
        Base.invokelatest(run_record, arguments[2], parse(Int, something(option("--jobs"), string(length(PARTS)))))
    elseif mode == "list"
        Base.invokelatest(run_list, arguments[2])
    else
        error("the mode ", mode, " is not known")
    end
    return nothing
end

include(joinpath(@__DIR__, "stop.jl"))

main(ARGS)
