# The keep of correct code. An edit ends the code of each caller of a changed method, and of each
# caller of such a caller: the cone. Most of that code stays correct, because it read only the
# summary of a callee (its result type, its effects, its refined result), and the summary did not
# change. The keep finds the method instances that need new code, the list, and makes the ended code
# of each other one valid again.
#
# The record of a code instance names each thing that the compiler used and that an edit can change:
# its edges, and a trace of its reads (`Base.Compiler.ReadTrace`). The trace names the callees with a
# copy of their body, the callees with a value of a run at compile time, what each run of a
# generator gave to the inference, and the globals that the edges do not name. Each entry is a
# question that the compiler asked, and the program holds the answer. The keep asks the questions
# of each ended code instance again:
#
# - another answer: the method instance goes into the list;
# - no question that the change can have given another answer (`can_have_other_answer`): the record
#   does not show why the code ended, so the method instance goes into the list and counts as
#   `keep_unexplained`. When one of its questions finds a method that the apply defined again with the
#   same code, that is why its code ended (`can_find_redefined`), and it counts as `keep_redefined`;
# - else the code stays.
#
# The program holds the answers only when the record of valid code names valid code. So after each
# load the holder puts the valid entry in the place of each entry of kept code that the change ended
# or replaced (`make_records_current!`).
#
# The rules of the list (`add_by_rules!`) close the places where stored data shows that kept code
# can differ from new code. A jump at each old entry of a member of the list leads old machine code
# to the new code (`write_jumps!`).
#
# A compiler child and a holder compute the list with one function, `compute_keep`. The child keeps
# code before its inference (`keep!`), and asks more questions after it (`rounds.jl`). The holder keeps code between the install of a file of
# changes and the stock check of its code (`install_with_keep!`). Both test the summaries of the
# members of the list (`test_summaries!`), and end the kept callers of a member again when its
# summary is not equal. The holder then writes a jump at each old entry of a member to its new
# entry.
#
# The child writes into its file which globals its apply set. The install of a file gives a
# global the world of the images as its first world, so a holder can not find them. The file also
# names the members of the list that only the new code shows (`Keep.recursions`).
#
# No function of this file makes a closure: the file of a child holds the closures that the child
# runs (`infer_marked!`).

# Whether the compiler of this Julia writes the traces that the keep reads. The runtime of such a
# Julia also has `jl_note_method_in_place`.
has_read_traces() = isdefined(Base.Compiler, :ReadTrace) && isdefined(Base.Compiler, :GlobalRead)

const OPEN = typemax(UInt)
const NO_CODE = Core.CodeInstance[]
const MEMORY_PAGE = 4096
const NO_CALLERS = Core.MethodInstance[]

# The pointer of the call of a code instance with a constant result: a call of it returns the
# constant and compiles no body.
get_constant_call() = UInt(unsafe_load(cglobal(:jl_fptr_const_return_addr, Ptr{Cvoid})))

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

struct Keep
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
    work::ListWork                                      # the list with the state of its rules
    data::RuleData
    recursions::Vector{Any}                             # the kept instances that a new recursion put into the list (`add_new_recursions!`)
    renewed::Base.IdSet{Any}                            # the kept instances with new code in the child only (`renew_runs!`)
end

# The methods that dispatch does not find: those that an edit replaced or deleted.
function find_gone()
    found = Base.IdSet{Any}()
    Base.visit(Core.methodtable) do m
        is_current(m) || push!(found, m)
    end
    return found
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

# The methods that the change after `world` replaced: those that have another method with the same
# signature in their place now, and that are not in `gone`, the methods that dispatch did not find
# before the change. A method in the place of one of `gone` is a new method: calls find it that found
# another method before. A method that is newer than `world` came and went with the change: the apply
# evaluates an expression again, and keeps the method of before when the two are equal.
function find_changed(gone::Base.IdSet{Any}, world::UInt)
    changed = Base.IdSet{Any}()
    Base.visit(Core.methodtable) do m
        m.primary_world <= world && changes_method_state(m) === :replaced && !(m in gone) && push!(changed, m)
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

# Whether dispatch finds the method `m` for its own signature. A method that an edit replaced and
# whose replacement went again has no mark of the dispatch, and dispatch finds it.
is_current(m::Method) = changes_method_state(m) === :current

# Whether a call can run the code `ci`: it did not end, and dispatch finds its method. Julia ends the
# code of the callers of a replaced method, and not the code of the method itself.
function is_valid_code(ci::Core.CodeInstance)
    ci.max_world == OPEN || return false
    method = Base.get_ci_mi(ci).def
    return !(method isa Method) || is_current(method)
end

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

find_new_instance(keep::Keep, old::Core.MethodInstance) = find_new_instance(keep.current, old)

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

# What the change after `world` did to the global `binding`, through its imports too:
# - `:same`: nothing;
# - `:equal`: it set the global, and each read and each store means the same as before;
# - `:changed`: a read or a store means something else.
# The compare is that of the compiler (`Base.Compiler.binding_access_key`), so it holds all that the
# compiler can read from a global.
function compare_global(binding::Core.Binding, world::UInt, now::UInt)
    isdefined(binding, :partitions) || return :same
    new = Base.lookup_binding_partition(now, binding)
    new.min_world <= world && Base.Compiler.is_leaf_partition(new) && return :same
    worlds = Base.Compiler.walk_binding_partition(binding, new, now, false).first
    world in worlds && return :same
    old = Base.lookup_binding_partition(world, binding)
    for write in (false, true)
        before = Base.Compiler.walk_binding_partition(binding, old, world, write).second
        after = Base.Compiler.walk_binding_partition(binding, new, now, write).second
        Base.Compiler.binding_access_key(before) === Base.Compiler.binding_access_key(after) || return :changed
    end
    return :equal
end

# The bindings of the module `mod` that the program resolved.
function list_bindings(mod::Module)
    found = Core.Binding[]
    bindings = ccall(:jl_module_get_bindings, Ref{Core.SimpleVector}, (Any,), mod)
    for i in 1:length(bindings)
        isassigned(bindings, i) || continue
        binding = bindings[i]
        binding isa Core.Binding && isdefined(binding, :partitions) && push!(found, binding)
    end
    return found
end

# The globals of the program that a change after `world` set, as `(module, name, changed)`.
# `changed` is false when each read and each store means the same as before. A global that imports
# a set one is one of them, in each loaded module.
function list_set_globals(world::UInt)
    found = Any[]
    now = Base.get_world_counter()
    seen = Base.IdSet{Module}()
    queue = collect(Module, values(Base.loaded_modules))
    while !isempty(queue)
        mod = pop!(queue)
        mod in seen && continue
        push!(seen, mod)
        for binding in list_bindings(mod)
            answer = compare_global(binding, world, now)
            answer === :same || push!(found, (mod, binding.globalref.name, answer === :changed))
            partition = Base.lookup_binding_partition(now, binding)
            Base.is_defined_const_binding(Base.binding_kind(partition)) || continue
            value = Base.partition_restriction(partition)
            value isa Module && value !== mod && parentmodule(value) === mod && push!(queue, value)
        end
    end
    return found
end

# The globals that a change set (`list_set_globals`): those that mean something else now, and those
# that mean the same.
struct SetGlobals
    changed::Base.IdSet{Any}
    equal::Base.IdSet{Any}
end

function get_set_globals(entries::Vector{Any})
    found = SetGlobals(Base.IdSet{Any}(), Base.IdSet{Any}())
    for entry in entries
        binding = convert(Core.Binding, GlobalRef(entry[1]::Module, entry[2]::Symbol))
        push!(entry[3]::Bool ? found.changed : found.equal, binding)
    end
    return found
end

is_set(binding::Core.Binding, set::SetGlobals) = binding in set.changed || binding in set.equal

# Tell the runtime for each method of `changed` which method is in its place. The insert of a method
# tells it only when the method replaces a valid one, and an apply deletes a method before it defines
# the next one. Code that runs at compile time calls the method in the place of the one that its
# machine code names, so the keep calls this before it makes code valid. Answers the count of the pairs.
function note_methods_in_place!(changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any})
    count = 0
    world = Base.get_world_counter()
    for old in changed
        new = find_current_method(current, old::Method)
        new === nothing && continue
        ccall(:jl_method_in_place, Any, (Any, UInt), old, world) === new && continue
        ccall(:jl_note_method_in_place, Cvoid, (Any, Any), old, new)
        count += 1
    end
    return count
end

# Note that `caller` names `callee`. Answers "dispatch" when the method of `callee` has no method in
# its place, and "stale" when an earlier change replaced it: the record then names no valid code.
# Else answers "".
function note_callee!(callers::Base.IdDict{Any, Vector{Core.MethodInstance}}, caller::Core.MethodInstance,
                      callee::Core.MethodInstance, changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any})
    method = callee.def
    if method isa Method && !is_current(method) && !(method in changed)
        return find_current_method(current, method) === nothing ? "dispatch" : "stale"
    end
    push!(get!(Vector{Core.MethodInstance}, callers, callee), caller)
    return ""
end

# Walk the callees of `edges`, in the form that `Base.Compiler.store_backedges` reads, and note
# each named method instance for `caller`. Answers why the code needs new code for a reason that
# is not a new body: "binding" when it names a global of `set` that means something else now,
# "dispatch" when one of its calls can find a method that the change added, or names a method that
# has no method in its place, "stale" when it names a method that an earlier change replaced; else "".
# The stock walk stays for these changes, so the keep leaves such code ended.
function scan_edges!(callers::Base.IdDict{Any, Vector{Core.MethodInstance}}, caller::Core.MethodInstance,
                     edges::Core.SimpleVector, set::SetGlobals, changed::Base.IdSet{Any}, current::Base.IdDict{Any, Any},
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
            isempty(reason) && item in set.changed && (reason = "binding")
            i += 1
        elseif item isa Method
            find_current_method(current, item) === nothing && (reason = "dispatch")
            i += 1
        elseif item isa Core.CodeInstance || item isa Core.MethodInstance
            callee = item isa Core.CodeInstance ? Base.get_ci_mi(item) : item
            can_find_added(callee.specTypes, added) && (reason = "dispatch")
            noted = note_callee!(callers, caller, callee, changed, current)
            isempty(noted) || (reason = noted)
            i += 1
        elseif !(item isa Type)
            # an entry of no known form: the keep leaves the code ended
            reason = "dispatch"
            i += 1
        else
            # a signature, then the method table for a call that the methods do not cover, or
            # the callee of an `invoke`
            can_find_added(item, added) && (reason = "dispatch")
            target = edges[i + 1]
            if target isa Core.CodeInstance || target isa Core.MethodInstance
                callee = target isa Core.CodeInstance ? Base.get_ci_mi(target) : target
                noted = note_callee!(callers, caller, callee, changed, current)
                isempty(noted) || (reason = noted)
            end
            i += 2
        end
    end
    return reason
end

# Whether the change can have given a question of the record of `ci` another answer: the record
# names a code instance that is not valid, an instance or a method that dispatch does not find, or a
# global that the change set; or a lookup of the record matches a method of `replaced` (the method
# that came in its place can have come after it went). `ended` holds the method instances with ended
# code.
function can_have_other_answer(ci::Core.CodeInstance, trace, ended::Base.IdDict{Any, Vector{Core.CodeInstance}},
                               set::SetGlobals, replaced::Vector{Method})
    edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
    for i in 1:length(edges)
        isassigned(edges, i) || continue
        item = edges[i]
        if item isa Core.CodeInstance
            is_valid_code(item) || return true
        elseif item isa Core.MethodInstance
            (haskey(ended, item) || (item.def isa Method && !is_current(item.def))) && return true
        elseif item isa Method
            is_current(item) || return true
        elseif item isa Core.Binding
            is_set(item, set) && return true
        end
    end
    for binding in trace.globals
        is_set(binding, set) && return true
    end
    for list in (trace.copies, trace.values), callee in list
        (haskey(ended, callee) || (callee.def isa Method && !is_current(callee.def))) && return true
    end
    for read in trace.generated
        method = read.instance.def
        method isa Method && !is_current(method) && return true
    end
    for i in 1:length(edges)
        isassigned(edges, i) || continue
        item = edges[i]
        item isa Type && can_find_added(item, replaced) && return true
        item isa Core.CodeInstance && can_find_added(Base.get_ci_mi(item).specTypes, replaced) && return true
    end
    return false
end

# Whether a question of the record of `ci` can find a method of `redefined`. Those methods stay, but
# the definition that the apply then deleted ended the code of their callers.
function can_find_redefined(ci::Core.CodeInstance, trace, redefined::Vector{Method})
    isempty(redefined) && return false
    edges = isdefined(ci, :edges) ? ci.edges : Core.svec()
    for i in 1:length(edges)
        isassigned(edges, i) || continue
        item = edges[i]
        item isa Method && item in redefined && return true
        sig = item isa Core.CodeInstance ? Base.get_ci_mi(item).specTypes : item isa Core.MethodInstance ? item.specTypes : item
        sig isa Type && can_find_added(sig, redefined) && return true
    end
    for list in (trace.copies, trace.values), callee in list
        can_find_added(callee.specTypes, redefined) && return true
    end
    return false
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
# for it: its method has no method in its place, its record names a global of `set` that means
# something else now, or one of its calls can find another method now (`scan_edges!`). It needs new
# code when the record shows no reason for its end (`can_have_other_answer`). It needs new code when
# a run of a generator after the change gives another result than the run of its inference
# (`find_generator_reason`), or its method has a generator and its trace holds no body of its own
# instance, and when it names an instance of a changed method
# that had no code before the change (`find_no_code_callers`). The rules of a member then add more
# (`add_by_rules!`). And it needs new code when its ended code is in no image: new code of a file
# can name kept code only as an object of an image. The writer copies other code into the file,
# and the stock check of a holder refuses the copy, because the copy names the ended code of a
# member. The body of such code did not change, so it starts no rule of a member until a rule puts
# it into the list. `recursions` holds the members that a compiler child put into the list because of a
# new recursion (`add_new_recursions!`). `redefined` holds the methods that the apply of a compiler child
# defined again with the same code.
function compute_keep(world::UInt, changed::Base.IdSet{Any}, set::SetGlobals, recursions::Vector{Any};
                      redefined::Vector{Method} = Method[])
    methods = Any[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    cone = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    old_codes = Base.IdDict{Any, Vector{Core.CodeInstance}}()   # each instance of a changed method: its code that was valid before the change
    old = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    list = Base.IdSet{Any}()
    counts = Dict{String, Int}()
    for key in KEEP_REASONS
        counts[key] = 0
    end
    current = Base.IdDict{Any, Any}()
    added = find_added(methods, world, changed)
    counts["keep_added_methods"] = length(added)
    counts["methods_noted_in_place"] = note_methods_in_place!(changed, current)
    old_methods = Method[]
    for m in methods
        if !is_current(m)
            push!(old_methods, m)
            # No code of before the change is of a method that came and went with it.
            m.primary_world > world && continue
        end
        of_changed = m in changed
        for mi in Base.specializations(m)
            codes = list_code(mi, world, of_changed)
            isempty(codes) && continue
            if of_changed
                push!(list, mi)
                counts["keep_of_changed"] += 1
                valid = Core.CodeInstance[]
                for ci in codes
                    ci.max_world >= world && push!(valid, ci)
                end
                old_codes[mi] = valid
            else
                cone[mi] = codes
                counts["keep_cone_code"] += length(codes)
                if find_current_method(current, m) === nothing
                    push!(list, mi)
                    counts["keep_of_gone"] += 1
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
                mi in list || (push!(list, mi); counts["keep_no_trace"] += 1)
            else
                for binding in trace.globals
                    (binding in set.changed && !(mi in list)) || continue
                    push!(list, mi)
                    counts["keep_binding"] += 1
                end
                if has_generator(mi.def) && !has_own_body(trace, mi) && !(mi in list)
                    push!(list, mi)
                    counts["keep_generator"] += 1
                    push!(notes, string("rule\tkeep_generator\t", mi, "\t", mi))
                end
                for callee in trace.values
                    (haskey(cone, callee) || is_of_replaced(callee, changed)) || continue
                    mi in list || (push!(list, mi); counts["keep_value"] += 1)
                end
                for callee in trace.copies
                    push!(get!(Vector{Core.MethodInstance}, copiers, callee), mi)
                    is_of_replaced(callee, changed) && !(mi in list) && (push!(list, mi); counts["keep_copy"] += 1)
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
            reason = scan_edges!(callers, mi, ci.edges, set, changed, current, added)
            note_instance_edges!(named, mi, ci.edges, changed, current)
            isempty(reason) || mi in list || (push!(list, mi); counts["keep_" * reason] += 1)
        end
    end
    replaced = Method[m for m in changed]
    for (mi, codes) in cone
        for ci in codes
            mi in list && break
            can_have_other_answer(ci, find_read_trace(ci), cone, set, replaced) && continue
            push!(list, mi)
            if can_find_redefined(ci, find_read_trace(ci), redefined)
                counts["keep_redefined"] += 1
                continue
            end
            counts["keep_unexplained"] += 1
            counts["keep_unexplained"] <= 20 && push!(notes, string("unexplained\t", mi))
        end
    end
    counts["keep_generator_runs"] = runs.count
    counts["keep_generator_us"] = round(Int, runs.time_ns / 1000)
    for mi in find_no_code_callers(callers, changed, old_codes)
        mi in list || (push!(list, mi); counts["keep_no_code"] += 1)
    end
    # the recursion groups, from the callers in the cone and the callees of the old code of the
    # changed methods
    callers_of_changed = Base.IdDict{Any, Vector{Core.MethodInstance}}()
    for (mi, codes) in old_codes, ci in codes
        isdefined(ci, :edges) && scan_edges!(callers_of_changed, mi, ci.edges, set, changed, current, added)
    end
    nodes = collect(keys(cone))
    append!(nodes, keys(old_codes))
    group_of = Base.IdDict{Any, Vector{Any}}()
    groups = find_recursion_groups(nodes, RecordedCalls(callers, callers_of_changed))
    for group in groups, mi in group
        group_of[mi] = group
    end
    counts["keep_recursion_groups"] = length(groups)
    for mi in recursions
        mi in list || (push!(list, mi); counts["keep_new_recursion"] += 1)
    end
    work = ListWork(list, Base.IdSet{Any}(), Any[], counts, notes)
    for mi in list
        push!(work.queue, mi)
    end
    for mi in in_no_image
        mi in list && continue
        push!(list, mi)
        push!(work.quiet, mi)
        counts["keep_in_no_image"] += 1
    end
    data = RuleData(cone, old_codes, callers, copiers, named, group_of)
    add_by_rules!(work, data)
    # An instance with valid code now, which the apply made, stays in the cone for the rule of the
    # list: a caller can hold a copy of its ended code. It has code, so the keep leaves it.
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
    counts["keep_cone_with_valid_code"] = with_valid_code
    for mi in keys(old)
        mi in list || delete!(old, mi)
    end
    counts["keep_cone"], counts["keep_list"], counts["keep_kept"] = length(cone), length(list), length(kept)
    counts["keep_list_with_machine_code"] = length(old)
    return Keep(world, changed, cone, old, list, kept, callers, Base.IdDict{Any, UInt}(), counts, work.notes, current,
                old_methods, work, data, Any[], Base.IdSet{Any}())
end

# The counts of the reasons for which a method instance goes into the list.
const KEEP_REASONS = ("keep_of_changed", "keep_no_trace", "keep_value", "keep_copy", "keep_cone_code", "keep_of_gone",
                      "keep_binding", "keep_dispatch", "keep_stale", "keep_unexplained", "keep_redefined", "keep_in_no_image", "keep_generator",
                      "keep_generator_body", "keep_generator_limit", "keep_no_code", "keep_exception", "keep_instance_edge", "keep_recursion",
                      "keep_new_recursion", "keep_failed", "keep_ended_again")

# ── the rules of the list ───────────────────────────────────────────────────
#
# These rules close the places where kept code can differ from new code and where stored data shows
# it. The study `documentation/study/one-server/equal-summary/` lists each place ("The audit: each
# place that reads a callee") and gives it a name, as D1 or N2.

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

# The runs of the generators in one keep: for each method instance, what a run in the world after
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
# `old`. Each method instance runs once in a keep.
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
            (result !== missing && is_same_body(read.value, result)) || return "keep_generator_body", read.instance
        elseif read.kind === Base.Compiler.READ_LIMIT_METHOD
            (result !== missing && get_limit_method(result) === read.value) || return "keep_generator_limit", read.instance
        else
            return "keep_generator_body", read.instance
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
const IMAGE_GLOBAL_FIELD = Base.fieldindex(Core.CodeInfo, :has_image_globalref, false)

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

# The calls that the ended code records: for a named method instance, the method instances of the
# cone that name it, and those of the changed methods.
struct RecordedCalls
    callers::Base.IdDict{Any, Vector{Core.MethodInstance}}
    callers_of_changed::Base.IdDict{Any, Vector{Core.MethodInstance}}
end

function list_callers(calls::RecordedCalls, @nospecialize(callee))
    first = get(calls.callers, callee, NO_CALLERS)
    second = get(calls.callers_of_changed, callee, NO_CALLERS)
    return isempty(second) ? first : isempty(first) ? second : vcat(first, second)
end

# The recursion groups: each set of two or more method instances that name each other, in one step
# or in more. The search starts at `nodes` and goes from a method instance to the ones that call it
# (`list_callers(calls, instance)`). It is the one of Tarjan, with a list in place of a stack of calls.
function find_recursion_groups(nodes::Vector{Any}, calls)
    index = Base.IdDict{Any, Int}()
    low = Base.IdDict{Any, Int}()
    on_stack = Base.IdSet{Any}()
    stack = Any[]
    groups = Vector{Any}[]
    counter = 0
    work = Tuple{Any, Vector{Core.MethodInstance}, Int}[]   # a method instance, its callers, and the place of the next one
    for root in nodes
        haskey(index, root) && continue
        push!(work, (root, list_callers(calls, root), 1))
        while !isempty(work)
            v, callers, place = work[end]
            if !haskey(index, v)
                counter += 1
                index[v] = low[v] = counter
                push!(stack, v)
                push!(on_stack, v)
            end
            went_down = false
            while place <= length(callers)
                w = callers[place]
                place += 1
                if !haskey(index, w)
                    work[end] = (v, callers, place)
                    push!(work, (w, list_callers(calls, w), 1))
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

# The old code of a member: its ended code, or for an instance of a changed method the code that
# was valid before the change.
find_old_codes(data::RuleData, @nospecialize(mi)) = haskey(data.cone, mi) ? data.cone[mi] : get(data.old_codes, mi, NO_CODE)

# Put each method instance of `members` into the list for the reason `key`, and let its rules wait.
function add_members!(work::ListWork, members::Vector, key::String)
    for mi in members
        if mi in work.quiet
            delete!(work.quiet, mi)
            work.counts["keep_in_no_image"] -= 1
        elseif mi in work.list
            continue
        else
            push!(work.list, mi)
        end
        push!(work.queue, mi)
        work.counts[key] += 1
        key == "keep_copy" || work.counts[key] > 5 || push!(work.notes, string("rule\t", key, "\t", mi))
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
        add_members!(work, get(data.copiers, member, NO_CALLERS), "keep_copy")
        can_give_exception(find_old_codes(data, member)) &&
            add_members!(work, get(data.callers, member, NO_CALLERS), "keep_exception")
        add_members!(work, get(data.named, member, NO_CALLERS), "keep_instance_edge")
        group = get(data.group_of, member, nothing)
        group === nothing || add_members!(work, group, "keep_recursion")
    end
    return nothing
end

# Whether `callee` is of a method of `changed`, or of a method that dispatch does not find.
is_of_replaced(callee::Core.MethodInstance, changed::Base.IdSet{Any}) =
    callee.def in changed || (callee.def isa Method && !is_current(callee.def))

# Whether a holder can keep code that names `mi`.
function has_kept_caller(keep::Keep, mi::Core.MethodInstance)
    for caller in get(keep.callers, mi, NO_CALLERS)
        (caller in keep.kept || caller in keep.renewed) && return true
    end
    return false
end

# Make the ended code of each kept method instance valid again, and put it back in the lists of
# the callers of its callees.
function keep!(keep::Keep)
    for mi in keep.kept, ci in keep.cone[mi]
        keep.ended_at[ci] = ci.max_world
        @atomic :monotonic ci.max_world = OPEN
        isdefined(ci, :edges) && Base.Compiler.store_backedges(ci, ci.edges)
    end
    return nothing
end

# The members of the list that a compiler child must compile: each one with old machine code, which
# a kept caller can call through a jump, and each one with a kept caller, whose summary the test
# needs. Answers the method instances of the code that dispatch finds now.
function list_members_to_compile(keep::Keep)
    found = Core.MethodInstance[]
    for mi in keep.list
        (haskey(keep.old, mi) || has_kept_caller(keep, mi)) || continue
        new = find_new_instance(keep, mi)
        new === nothing || push!(found, new)
    end
    return found
end

# The new code of a member of the list: the valid code of its instance, or of the instance of the
# new method.
function find_new_code(keep::Keep, mi::Core.MethodInstance)
    new = find_new_instance(keep, mi)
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

# The kind of the refined result of `code`, for the count of each kind: the key `keep_refined_*`.
function get_refined_kind(code::Core.CodeInstance)
    result = Base.Compiler.cached_return_type(code)
    result isa Core.Const && return "keep_refined_constant"
    result isa Core.PartialStruct && return "keep_refined_partial_struct"
    result isa Core.InterConditional && return "keep_refined_condition"
    return "keep_refined_other"
end

# Why the new code in the place of the code instance `old` does not answer the questions of
# its callers as `old` did, or "" when it does: the summaries are equal (`find_summary_difference`).
# With `machine_code` (the holder), the new code must also have machine code when the old code has
# it, with the same form of the entry (`find_form_difference`).
function find_answer_difference(keep::Keep, old::Core.CodeInstance, machine_code::Bool)
    mi = Base.get_ci_mi(old)
    new = find_new_code(keep, mi)
    new === nothing && return "no_new"
    if isdefined(old, :rettype_const)
        key = get_refined_kind(old)
        keep.counts[key] = get(keep.counts, key, 0) + 1
    end
    reason = find_summary_difference(old, new)
    isempty(reason) || return reason
    (machine_code && haskey(keep.old, mi)) || return ""
    UInt(getfield(new, :specptr)) == 0 && return "no_new_machine_code"
    for entry in keep.old[mi]
        reason = find_form_difference(entry, new)
        isempty(reason) || return reason
    end
    return ""
end

# Ask the question of each summary again: each code instance that kept code names and that is not
# valid must have new code with the same answer. The file of a child holds the new code of each member that
# the child marks, also when the exit compiles the member as another instance, so the holder tests
# what the child tests. The callers of a callee that fails end again through the walk of the
# runtime, which ends each code that depends on them. Answers the method instances that end again.
function test_summaries!(keep::Keep, machine_code::Bool)
    answers = Base.IdDict{Any, String}()   # each code instance that kept code names and that is not valid: the difference
    failed = Base.IdSet{Any}()
    for mi in keep.kept, ci in keep.cone[mi]
        isdefined(ci, :edges) || continue
        edges = ci.edges
        for i in 1:length(edges)
            isassigned(edges, i) || continue
            item = edges[i]
            (item isa Core.CodeInstance && !haskey(answers, item) && !is_valid_code(item)) || continue
            reason = find_answer_difference(keep, item, machine_code)
            answers[item] = reason
            isempty(reason) && continue
            callee = Base.get_ci_mi(item)
            push!(failed, callee)
            key = "keep_failed_" * reason
            keep.counts[key] = get(keep.counts, key, 0) + 1
            keep.counts[key] <= 5 && push!(keep.notes, string("failed\t", reason, "\t", callee))
        end
    end
    keep.counts["keep_tested"] = length(answers)
    keep.counts["keep_failed"] += length(failed)
    ended = end_callers_again!(keep, collect(Any, failed))
    keep.counts["keep_ended_again"] += length(ended)
    return ended
end

# The valid entry for the entry `item` of a record: `item` when the program still has it, else the
# code, the instance or the method in its place. `nothing` when the program has none.
function find_valid_entry(keep::Keep, @nospecialize(item))
    if item isa Core.CodeInstance
        return is_valid_code(item) ? item : find_new_code(keep, Base.get_ci_mi(item))
    elseif item isa Core.MethodInstance
        return item.def isa Method && !is_current(item.def) ? find_new_instance(keep, item) : item
    elseif item isa Method
        return find_current_method(keep.current, item)
    end
    return item
end

# The edges `edges` with the valid entry in the place of each entry. Answers `edges` itself when
# each entry is valid, and `nothing` when an entry has no valid one. `came` gets each method
# instance that the edges name now and did not name before.
function find_current_edges(keep::Keep, edges::Core.SimpleVector, came::Base.IdSet{Any})
    entries = nothing
    for i in 1:length(edges)
        isassigned(edges, i) || return nothing
        item = edges[i]
        valid = find_valid_entry(keep, item)
        valid === item && continue
        valid === nothing && return nothing
        entries === nothing && (entries = Any[edges...])
        entries[i] = valid
        named = valid isa Core.CodeInstance ? Base.get_ci_mi(valid) : valid
        before = item isa Core.CodeInstance ? Base.get_ci_mi(item) : item
        named === before || push!(came, named)
    end
    return entries === nothing ? edges : Core.svec(entries...)
end

# The trace `trace` with the instance of the method in its place for each run of a generator.
# Answers `trace` itself when each instance is valid.
function find_current_trace(keep::Keep, trace)
    entries = nothing
    for (i, read) in enumerate(trace.generated)
        valid = find_valid_entry(keep, read.instance)
        (valid === read.instance || valid === nothing) && continue
        entries === nothing && (entries = Any[trace.generated...])
        entries[i] = Base.Compiler.GeneratedRead(valid, read.kind, read.value)
    end
    entries === nothing && return trace
    return Base.Compiler.ReadTrace(trace.copies, trace.values, Core.svec(entries...), trace.globals)
end

# Make the record of each kept code instance current: each entry that the change ended or replaced
# gets the valid one in its place. The test of the summaries proved that the answers are equal, so the
# new entry is true. Then Julia's own walk finds the code at the next change of that entry. Code with
# an entry that has no valid one ends again.
function make_records_current!(keep::Keep)
    edges_set = traces_set = 0
    lacking = Core.CodeInstance[]
    came = Base.IdSet{Any}()
    for mi in keep.kept, ci in keep.cone[mi]
        (ci.max_world == OPEN && isdefined(ci, :edges)) || continue
        empty!(came)
        edges = find_current_edges(keep, ci.edges, came)
        if edges === nothing
            push!(lacking, ci)
            continue
        end
        if edges !== ci.edges
            @atomic :release ci.edges = edges
            edges_set += 1
            for (signature, item) in Base.Compiler.ForwardToBackedgeIterator(edges)
                item in came && Base.Compiler.add_backedge!(ci, signature, item)
            end
        end
        trace = find_read_trace(ci)
        trace === nothing && continue
        current = find_current_trace(keep, trace)
        current === trace && continue
        ci.analysis_results = Base.Compiler.replace_read_trace(ci.analysis_results, current)
        traces_set += 1
    end
    for ci in lacking
        ci.max_world == OPEN && ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, keep.ended_at[ci])
    end
    keep.counts["keep_records_edges_set"], keep.counts["keep_records_traces_set"] = edges_set, traces_set
    keep.counts["keep_records_lacking"] = length(lacking)
    return nothing
end

# The way back for each member of `members`: its kept callers end again through the walk of the
# runtime, which ends each code that depends on them. Answers the method instances that end again.
function end_callers_again!(keep::Keep, members::Vector)
    for callee in members, mi in get(keep.callers, callee, NO_CALLERS)
        mi in keep.kept || continue
        for ci in keep.cone[mi]
            ci.max_world == OPEN && ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, keep.ended_at[ci])
        end
    end
    ended = Core.MethodInstance[]
    for mi in keep.kept
        find_valid_code(mi) === nothing && push!(ended, mi)
    end
    for mi in ended
        delete!(keep.kept, mi)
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
    seek(pagemap, (address ÷ MEMORY_PAGE) * 8)
    entry = read(pagemap, UInt64)
    entry >> 63 & 1 == 1 || return -1
    return Int(entry >> 61 & 1)
end

# Add each old body that the load added to the old code of `keep`: code of an instance of a method
# that dispatch does not find, with machine code and a first world after the world before the load.
# The exit of a compiler child compiles such a body when kept code calls the ended code of a member
# directly (the second form of the door D3). The stock check puts the foreign code of a file into
# the cache of its instance, so this runs after the check.
function add_loaded_old_code!(keep::Keep)
    added = 0
    for m in keep.old_methods, mi in Base.specializations(m)
        loaded = Core.CodeInstance[]
        for ci in list_code(mi, keep.world, true)
            ci.min_world > keep.world && push!(loaded, ci)
        end
        isempty(loaded) && continue
        olds = get(keep.old, mi, Core.CodeInstance[])
        entries = list_machine_code(vcat(olds, loaded))
        length(entries) > length(olds) || continue
        added += length(entries) - length(olds)
        keep.old[mi] = entries
    end
    keep.counts["keep_loaded_old_code"] = added
    return nothing
end

# A jump at each old entry of a member of the list to the entry of its new code (the door D5). A
# jump needs new machine code with the same form of the entry, and an old entry at a multiple of 16
# bytes: the 14 bytes then end before the next function. The way back ends the kept callers of
# each member with an old entry that takes no jump, for each reason: no new machine code, another
# form, an entry that is not aligned, and a write that fails. The count
# `jump_at_loaded_code` is of the jumps at old code that the load added: an old body that the exit
# of a compiler child compiled. Answers the members with an old entry that takes no jump.
function write_jumps!(keep::Keep)
    counts = keep.counts
    counts["jumps"] = counts["jump_no_new_code"] = counts["jump_other_form"] = counts["jump_unaligned"] = 0
    counts["jump_failed"] = counts["jump_pages"] = counts["jump_pages_of_file"] = 0
    counts["jump_more_entries"] = counts["jump_ended_again"] = counts["jump_at_loaded_code"] = 0
    no_jump = Core.MethodInstance[]   # the members with an old entry that takes no jump
    isempty(keep.old) && return no_jump
    memory = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", RC_O_RDWR)
    memory < 0 && error("the holder can not open /proc/self/mem")
    pagemap = open("/proc/self/pagemap")
    pages = Base.IdSet{Any}()
    try
        for (mi, olds) in keep.old
            length(olds) > 1 && (counts["jump_more_entries"] += 1)
            new = find_new_code(keep, mi)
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
                entry = UInt(getfield(old, :specptr))
                if entry % 16 != 0
                    counts["jump_unaligned"] += 1
                    push!(no_jump, mi)
                    continue
                end
                page = entry ÷ MEMORY_PAGE
                if !(page in pages)
                    push!(pages, page)
                    counts["jump_pages"] += 1
                    read_page(pagemap, entry) == 1 && (counts["jump_pages_of_file"] += 1)
                end
                if write_jump!(memory, entry, target)
                    counts["jumps"] += 1
                    old.min_world > keep.world && (counts["jump_at_loaded_code"] += 1)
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
    counts["jump_ended_again"] = length(end_callers_again!(keep, no_jump))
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
function end_file_code!(keep::Keep, internal::Vector{Any}, no_jump::Vector{Core.MethodInstance})
    counts = keep.counts
    counts["keep_file_code_ended"] = counts["keep_no_jump_again"] = 0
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
            counts["keep_file_code_ended"] += 1
        end
        empty!(queue)
        for mi in keys(keep.old)
            mi in seen && continue
            find_new_code(keep, mi) === nothing || continue
            push!(seen, mi)
            push!(queue, mi)
        end
        counts["keep_no_jump_again"] += length(queue)
        end_callers_again!(keep, queue)
    end
    return nothing
end

# The keep in a holder, after the install of a file of changes and before the stock check of its
# code. `world` is the world before the load, `gone` the methods that dispatch did not find before it,
# `set` the globals that the apply of the child set, `recursions` the members of new recursions that the
# child found, and `internal` the code instances of the file.
function keep_in_holder!(facts::Dict{String, Int}, world::UInt, gone::Base.IdSet{Any}, set::SetGlobals,
                         recursions::Vector{Any}, internal::Vector{Any}, out::String)
    started = time_ns()
    keep = compute_keep(world, find_changed(gone, world), set, recursions)
    facts["keep_compute_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    keep!(keep)
    facts["keep_open_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    Base.ReinferUtils.insert_backedges_typeinf(internal)
    facts["keep_check_us"] = round(Int, (time_ns() - started) / 1000)
    add_loaded_old_code!(keep)
    started = time_ns()
    test_summaries!(keep, true)
    facts["keep_test_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    no_jump = write_jumps!(keep)
    end_file_code!(keep, internal, no_jump)
    facts["keep_jump_us"] = round(Int, (time_ns() - started) / 1000)
    started = time_ns()
    make_records_current!(keep)
    facts["keep_records_us"] = round(Int, (time_ns() - started) / 1000)
    without = 0
    for mi in keys(keep.old)
        new = find_new_code(keep, mi)
        (new === nothing || UInt(getfield(new, :specptr)) == 0) && (without += 1)
    end
    keep.counts["keep_members_with_no_new_machine_code"] = without
    merge!(facts, keep.counts)
    write(joinpath(out, "keep-holder.tsv"), join(keep.notes, '\n') * "\n")
    return nothing
end

# The steps of `changes_install_restored!`, with the keep between the install and the stock check
# of the code of the file. `world` is the world before the load, and `gone` holds the methods that
# dispatch did not find before it. Answers the counts of `changes_install_restored!`.
function install_with_keep!(facts::Dict{String, Int}, restored::Core.SimpleVector, world::UInt, gone::Base.IdSet{Any},
                            out::String)
    mod = (restored[1]::Vector{Any})[end]::Module
    internal = restored[3]::Vector{Any}
    changes_install!(mod)
    now = Base.get_world_counter()
    for x in internal
        x isa Core.CodeInstance && x.min_world < now && (@atomic x.min_world = now)
    end
    changes_unmark_methods!(internal)
    set = get_set_globals(Base.invokelatest(getglobal, mod, :SET)::Vector{Any})
    recursions = Base.invokelatest(getglobal, mod, :RECURSIONS)::Vector{Any}
    keep_in_holder!(facts, world, gone, set, recursions, internal, out)
    code = valid = 0
    for x in internal
        x isa Core.CodeInstance || continue
        code += 1
        x.max_world == OPEN && (valid += 1)
    end
    return (code = code, valid = valid, methods = length(Base.invokelatest(getglobal, mod, :METHODS)::Vector{Any}))
end
