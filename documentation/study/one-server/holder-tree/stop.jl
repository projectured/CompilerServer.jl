# The stop of a change at an equal summary: the plan
# `plan/pending/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`.
#
# A change ends the code of each caller of a changed method, and of each caller of such a caller:
# the cone. The compiler of the branch `read-trace` stores with each code instance a trace of its
# reads (`Base.Compiler.ReadTrace`): the callees with a copy of their body, and the callees with
# a value of a run at compile time. From the traces, the stop finds the method instances that need
# new code: the list. The other method instances of the cone read only summaries, so their code is
# valid again when each summary that they read stays equal: they are kept.
#
# The compiler child and the holder compute the list with one function, `compute_stop`. The child
# keeps code before its inference (`keep!`), and the holder keeps code between the install of a
# file of changes and the stock check of its code. Both test the summaries of the members of the
# list (`test_summaries!`), and end the kept callers of a member again when its summary is not
# equal. The holder then writes a jump at each old entry of a member to its new entry.
#
# No function of this file makes a closure: the file of a child holds the closures that the child
# runs (see `infer_marked!`).

const STOP = Ref(false)         # --stop
const CHECK_STOP = Ref(false)   # --check-stop
const OPEN = typemax(UInt)
const O_RDWR = Cint(2)
const PAGE = 4096
const NO_CALLERS = Core.MethodInstance[]

struct Stop
    world::UInt                                         # the world before the change
    changed::Base.IdSet{Any}                            # the methods that the change replaced
    cone::Base.IdDict{Any, Vector{Core.CodeInstance}}   # each method instance of the cone: its ended code
    old::Base.IdDict{Any, Core.CodeInstance}            # each instance of the list: its old code with machine code
    list::Base.IdSet{Any}
    kept::Base.IdSet{Any}
    callers::Base.IdDict{Any, Vector{Core.MethodInstance}}   # each named instance: the instances of the cone that name it
    ended_at::Base.IdDict{Any, UInt}                    # each kept code instance: its last world after the walk
    counts::Dict{String, Int}
    notes::Vector{String}                               # the first members that failed the test, with their code
end

get_read_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing
get_escape_facts(result) = result isa Base.Compiler.EscapeAnalysis.ArgEscapeCache ? result : nothing

function find_read_trace(ci::Core.CodeInstance)
    isdefined(ci, :analysis_results) || return nothing
    return Base.Compiler.traverse_analysis_results(get_read_trace, ci)
end

function find_escape_facts(ci::Core.CodeInstance)
    isdefined(ci, :analysis_results) || return nothing
    return Base.Compiler.traverse_analysis_results(get_escape_facts, ci)
end

# The methods that the change replaced: those replaced now and not in `replaced`, the methods
# that were replaced before the change.
function find_changed(replaced::Base.IdSet{Any})
    changed = Base.IdSet{Any}()
    for m in find_replaced()
        m in replaced || push!(changed, m)
    end
    return changed
end

# The code instance of `codes` with machine code, or `nothing`.
function find_machine_code(codes::Vector{Core.CodeInstance})
    for ci in codes
        UInt(getfield(ci, :specptr)) != 0 && return ci
    end
    return nothing
end

# The method instance of the method that dispatch finds now for the signature of `old`.
function find_new_instance(old::Core.MethodInstance)
    match = Base._which(old.specTypes; raise = false)
    match === nothing && return nothing
    return Base.Compiler.specialize_method(match)
end

# The valid code instance of the native compiler of `mi`, or `nothing`.
function find_valid_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == OPEN && return ci
        isdefined(ci, :next) || return nothing
        ci = ci.next
    end
end

# The list and the kept code of the change that ended the code whose last world is `world` or
# later. A method instance needs new code when it is of a changed method, or when its ended code
# has no trace, holds a value of a run of a callee that is of the cone or of a changed method, or
# holds a copy of a member of the list.
function compute_stop(world::UInt, changed::Base.IdSet{Any})
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    cone = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    old = Base.IdDict{Any, Core.CodeInstance}()
    list = Base.IdSet{Any}()
    counts = Dict{String, Int}("stop_of_changed" => 0, "stop_no_trace" => 0, "stop_value" => 0, "stop_copy" => 0,
                               "stop_cone_code" => 0)
    for m in methods
        of_changed = m in changed
        for mi in Base.specializations(m)
            codes = list_code(mi, world, of_changed)
            isempty(codes) && continue
            if of_changed
                push!(list, mi)
                counts["stop_of_changed"] += 1
            else
                cone[mi] = codes
                counts["stop_cone_code"] += length(codes)
            end
            compiled = find_machine_code(codes)
            compiled === nothing || (old[mi] = compiled)
        end
    end
    copiers = Base.IdDict{Any, Vector{Core.MethodInstance}}()   # each copied instance: the instances that hold a copy
    callers = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for (mi, codes) in cone
        for ci in codes
            trace = find_read_trace(ci)
            if trace === nothing
                mi in list || (push!(list, mi); counts["stop_no_trace"] += 1)
            else
                for callee in trace.values
                    (haskey(cone, callee) || callee.def in changed) || continue
                    mi in list || (push!(list, mi); counts["stop_value"] += 1)
                end
                for callee in trace.copies
                    push!(get!(Vector{Core.MethodInstance}, copiers, callee), mi)
                end
            end
            isdefined(ci, :edges) || continue
            for edge in ci.edges
                edge isa Core.CodeInstance && (edge = Base.get_ci_mi(edge))
                edge isa Core.MethodInstance && push!(get!(Vector{Core.MethodInstance}, callers, edge), mi)
            end
        end
    end
    queue = collect(list)
    while !isempty(queue)
        callee = pop!(queue)
        for mi in get(copiers, callee, NO_CALLERS)
            mi in list && continue
            push!(list, mi)
            counts["stop_copy"] += 1
            push!(queue, mi)
        end
    end
    # An instance with valid code now, which the apply made, stays in the cone for the rule of the
    # list: a caller can hold a copy of its ended code. It has code, so the stop does not keep it.
    kept = Base.IdSet{Any}()
    with_valid_code = 0
    for mi in keys(cone)
        mi in list && continue
        if find_valid_code(mi) === nothing
            push!(kept, mi)
        else
            with_valid_code += 1
        end
    end
    counts["stop_cone_with_valid_code"] = with_valid_code
    for mi in keys(old)
        mi in list || delete!(old, mi)
    end
    counts["stop_cone"], counts["stop_list"], counts["stop_kept"] = length(cone), length(list), length(kept)
    counts["stop_list_with_machine_code"] = length(old)
    return Stop(world, changed, cone, old, list, kept, callers, Base.IdDict{Any, UInt}(), counts, String[])
end

# Whether a kept method instance names `mi`.
function has_kept_caller(stop::Stop, mi::Core.MethodInstance)
    for caller in get(stop.callers, mi, NO_CALLERS)
        caller in stop.kept && return true
    end
    return false
end

# Make the ended code of each kept method instance valid again, and put it back in the lists of
# the callers of its callees. A callee of a changed method gets it in the list of the instance of
# the new method.
function keep!(stop::Stop)
    for mi in stop.kept, ci in stop.cone[mi]
        stop.ended_at[ci] = ci.max_world
        @atomic :monotonic ci.max_world = OPEN
        isdefined(ci, :edges) || continue
        Base.Compiler.store_backedges(ci, ci.edges)
        for (signature, item) in Base.Compiler.ForwardToBackedgeIterator(ci.edges)
            item isa Core.MethodInstance && item.def in stop.changed || continue
            new = find_new_instance(item)
            new === nothing || Base.Compiler.add_backedge!(ci, signature, new)
        end
    end
    return nothing
end

# The members of the list that a compiler child must compile: each one with old machine code, which
# a kept caller can call through a jump, and each one with a kept caller, whose summary the test
# needs. Answers the method instances of the code that dispatch finds now.
function list_members_to_compile(stop::Stop)
    found = Core.MethodInstance[]
    for mi in stop.list
        (haskey(stop.old, mi) || has_kept_caller(stop, mi)) || continue
        new = mi.def in stop.changed ? find_new_instance(mi) : mi
        new === nothing || push!(found, new)
    end
    return found
end

# The old code of a member of the list, for the test of its summary: each code instance that a kept
# caller can have read. That is its ended code, or for an instance of a changed method each code
# instance that was valid at the world before the change.
function list_old_code(stop::Stop, mi::Core.MethodInstance)
    haskey(stop.cone, mi) && return stop.cone[mi]
    found = Core.CodeInstance[]
    for ci in list_code(mi, stop.world, true)
        ci.max_world >= stop.world && push!(found, ci)
    end
    return found
end

# The new code of a member of the list: the valid code of its instance, or of the instance of the
# new method.
function find_new_code(stop::Stop, mi::Core.MethodInstance)
    new = mi.def in stop.changed ? find_new_instance(mi) : mi
    new === nothing && return nothing
    return find_valid_code(new)
end

# The part of the summary in which two code instances differ, or "" when the summaries are equal:
# the result type, the type of the exception, the effects, the constant result and the escape facts.
function find_summary_difference(old::Core.CodeInstance, new::Core.CodeInstance)
    old.rettype === new.rettype || return "rettype"
    old.exctype === new.exctype || return "exctype"
    old.ipo_purity_bits == new.ipo_purity_bits || return "effects"
    isdefined(old, :rettype_const) == isdefined(new, :rettype_const) || return "const_defined"
    isdefined(old, :rettype_const) && !(old.rettype_const === new.rettype_const) && return "const"
    a, b = find_escape_facts(old), find_escape_facts(new)
    a === nothing && b === nothing && return ""
    a === nothing && return "escape_old_none"
    b === nothing && return "escape_new_none"
    a.argescapes == b.argescapes || return "escape_arguments"
    a.argaliases == b.argaliases || return "escape_aliases"
    return ""
end

has_equal_summary(old::Core.CodeInstance, new::Core.CodeInstance) = isempty(find_summary_difference(old, new))

# A line on a member that failed the test: the reason, the member, the instance of its new code,
# and each code instance of that instance with its worlds, whether it has machine code, and
# whether it has source.
function describe_member(stop::Stop, mi::Core.MethodInstance, reason::String)
    new = mi.def in stop.changed ? find_new_instance(mi) : mi
    line = string(reason, "\t", mi, "\t", new === mi ? "same instance" : string(new))
    new === nothing && return line
    method = new.def::Method
    others = 0
    with_code = 0
    for other in Base.specializations(method)
        other.specTypes == new.specTypes && other !== new || continue
        others += 1
        isdefined(other, :cache) && (with_code += 1)
    end
    line *= string("\tmethod world ", method.primary_world,
                   ", instances ", length(collect(Base.specializations(method))), ", others of this signature ", others,
                   ", with code ", with_code, ", match ", Base._which(mi.specTypes; raise = false) === nothing ? "none" :
                   Base._which(mi.specTypes; raise = false).method === method ? "this method" : "another method")
    isdefined(new, :cache) || return line * "\tno code"
    ci = new.cache
    while true
        line *= string("\t", ci.owner === nothing ? "" : "owner ", ci.min_world, ":",
                       ci.max_world == OPEN ? "open" : string(ci.max_world),
                       UInt(getfield(ci, :specptr)) != 0 ? " machine" : "", has_source(ci) ? " source" : "")
        isdefined(ci, :next) || return line
        ci = ci.next
    end
end

# Whether the exit of a child compiles `mi` itself when a mark names it: the exit compiles a
# method instance whose signature is not compileable as another instance, and an image stores the
# code of an instance only when the exit compiled it or a compiled code instance names it.
function is_compiled_as_itself(mi::Core.MethodInstance)
    method = mi.def
    method isa Method || return false
    isdefined(method, :unspecialized) && mi === method.unspecialized && return true
    return Base.Compiler.isa_compileable_sig(mi.specTypes, mi.sparam_vals, method)
end

# Test the summary of each member of the list that has a kept caller. With `machine_code` (the
# holder), the new code must also have machine code when the old code has it, with the same form
# of the call. Without it (the child), the exit must compile the member itself, so that its new
# code is in the file for the test of the holder. A member that fails ends its kept callers again
# through the walk of the runtime, which ends each code that depends on them. Answers the method
# instances that end again.
function test_summaries!(stop::Stop, machine_code::Bool)
    failed = Core.MethodInstance[]
    tested = 0
    for mi in stop.list
        has_kept_caller(stop, mi) || continue
        tested += 1
        olds = list_old_code(stop, mi)
        new = find_new_code(stop, mi)
        reason = isempty(olds) ? "no_old" : new === nothing ? "no_new" : ""
        for old in olds
            isempty(reason) || break
            reason = find_summary_difference(old, new)
        end
        if isempty(reason) && machine_code && haskey(stop.old, mi)
            old = stop.old[mi]
            UInt(getfield(new, :specptr)) == 0 && (reason = "no_new_machine_code")
            isempty(reason) && (old.flags & 0x1) != (new.flags & 0x1) && (reason = "call_form")
        end
        isempty(reason) && !machine_code && !is_compiled_as_itself(Base.get_ci_mi(new)) && (reason = "not_in_file")
        isempty(reason) && continue
        push!(failed, mi)
        key = "stop_failed_" * reason
        stop.counts[key] = get(stop.counts, key, 0) + 1
        length(stop.notes) < 20 && push!(stop.notes, describe_member(stop, mi, reason))
    end
    stop.counts["stop_tested"] = tested
    stop.counts["stop_failed"] = length(failed)
    for callee in failed, mi in get(stop.callers, callee, NO_CALLERS)
        mi in stop.kept || continue
        for ci in stop.cone[mi]
            ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, stop.ended_at[ci])
        end
    end
    ended = Core.MethodInstance[]
    for mi in stop.kept
        find_valid_code(mi) === nothing && push!(ended, mi)
    end
    for mi in ended
        delete!(stop.kept, mi)
    end
    stop.counts["stop_ended_again"] = length(ended)
    return ended
end

# Write a jump to `target` at `entry`: `jmp *0(%rip)` and the address, 14 bytes, through
# /proc/self/mem. Answers whether the write took the 14 bytes.
function write_jump!(memory::Cint, entry::UInt, target::UInt)
    bytes = UInt8[0xff, 0x25, 0x00, 0x00, 0x00, 0x00]
    append!(bytes, reinterpret(UInt8, [UInt64(target)]))
    written = ccall(:pwrite, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Int64), memory, bytes, length(bytes), Int64(entry))
    return written == length(bytes)
end

# The state of the page that holds `address`, from /proc/self/pagemap: 1 when the process reads
# the page of the file, 0 for a private copy, -1 when the page is not in memory.
function read_page(pagemap::IOStream, address::UInt)
    seek(pagemap, (address ÷ PAGE) * 8)
    entry = read(pagemap, UInt64)
    entry >> 63 & 1 == 1 || return -1
    return Int(entry >> 61 & 1)
end

# A jump at each old entry of a member of the list to the entry of its new code. A jump needs
# new machine code with the same form of the call, and an old entry at a multiple of 16 bytes:
# the 14 bytes then end before the next function.
function write_jumps!(stop::Stop)
    counts = stop.counts
    counts["jumps"] = counts["jump_no_new_code"] = counts["jump_other_form"] = counts["jump_unaligned"] = 0
    counts["jump_failed"] = counts["jump_pages"] = counts["jump_pages_of_file"] = 0
    isempty(stop.old) && return nothing
    memory = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", O_RDWR)
    memory < 0 && error("the holder can not open /proc/self/mem")
    pagemap = open("/proc/self/pagemap")
    pages = Base.IdSet{Any}()
    try
        for (mi, old) in stop.old
            new = find_new_code(stop, mi)
            target = new === nothing ? UInt(0) : UInt(getfield(new, :specptr))
            if target == 0
                counts["jump_no_new_code"] += 1
                continue
            end
            if (old.flags & 0x1) != (new.flags & 0x1)
                counts["jump_other_form"] += 1
                continue
            end
            entry = UInt(getfield(old, :specptr))
            if entry % 16 != 0
                counts["jump_unaligned"] += 1
                continue
            end
            page = entry ÷ PAGE
            if !(page in pages)
                push!(pages, page)
                counts["jump_pages"] += 1
                read_page(pagemap, entry) == 1 && (counts["jump_pages_of_file"] += 1)
            end
            write_jump!(memory, entry, target) ? (counts["jumps"] += 1) : (counts["jump_failed"] += 1)
        end
    finally
        close(pagemap)
        ccall(:close, Cint, (Cint,), memory)
    end
    return nothing
end

# The stop in a compiler child, after the apply: compute the list, keep the other code of the
# cone, and answer the signatures and the method instances to compile: the calls of the records
# with no valid code now, and the members of the list of `list_members_to_compile`.
function stop_in_child!(facts::Dict{String, Int}, replaced::Base.IdSet{Any})
    started = time_ns()
    stop = compute_stop(WORLD_BEFORE[], find_changed(replaced))
    facts["stop_compute_ms"] = round(Int, (time_ns() - started) / 1e6)
    started = time_ns()
    keep!(stop)
    facts["stop_keep_ms"] = round(Int, (time_ns() - started) / 1e6)
    stale, marked = find_calls_to_compile(stop, true)
    return stop, stale, marked
end

# The calls of the records with no valid code, and with `members` the members of the list of
# `list_members_to_compile`. Answers what to mark, and the method instances to infer. A call of the
# records is marked by its signature. A member is marked as its method instance: its signature can
# have free type parameters, which a mark by signature does not take.
function find_calls_to_compile(stop::Stop, members::Bool)
    world = Base.get_world_counter()
    seen = Base.IdSet{Any}()
    stale = Any[]
    marked = Core.MethodInstance[]
    for part in PARTS, sig in PART_CALLS[part]
        sig in seen && continue
        push!(seen, sig)
        mi = ccall(:jl_get_compile_hint_specialization, Any, (Any, Csize_t), sig, world)
        (mi isa Core.MethodInstance && !has_valid_code(mi)) || continue
        push!(stale, sig)
        push!(seen, mi)
        push!(marked, mi)
    end
    members || return stale, marked
    count = 0
    for mi in list_members_to_compile(stop)
        mi in seen && continue
        push!(seen, mi)
        push!(stale, mi)
        push!(marked, mi)
        count += 1
    end
    stop.counts["stop_members_marked"] = count
    return stale, marked
end

# After the inference of the child: test the summaries, and find the calls of the records that a
# failed test left with no valid code. Answers their signatures and method instances.
function stop_after_inference!(stop::Stop, marked::Vector{Core.MethodInstance}, out::String)
    test_summaries!(stop, false)
    isempty(stop.notes) || write_atomic(joinpath(out, "stop-child.tsv"), join(stop.notes, '\n') * "\n")
    known = Base.IdSet{Any}(marked)
    stale, again = find_calls_to_compile(stop, false)
    more_stale = Any[]
    more = Core.MethodInstance[]
    for (sig, mi) in zip(stale, again)
        mi in known && continue
        push!(more_stale, sig)
        push!(more, mi)
    end
    return more_stale, more
end

# The stop in a holder, after the install of a file of changes and before the stock check of its
# code. `world` is the world before the load, `replaced` the methods replaced before it.
function stop_in_holder!(facts::Dict{String, Int}, world::UInt, replaced::Base.IdSet{Any}, internal::Vector{Any},
                         out::String)
    started = time_ns()
    stop = compute_stop(world, find_changed(replaced))
    facts["stop_compute_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    keep!(stop)
    facts["stop_keep_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    Base.ReinferUtils.insert_backedges_typeinf(internal)
    facts["stop_check_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    test_summaries!(stop, true)
    facts["stop_test_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    write_jumps!(stop)
    facts["stop_jump_us"] = round(Int, (time_ns() - started) / 1000)
    no_new = 0
    for mi in keys(stop.old)
        new = find_new_code(stop, mi)
        (new === nothing || UInt(getfield(new, :specptr)) == 0) && (no_new += 1)
    end
    stop.counts["stop_members_with_no_new_machine_code"] = no_new
    merge!(facts, stop.counts)
    isempty(stop.notes) || write_atomic(joinpath(out, "stop-holder.tsv"), join(stop.notes, '\n') * "\n")
    return nothing
end

# ── the check of the kept code (--check-stop) ───────────────────────────────

# The method instances that the check infers: the calls of `marked`, and each method instance of
# the cone.
function list_cone_to_check(stop::Stop, marked::Vector{Core.MethodInstance})
    known = Base.IdSet{Any}(marked)
    found = copy(marked)
    for mi in keys(stop.cone)
        mi in known || push!(found, mi)
    end
    return found
end

function read_source(ci::Core.CodeInstance)
    has_source(ci) || return nothing
    source = ci.inferred
    source isa String && (source = Base._uncompressed_ir(ci, source))
    return source::Core.CodeInfo
end

# A statement with each code instance taken as its method instance, and each method instance of a
# changed method taken as the instance of the new method.
function normalize_statement(x, stop::Stop)
    x isa Core.CodeInstance && (x = Base.get_ci_mi(x))
    if x isa Core.MethodInstance
        x.def in stop.changed || return x
        new = find_new_instance(x)
        return new === nothing ? x : new
    end
    x isa Expr || return x
    arguments = Any[]
    for argument in x.args
        push!(arguments, normalize_statement(argument, stop))
    end
    return Expr(x.head, arguments...)
end

# The index of the first statement where two sources differ, or 0 when they are equal.
function find_first_difference(a::Core.CodeInfo, b::Core.CodeInfo, stop::Stop)
    for index in 1:min(length(a.code), length(b.code))
        isequal(normalize_statement(a.code[index], stop), normalize_statement(b.code[index], stop)) || return index
    end
    return length(a.code) == length(b.code) ? 0 : min(length(a.code), length(b.code)) + 1
end

show_statement(code::Vector{Any}, index::Int) = index <= length(code) ? first(replace(string(code[index]), r"\s+" => " "), 200) : "(none)"

# The check after the inference of the whole cone: for each kept method instance, compare its new
# code with its ended code, the summary and the optimized source when the ended code has stored
# source. OUT/check.tsv lists each difference.
function check_kept!(facts::Dict{String, Int}, stop::Stop, out::String)
    lines = String[]
    counts = Dict{String, Int}("check_kept" => length(stop.kept), "check_no_new_code" => 0, "check_summary_different" => 0,
                               "check_source_compared" => 0, "check_source_different" => 0, "check_no_new_source" => 0)
    for mi in stop.kept
        new = find_valid_code(mi)
        if new === nothing
            counts["check_no_new_code"] += 1
            continue
        end
        old = first(stop.cone[mi])
        for ci in stop.cone[mi]
            has_source(ci) && (old = ci; break)
        end
        if !has_equal_summary(old, new)
            counts["check_summary_different"] += 1
            push!(lines, string("summary\t", mi, "\t", old.rettype, " / ", new.rettype, "\t", old.ipo_purity_bits, " / ", new.ipo_purity_bits))
            continue
        end
        a = read_source(old)
        a === nothing && continue
        b = read_source(new)
        if b === nothing
            counts["check_no_new_source"] += 1
            continue
        end
        counts["check_source_compared"] += 1
        index = find_first_difference(a, b, stop)
        index == 0 && continue
        counts["check_source_different"] += 1
        push!(lines, string("source\t", mi, "\t", index, "\t", show_statement(a.code, index), "\t", show_statement(b.code, index)))
    end
    write_atomic(joinpath(out, "check.tsv"), join(lines, '\n') * "\n")
    merge!(facts, counts)
    merge!(facts, stop.counts)
    return nothing
end

# ── the holder ──────────────────────────────────────────────────────────────

# The steps of `changes_install_restored!`, with the stop between the install and the stock check
# of the code of the file. `world` is the world before the load, and `replaced` holds the methods
# that were replaced before it.
function install_with_stop!(facts::Dict{String, Int}, restored::Core.SimpleVector, world::UInt, replaced::Base.IdSet{Any},
                            out::String)
    mod = (restored[1]::Vector{Any})[end]::Module
    internal = restored[3]::Vector{Any}
    SERVER[].changes_install!(mod)
    now = Base.get_world_counter()
    for x in internal
        x isa Core.CodeInstance && x.min_world < now && (@atomic x.min_world = now)
    end
    stop_in_holder!(facts, world, replaced, internal, out)
    code = valid = 0
    for x in internal
        x isa Core.CodeInstance || continue
        code += 1
        x.max_world == OPEN && (valid += 1)
    end
    methods = length(Base.invokelatest(getglobal, mod, :METHODS)::Vector{Any})
    return (code = code, valid = valid, methods = methods)
end

# The functions of the stop that a holder runs at a load: it compiles them before its freeze.
const HOLDER_STOP_CALLS = Any[
    Tuple{typeof(install_with_stop!), Dict{String, Int}, Core.SimpleVector, UInt, Base.IdSet{Any}, String},
    Tuple{typeof(stop_in_holder!), Dict{String, Int}, UInt, Base.IdSet{Any}, Vector{Any}, String},
    Tuple{typeof(compute_stop), UInt, Base.IdSet{Any}}, Tuple{typeof(keep!), Stop},
    Tuple{typeof(test_summaries!), Stop, Bool}, Tuple{typeof(write_jumps!), Stop},
    Tuple{typeof(find_changed), Base.IdSet{Any}},
]

# The count of the code instances of a loaded file of changes that have a trace, with a Julia
# whose compiler writes one.
function count_traced(internal::Vector{Any})
    isdefined(Base.Compiler, :ReadTrace) || return -1
    count = 0
    for x in internal
        x isa Core.CodeInstance && find_read_trace(x) !== nothing && (count += 1)
    end
    return count
end
