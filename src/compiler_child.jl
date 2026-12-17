# The compiler child of a holder (`holder.jl`): a fork that writes one file of changes. It applies the
# difference between the sources of the holder and the sources of now with the apply of this
# package (`rc_apply_request`), keeps the code that stays correct (`keep.jl`), and finds the calls
# of the lists that have no valid code. It infers them on many threads, and the exit of Julia makes
# the machine code and writes the package file. The child then ends, so no holder has the memory
# that a compile needs.
#
# The memory of a child grows with the calls that it compiles, so `ChildOptions` limits their count. The fact
# `calls_left` then counts the calls that still have no code: after the load of the file, a next child compiles them.
#
# The folder OUT of a child holds:
#
#     Changes.*         the file of changes
#     snapshot/         the copies of the sources that the child applied
#     Next.id           the identity of the program after the load of the file
#     status.tsv        `written`, `nothing`, `refused` or `failed`, and the reason
#     facts.tsv         the counts and the times, as `key=value` words
#     ended.txt         the stored results that the edit ended (`write_ended_results`)
#     reached.tsv       for each list of calls: how many of its calls lost their code, and how many it has
#     new-texts.txt     the files of the sources with another text than in the holder (`write_new_texts`)
#     child.log         the output of the child; `apply.log` is that of the apply

const CHILD_NEXT_ID = "Next.id"
const CHILD_STATUS = "status.tsv"
const CHILD_FACTS = "facts.tsv"
const CHILD_REACHED = "reached.tsv"
const CHILD_ENDED = "ended.txt"
const CHILD_TEXTS = "new-texts.txt"
const CHILD_EXIT_NOTHING = Cint(10)
const CHILD_EXIT_REFUSED = Cint(11)

# The inference of method instances on many threads. The work of a thread is a value of this type
# and no closure (`keep.jl` says why).
struct InferWork
    marked::Vector{Core.MethodInstance}
    next::Threads.Atomic{Int}
    world::UInt
end

# One interpreter for each instance, as the JIT has: an interpreter keeps the local results of each
# inference that it ran. The compiler runs in its own world, as in the JIT: a package can end the code that
# Julia has of the compiler for the newest world, and then each child compiles the compiler again for 3 s.
function (work::InferWork)()
    while true
        index = Threads.atomic_add!(work.next, 1)
        index > length(work.marked) && return nothing
        interpreter = Base.Compiler.NativeInterpreter(work.world)
        Base.invoke_in_typeinf_world(Base.Compiler.typeinf_ext, interpreter, work.marked[index], Base.Compiler.SOURCE_MODE_GET_SOURCE)
    end
end

# How many method instances a child infers before it gives its free memory back.
const INFER_GROUP = 400

# Collect the garbage and give the free memory of the C library back to the system. The inference on many threads
# leaves many times the live memory there: after 3,717 instances, a child had 13.2 GB with 1.2 GB of live objects.
function return_memory!(is_full::Bool)
    GC.gc(is_full)
    ccall(:malloc_trim, Cint, (Csize_t,), 0)
    return nothing
end

# Infer the method instances `marked` on `count` threads, one group after the other. The inference keeps the source of
# each one in its cache, so the exit finds it there and only makes the machine code.
function infer_marked!(marked::Vector{Core.MethodInstance}, count::Int)
    isempty(marked) && return nothing
    Threads.nthreads(:default) == 1 && add_threads!(count, 0)
    ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 1)
    for start in 1:INFER_GROUP:length(marked)
        work = InferWork(marked[start:min(end, start + INFER_GROUP - 1)], Threads.Atomic{Int}(1), Base.get_world_counter())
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
        length(marked) > INFER_GROUP && return_memory!(false)
    end
    ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 0)
    return nothing
end

# Whether the method instance `mi` has valid code: a code instance of the native compiler for the
# newest world, with an entry point.
function has_valid_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return false
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == OPEN && getfield(ci, :invoke) != C_NULL && return true
        isdefined(ci, :next) || return false
        ci = ci.next
    end
end

# The method instance that a call with the signature `signature` runs now, when it has no valid
# code; else `nothing`.
function find_lacking_instance(@nospecialize(signature), world::UInt)
    signature === nothing && return nothing
    mi = ccall(:jl_get_compile_hint_specialization, Any, (Any, Csize_t), signature, world)
    return mi isa Core.MethodInstance && !has_valid_code(mi) ? mi : nothing
end

# Whether the valid code of the method instance `mi` is in an image: such an image can hold only the result of the
# inference, with no machine code. No file can give machine code to the object of another image.
function has_code_of_image(mi::Core.MethodInstance)
    ci = find_valid_code(mi)
    return ci !== nothing && !iszero(ccall(:jl_object_in_image, Cint, (Any,), ci))
end

# The signatures of the calls of `lists` whose method instance has no valid code, each with that
# method instance. A call with code of an image is none of them (`has_code_of_image`): the holder compiles it
# (`compile_calls_of_images!`).
struct LackingCalls
    of_signature::Base.IdDict{Any, Any}   # each signature: its method instance with no valid code, or `nothing`
    signatures::Vector{Any}
    instances::Vector{Core.MethodInstance}
end

function find_lacking_calls(lists::Vector{Vector{RecordedCall}})
    world = Base.get_world_counter()
    found = LackingCalls(Base.IdDict{Any, Any}(), Any[], Core.MethodInstance[])
    for calls in lists, call in calls
        signature = call.signature
        (signature === nothing || haskey(found.of_signature, signature)) && continue
        mi = find_lacking_instance(signature, world)
        mi !== nothing && has_code_of_image(mi) && (mi = nothing)
        found.of_signature[signature] = mi
        mi === nothing && continue
        push!(found.signatures, signature)
        push!(found.instances, mi)
    end
    return found
end

# The name of a request for the calls that had code before the edit, and for no other call: a holder whose base is not
# prepared yet answers an edit with one short child.
const CHILD_ENDED_CALLS = "@ended"

# Put the calls of `found` that had code before the edit, so no entry in `before`, in front of the other ones, and answer
# how many there are. With a limit, they get their code first.
function order_ended_calls!(found::LackingCalls, before::LackingCalls)
    is_ended = Bool[get(before.of_signature, signature, nothing) === nothing for signature in found.signatures]
    order = [findall(is_ended); findall(!, is_ended)]
    permute!(found.signatures, order)
    permute!(found.instances, order)
    return count(is_ended)
end

# Take the calls after the first `limit` ones out of `found`, and answer them: a next child compiles them.
function take_left_calls!(found::LackingCalls, limit::Int)
    left = LackingCalls(found.of_signature, Any[], Core.MethodInstance[])
    length(found.signatures) <= limit && return left
    append!(left.signatures, @view found.signatures[(limit + 1):end])
    append!(left.instances, @view found.instances[(limit + 1):end])
    resize!(found.signatures, limit)
    resize!(found.instances, limit)
    return left
end

# Move each call of `left` that has valid code now to `found`, and answer their method instances. This child inferred it
# for a caller, so the file holds its code instance. With no machine code in this file, no later file could give it any
# (`has_code_of_image`).
function take_inferred_calls!(found::LackingCalls, left::LackingCalls)
    taken = Core.MethodInstance[]
    count = 0
    for (signature, mi) in zip(left.signatures, left.instances)
        if find_valid_code(mi) === nothing
            count += 1
            left.signatures[count] = signature
            left.instances[count] = mi
        else
            push!(found.signatures, signature)
            push!(found.instances, mi)
            push!(taken, mi)
        end
    end
    resize!(left.signatures, count)
    resize!(left.instances, count)
    return taken
end

# The lines of `reached.tsv`: for each list, how many of its calls have no valid code now and had it
# before the apply, and the count of its calls.
function show_reached(names::Vector{String}, lists::Vector{Vector{RecordedCall}}, before::LackingCalls, after::LackingCalls)
    lines = String[]
    for (name, calls) in zip(names, lists)
        count = 0
        for call in calls
            signature = call.signature
            signature === nothing && continue
            after.of_signature[signature] === nothing && continue
            get(before.of_signature, signature, nothing) === nothing && (count += 1)
        end
        push!(lines, string(name, '\t', count, '\t', length(calls)))
    end
    return join(lines, '\n') * "\n"
end

# The members of the list of `keep` that the child must compile and that `found` does not hold.
function add_members_to_compile!(found::LackingCalls, keep::Keep)
    seen = Base.IdSet{Any}()
    for mi in found.instances
        push!(seen, mi)
    end
    count = 0
    for mi in list_members_to_compile(keep)
        mi in seen && continue
        push!(seen, mi)
        # A member is marked as its method instance: its signature can have free type parameters,
        # which a mark by signature does not take.
        push!(found.signatures, mi)
        push!(found.instances, mi)
        count += 1
    end
    return count
end

# The calls of `lists` that have no valid code now and that neither `found` nor `left` holds: a failed test of a
# summary ended their code again.
function find_calls_ended_again(lists::Vector{Vector{RecordedCall}}, found::LackingCalls, left::LackingCalls)
    seen = Base.IdSet{Any}()
    for mi in found.instances
        push!(seen, mi)
    end
    for mi in left.instances
        push!(seen, mi)
    end
    again = find_lacking_calls(lists)
    more = LackingCalls(again.of_signature, Any[], Core.MethodInstance[])
    for (signature, mi) in zip(again.signatures, again.instances)
        mi in seen && continue
        push!(more.signatures, signature)
        push!(more.instances, mi)
    end
    return more
end

# Write which of the stored results of the top-level expressions the edit ended (`RC_ENDED_RESULTS`):
# a first line `some` or `all`, and then the key of each one. `evaluated` tells whether the apply
# had a trial: an edit that changes nothing of the program ends no result.
function write_ended_results(out::String, evaluated::Bool)
    ended = evaluated ? RC_ENDED_RESULTS[] : Set{UInt}()
    lines = ended === nothing ? ["all"] : ["some"; sort!(String[string(key; base = 16) for key in ended])]
    write(joinpath(out, CHILD_ENDED), join(lines, '\n') * "\n")
    return nothing
end

# The keys that `write_ended_results` wrote, or `nothing` for each result.
function read_ended_results(out::String)
    lines = readlines(joinpath(out, CHILD_ENDED))
    first(lines) == "some" || return nothing
    return Set{UInt}(parse(UInt, line; base = 16) for line in lines[2:end])
end

# Write the files whose parse the holder has to make again (`rc_unparsed`), one line for each: the file, and
# the copy of its text, or nothing for a file that left the sources.
write_new_texts(out::String, changed::Vector{Tuple{String, String}}) =
    write(joinpath(out, CHILD_TEXTS), join((string(file, '\t', copy, '\n') for (file, copy) in changed)))

# What `write_new_texts` wrote.
read_new_texts(out::String) =
    Tuple{String, String}[(String(first(words)), String(last(words))) for words in
                          (split(line, '\t'; limit = 2) for line in eachline(joinpath(out, CHILD_TEXTS)))]

# The answer of `write_changes!`: `:written`, `:nothing` or `:refused`, and the reason.
struct ChildAnswer
    status::Symbol
    reason::String
end

# The work of the child until its exit. `names` are the lists of calls to prepare, each list when
# there is none, or `CHILD_ENDED_CALLS`.
function write_changes!(holder::Holder, out::String, names::Vector{String}, facts::Dict{String, Int})
    add_memory!(facts, "start_")
    changes_release_start_handles!()
    session = changes_begin!(out)
    before = changes_stale()
    stopped, now = chain_inputs("", _ -> list_tracked(holder.packages), holder.projects)
    (now === nothing || !isempty(stopped)) &&
        return ChildAnswer(:refused, string("an input of the build changed: ", join(stopped, ", ")))
    snapshot = joinpath(out, "snapshot")
    files, roots, copies = chain_snapshot(now, snapshot)
    write_new_texts(out, rc_unparsed(files, copies))
    session.look = changes_look(changes_program_modules(files, roots))
    is_ended_only = names == [CHILD_ENDED_CALLS]
    (isempty(names) || is_ended_only) && (names = sort!(collect(keys(holder.calls))))
    lists = Vector{RecordedCall}[holder.calls[name] for name in names]
    keeps = has_read_traces()
    gone = keeps ? find_gone() : Base.IdSet{Any}()
    lacking_before = find_lacking_calls(lists)
    world = Base.get_world_counter()
    session.first_world = world + 1
    started = time_ns()
    applied = changes_apply!(out, _reactive_read_sources(holder.snapshot)..., joinpath(holder.snapshot, "reads.txt"),
                             files, roots, joinpath(snapshot, "reads.txt"))
    facts["apply_ms"] = round(Int, (time_ns() - started) / 1e6)
    applied.status === :whole && return ChildAnswer(:refused, applied.reason)
    write_ended_results(out, applied.status === :applied)
    changed = String[file for (file, copy) in zip(files, copies) if !isfile(file) || read(file) != read(copy)]
    isempty(changed) || return ChildAnswer(:refused, string("a source changed while the child applied the edit: ", join(changed, ", ")))
    started = time_ns()
    mods = Base.invokelatest(changes_program_modules, files, roots)
    session.set = Base.invokelatest(list_set_globals, world)
    facts["set_globals"] = length(session.set)
    facts["calls_refreshed"] = refresh_calls!(holder, session.set)
    lacking = find_lacking_calls(lists)
    write(joinpath(out, CHILD_REACHED), show_reached(names, lists, lacking_before, lacking))
    facts["find_ms"] = round(Int, (time_ns() - started) / 1e6)
    keep = nothing
    limit = holder.options.call_limit == 0 ? typemax(Int) : holder.options.call_limit
    if keeps
        started = time_ns()
        keep = compute_keep(world, find_changed(gone, world), get_set_globals(session.set), Any[]; redefined = session.redefined)
        keep!(keep)
        lacking = find_lacking_calls(lists)
        # Kept code calls the members, so this file holds each of them and the limit is for the calls only.
        ended = order_ended_calls!(lacking, lacking_before)
        left = take_left_calls!(lacking, min(limit, is_ended_only ? ended : limit))
        facts["keep_members_marked"] = add_members_to_compile!(lacking, keep)
        facts["keep_ms"] = round(Int, (time_ns() - started) / 1e6)
    else
        ended = order_ended_calls!(lacking, lacking_before)
        left = take_left_calls!(lacking, min(limit, is_ended_only ? ended : limit))
    end
    started = time_ns()
    selection = Base.invokelatest(changes_select, mods, before, session.look)
    facts["select_ms"] = round(Int, (time_ns() - started) / 1e6)
    reason = changes_not_carried(selection)
    isempty(reason) || return ChildAnswer(:refused, reason)
    nothing_to_write = applied.status === :nothing && isempty(lacking.signatures)
    nothing_to_write && return ChildAnswer(:nothing, "")
    started = time_ns()
    if keep === nothing
        Base.invokelatest(infer_marked!, lacking.instances, holder.options.infer_threads)
        taken = Base.invokelatest(take_inferred_calls!, lacking, left)
        Base.invokelatest(infer_marked!, taken, holder.options.infer_threads)
    else
        Base.invokelatest(run_rounds!, keep, lists, lacking, left, selection.code, selection.methods, holder.options.infer_threads)
        append!(session.recursions, keep.recursions)
        write(joinpath(out, "keep-child.tsv"), join(keep.notes, '\n') * "\n")
        merge!(facts, keep.counts)
    end
    length(lacking.instances) > INFER_GROUP && return_memory!(true)
    facts["infer_ms"] = round(Int, (time_ns() - started) / 1e6)
    facts["file_methods"], facts["file_code"], facts["calls_marked"], facts["calls_left"] =
        length(selection.methods), length(selection.code), length(lacking.signatures), length(left.signatures)
    write(joinpath(out, CHILD_NEXT_ID), bytes2hex(sha256(string(CHANGES_IMAGE[], ' ', time_ns(), ' ', getpid())))[1:16])
    holder.options.opt_level >= 0 && changes_set_option!(:opt_level, holder.options.opt_level)
    ENV["JULIA_IMAGE_THREADS"] = string(holder.options.image_threads)
    changes_write!(out, selection; always = true)
    # Julia is in the mode of a build now: a `precompile` only marks, and the exit compiles.
    for signature in lacking.signatures
        precompile(signature)
    end
    add_memory!(facts, "end_")
    return ChildAnswer(:written, "")
end

# The work of the fork of `compile`. It does not return. `no_sandbox` is the answer of `enter_sandbox!`, and `client` the
# file of the client, or "".
function run_compiler_child(holder::Holder, out::String, no_sandbox::String, client::String, names::Vector{String})
    facts = Dict{String, Int}()
    answer = try
        redirect_to_file!(joinpath(out, "child.log"))
        isempty(no_sandbox) || error(no_sandbox)
        isempty(client) || take_client!(client)
        GC.enable(true)
        write_changes!(holder, out, names, facts)
    catch failure
        println("the compiler child failed: ", sprint(showerror, failure, catch_backtrace()))
        ChildAnswer(failure isa Union{SourceDiff.UnparsedSource, RcTrialStop} ? :refused : :failed, show_failure(failure))
    end
    write(joinpath(out, CHILD_FACTS), show_facts(facts) * "\n")
    write(joinpath(out, CHILD_STATUS), string(answer.status, '\t', replace(answer.reason, r"\s+" => " "), '\n'))
    flush(stdout)
    answer.status === :written && exit(0)   # the exit of Julia compiles the marked calls and writes the file
    ccall(:_exit, Cvoid, (Cint,), answer.status === :nothing ? CHILD_EXIT_NOTHING : answer.status === :refused ? CHILD_EXIT_REFUSED : 1)
end

# The work of the holder after the end of a child: link its file in a process of its own. Answer the
# words of the status, the reason and the facts.
function finish_child(out::String)
    read_text(name) = isfile(joinpath(out, name)) ? String(strip(read(joinpath(out, name), String))) : ""
    status, reason = [split(read_text(CHILD_STATUS), '\t'; limit = 2); ""; ""][1:2]
    isempty(status) && ((status, reason) = ("failed", "the child wrote no status"))
    link = ""
    if status == "written"
        isfile(joinpath(out, CHANGES_HEADER)) || ((status, reason) = ("failed", "the exit of the child wrote no file"))
        objects = joinpath(out, CHANGES_OBJECTS)
        if isfile(objects)
            started = time_ns()
            command = Base.Linking.link_image_cmd(objects, joinpath(out, CHANGES_LIBRARY))
            line = string("LD_LIBRARY_PATH=", Base.shell_escape(Base.Linking.LIBPATH()), " ", Base.shell_escape(command))
            ccall(:system, Cint, (Cstring,), line) == 0 || ((status, reason) = ("failed", "the link of the file failed"))
            link = string("\tlink_ms=", round(Int, (time_ns() - started) / 1e6))
        end
    end
    facts = read_text(CHILD_FACTS)
    return string("compile=", status, isempty(reason) ? "" : "\treason=" * reason, link, isempty(facts) ? "" : "\t" * facts)
end
