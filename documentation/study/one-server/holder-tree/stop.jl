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
# The audit of the study lists doors: places where kept code can differ from new code. The rules of
# the list close the doors that stored data can show (`add_by_rules!`), and a jump at each old entry
# closes the door of old machine code. The Julia of the branch `current-code` closes the door of
# old code with no machine code: a call of the current world that names an instance of a replaced
# method, or ended code, runs the code of the method in its place, and the JIT and the compile ahead
# of time do not compile such a callee. The Julia of the branch `atomic-copies` closes the door of
# a copy that LLVM makes for an atomic modify: the trace names each callee that LLVM can copy. The
# Julia of the branch `generated-bodies` writes into the trace what each run of a generator gave to
# the inference, and the stop runs each such generator again (`find_generator_reason`).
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
const REFUSE_JUMPS = Ref(false) # --refuse-jumps: a holder writes no jump, so each old entry takes the way back
const OPEN = typemax(UInt)
const NO_CODE = Core.CodeInstance[]
const O_RDWR = Cint(2)
const PAGE = 4096
const NO_CALLERS = Core.MethodInstance[]

# The pointer of the call of a code instance with a constant result: a call of it returns the
# constant and compiles no body.
get_constant_call() = UInt(unsafe_load(cglobal(:jl_fptr_const_return_addr, Ptr{Cvoid})))

struct Stop
    world::UInt                                         # the world before the change
    changed::Base.IdSet{Any}                            # the methods that the change replaced
    cone::Base.IdDict{Any, Vector{Core.CodeInstance}}   # each method instance of the cone: its ended code
    old::Base.IdDict{Any, Vector{Core.CodeInstance}}    # each instance of the list: its old code with machine code, one for each entry
    list::Base.IdSet{Any}
    kept::Base.IdSet{Any}
    callers::Base.IdDict{Any, Vector{Core.MethodInstance}}   # each named instance: the instances of the cone that name it
    ended_at::Base.IdDict{Any, UInt}                    # each kept code instance: its last world after the walk
    counts::Dict{String, Int}
    notes::Vector{String}                               # the members that a rule put into the list, and the first members that failed the test
    current::Base.IdDict{Any, Any}                      # each method that dispatch does not find: the method in its place, or `nothing`
    old_methods::Vector{Method}                         # each method that dispatch does not find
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

# The code instances of `codes` with machine code, one for each entry.
function list_machine_code(codes::Vector{Core.CodeInstance})
    found = Core.CodeInstance[]
    entries = UInt[]
    for ci in codes
        entry = UInt(getfield(ci, :specptr))
        (entry == 0 || entry in entries) && continue
        push!(entries, entry)
        push!(found, ci)
    end
    return found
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

# Whether `ci` has stored source, which a caller can copy.
function has_source(ci::Core.CodeInstance)
    isdefined(ci, :inferred) || return false
    inferred = ci.inferred
    return inferred isa String || inferred isa Core.CodeInfo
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
# of its calls can find another method now (`scan_edges!`). It needs new code when a run of a
# generator after the change gives another result than the run of its inference
# (`find_generator_reason`), or its method has a generator and its trace holds no body of its own
# instance, and when it names an instance of a changed method
# that had no code before the change (`find_no_code_callers`). The rules of a member then add more
# (`add_by_rules!`). And it needs new code when its ended code is in no image: new code of a file
# can name kept code only as an object of an image. The writer copies other code into the file,
# and the stock check of a holder refuses the copy, because the copy names the ended code of a
# member. The body of such code did not change, so it starts no rule of a member until a rule puts
# it into the list.
function compute_stop(world::UInt, changed::Base.IdSet{Any})
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    cone = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    old_codes = Base.IdDict{Any, Vector{Core.CodeInstance}}()   # each instance of a changed method: its code that was valid before the change
    old = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    list = Base.IdSet{Any}()
    counts = Dict{String, Int}()
    for key in STOP_REASONS
        counts[key] = 0
    end
    current = Base.IdDict{Any, Any}()
    added = find_added(methods, world, changed)
    counts["stop_added_methods"] = length(added)
    old_methods = Method[]
    for m in methods
        is_current(m) || push!(old_methods, m)
        of_changed = m in changed
        for mi in Base.specializations(m)
            codes = list_code(mi, world, of_changed)
            isempty(codes) && continue
            if of_changed
                push!(list, mi)
                counts["stop_of_changed"] += 1
                valid = Core.CodeInstance[]
                for ci in codes
                    ci.max_world >= world && push!(valid, ci)
                end
                old_codes[mi] = valid
            else
                cone[mi] = codes
                counts["stop_cone_code"] += length(codes)
                if find_current_method(current, m) === nothing
                    push!(list, mi)
                    counts["stop_of_gone"] += 1
                end
            end
            compiled = list_machine_code(codes)
            isempty(compiled) || (old[mi] = compiled)
        end
    end
    copiers = Base.IdDict{Any, Vector{Core.MethodInstance}}()   # each copied instance: the instances that hold a copy
    named = Base.IdDict{Any, Vector{Core.MethodInstance}}()     # each instance that an edge names as an instance: the instances that name it so
    in_no_image = Base.IdSet{Any}()
    callers = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    notes = String[]                                            # each member of the rule of the generators, with the instance of its entry
    runs = GeneratorRuns(Base.IdDict{Any, Any}(), current, 0, UInt64(0))
    for (mi, codes) in cone
        for ci in codes
            iszero(ccall(:jl_object_in_image, Cint, (Any,), ci)) && push!(in_no_image, mi)
            trace = find_read_trace(ci)
            if trace === nothing
                mi in list || (push!(list, mi); counts["stop_no_trace"] += 1)
            else
                if has_generator(mi.def) && !has_own_body(trace, mi) && !(mi in list)
                    push!(list, mi)
                    counts["stop_generator"] += 1
                    push!(notes, string("rule\tstop_generator\t", mi, "\t", mi))
                end
                for callee in trace.values
                    (haskey(cone, callee) || is_of_replaced(callee, changed)) || continue
                    mi in list || (push!(list, mi); counts["stop_value"] += 1)
                end
                for callee in trace.copies
                    push!(get!(Vector{Core.MethodInstance}, copiers, callee), mi)
                    is_of_replaced(callee, changed) && !(mi in list) && (push!(list, mi); counts["stop_copy"] += 1)
                end
                if !(mi in list)
                    reason, read_instance = find_generator_reason(runs, trace)
                    if !isempty(reason)
                        push!(list, mi)
                        counts[reason] += 1
                        push!(notes, string("rule\t", reason, "\t", mi, "\t", read_instance))
                    end
                end
            end
            isdefined(ci, :edges) || continue
            reason = scan_edges!(callers, mi, ci.edges, world, changed, current, added)
            note_instance_edges!(named, mi, ci.edges, changed, current)
            isempty(reason) || mi in list || (push!(list, mi); counts["stop_" * reason] += 1)
        end
    end
    counts["stop_generator_runs"] = runs.count
    counts["stop_generator_us"] = round(Int, runs.time_ns / 1000)
    for mi in find_no_code_callers(callers, changed, old_codes)
        mi in list || (push!(list, mi); counts["stop_no_code"] += 1)
    end
    # the recursion groups, from the callers in the cone and the callees of the old code of the
    # changed methods
    callers_of_changed = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for (mi, codes) in old_codes, ci in codes
        isdefined(ci, :edges) && scan_edges!(callers_of_changed, mi, ci.edges, world, changed, current, added)
    end
    nodes = collect(keys(cone))
    append!(nodes, keys(old_codes))
    group_of = Base.IdDict{Any, Vector{Any}}()
    groups = find_recursion_groups(nodes, callers, callers_of_changed)
    for group in groups, mi in group
        group_of[mi] = group
    end
    counts["stop_recursion_groups"] = length(groups)
    work = ListWork(list, Base.IdSet{Any}(), Any[], counts, notes)
    for mi in list
        push!(work.queue, mi)
    end
    for mi in in_no_image
        mi in list && continue
        push!(list, mi)
        push!(work.quiet, mi)
        counts["stop_in_no_image"] += 1
    end
    add_by_rules!(work, RuleData(cone, old_codes, callers, copiers, named, group_of))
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
    return Stop(world, changed, cone, old, list, kept, callers, Base.IdDict{Any, UInt}(), counts, work.notes, current,
                old_methods)
end

# The counts of the reasons for which a method instance goes into the list.
const STOP_REASONS = ("stop_of_changed", "stop_no_trace", "stop_value", "stop_copy", "stop_cone_code", "stop_of_gone",
                      "stop_binding", "stop_dispatch", "stop_in_no_image", "stop_generator", "stop_generator_body",
                      "stop_generator_limit", "stop_no_code", "stop_exception", "stop_instance_edge", "stop_recursion")

# ── the rules of the list ───────────────────────────────────────────────────
#
# The audit in the study of the stop (README.md of `equal-summary`, "The audit: each place that
# reads a callee") lists the places where kept code can differ from new code. These rules close
# those that stored data can show.

# Whether the code of `m` comes from a generator.
has_generator(m::Method) = isdefined(m, :generator)
has_generator(@nospecialize(m)) = false

# ── the rule of the generators (D4, D6) ─────────────────────────────────────
#
# Each inference frame of a generated method runs the generator: the frame of the instance, and a
# frame with constant arguments in the inference of a caller. A caller in a recursion also runs the
# generator of a callee, to read the method for the limit of the recursion. A run can give another
# result after a change: a generator of the user can read more than its arguments (the door D4),
# and the lowering of a generated body expands its macros in the world of the frame (the door D6).
# The trace holds an entry with what each run gave (`Base.Compiler.GeneratedRead`). A new inference
# of a member runs the same generators for the same method instances, so the rule runs each one
# again in the world after the change, and compares.

# The runs of the generators in one stop: for each method instance, what a run in the world after
# the change gave, and the count and the time of the runs.
mutable struct GeneratorRuns
    const results::Base.IdDict{Any, Any}
    const current::Base.IdDict{Any, Any}   # each method that dispatch does not find: the method in its place, or `nothing`
    count::Int
    time_ns::UInt64
end

# What a new inference of a frame of `old` gets from the generator: the result of a run for the
# method instance in the place of `old`, in the world after the change. `nothing` when the run
# gives no body, and `missing` when no method with a generator has the place of the method of
# `old`. Each method instance runs once in a stop.
function run_generator!(runs::GeneratorRuns, old::Core.MethodInstance)
    haskey(runs.results, old) && return runs.results[old]
    new = find_new_instance(runs.current, old)
    result = missing
    if new !== nothing && has_generator(new.def)
        started = time_ns()
        result = Base.Compiler.get_staged(new, Base.get_world_counter())
        runs.time_ns += time_ns() - started
        runs.count += 1
    end
    runs.results[old] = result
    return result
end

# The method for the limit of a recursion in the result of a run, as the compiler reads it
# (`method_for_inference_heuristics`): the field of a body when it holds a method, else `nothing`.
function get_limit_method(@nospecialize(result))
    result isa Core.CodeInfo || return nothing
    method = result.method_for_inference_limit_heuristics
    return method isa Method ? method : nothing
end

# Whether `trace` holds the body of a frame of `mi` itself.
function has_own_body(trace, mi::Core.MethodInstance)
    for read in trace.generated
        read.instance === mi && read.kind === Base.Compiler.READ_BODY && return true
    end
    return false
end

# The reason for which the rule of the generators puts the holder of `trace` into the list, and the
# method instance of the entry; or "" when each run gives what the entry holds. A run that finds
# no method in the place of the method of an entry gives another result.
function find_generator_reason(runs::GeneratorRuns, trace)
    for read in trace.generated
        result = run_generator!(runs, read.instance)
        if read.kind === Base.Compiler.READ_BODY
            (result !== missing && is_same_body(read.value, result)) || return "stop_generator_body", read.instance
        elseif read.kind === Base.Compiler.READ_LIMIT_METHOD
            (result !== missing && get_limit_method(result) === read.value) || return "stop_generator_limit", read.instance
        else
            return "stop_generator_body", read.instance
        end
    end
    return "", nothing
end

# Whether two results of a run of a generator are the same: both `nothing`, or two bodies that are
# the same part by part. Two `CodeInfo` objects are the same when each field is the same. A field
# that is a vector is the same when each element is the same as a statement
# (`is_same_statement`). Each other field is the same when it is `===`: a `DebugInfo` is
# immutable, so `===` compares each of its fields. The compare leaves out the field
# `has_image_globalref` (`IMAGE_GLOBAL_FIELD`): it holds whether the module of a global of a
# statement is in an image in the process of the run, so a body that the file of a package
# stores for a generator of that package has `false`, and each run after the load has `true`. The
# statements compare by `===`, so the field adds only the state of the modules in the process.
const IMAGE_GLOBAL_FIELD = Base.fieldindex(Core.CodeInfo, :has_image_globalref)

function is_same_body(@nospecialize(old), @nospecialize(new))
    old === nothing && return new === nothing
    (old isa Core.CodeInfo && new isa Core.CodeInfo) || return false
    for i in 1:fieldcount(Core.CodeInfo)
        i == IMAGE_GLOBAL_FIELD && continue
        isdefined(old, i) == isdefined(new, i) || return false
        isdefined(old, i) || continue
        a, b = getfield(old, i), getfield(new, i)
        if a isa Vector
            (typeof(a) === typeof(b) && length(a) == length(b)) || return false
            for j in 1:length(a)
                isassigned(a, j) == isassigned(b, j) || return false
                isassigned(a, j) && !is_same_statement(a[j], b[j]) && return false
            end
        elseif a !== b
            return false
        end
    end
    return true
end

# Whether two statements are the same: `===`, or two expressions with the same head and arguments
# that are the same. A value that is not an expression is the same only when it is `===`, so two
# arrays with equal elements are not the same: code can change one of them. One exception: the
# runtime copies the expression under a `:copyast` at each run of the code, so no code sees its
# identity, and it compares part by part.
function is_same_statement(@nospecialize(a), @nospecialize(b))
    a === b && return true
    (a isa Expr && b isa Expr) || return false
    (a.head === b.head && length(a.args) == length(b.args)) || return false
    copied = a.head === :copyast
    for i in 1:length(a.args)
        x, y = a.args[i], b.args[i]
        if copied && x isa QuoteNode && y isa QuoteNode
            x, y = x.value, y.value
        end
        is_same_statement(x, y) || return false
    end
    return true
end

# The method instances of the cone that name an instance of a changed method with no code that was
# valid before the change: their inference read a frame of the callee, and no stored summary of
# the callee can be tested (the door D2).
function find_no_code_callers(callers::Base.IdDict{Any, Vector{Core.MethodInstance}}, changed::Base.IdSet{Any},
                              old_codes::Base.IdDict{Any, Vector{Core.CodeInstance}})
    found = Core.MethodInstance[]
    for (callee, named_by) in callers
        ((callee::Core.MethodInstance).def in changed && isempty(get(old_codes, callee, NO_CODE))) || continue
        append!(found, named_by)
    end
    return found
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

# Whether old code of `codes` stores an exception type that is not `Any` and not `Union{}`.
# Inference can then hold a constant or a struct with a known field for the exception, which no
# stored summary holds. The compiler never stores the type `Any` for such a refined result
# (`widenconst`), so a caller of code that stores `Any` got only the type (the door D1).
function can_give_exception(codes::Vector{Core.CodeInstance})
    for ci in codes
        type = ci.exctype
        (type === Union{} || type === Any) && continue
        return true
    end
    return false
end

# The data that the rules of a member read.
struct RuleData
    cone::Base.IdDict{Any, Vector{Core.CodeInstance}}
    old_codes::Base.IdDict{Any, Vector{Core.CodeInstance}}
    callers::Base.IdDict{Any, Vector{Core.MethodInstance}}
    copiers::Base.IdDict{Any, Vector{Core.MethodInstance}}
    named::Base.IdDict{Any, Vector{Core.MethodInstance}}
    group_of::Base.IdDict{Any, Vector{Any}}   # each method instance of a recursion group: its group
end

# The list while the rules add to it: the quiet members, which start no rule, the members whose
# rules wait, the counts of the reasons, and the first members that each rule added.
struct ListWork
    list::Base.IdSet{Any}
    quiet::Base.IdSet{Any}
    queue::Vector{Any}
    counts::Dict{String, Int}
    notes::Vector{String}
end

# The old code of a member: its ended code, or for an instance of a changed method the code that
# was valid before the change.
find_old_codes(data::RuleData, @nospecialize(mi)) = haskey(data.cone, mi) ? data.cone[mi] : get(data.old_codes, mi, NO_CODE)

# Put each method instance of `members` into the list for the reason `key`, and let its rules wait.
function add_members!(work::ListWork, members::Vector, key::String)
    for mi in members
        if mi in work.quiet
            delete!(work.quiet, mi)
            work.counts["stop_in_no_image"] -= 1
        elseif mi in work.list
            continue
        else
            push!(work.list, mi)
        end
        push!(work.queue, mi)
        work.counts[key] += 1
        key == "stop_copy" || work.counts[key] > 5 || push!(work.notes, string("rule\t", key, "\t", mi))
    end
    return nothing
end

# The rules that put a method instance into the list because of a member, until no rule adds one:
# - the copy: each method instance that holds a copy of a member;
# - D1, the exception: each caller of a member whose old code can give an exception that inference
#   holds as a refined result (`can_give_exception`);
# - N2, the edge of an instance: each method instance whose edge names a member as an instance and
#   not as a code instance: its inference read a frame of the member, and no stored summary;
# - N1, the recursion: each method instance of a recursion group that holds a member.
function add_by_rules!(work::ListWork, data::RuleData)
    while !isempty(work.queue)
        member = pop!(work.queue)
        add_members!(work, get(data.copiers, member, NO_CALLERS), "stop_copy")
        can_give_exception(find_old_codes(data, member)) &&
            add_members!(work, get(data.callers, member, NO_CALLERS), "stop_exception")
        add_members!(work, get(data.named, member, NO_CALLERS), "stop_instance_edge")
        group = get(data.group_of, member, nothing)
        group === nothing || add_members!(work, group, "stop_recursion")
    end
    return nothing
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
# the result type, the type of the exception, the effects, the refined result and the escape facts.
# Two refined results that are equal as lattice elements and not as objects differ by the reason
# `refined_object`.
function find_summary_difference(old::Core.CodeInstance, new::Core.CodeInstance)
    old.rettype === new.rettype || return "rettype"
    old.exctype === new.exctype || return "exctype"
    old.ipo_purity_bits == new.ipo_purity_bits || return "effects"
    isdefined(old, :rettype_const) == isdefined(new, :rettype_const) || return "const_defined"
    if isdefined(old, :rettype_const)
        has_equal_refined_result(old, new) || return "const"
        has_same_refined_result(old, new) || return "refined_object"
    end
    a, b = find_escape_facts(old), find_escape_facts(new)
    a === nothing && b === nothing && return ""
    a === nothing && return "escape_old_none"
    b === nothing && return "escape_new_none"
    a.argescapes == b.argescapes || return "escape_arguments"
    a.argaliases == b.argaliases || return "escape_aliases"
    return ""
end

has_equal_summary(old::Core.CodeInstance, new::Core.CodeInstance) = isempty(find_summary_difference(old, new))

# Whether two code instances have an equal refined result as lattice elements: the constant, the
# partial struct or the condition that the compiler stores with the result type.
function has_equal_refined_result(old::Core.CodeInstance, new::Core.CodeInstance)
    lattice = Base.Compiler.fallback_ipo_lattice
    return Base.Compiler.is_lattice_equal(lattice, Base.Compiler.cached_return_type(old),
                                          Base.Compiler.cached_return_type(new))
end

# Whether two code instances have the same refined result as objects (`is_same_object_tree`). Two
# results can be equal as lattice elements and be two different objects, as `Const(nothing)` and
# `Nothing` for a field of a partial struct, and a caller can make different code from each.
function has_same_refined_result(old::Core.CodeInstance, new::Core.CodeInstance)
    return is_same_object_tree(Base.Compiler.cached_return_type(old), Base.Compiler.cached_return_type(new))
end

# The types of a refined result whose fields the compare of two objects walks. A `Const` is not
# one: its value is a leaf.
const REFINED_NODES = (Core.PartialStruct, Core.InterConditional, Core.InterMustAlias, Core.PartialOpaque,
                       Core.PartialTask)

function is_refined_node(kind::DataType)
    for node in REFINED_NODES
        node === kind && return true
    end
    return false
end

# Whether `a` and `b` are the same tree of objects. A node is an object of `REFINED_NODES` or a
# vector, and two nodes are the same when they have the same type and each field or element is the
# same by this rule. Two leaves are the same when they are `===`.
function is_same_object_tree(@nospecialize(a), @nospecialize(b))
    a === b && return true
    kind = typeof(a)
    kind === typeof(b) || return false
    if a isa Vector
        length(a) == length(b) || return false
        for i in 1:length(a)
            isassigned(a, i) == isassigned(b, i) || return false
            isassigned(a, i) && !is_same_object_tree(a[i], b[i]) && return false
        end
        return true
    end
    is_refined_node(kind) || return false
    for i in 1:fieldcount(kind)
        isdefined(a, i) == isdefined(b, i) || return false
        isdefined(a, i) && !is_same_object_tree(getfield(a, i), getfield(b, i)) && return false
    end
    return true
end

# The form of the entry of `code`: the kind of its pointer of the call. A pointer that is not one
# of the runtime calls the specialized entry (a `jfptr` wrapper).
function get_entry_form(code::Core.CodeInstance)
    call = UInt(getfield(code, :invoke))
    call == 0 && return :none
    call == get_constant_call() && return :constant
    call == UInt(unsafe_load(cglobal(:jl_fptr_args_addr, Ptr{Cvoid}))) && return :args
    call == UInt(unsafe_load(cglobal(:jl_fptr_sparam_addr, Ptr{Cvoid}))) && return :type_parameters
    call == UInt(unsafe_load(cglobal(:jl_fptr_interpret_call_addr, Ptr{Cvoid}))) && return :interpreted
    return :specialized
end

# Whether the machine code of `mi` takes its type parameters at run time, as `uses_specsig` of the
# code generator computes it (`codegen.cpp:3388-3400`): the method has more type parameters than
# the method instance has values, or a value is not a type with no free variable.
function needs_type_parameters(mi::Core.MethodInstance)
    method = mi.def
    method isa Method || return false
    count = 0
    signature = method.sig
    while signature isa UnionAll
        count += 1
        signature = signature.body
    end
    count == length(mi.sparam_vals) || return true
    for value in mi.sparam_vals
        (value isa Core.SimpleVector || Base.has_free_typevars(value)) && return true
    end
    return false
end

# The types of the arguments of the entry of `code` (`get_ci_abi` of the code generator).
function get_call_types(code::Core.CodeInstance)
    def = code.def
    def isa Core.ABIOverride && return def.abi
    return Base.get_ci_mi(code).specTypes
end

# The part of the form of the entry in which two code instances differ, or "" when a call of the
# old entry fits the new entry (`emit_invoke`, `codegen.cpp:6240-6266`): the flag of a specialized
# entry, the kind of the pointer of the call, the type parameters at run time, and the types of the
# arguments. The result type is part of the summary.
function find_form_difference(old::Core.CodeInstance, new::Core.CodeInstance)
    (old.flags & 0x1) == (new.flags & 0x1) || return "call_form_flag"
    get_entry_form(old) === get_entry_form(new) || return "call_form_entry"
    needs_type_parameters(Base.get_ci_mi(old)) == needs_type_parameters(Base.get_ci_mi(new)) ||
        return "call_form_type_parameters"
    get_call_types(old) === get_call_types(new) || return "call_form_types"
    return ""
end

# The kind of the refined result of `code`, for the count of each kind: the key `stop_refined_*`.
function get_refined_kind(code::Core.CodeInstance)
    result = Base.Compiler.cached_return_type(code)
    result isa Core.Const && return "stop_refined_constant"
    result isa Core.PartialStruct && return "stop_refined_partial_struct"
    result isa Core.InterConditional && return "stop_refined_condition"
    return "stop_refined_other"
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
# of the entry (`find_form_difference`). The file of a child holds the new code of each member that the child marks, also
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
            if isdefined(old, :rettype_const)
                key = get_refined_kind(old)
                stop.counts[key] = get(stop.counts, key, 0) + 1
            end
            isempty(reason) || continue
            reason = find_summary_difference(old, new)
        end
        if isempty(reason) && machine_code && haskey(stop.old, mi)
            UInt(getfield(new, :specptr)) == 0 && (reason = "no_new_machine_code")
            for old in stop.old[mi]
                isempty(reason) || break
                reason = find_form_difference(old, new)
            end
        end
        isempty(reason) && continue
        push!(failed, mi)
        key = "stop_failed_" * reason
        stop.counts[key] = get(stop.counts, key, 0) + 1
        stop.counts[key] <= 5 && push!(stop.notes, describe_member(stop, mi, reason))
    end
    stop.counts["stop_tested"] = tested
    stop.counts["stop_failed"] = length(failed)
    ended = end_callers_again!(stop, failed)
    stop.counts["stop_ended_again"] = length(ended)
    return ended
end

# The way back for each member of `members`: its kept callers end again through the walk of the
# runtime, which ends each code that depends on them. Answers the method instances that end again.
function end_callers_again!(stop::Stop, members::Vector)
    for callee in members, mi in get(stop.callers, callee, NO_CALLERS)
        mi in stop.kept || continue
        for ci in stop.cone[mi]
            ci.max_world == OPEN && ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, stop.ended_at[ci])
        end
    end
    ended = Core.MethodInstance[]
    for mi in stop.kept
        find_valid_code(mi) === nothing && push!(ended, mi)
    end
    for mi in ended
        delete!(stop.kept, mi)
    end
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

# Add each old body that the load added to the old code of `stop`: code of an instance of a method
# that dispatch does not find, with machine code and a first world after the world before the load.
# The exit of a compiler child compiles such a body when kept code calls the ended code of a member
# directly (the second form of the door D3). The stock check puts the foreign code of a file into
# the cache of its instance, so this runs after the check.
function add_loaded_old_code!(stop::Stop)
    added = 0
    for m in stop.old_methods, mi in Base.specializations(m)
        loaded = Core.CodeInstance[]
        for ci in list_code(mi, stop.world, true)
            ci.min_world > stop.world && push!(loaded, ci)
        end
        isempty(loaded) && continue
        olds = get(stop.old, mi, Core.CodeInstance[])
        entries = list_machine_code(vcat(olds, loaded))
        length(entries) > length(olds) || continue
        added += length(entries) - length(olds)
        stop.old[mi] = entries
    end
    stop.counts["stop_loaded_old_code"] = added
    return nothing
end

# A jump at each old entry of a member of the list to the entry of its new code (the door D5). A
# jump needs new machine code with the same form of the entry, and an old entry at a multiple of 16
# bytes: the 14 bytes then end before the next function. The way back ends the kept callers of
# each member with an old entry that takes no jump, for each reason: no new machine code, another
# form, an entry that is not aligned, a write that fails, and `REFUSE_JUMPS`. The count
# `jump_at_loaded_code` is of the jumps at old code that the load added: an old body that the exit
# of a compiler child compiled. Answers the members with an old entry that takes no jump.
function write_jumps!(stop::Stop)
    counts = stop.counts
    counts["jumps"] = counts["jump_no_new_code"] = counts["jump_other_form"] = counts["jump_unaligned"] = 0
    counts["jump_failed"] = counts["jump_pages"] = counts["jump_pages_of_file"] = counts["jump_refused"] = 0
    counts["jump_more_entries"] = counts["jump_ended_again"] = counts["jump_at_loaded_code"] = 0
    no_jump = Core.MethodInstance[]   # the members with an old entry that takes no jump
    isempty(stop.old) && return no_jump
    memory = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", O_RDWR)
    memory < 0 && error("the holder can not open /proc/self/mem")
    pagemap = open("/proc/self/pagemap")
    pages = Base.IdSet{Any}()
    try
        for (mi, olds) in stop.old
            length(olds) > 1 && (counts["jump_more_entries"] += 1)
            new = find_new_code(stop, mi)
            target = new === nothing ? UInt(0) : UInt(getfield(new, :specptr))
            if target == 0
                counts["jump_no_new_code"] += 1
                push!(no_jump, mi)
                continue
            end
            for old in olds
                if !isempty(find_form_difference(old, new))
                    counts["jump_other_form"] += 1
                    push!(no_jump, mi)
                    continue
                end
                if REFUSE_JUMPS[]
                    counts["jump_refused"] += 1
                    push!(no_jump, mi)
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
                    old.min_world > stop.world && (counts["jump_at_loaded_code"] += 1)
                else
                    counts["jump_failed"] += 1
                    push!(no_jump, mi)
                end
            end
        end
    finally
        close(pagemap)
        ccall(:close, Cint, (Cint,), memory)
    end
    counts["jump_ended_again"] = length(end_callers_again!(stop, no_jump))
    return no_jump
end

# The method instances that the edges `edges` of a code instance name, as an instance or as one of
# its code instances.
function list_named_instances(edges::Core.SimpleVector)
    found = Core.MethodInstance[]
    for i in 1:length(edges)
        isassigned(edges, i) || continue
        item = edges[i]
        callee = item isa Core.CodeInstance ? Base.get_ci_mi(item) : item
        callee isa Core.MethodInstance && push!(found, callee)
    end
    return found
end

# The new code of the loaded file that names a member with an old entry that takes no jump (N6 of
# the study). The link can bind such code to the old entry of the member: the slot of a thunk, or
# an equal code instance. It is no kept caller, so the way back of `write_jumps!` does not end it.
# `internal` holds the code instances of the file, and `no_jump` the members. Each code instance
# of the file whose edges name such a member ends, through the walk of the runtime, which ends
# each code that depends on it. Its last world is the world before its first, so no call runs it.
# A member whose new code ends in this way leads to no valid code: its kept callers end again, and
# the rule runs for it too, until no member is new.
function end_file_code!(stop::Stop, internal::Vector{Any}, no_jump::Vector{Core.MethodInstance})
    counts = stop.counts
    counts["stop_file_code_ended"] = counts["stop_no_jump_again"] = 0
    isempty(no_jump) && return nothing
    namers = Base.IdDict{Any, Vector{Core.CodeInstance}}()   # each named instance: the code instances of the file that name it
    for item in internal
        (item isa Core.CodeInstance && item.owner === nothing && isdefined(item, :edges)) || continue
        for callee in list_named_instances(item.edges)
            push!(get!(Vector{Core.CodeInstance}, namers, callee), item)
        end
    end
    seen = Base.IdSet{Any}(no_jump)
    queue = copy(no_jump)
    while !isempty(queue)
        for member in queue, ci in get(namers, member, NO_CODE)
            ci.max_world == OPEN || continue
            ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, ci.min_world - 1)
            counts["stop_file_code_ended"] += 1
        end
        empty!(queue)
        for mi in keys(stop.old)
            mi in seen && continue
            find_new_code(stop, mi) === nothing || continue
            push!(seen, mi)
            push!(queue, mi)
        end
        counts["stop_no_jump_again"] += length(queue)
        end_callers_again!(stop, queue)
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
    add_loaded_old_code!(stop)
    started = time_ns()
    test_summaries!(stop, true)
    facts["stop_test_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    no_jump = write_jumps!(stop)
    end_file_code!(stop, internal, no_jump)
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
        for read in trace.generated
            push!(lines, string("generated\t", read.instance, "\t",
                                read.kind === Base.Compiler.READ_BODY ? "body" : "limit method", "\t",
                                describe_place(stop, read.instance)))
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

# The functions of the stop that a holder runs at a load: it compiles them before its freeze.
const HOLDER_STOP_CALLS = Any[
    Tuple{typeof(install_with_stop!), Dict{String, Int}, Core.SimpleVector, UInt, Base.IdSet{Any}, String},
    Tuple{typeof(stop_in_holder!), Dict{String, Int}, UInt, Base.IdSet{Any}, Vector{Any}, String},
    Tuple{typeof(compute_stop), UInt, Base.IdSet{Any}}, Tuple{typeof(keep!), Stop},
    Tuple{typeof(test_summaries!), Stop, Bool}, Tuple{typeof(write_jumps!), Stop},
    Tuple{typeof(add_loaded_old_code!), Stop},
    Tuple{typeof(find_changed), Base.IdSet{Any}},
    Tuple{typeof(end_callers_again!), Stop, Vector{Core.MethodInstance}},
    Tuple{typeof(end_file_code!), Stop, Vector{Any}, Vector{Core.MethodInstance}},
    Tuple{typeof(list_named_instances), Core.SimpleVector},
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
