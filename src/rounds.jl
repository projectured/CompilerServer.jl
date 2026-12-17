# The rounds of a compiler child. The child keeps code before its inference (`keep!`), and two facts
# show only after it: the calls of the new code, and the functions that the compiler ran to compute
# a value. So the child infers, asks the questions of this file, ends the code that a question
# finds, and infers again (`run_rounds!`). A round that ends no code is the last one.
#
# The questions, in the order of a round:
#
# - Is there a new recursion (`add_new_recursions!`)? A new body can call back into a kept caller.
#   Inference then read the old summary of the kept caller and saw no recursion, so the effect
#   `:terminates` can be wrong in both. The kept members of the cycle go into the list, and the child
#   infers the cycle as a whole. A holder can not see the cycle before it keeps code, so the file
#   of changes names these members (`Keep.recursions`).
# - Is each summary that kept code read still true (`test_summaries!`)?
# - Did a run at compile time go through kept code (`renew_runs!`)? The machine code of kept code
#   calls the old bodies. A holder has a jump at each old entry, and a child has none, because
#   the new machine code does not exist yet. So such a run can give the value of an old body. The
#   kept functions that the run can reach get new code in the child. The kept code of a holder is
#   right, so the file does not name them.
#
# What the questions do not see: a call that no record names, because the compiler did not resolve
# it. The compiler runs a function only when its effects say that the result depends on nothing
# else, and a call that it did not resolve takes these effects away. Only a function whose author
# declares its effects (`Base.@assume_effects`) can run such a call.
#
# No function of this file makes a closure (`keep.jl` says why).

# The valid code that no image holds: for each method instance its code instances, and for each
# named instance the instances of this code that name it.
struct NewCode
    codes::Base.IdDict{Any, Vector{Core.CodeInstance}}
    callers::Base.IdDict{Any, Vector{Core.MethodInstance}}
end

function find_new_code_of_child()
    new = NewCode(Base.IdDict{Any, Vector{Core.CodeInstance}}(), Base.IdDict{Any, Vector{Core.MethodInstance}}())
    Base.visit(Core.methodtable) do m
        add_new_code!(new, m)
    end
    for (mi, codes) in new.codes, ci in codes
        isdefined(ci, :edges) || continue
        for callee in list_named_instances(ci.edges)
            push!(get!(Vector{Core.MethodInstance}, new.callers, callee), mi)
        end
    end
    return new
end

function add_new_code!(new::NewCode, method::Method)
    for mi in Base.specializations(method)
        for ci in list_valid_code(mi)
            iszero(ccall(:jl_object_in_image, Cint, (Any,), ci)) || continue
            push!(get!(Vector{Core.CodeInstance}, new.codes, mi), ci)
        end
    end
    return nothing
end

# The valid code instances of the native compiler of `mi`.
function list_valid_code(mi::Core.MethodInstance)
    found = Core.CodeInstance[]
    isdefined(mi, :cache) || return found
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == OPEN && push!(found, ci)
        isdefined(ci, :next) || return found
        ci = ci.next
    end
end

# ── a new recursion ─────────────────────────────────────────────────────────

# The calls of the program of now: the new code and the kept code. The records of kept code name
# instances of methods that the change replaced, and `before` holds these names for an instance
# of now.
struct CurrentCalls
    new::NewCode
    keep::Keep
    before::Base.IdDict{Any, Vector{Core.MethodInstance}}
end

function find_current_calls(keep::Keep, new::NewCode)
    before = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for callee in keys(keep.callers)
        callee = callee::Core.MethodInstance
        (callee.def isa Method && !is_current(callee.def)) || continue
        current = find_new_instance(keep, callee)
        current === nothing || push!(get!(Vector{Core.MethodInstance}, before, current), callee)
    end
    return CurrentCalls(new, keep, before)
end

function list_callers(calls::CurrentCalls, @nospecialize(callee))
    found = copy(get(calls.new.callers, callee, NO_CALLERS))
    add_kept_callers!(found, calls.keep, callee)
    for old in get(calls.before, callee, NO_CALLERS)
        add_kept_callers!(found, calls.keep, old)
    end
    return found
end

function has_new_code(new::NewCode, group::Vector{Any})
    for mi in group
        haskey(new.codes, mi) && return true
    end
    return false
end

function add_kept_callers!(found::Vector{Core.MethodInstance}, keep::Keep, @nospecialize(callee))
    for caller in get(keep.callers, callee, NO_CALLERS)
        caller in keep.kept && push!(found, caller)
    end
    return nothing
end

# Put the kept members of each recursion that holds new code too into the list, and end their code and
# the new code that read it. The rules of a member then add more. A recursion that holds both calls a
# kept instance from new code, so the search starts at these. Answers the count of the instances
# that left the kept ones.
function add_new_recursions!(keep::Keep, new::NewCode)
    starts = Any[callee for callee in keys(new.callers) if callee in keep.kept]
    isempty(starts) && return 0
    found = Any[]
    for group in find_recursion_groups(starts, find_current_calls(keep, new))
        has_new_code(new, group) || continue
        for mi in group
            mi in keep.kept && push!(found, mi)
        end
    end
    isempty(found) && return 0
    append!(keep.recursions, found)
    return add_to_list!(keep, found, "keep_new_recursion", new)
end

# ── the runs at compile time ────────────────────────────────────────────────

# The kept instances that a run of `start` can reach through the calls that the records name. `reached`
# holds the answer for each start. Code of an image that is not of the cone reaches no changed
# method, so the walk does not enter it.
function find_kept_of_run!(reached::Base.IdDict{Any, Vector{Core.MethodInstance}}, keep::Keep, new::NewCode,
                           start::Core.MethodInstance)
    haskey(reached, start) && return reached[start]
    found = Core.MethodInstance[]
    seen = Base.IdSet{Any}()
    queue = Core.MethodInstance[start]
    while !isempty(queue)
        named = pop!(queue)
        mi = find_new_instance(keep, named)
        (mi === nothing || mi in seen) && continue
        push!(seen, mi)
        mi in keep.kept && push!(found, mi)
        for codes in (mi in keep.kept ? keep.cone[mi] : NO_CODE, get(new.codes, mi, NO_CODE)), ci in codes
            isdefined(ci, :edges) && append!(queue, list_named_instances(ci.edges))
        end
    end
    reached[start] = found
    return found
end

# The functions that the compiler ran for the record `trace`: each function with a value of a run,
# and the generator of each generated method that the change after `world` defined. The generator of
# an older method runs in the world of its method, where kept code is the code of that world.
function list_runs(trace, world::UInt)
    found = Core.MethodInstance[]
    append!(found, trace.values)
    for read in trace.generated
        method = read.instance.def
        (method isa Method && has_generator(method) && method.primary_world > world) || continue
        append!(found, list_generator_instances(method))
    end
    return found
end

# The method instances of the function that the generator of `method` calls.
function list_generator_instances(method::Method)
    called = something(rc_generator_function(method), method.generator)
    found = Core.MethodInstance[]
    matches = Base._methods_by_ftype(Tuple{Core.Typeof(called), Vararg{Any}}, -1, Base.get_world_counter())
    matches === nothing && return found
    for match in matches
        append!(found, Base.specializations((match::Core.MethodMatch).method))
    end
    return found
end

# End the new code with a value of a run that can go through kept code, and the code of each kept
# instance that such a run can reach. Their kept callers stay, and the next round compares the new
# summaries with those that the callers read. Answers the instances that left the kept ones.
function renew_runs!(keep::Keep, new::NewCode)
    reached = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    renewed = Base.IdSet{Any}()
    holders = Core.CodeInstance[]
    for (mi, codes) in new.codes, ci in codes
        trace = find_read_trace(ci)
        trace === nothing && continue
        through_kept = false
        for start in list_runs(trace, keep.world)
            found = find_kept_of_run!(reached, keep, new, start)
            isempty(found) && continue
            through_kept = true
            union!(renewed, found)
        end
        through_kept && push!(holders, ci)
    end
    keep.counts["keep_runs_through_kept"] = get(keep.counts, "keep_runs_through_kept", 0) + length(holders)
    for ci in holders
        ci.max_world == OPEN && ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, ci.min_world - 1)
    end
    members = collect(Core.MethodInstance, renewed)
    union!(keep.renewed, members)
    end_kept_code!(keep, members, new)
    return members
end

# ── the end of kept code ────────────────────────────────────────────────────

# Put `members` into the list for the reason `key`, with the rules of a member. The kept instances among
# the new members of the list leave the kept ones. Answers their count.
function add_to_list!(keep::Keep, members::Vector{Any}, key::String, new::NewCode)
    add_members!(keep.work, members, key)
    add_by_rules!(keep.work, keep.data)
    left = Any[mi for mi in keep.kept if mi in keep.list]
    for mi in left
        compiled = list_machine_code(keep.cone[mi])
        isempty(compiled) || (keep.old[mi] = compiled)
    end
    end_kept_code!(keep, left, new)
    return length(left)
end

# The instances `members` leave the kept ones. Their code ends with no walk, so their kept callers
# stay. New code that names one of them read its old code, so it ends with the walk of the runtime.
function end_kept_code!(keep::Keep, members::Vector, new::NewCode)
    for mi in members
        mi in keep.kept || continue
        delete!(keep.kept, mi)
        for ci in keep.cone[mi]
            ci.max_world == OPEN && (@atomic :monotonic ci.max_world = keep.ended_at[ci])
        end
        for caller in get(new.callers, mi, NO_CALLERS), ci in new.codes[caller]
            ci.max_world == OPEN && ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, ci.min_world - 1)
        end
    end
    return nothing
end

# ── the rounds ──────────────────────────────────────────────────────────────

# Infer all that the exit of this process infers when it compiles the instances `marked`, the code `code`
# and the methods `methods` of the file: the instance that the runtime compiles in the place of one of
# them, and the code that only a compile ahead of time asks for. The exit then infers nothing more, so
# the questions of this file see all the code of the file. The function is that of the exit, with no
# machine code.
function infer_for_exit!(marked::Vector{Core.MethodInstance}, code::Vector{Any}, methods::Vector{Any})
    world = Base.get_world_counter()
    asked = Any[]
    append!(asked, marked)
    for ci in code
        Base.Compiler.enqueue_specialization!(false, asked, Base.get_ci_mi(ci::Core.CodeInstance))
    end
    Base.Compiler.enqueue_specializations!(false, methods, asked)
    compiled = Any[]
    for item in asked
        if item isa Core.MethodInstance
            item = Base.Compiler.process_method_instance_for_compilation(item, world)
            item === nothing && continue
        end
        push!(compiled, item)
    end
    ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 1)
    Base.invoke_in_typeinf_world(Base.Compiler.typeinf_ext_toplevel, compiled, UInt[world], Base.Compiler.TRIM_NO, true)
    ccall(:jl_set_type_infer_preserve_ir, Cvoid, (Int8,), 0)
    return nothing
end

# Infer the marked instances of `lacking` on `threads` threads, and ask the questions of this file until
# no question ends code. `lists` are the lists of calls that the file prepares, and `code` and `methods` the
# new code and the new methods that the file carries (`changes_select`). `lacking` takes each instance
# that a round adds: a member of the list that the file must hold, a call of `lists` whose code
# ended again, and a call of `left` that a round inferred (`take_inferred_calls!`). The others of `left` are for a next child.
function run_rounds!(keep::Keep, lists::Vector{Vector{RecordedCall}}, lacking::LackingCalls, left::LackingCalls,
                     code::Vector{Any}, methods::Vector{Any}, threads::Int)
    rounds = exit_ns = question_ns = 0
    while true
        rounds += 1
        infer_marked!(lacking.instances, threads)
        started = time_ns()
        infer_for_exit!(lacking.instances, code, methods)
        while true
            taken = take_inferred_calls!(lacking, left)
            isempty(taken) && break
            infer_marked!(taken, threads)
            infer_for_exit!(taken, Any[], Any[])
        end
        inferred = time_ns()
        new = find_new_code_of_child()
        has_ended = add_new_recursions!(keep, new) > 0 || !isempty(test_summaries!(keep, false))
        renewed = has_ended ? NO_CALLERS : renew_runs!(keep, new)
        exit_ns += inferred - started
        question_ns += time_ns() - inferred
        has_ended || !isempty(renewed) || break
        infer_marked!(renewed, threads)
        add_members_to_compile!(lacking, keep)
        more = find_calls_ended_again(lists, lacking, left)
        append!(lacking.signatures, more.signatures)
        append!(lacking.instances, more.instances)
    end
    counts = keep.counts
    counts["keep_rounds"], counts["keep_renewed"] = rounds, length(keep.renewed)
    counts["keep_exit_infer_us"], counts["keep_questions_us"] = round(Int, exit_ns / 1000), round(Int, question_ns / 1000)
    return nothing
end
