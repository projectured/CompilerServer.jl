# The stop of a change at an equal summary: the plan
# `plan/done/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`.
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
const COUNT_RULES = Ref(false)  # --count-rules
const OPEN = typemax(UInt)
const NO_CODE = Core.CodeInstance[]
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
    current::Base.IdDict{Any, Any}                      # each method that dispatch does not find: the method in its place, or `nothing`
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

# Whether dispatch finds the method `m` for its own signature.
is_current(m::Method) = !iszero(m.dispatch_status & 0x1)

# The method in the place of `m`: `m` when dispatch finds it for its own signature, else the
# method with an equal signature that dispatch finds. `nothing` when an edit deleted `m` or gave it
# another signature.
function find_current_method(current::Base.IdDict{Any, Any}, m::Method)
    is_current(m) && return m
    found = get(current, m, missing)
    found === missing || return found
    match = Base._which(m.sig; raise = false)
    found = match !== nothing && match.method.sig == m.sig ? match.method : nothing
    current[m] = found
    return found
end

# The method instance for the signature of `old` of the method in the place of its method: `old`
# when dispatch finds its method, and `nothing` when no method has that place.
function find_new_instance(current::Base.IdDict{Any, Any}, old::Core.MethodInstance)
    method = old.def
    method isa Method || return nothing
    new = find_current_method(current, method)
    new === nothing && return nothing
    new === method && return old
    found = ccall(:jl_type_intersection_with_env, Any, (Any, Any), old.specTypes, new.sig)::Core.SimpleVector
    found[1] === Union{} && return nothing
    return Base.Compiler.specialize_method(new, old.specTypes, found[2]::Core.SimpleVector)
end

find_new_instance(stop::Stop, old::Core.MethodInstance) = find_new_instance(stop.current, old)

# The methods that the change added: each method that dispatch finds, that is newer than `world`,
# and that has no method of `changed` with an equal signature before it.
function find_added(methods::Vector{Any}, world::UInt, changed::Base.IdSet{Any})
    added = Method[]
    for m in methods
        m = m::Method
        (m.primary_world > world && is_current(m)) || continue
        replaces = false
        for old in changed
            old.sig == m.sig && (replaces = true; break)
        end
        replaces || push!(added, m)
    end
    return added
end

# Whether a type of a called object is the type of one function, or of one type with no free
# parameter. Two such types that are not one type have no value in common.
function is_one_callee(@nospecialize(called))
    called isa DataType || return false
    isdefined(called, :instance) && return true
    return called.name === Type.body.name && !Base.has_free_typevars(called)
end

# Whether a call with the signature `sig` can find a method of `added`.
function can_find_added(@nospecialize(sig), added::Vector{Method})
    isempty(added) && return false
    tuple = Base.unwrap_unionall(sig)
    (tuple isa DataType && !isempty(tuple.parameters)) || return true
    called = tuple.parameters[1]
    one = is_one_callee(called)
    for method in added
        own = (Base.unwrap_unionall(method.sig)::DataType).parameters[1]
        called !== own && one && is_one_callee(own) && continue
        typeintersect(sig, method.sig) === Union{} || return true
    end
    return false
end

# Whether the change set the binding: its partition of now starts after `world`.
function is_set_since(binding::Core.Binding, world::UInt)
    isdefined(binding, :partitions) || return false
    return binding.partitions.min_world > world
end

# The instance of a method of `changed` that stands for the named instance `callee` of a method
# that an earlier change replaced: the instance with an equal signature of the method of `changed`
# with an equal signature. `callee` when no method of `changed` has that signature, and `nothing`
# when the method has no such instance.
function find_changed_instance(changed::Base.IdSet{Any}, callee::Core.MethodInstance)
    method = callee.def::Method
    for old in changed
        old.sig == method.sig || continue
        return ccall(:jl_specializations_lookup, Any, (Any, Any), old, callee.specTypes)
    end
    return callee
end

# Note that `caller` names `callee`. Answers "dispatch" when the method of `callee` has no method
# in its place, or when no instance of a changed method stands for `callee`; else "".
function note_callee!(callers::Base.IdDict{Any, Vector{Core.MethodInstance}}, caller::Core.MethodInstance,
                      callee::Core.MethodInstance, changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any})
    method = callee.def
    if method isa Method && !is_current(method) && !(method in changed)
        find_current_method(current, method) === nothing && return "dispatch"
        callee = find_changed_instance(changed, callee)
        callee === nothing && return "dispatch"
    end
    push!(get!(Vector{Core.MethodInstance}, callers, callee), caller)
    return ""
end

# Walk the callees of `edges`, in the form that `Base.Compiler.store_backedges` reads, and note
# each named method instance for `caller`. Answers why the code needs new code for a reason that
# is not a new body: "binding" when it names a binding that the change set, "dispatch" when one of
# its calls can find a method that the change added, or names a method that has no method in its
# place; else "". The stock walk stays for these changes, so the stop does not keep such code.
function scan_edges!(callers::Base.IdDict{Any, Vector{Core.MethodInstance}}, caller::Core.MethodInstance,
                     edges::Core.SimpleVector, world::UInt, changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any},
                     added::Vector{Method})
    reason = ""
    i = 1
    while i <= length(edges)
        if !isassigned(edges, i)
            i += 1
            continue
        end
        item = edges[i]
        if item isa Int
            # a lookup: the count and the signature; its callees follow as items of their own
            can_find_added(edges[i + 1], added) && (reason = "dispatch")
            i += 2
        elseif item isa Core.Binding
            isempty(reason) && is_set_since(item, world) && (reason = "binding")
            i += 1
        elseif item isa Method
            find_current_method(current, item) === nothing && (reason = "dispatch")
            i += 1
        elseif item isa Core.CodeInstance || item isa Core.MethodInstance
            callee = item isa Core.CodeInstance ? Base.get_ci_mi(item) : item
            can_find_added(callee.specTypes, added) && (reason = "dispatch")
            note_callee!(callers, caller, callee, changed, current) == "dispatch" && (reason = "dispatch")
            i += 1
        elseif !(item isa Type)
            # an entry of no known form: the stop does not keep the code
            reason = "dispatch"
            i += 1
        else
            # a signature, then the method table for a call that the methods do not cover, or
            # the callee of an `invoke`
            can_find_added(item, added) && (reason = "dispatch")
            target = edges[i + 1]
            if target isa Core.CodeInstance || target isa Core.MethodInstance
                callee = target isa Core.CodeInstance ? Base.get_ci_mi(target) : target
                note_callee!(callers, caller, callee, changed, current) == "dispatch" && (reason = "dispatch")
            end
            i += 2
        end
    end
    return reason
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
# holds a copy of a member of the list. It also needs new code when the change is not a new body
# for it: its method has no method in its place, it names a binding that the change set, or one
# of its calls can find another method now (`scan_edges!`). And it needs new code when its ended
# code is in no image: new code of a file can name kept code only as an object of an image. The
# writer copies other code into the file, and the stock check of a holder refuses the copy,
# because the copy names the ended code of a member. The body of such code did not change, so a
# caller with a copy of it does not go into the list for that copy.
function compute_stop(world::UInt, changed::Base.IdSet{Any})
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    cone = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    old = Base.IdDict{Any, Core.CodeInstance}()
    list = Base.IdSet{Any}()
    counts = Dict{String, Int}("stop_of_changed" => 0, "stop_no_trace" => 0, "stop_value" => 0, "stop_copy" => 0,
                               "stop_cone_code" => 0, "stop_of_gone" => 0, "stop_binding" => 0, "stop_dispatch" => 0,
                               "stop_in_no_image" => 0)
    current = Base.IdDict{Any, Any}()
    added = find_added(methods, world, changed)
    counts["stop_added_methods"] = length(added)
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
                if find_current_method(current, m) === nothing
                    push!(list, mi)
                    counts["stop_of_gone"] += 1
                end
            end
            compiled = find_machine_code(codes)
            compiled === nothing || (old[mi] = compiled)
        end
    end
    copiers = Base.IdDict{Any, Vector{Core.MethodInstance}}()   # each copied instance: the instances that hold a copy
    in_no_image = Base.IdSet{Any}()
    callers = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for (mi, codes) in cone
        for ci in codes
            iszero(ccall(:jl_object_in_image, Cint, (Any,), ci)) && push!(in_no_image, mi)
            trace = find_read_trace(ci)
            if trace === nothing
                mi in list || (push!(list, mi); counts["stop_no_trace"] += 1)
            else
                for callee in trace.values
                    (haskey(cone, callee) || is_of_replaced(callee, changed)) || continue
                    mi in list || (push!(list, mi); counts["stop_value"] += 1)
                end
                for callee in trace.copies
                    push!(get!(Vector{Core.MethodInstance}, copiers, callee), mi)
                    is_of_replaced(callee, changed) && !(mi in list) && (push!(list, mi); counts["stop_copy"] += 1)
                end
            end
            isdefined(ci, :edges) || continue
            reason = scan_edges!(callers, mi, ci.edges, world, changed, current, added)
            isempty(reason) || mi in list || (push!(list, mi); counts["stop_" * reason] += 1)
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
    for mi in in_no_image
        mi in list && continue
        push!(list, mi)
        counts["stop_in_no_image"] += 1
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
    notes = String[]
    COUNT_RULES[] && count_rules!(counts, notes, world, changed, cone, list, kept, callers, copiers, old, current, added)
    return Stop(world, changed, cone, old, list, kept, callers, Base.IdDict{Any, UInt}(), counts, notes, current)
end

# Whether `callee` is of a method of `changed`, or of a method that dispatch does not find.
is_of_replaced(callee::Core.MethodInstance, changed::Base.IdSet{Any}) =
    callee.def in changed || (callee.def isa Method && !is_current(callee.def))

# Whether a kept method instance names `mi`.
function has_kept_caller(stop::Stop, mi::Core.MethodInstance)
    for caller in get(stop.callers, mi, NO_CALLERS)
        caller in stop.kept && return true
    end
    return false
end

# Make the ended code of each kept method instance valid again, and put it back in the lists of
# the callers of its callees. A callee of a method that dispatch does not find gets it in the list
# of the instance of the method in its place.
function keep!(stop::Stop)
    for mi in stop.kept, ci in stop.cone[mi]
        stop.ended_at[ci] = ci.max_world
        @atomic :monotonic ci.max_world = OPEN
        isdefined(ci, :edges) || continue
        Base.Compiler.store_backedges(ci, ci.edges)
        for (signature, item) in Base.Compiler.ForwardToBackedgeIterator(ci.edges)
            (item isa Core.MethodInstance && item.def isa Method && !is_current(item.def)) || continue
            new = find_new_instance(stop, item)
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
        new = find_new_instance(stop, mi)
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
    new = find_new_instance(stop, mi)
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
    isdefined(old, :rettype_const) && !has_equal_refined_result(old, new) && return "const"
    a, b = find_escape_facts(old), find_escape_facts(new)
    a === nothing && b === nothing && return ""
    a === nothing && return "escape_old_none"
    b === nothing && return "escape_new_none"
    a.argescapes == b.argescapes || return "escape_arguments"
    a.argaliases == b.argaliases || return "escape_aliases"
    return ""
end

has_equal_summary(old::Core.CodeInstance, new::Core.CodeInstance) = isempty(find_summary_difference(old, new))

# Whether two code instances have an equal refined result: the constant, the partial struct or the
# condition that the compiler stores with the result type. Two partial structs are equal when
# their fields are equal, also when they are two objects.
function has_equal_refined_result(old::Core.CodeInstance, new::Core.CodeInstance)
    lattice = Base.Compiler.fallback_ipo_lattice
    return Base.Compiler.is_lattice_equal(lattice, Base.Compiler.cached_return_type(old),
                                          Base.Compiler.cached_return_type(new))
end

# A line on a member that failed the test: the reason, the member, the instance of its new code,
# and each code instance of that instance with its worlds, whether it has machine code, and
# whether it has source.
function describe_member(stop::Stop, mi::Core.MethodInstance, reason::String)
    new = find_new_instance(stop, mi)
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

# Test the summary of each member of the list that has a kept caller. With `machine_code` (the
# holder), the new code must also have machine code when the old code has it, with the same form
# of the call. The file of a child holds the new code of each member that the child marks, also
# when the exit compiles the member as another instance, so the holder tests what the child tests.
# A member that fails ends its kept callers again through the walk of the runtime, which ends
# each code that depends on them. Answers the method instances that end again.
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
        isempty(reason) && continue
        push!(failed, mi)
        key = "stop_failed_" * reason
        stop.counts[key] = get(stop.counts, key, 0) + 1
        stop.counts[key] <= 5 && push!(stop.notes, describe_member(stop, mi, reason))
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
    COUNT_RULES[] && (counts["rule_d5_no_jump_lost"] = 0)
    isempty(stop.old) && return nothing
    memory = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", O_RDWR)
    memory < 0 && error("the holder can not open /proc/self/mem")
    pagemap = open("/proc/self/pagemap")
    pages = Base.IdSet{Any}()
    no_jump = Any[]   # the members with an old entry and a new entry of the same form, and no jump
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
                push!(no_jump, mi)
                continue
            end
            page = entry ÷ PAGE
            if !(page in pages)
                push!(pages, page)
                counts["jump_pages"] += 1
                read_page(pagemap, entry) == 1 && (counts["jump_pages_of_file"] += 1)
            end
            if write_jump!(memory, entry, target)
                counts["jumps"] += 1
            else
                counts["jump_failed"] += 1
                push!(no_jump, mi)
            end
        end
    finally
        close(pagemap)
        ccall(:close, Cint, (Cint,), memory)
    end
    if COUNT_RULES[]
        lost = add_lost_to_end!(Base.IdSet{Any}(), no_jump, stop.kept, stop.callers)
        counts["rule_d5_no_jump_lost"] = length(lost)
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

# A line for each of the first `limit` code instances of the file that the stock check did not
# accept: the method instance, its worlds, and each code instance that it names and that is not
# valid, with "file" when the file holds that one, and else whether its method instance is of the
# cone, of the list and kept.
function describe_refused(stop::Stop, internal::Vector{Any}, limit::Int)
    of_file = Base.IdSet{Any}(internal)
    lines = String[]
    for item in internal
        (item isa Core.CodeInstance && item.owner === nothing && item.max_world != OPEN) || continue
        line = string(Base.get_ci_mi(item), "\t", item.min_world, ":", item.max_world)
        edges = isdefined(item, :edges) ? item.edges : Core.svec()
        for i in 1:length(edges)
            isassigned(edges, i) || continue
            edge = edges[i]
            (edge isa Core.CodeInstance && edge.max_world != OPEN) || continue
            callee = Base.get_ci_mi(edge)
            line *= string("\t", callee, " ", edge.min_world, ":", edge.max_world,
                           edge in of_file ? " file" : string(haskey(stop.cone, callee) ? " cone" : "",
                                                             callee in stop.list ? " list" : "",
                                                             callee in stop.kept ? " kept" : "",
                                                             haskey(stop.ended_at, edge) ? " opened" : ""))
        end
        push!(lines, line)
        length(lines) >= limit && break
    end
    return lines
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
    refused = describe_refused(stop, internal, 40)
    isempty(refused) || write_atomic(joinpath(out, "stop-refused.tsv"), join(refused, '\n') * "\n")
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
        new = find_new_instance(stop, x)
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

# The statements of a source as text, one statement in each line.
function show_statements(code::Vector{Any}, stop::Stop)
    lines = String[]
    for index in 1:length(code)
        push!(lines, string(index, "  ", replace(string(normalize_statement(code[index], stop)), r"\s+" => " ")))
    end
    return join(lines, '\n') * "\n"
end

# The place of a method instance in the stop, and the form of the source of its valid code.
function describe_place(stop::Stop, mi::Core.MethodInstance)
    place = mi.def in stop.changed ? "changed" : mi in stop.list ? "list" : mi in stop.kept ? "kept" :
            haskey(stop.cone, mi) ? "cone" : "outside"
    ci = find_valid_code(mi)
    source = ci === nothing ? "no valid code" : ci.inferred isa String ? "stored source" :
             ci.inferred isa Core.CodeInfo ? "source" : string("no source (", typeof(ci.inferred), ")")
    return string(place, ", ", source)
end

# The reads of a code instance as text: each copy and each value of its trace, and each method
# instance that its edges name, with the place of each one.
function describe_reads(stop::Stop, ci::Core.CodeInstance)
    lines = String[]
    trace = find_read_trace(ci)
    if trace === nothing
        push!(lines, "no trace")
    else
        for callee in trace.copies
            push!(lines, string("copy\t", callee, "\t", describe_place(stop, callee)))
        end
        for callee in trace.values
            push!(lines, string("value\t", callee, "\t", describe_place(stop, callee)))
        end
    end
    if isdefined(ci, :edges)
        for (_, item) in Base.Compiler.ForwardToBackedgeIterator(ci.edges)
            item isa Core.CodeInstance && (item = Base.get_ci_mi(item))
            item isa Core.MethodInstance || continue
            push!(lines, string("edge\t", item, "\t", describe_place(stop, item)))
        end
    end
    return join(lines, '\n') * "\n"
end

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
        if counts["check_source_different"] <= 10
            name = string("check-source-", counts["check_source_different"])
            write_atomic(joinpath(out, name * "-old.txt"), string(mi, "\n", show_statements(a.code, stop)))
            write_atomic(joinpath(out, name * "-new.txt"), string(mi, "\n", show_statements(b.code, stop)))
            write_atomic(joinpath(out, name * "-reads.txt"), string(mi, "\nold code\n", describe_reads(stop, old), "new code\n", describe_reads(stop, new)))
        end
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

# ── the count of the rules of the audit (--count-rules) ─────────────────────
#
# The study of the stop lists doors: places where kept code can differ from new code (README.md of
# `equal-summary`, "The audit: each place that reads a callee"). It proposes a rule for each door.
# With `--count-rules`, `compute_stop` and `write_jumps!` count what each rule takes away: the
# method instances that the stop keeps now and that the rule does not keep. The counts change no
# list and no code.

# Add to `lost` and to `queue` each method instance of `members` that is kept and not lost.
function add_kept!(lost::Base.IdSet{Any}, queue::Vector{Any}, members, kept::Base.IdSet{Any})
    for mi in members
        (mi in kept && !(mi in lost)) || continue
        push!(lost, mi)
        push!(queue, mi)
    end
    return nothing
end

# Add to `lost` each kept method instance of `added`, and each kept one that holds a copy of one
# that is lost: a rule puts them into the list.
function add_lost_to_list!(lost::Base.IdSet{Any}, added, kept::Base.IdSet{Any},
                           copiers::Base.IdDict{Any, Vector{Core.MethodInstance}})
    queue = Any[]
    add_kept!(lost, queue, added, kept)
    while !isempty(queue)
        add_kept!(lost, queue, get(copiers, pop!(queue), NO_CALLERS), kept)
    end
    return lost
end

# Add to `lost` each kept method instance that names a member of `members`, and each kept one that
# names one that is lost: a rule ends the callers again, and the walk ends each caller of ended code.
function add_lost_to_end!(lost::Base.IdSet{Any}, members::Vector{Any}, kept::Base.IdSet{Any},
                          callers::Base.IdDict{Any, Vector{Core.MethodInstance}})
    queue = Any[]
    for callee in members
        add_kept!(lost, queue, get(callers, callee, NO_CALLERS), kept)
    end
    while !isempty(queue)
        add_kept!(lost, queue, get(callers, pop!(queue), NO_CALLERS), kept)
    end
    return lost
end

# Note for `caller` each callee that `edges` name as a method instance, and not as a code instance.
function note_instance_edges!(named::Base.IdDict{Any, Vector{Core.MethodInstance}}, caller::Core.MethodInstance,
                              edges::Core.SimpleVector, changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any})
    i = 1
    while i <= length(edges)
        if !isassigned(edges, i)
            i += 1
            continue
        end
        item = edges[i]
        if item isa Int
            i += 2
        elseif item isa Core.MethodInstance
            note_callee!(named, caller, item, changed, current)
            i += 1
        elseif item isa Type
            target = edges[i + 1]
            target isa Core.MethodInstance && note_callee!(named, caller, target, changed, current)
            i += 2
        else
            i += 1
        end
    end
    return nothing
end

# The recursion groups: each set of two or more method instances of `nodes` that name each other,
# in one step or in more. `callers` and `callers_of_changed` give, for a named method instance, the
# method instances that name it. The search is the one of Tarjan, with a list in place of a stack
# of calls.
function find_recursion_groups(nodes::Vector{Any}, callers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                               callers_of_changed::Base.IdDict{Any, Vector{Core.MethodInstance}})
    index = Base.IdDict{Any, Int}()
    low = Base.IdDict{Any, Int}()
    on_stack = Base.IdSet{Any}()
    stack = Any[]
    groups = Vector{Any}[]
    counter = 0
    work = Tuple{Any, Int}[]   # a method instance, and the place of the next one that names it
    for root in nodes
        haskey(index, root) && continue
        push!(work, (root, 1))
        while !isempty(work)
            v, place = work[end]
            if !haskey(index, v)
                counter += 1
                index[v] = low[v] = counter
                push!(stack, v)
                push!(on_stack, v)
            end
            first = get(callers, v, NO_CALLERS)
            second = get(callers_of_changed, v, NO_CALLERS)
            total = length(first) + length(second)
            went_down = false
            while place <= total
                w = place <= length(first) ? first[place] : second[place - length(first)]
                place += 1
                if !haskey(index, w)
                    work[end] = (v, place)
                    push!(work, (w, 1))
                    went_down = true
                    break
                elseif w in on_stack
                    low[v] = min(low[v], index[w])
                end
            end
            went_down && continue
            pop!(work)
            if !isempty(work)
                parent = work[end][1]
                low[parent] = min(low[parent], low[v])
            end
            low[v] == index[v] || continue
            group = Any[]
            while true
                w = pop!(stack)
                delete!(on_stack, w)
                push!(group, w)
                w === v && break
            end
            length(group) > 1 && push!(groups, group)
        end
    end
    return groups
end

# Whether inference can hold more than the type `type` for an exception: a constant, or a struct
# with a known field. The compiler never stores for such a result the type `Any`, a union, or an
# abstract type that is not a tuple type or a type of types (`widenconst`).
function can_hold_value(@nospecialize(type))
    (type === Any || type === Union{} || type isa Union) && return false
    type isa DataType || return true
    return !isabstracttype(type) || type <: Tuple || type <: Type
end

# Whether a code instance of `codes` can throw (`kind` 1), can throw an exception whose value
# inference can know (`kind` 2, `can_hold_value`), or stores an exception type that is not `Any`
# (`kind` 3).
function can_give_exception(codes::Vector{Core.CodeInstance}, kind::Int)
    for ci in codes
        type = ci.exctype
        type === Union{} && continue
        kind == 1 && return true
        kind == 2 && can_hold_value(type) && return true
        kind == 3 && type !== Any && return true
    end
    return false
end

# The old code of a member of the list or of a kept method instance: its ended code, or for an
# instance of a changed method the code that was valid before the change.
function find_old_codes(cone::Base.IdDict{Any, Vector{Core.CodeInstance}},
                        old_codes::Base.IdDict{Any, Vector{Core.CodeInstance}}, @nospecialize(mi))
    haskey(cone, mi) && return cone[mi]
    return get(old_codes, mi, NO_CODE)
end

# The kept method instances that a rule over the stored type of the exception takes away: each kept
# caller of a member of the list that can give an exception (`can_give_exception`), and for each
# one that is lost, each kept one that holds a copy of it and, when it can give an exception, each
# kept caller.
function find_lost_to_exception(list::Base.IdSet{Any}, kept::Base.IdSet{Any},
                                callers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                                copiers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                                cone::Base.IdDict{Any, Vector{Core.CodeInstance}},
                                old_codes::Base.IdDict{Any, Vector{Core.CodeInstance}}, kind::Int)
    lost = Base.IdSet{Any}()
    queue = Any[]
    for callee in list
        can_give_exception(find_old_codes(cone, old_codes, callee), kind) || continue
        add_kept!(lost, queue, get(callers, callee, NO_CALLERS), kept)
    end
    while !isempty(queue)
        callee = pop!(queue)
        add_kept!(lost, queue, get(copiers, callee, NO_CALLERS), kept)
        can_give_exception(find_old_codes(cone, old_codes, callee), kind) || continue
        add_kept!(lost, queue, get(callers, callee, NO_CALLERS), kept)
    end
    return lost
end

# Add to `lost` each kept method instance of a recursion group of `groups` that holds a member of
# the list or a lost one, with the holders of a copy. Answers whether it added one.
function add_lost_to_groups!(lost::Base.IdSet{Any}, groups::Vector{Vector{Any}}, list::Base.IdSet{Any},
                             kept::Base.IdSet{Any}, copiers::Base.IdDict{Any, Vector{Core.MethodInstance}})
    before = length(lost)
    for group in groups
        holds = false
        for mi in group
            (mi in list || mi in lost) && (holds = true; break)
        end
        holds && add_lost_to_list!(lost, group, kept, copiers)
    end
    return length(lost) > before
end

# Add to `lost` what the rules that put a method instance into the list take away together. A
# method instance that one rule puts into the list is a member of the list for the other rules:
# N1 over `groups`, N2 over `named`, and D1 with the stored type of the exception. `lost` holds at
# the start what the rules D2, D3 and D4 take away.
function add_lost_to_rules!(lost::Base.IdSet{Any}, list::Base.IdSet{Any}, kept::Base.IdSet{Any},
                            callers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                            copiers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                            named::Base.IdDict{Any, Vector{Core.MethodInstance}}, groups::Vector{Vector{Any}},
                            cone::Base.IdDict{Any, Vector{Core.CodeInstance}},
                            old_codes::Base.IdDict{Any, Vector{Core.CodeInstance}})
    while true
        before = length(lost)
        add_lost_to_groups!(lost, groups, list, kept, copiers)
        for (callee, named_by) in named
            (callee in list || callee in lost) && add_lost_to_list!(lost, named_by, kept, copiers)
        end
        members = collect(list)
        append!(members, lost)
        for callee in members
            can_give_exception(find_old_codes(cone, old_codes, callee), 2) || continue
            add_lost_to_list!(lost, get(callers, callee, NO_CALLERS), kept, copiers)
        end
        length(lost) > before || return lost
    end
end

# Whether the stored source of a code instance of `codes` holds a direct call of a method instance
# of `members`: an `:invoke` that names it, or names an instance that it stands for (`note_callee!`).
# Answers `nothing` when no code instance of `codes` has source.
function find_direct_call(codes::Vector{Core.CodeInstance}, members::Base.IdSet{Any}, changed::Base.IdSet{Any},
                          current::Base.IdDict{Any, Any})
    with_source = false
    for ci in codes
        source = read_source(ci)
        source === nothing && continue
        with_source = true
        for statement in source.code
            (statement isa Expr && statement.head === :invoke) || continue
            target = statement.args[1]
            callee = target isa Core.CodeInstance ? Base.get_ci_mi(target) : target
            callee isa Core.MethodInstance || continue
            method = callee.def
            if method isa Method && !is_current(method) && !(method in changed)
                find_current_method(current, method) === nothing && continue
                callee = find_changed_instance(changed, callee)
                callee === nothing && continue
            end
            callee in members && return true
        end
    end
    return with_source ? false : nothing
end

# Count what each rule of the audit takes away from the kept method instances. Each count
# `rule_*_lost` is a count of method instances that the stop keeps now.
#
# - D1, a rule over stored data in place of a change of the compiler: a kept caller of a member of
#   the list that can throw goes into the list (`rule_d1_can_throw_lost`), or only when the stored
#   type of the exception permits a known value (`rule_d1_value_lost`), or only when that type is
#   not `Any` (`rule_d1_not_any_lost`).
# - D2: a kept caller that names an instance of a changed method with no code goes into the list.
# - D3: the kept callers of a member of a changed method end again, when the member has a kept
#   caller, no old machine code and no old constant result (`rule_d3_lost`). In a second form, the
#   kept method instances that name such a member go into the list (`rule_d3_to_list_lost`). In a
#   third form, only those go into the list whose stored source holds a direct call of such a
#   member, and those with no stored source (`rule_d3_direct_to_list_lost`).
# - D4: a method instance of the cone whose method has a generator of its own goes into the list.
# - D5: the members with more than one old entry (`rule_d5_more_entries`). `write_jumps!` counts
#   the callers of a member with no jump (`rule_d5_no_jump_lost`).
# - N1: each member of a recursion group that holds a member of the list goes into the list.
# - N2: a kept caller that names a member of the list as a method instance goes into the list.
#
# `rule_all_lost` is what the rules D2, D3 in its first form, D4, N1 and N2 take away together.
# `rule_all_to_list_lost` is the same for the rules that only put a method instance into the list:
# D1 with the stored type, D2, D3 in its second form, D4, N1 and N2 (`add_lost_to_rules!`).
function count_rules!(counts::Dict{String, Int}, notes::Vector{String}, world::UInt, changed::Base.IdSet{Any},
                      cone::Base.IdDict{Any, Vector{Core.CodeInstance}}, list::Base.IdSet{Any},
                      kept::Base.IdSet{Any}, callers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                      copiers::Base.IdDict{Any, Vector{Core.MethodInstance}},
                      old::Base.IdDict{Any, Core.CodeInstance}, current::Base.IdDict{Any, Any}, added::Vector{Method})
    started = time_ns()
    # the edges in the form of a method instance, and the old code of the instances of a changed
    # method with the callees that it names
    named = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for (mi, codes) in cone, ci in codes
        isdefined(ci, :edges) && note_instance_edges!(named, mi, ci.edges, changed, current)
    end
    old_codes = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    callers_of_changed = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for mi in list
        mi = mi::Core.MethodInstance
        mi.def in changed || continue
        codes = Core.CodeInstance[]
        for ci in list_code(mi, world, true)
            ci.max_world >= world || continue
            push!(codes, ci)
            isdefined(ci, :edges) && scan_edges!(callers_of_changed, mi, ci.edges, world, changed, current, added)
        end
        old_codes[mi] = codes
    end
    lost_all = Base.IdSet{Any}()       # with D3 in its first form
    lost_to_list = Base.IdSet{Any}()   # with D3 in its second form

    # D2
    members = 0
    members_named = 0
    to_list = Any[]
    for (callee, named_by) in callers
        callee = callee::Core.MethodInstance
        (callee.def in changed && !(callee in list)) || continue
        members += 1
        haskey(named, callee) && (members_named += 1)
        members <= 5 && push!(notes, string("rule_d2\t", callee, "\t", length(named_by), " callers"))
        for mi in named_by
            mi in kept && push!(to_list, mi)
        end
    end
    lost = add_lost_to_list!(Base.IdSet{Any}(), to_list, kept, copiers)
    counts["rule_d2_members"], counts["rule_d2_members_named_as_instance"] = members, members_named
    counts["rule_d2_lost"] = length(lost)
    union!(lost_all, lost)
    union!(lost_to_list, lost)

    # D3
    to_end = Any[]
    of_changed_with_caller = with_machine_code = with_constant = 0
    for mi in list
        mi = mi::Core.MethodInstance
        mi.def in changed || continue
        has_caller = false
        for caller in get(callers, mi, NO_CALLERS)
            caller in kept && (has_caller = true; break)
        end
        has_caller || continue
        of_changed_with_caller += 1
        if haskey(old, mi)
            with_machine_code += 1
            continue
        end
        constant = false
        for ci in get(old_codes, mi, NO_CODE)
            Base.Compiler.use_const_api(ci) && (constant = true; break)
        end
        if constant
            with_constant += 1
        else
            push!(to_end, mi)
            length(to_end) <= 5 && push!(notes, string("rule_d3\t", mi))
        end
    end
    lost = add_lost_to_end!(Base.IdSet{Any}(), to_end, kept, callers)
    counts["rule_d3_of_changed_with_caller"] = of_changed_with_caller
    counts["rule_d3_with_machine_code"], counts["rule_d3_with_constant"] = with_machine_code, with_constant
    counts["rule_d3_members"], counts["rule_d3_lost"] = length(to_end), length(lost)
    union!(lost_all, lost)
    direct = Base.IdSet{Any}()
    for mi in to_end, caller in get(callers, mi, NO_CALLERS)
        caller in kept && push!(direct, caller)
    end
    with_machine_code = 0
    for caller in direct
        find_machine_code(cone[caller]) === nothing || (with_machine_code += 1)
    end
    lost = add_lost_to_list!(Base.IdSet{Any}(), direct, kept, copiers)
    counts["rule_d3_callers"], counts["rule_d3_callers_with_machine_code"] = length(direct), with_machine_code
    counts["rule_d3_to_list_lost"] = length(lost)
    union!(lost_to_list, lost)
    members_to_end = Base.IdSet{Any}(to_end)
    with_source = with_direct_call = with_direct_call_and_machine_code = 0
    direct_or_no_source = Any[]
    for caller in direct
        found = find_direct_call(cone[caller], members_to_end, changed, current)
        if found === nothing
            push!(direct_or_no_source, caller)
            continue
        end
        with_source += 1
        found || continue
        with_direct_call += 1
        find_machine_code(cone[caller]) === nothing || (with_direct_call_and_machine_code += 1)
        push!(direct_or_no_source, caller)
    end
    lost = add_lost_to_list!(Base.IdSet{Any}(), direct_or_no_source, kept, copiers)
    counts["rule_d3_callers_with_source"], counts["rule_d3_callers_with_direct_call"] = with_source, with_direct_call
    counts["rule_d3_callers_with_direct_call_and_machine_code"] = with_direct_call_and_machine_code
    counts["rule_d3_direct_to_list_lost"] = length(lost)

    # D4
    to_list = Any[]
    generated = own = 0
    for mi in keys(cone)
        method = (mi::Core.MethodInstance).def
        (method isa Method && isdefined(method, :generator)) || continue
        generated += 1
        method.generator isa Core.GeneratedFunctionStub && continue
        own += 1
        own <= 5 && push!(notes, string("rule_d4\t", mi, "\t", typeof(method.generator)))
        mi in kept && push!(to_list, mi)
    end
    lost = add_lost_to_list!(Base.IdSet{Any}(), to_list, kept, copiers)
    counts["rule_d4_generated"], counts["rule_d4_own"], counts["rule_d4_lost"] = generated, own, length(lost)
    union!(lost_all, lost)
    union!(lost_to_list, lost)

    # D5: the old entries of each member with old machine code
    more_entries = extra_entries = old_not_valid = 0
    for (mi, compiled) in old
        compiled.max_world >= world || haskey(cone, mi) || (old_not_valid += 1)
        entries = UInt[]
        for ci in find_old_codes(cone, old_codes, mi)
            entry = UInt(getfield(ci, :specptr))
            (entry == 0 || entry in entries) || push!(entries, entry)
        end
        length(entries) > 1 || continue
        more_entries += 1
        extra_entries += length(entries) - 1
    end
    counts["rule_d5_more_entries"], counts["rule_d5_extra_entries"] = more_entries, extra_entries
    counts["rule_d5_old_not_valid"] = old_not_valid

    # N1
    nodes = Any[]
    for mi in keys(cone)
        push!(nodes, mi)
    end
    for mi in keys(old_codes)
        push!(nodes, mi)
    end
    groups = find_recursion_groups(nodes, callers, callers_of_changed)
    in_groups = largest = with_member = 0
    for group in groups
        in_groups += length(group)
        largest = max(largest, length(group))
        for mi in group
            mi in list && (with_member += 1; break)
        end
    end
    lost = Base.IdSet{Any}()
    while add_lost_to_groups!(lost, groups, list, kept, copiers)
    end
    counts["rule_n1_groups"], counts["rule_n1_in_groups"], counts["rule_n1_largest"] = length(groups), in_groups, largest
    counts["rule_n1_groups_with_member"], counts["rule_n1_lost"] = with_member, length(lost)
    union!(lost_all, lost)

    # N2
    to_list = Any[]
    pairs = 0
    for (callee, named_by) in named
        pairs += length(named_by)
        callee in list || continue
        for mi in named_by
            mi in kept && push!(to_list, mi)
        end
    end
    lost = add_lost_to_list!(Base.IdSet{Any}(), to_list, kept, copiers)
    counts["rule_n2_named"], counts["rule_n2_pairs"], counts["rule_n2_lost"] = length(named), pairs, length(lost)
    union!(lost_all, lost)
    counts["rule_all_lost"] = length(lost_all)

    # D1, as a rule over stored data
    can_throw = known_value = not_any = any_type = 0
    for mi in list
        has_caller = false
        for caller in get(callers, mi, NO_CALLERS)
            caller in kept && (has_caller = true; break)
        end
        has_caller || continue
        codes = find_old_codes(cone, old_codes, mi)
        can_give_exception(codes, 1) && (can_throw += 1)
        can_give_exception(codes, 2) && (known_value += 1)
        can_give_exception(codes, 3) && (not_any += 1)
        for ci in codes
            ci.exctype === Any && (any_type += 1; break)
        end
    end
    counts["rule_d1_members_can_throw"], counts["rule_d1_members_value"] = can_throw, known_value
    counts["rule_d1_members_any"], counts["rule_d1_members_not_any"] = any_type, not_any
    counts["rule_d1_can_throw_lost"] = length(find_lost_to_exception(list, kept, callers, copiers, cone, old_codes, 1))
    counts["rule_d1_value_lost"] = length(find_lost_to_exception(list, kept, callers, copiers, cone, old_codes, 2))
    counts["rule_d1_not_any_lost"] = length(find_lost_to_exception(list, kept, callers, copiers, cone, old_codes, 3))
    add_lost_to_rules!(lost_to_list, list, kept, callers, copiers, named, groups, cone, old_codes)
    counts["rule_all_to_list_lost"] = length(lost_to_list)
    counts["rule_count_us"] = round(Int, (time_ns() - started) / 1000)
    return nothing
end

# The functions of the stop that a holder runs at a load: it compiles them before its freeze.
const HOLDER_STOP_CALLS = Any[
    Tuple{typeof(install_with_stop!), Dict{String, Int}, Core.SimpleVector, UInt, Base.IdSet{Any}, String},
    Tuple{typeof(stop_in_holder!), Dict{String, Int}, UInt, Base.IdSet{Any}, Vector{Any}, String},
    Tuple{typeof(compute_stop), UInt, Base.IdSet{Any}}, Tuple{typeof(keep!), Stop},
    Tuple{typeof(test_summaries!), Stop, Bool}, Tuple{typeof(write_jumps!), Stop},
    Tuple{typeof(find_changed), Base.IdSet{Any}},
    Tuple{typeof(count_rules!), Dict{String, Int}, Vector{String}, UInt, Base.IdSet{Any},
          Base.IdDict{Any, Vector{Core.CodeInstance}}, Base.IdSet{Any}, Base.IdSet{Any},
          Base.IdDict{Any, Vector{Core.MethodInstance}}, Base.IdDict{Any, Vector{Core.MethodInstance}},
          Base.IdDict{Any, Core.CodeInstance}, Base.IdDict{Any, Any}, Vector{Method}},
    Tuple{typeof(add_lost_to_end!), Base.IdSet{Any}, Vector{Any}, Base.IdSet{Any},
          Base.IdDict{Any, Vector{Core.MethodInstance}}},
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
