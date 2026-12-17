# The check of the load order: whether an expression of the edit gives the same
# result at its own place in the load order, where the program holds nothing of
# what comes after it.
#
# The trial (`rc_trial!`) evaluates an expression of the edit in the whole
# program, and a whole build evaluates it in a program that holds only what
# comes before it. The two results differ when the expression uses something
# that comes after it: the value of a later constant, or a method that a later
# item defines. The apply then refuses the edit.
#
# The check reads what the evaluation used: the record of uses of the runtime
# (`record.jl`), and from each code that it names the edges of that code, with
# the edges of each callee. Dispatch that finds a method of before the place
# finds the same one in a program without the later ones. So an evaluation that
# used nothing of after its place has the result of its place. For another one
# the check takes out of the program only the later things that it used, and
# evaluates it again, until it uses no later thing.
#
# A use that the record does not bound (`RcLaterUses`), and a Julia with no
# record, take the long way: each method and each name of after the place leaves
# the program, one by one. With the check of the record (`RC_RECORD_CHECK`), the
# check takes the long way too and reports each answer that differs.

# The count of the evaluations of one expression after which the check takes
# the long way.
const RC_ORDER_ROUNDS = 20

# The kinds of the items whose name the check takes out of the program.
const RC_HIDDEN_KINDS = (:const, :global, :type)

const RcBindingName = Tuple{Module, Symbol}

# The candidates that a change of the queue evaluates with a text of the edit
# or at a new place of the load order, with the id of the change: an item that
# the edit changes, a new one, or one that moved (H4). A
# generated method has no result at its evaluation, because its generator runs
# at a call.
function rc_edited_candidates(evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    ids = IdDict{RcItem, String}()
    for change in evaluation.queue.changes
        change.item === nothing && continue
        rc_is_evaluated_again(evaluation, change) || (ids[change.item] = change.id)
    end
    return Tuple{RcCandidate, String}[(candidate, ids[candidate.item]) for candidate in candidates
                                      if haskey(ids, candidate.item) &&
                                         (candidate.expands || candidate.initializer !== nothing || candidate.statement)]
end

# The first place in the load order of each name that an item of a kind of
# `RC_HIDDEN_KINDS` gives its module, by the path of the module and the name.
function rc_first_places(items::Vector{RcItem}, roots::Vector{Vector{Symbol}}, order::RcLoadOrder)
    first = Dict{Tuple{Vector{Symbol}, Symbol}, RcPlace}()
    for item in items
        item.kind in RC_HIDDEN_KINDS && item.name !== nothing || continue
        key = (rc_module_path(roots, item), item.name::Symbol)
        place = rc_order(order, item)
        haskey(first, key) && first[key] <= place || (first[key] = place)
    end
    return first
end

# ── the places of the program ───────────────────────────────────────────────

# The place in the load order of each method and of each name of the tracked
# items.
#   items          - the items of the evaluation
#   order          - the load order
#   items_of       - the index of the item that defined each method
#   names          - the first place of each name of a kind of
#                    `RC_HIDDEN_KINDS`, by its module
#   modules        - the modules that have a name of `names`, by the name
#   hidden         - the methods that the check took out of the program
#   hidden_names   - the names that the check took out of the program
struct RcPlaces
    items::Vector{RcItem}
    order::RcLoadOrder
    items_of::IdDict{Method, Int}
    names::Dict{RcBindingName, RcPlace}
    modules::Dict{Symbol, Vector{Module}}
    hidden::Base.IdSet{Method}
    hidden_names::Set{RcBindingName}
end

function rc_places(evaluation::RcEvaluation)
    items = evaluation.items
    order = evaluation.queue.order
    items_of = IdDict{Method, Int}()
    for (index, item) in enumerate(items)
        for method in item.methods
            known = get(items_of, method, 0)
            known == 0 || rc_order(order, items[known]) < rc_order(order, item) || continue
            items_of[method] = index
        end
    end
    names = Dict{RcBindingName, RcPlace}()
    modules = Dict{Symbol, Vector{Module}}()
    module_of = Dict{Vector{Symbol}, Union{Module, Nothing}}()
    for ((path, name), place) in rc_first_places(items, evaluation.roots, order)
        mod = get!(() -> Base.invokelatest(rc_module_or_nothing, path), module_of, path)
        mod === nothing && continue
        names[(mod, name)] = place
        push!(get!(() -> Module[], modules, name), mod)
    end
    return RcPlaces(items, order, items_of, names, modules, Base.IdSet{Method}(), Set{RcBindingName}())
end

# Whether the tracked item that defined the method comes after `place`.
function rc_is_after(places::RcPlaces, method::Method, place::RcPlace)
    index = get(places.items_of, method, 0)
    return index != 0 && rc_order(places.order, places.items[index]) > place
end

# ── the later things that an evaluation used ────────────────────────────────

# What an evaluation used of after its place.
#   methods  - the methods
#   names    - the names
#   why      - why the record does not bound the evaluation, or "": the check
#              then takes the long way
struct RcLaterUses
    methods::Vector{Method}
    names::Vector{RcBindingName}
    why::String
end

# The walk from the record of one evaluation over the code that it used.
#   place    - the place of the expression
#   started  - the world in which the evaluation started
#   world    - the world of after it
#   infers   - type inference ran in the evaluation: the walk follows the code
#              that inference knows for each query
#   seen     - the methods, the method instances, the bindings and the later
#              names of the walk
#   queue    - the method instances whose code the walk did not read yet
mutable struct RcUseWalk
    places::RcPlaces
    place::RcPlace
    started::UInt
    world::UInt
    interpreter::Ptr{Cvoid}
    infers::Bool
    seen::Base.IdSet{Any}
    queue::Vector{Core.MethodInstance}
    methods::Vector{Method}
    names::Vector{RcBindingName}
    why::String
end

function rc_note_method!(walk::RcUseWalk, method::Method)
    method in walk.seen && return nothing
    push!(walk.seen, method)
    rc_is_after(walk.places, method, walk.place) && push!(walk.methods, method)
    return nothing
end

function rc_note_name!(walk::RcUseWalk, mod::Module, name::Symbol)
    place = get(walk.places.names, (mod, name), nothing)
    place !== nothing && place > walk.place && !((mod, name) in walk.seen) || return nothing
    push!(walk.seen, (mod, name))
    push!(walk.names, (mod, name))
    return nothing
end

# The binding, and each binding that gives it its meaning: a module that takes a
# name from another one by a `using` or an `import` has a binding of its own.
function rc_note_binding!(walk::RcUseWalk, binding::Core.Binding)
    while !(binding in walk.seen)
        push!(walk.seen, binding)
        reference = binding.globalref
        rc_note_name!(walk, reference.mod, reference.name)
        partition = Base.lookup_binding_partition(walk.world, binding)
        kind = Base.binding_kind(partition)
        Base.is_some_imported(kind) && isdefined(partition, :restriction) || return nothing
        if kind == Base.PARTITION_KIND_IMPLICIT_CONST
            # The partition holds the value and not the binding that gave it.
            for mod in get(walk.places.modules, reference.name, Module[])
                other = Base.lookup_binding_partition(walk.world, GlobalRef(mod, reference.name).binding)
                isdefined(other, :restriction) && other.restriction === partition.restriction &&
                    rc_note_name!(walk, mod, reference.name)
            end
            return nothing
        end
        target = partition.restriction
        target isa Core.Binding || return nothing
        binding = target
    end
    return nothing
end

function rc_note_instance!(walk::RcUseWalk, mi::Core.MethodInstance)
    mi in walk.seen && return nothing
    push!(walk.seen, mi)
    method = mi.def
    if method isa Method
        # No definition changes what the code of type inference does. What it
        # reads are queries, which the record holds.
        rc_is_of_compiler(method.module) && return nothing
        rc_note_method!(walk, method)
    end
    push!(walk.queue, mi)
    return nothing
end

# A query of the methods of a function: each method that it can find. Type
# inference takes what it knows of the code of each one.
function rc_note_query!(walk::RcUseWalk, @nospecialize(query))
    body = Base.unwrap_unionall(query)
    types = body isa DataType && body.name === Tuple.name ? query : Tuple{query, Vararg{Any}}
    matches = Base._methods_by_ftype(types, -1, walk.world)
    if !(matches isa Vector)
        walk.why = "a query has no answer"
        return nothing
    end
    for match in matches
        match = match::Core.MethodMatch
        rc_note_method!(walk, match.method)
        walk.infers || continue
        mi = Base.Compiler.specialize_method(match; preexisting = true)
        mi isa Core.MethodInstance && rc_note_instance!(walk, mi)
    end
    return nothing
end

# What code with the edges `edges` calls and reads with no decision of the
# runtime, in the form that `Base.Compiler.store_backedges` reads.
function rc_note_edges!(walk::RcUseWalk, edges::Core.SimpleVector)
    ambiguous = false
    i = 1
    while i <= length(edges)
        if !isassigned(edges, i)
            i += 1
            continue
        end
        item = edges[i]
        if item isa Int
            # A lookup: the count and the signature. Its callees follow as
            # items of their own.
            i += 2
            continue
        elseif nameof(typeof(item)) === :PossiblyAmbiguous
            # A method can make the call of the next item an error.
            ambiguous = true
            i += 1
            continue
        end
        signature = item
        if item isa Core.Binding
            rc_note_binding!(walk, item)
            i += 1
        elseif item isa Method
            signature = item.sig
            rc_note_method!(walk, item)
            i += 1
        elseif item isa Core.CodeInstance || item isa Core.MethodInstance
            callee = item isa Core.CodeInstance ? Base.get_ci_mi(item) : item
            signature = callee.specTypes
            rc_note_instance!(walk, callee)
            i += 1
        elseif item isa Type
            # A signature, then the callee of an `invoke`, or the method table
            # for a call that the methods do not cover.
            target = edges[i + 1]
            if target isa Core.CodeInstance || target isa Core.MethodInstance
                rc_note_instance!(walk, target isa Core.CodeInstance ? Base.get_ci_mi(target) : target)
            elseif target isa Method
                rc_note_method!(walk, target)
            end
            i += 2
        else
            walk.why = string("an edge of no known form: ", typeof(item))
            return nothing
        end
        ambiguous && signature isa Type && rc_note_query!(walk, signature)
        ambiguous = false
    end
    return nothing
end

# The code of the method instance that the evaluation can have run, or that its
# type inference can have read. An interpreted function has no edges: the
# record holds its calls and its reads one by one.
function rc_note_code!(walk::RcUseWalk, mi::Core.MethodInstance)
    found = false
    ci = isdefined(mi, :cache) ? mi.cache : nothing
    while ci isa Core.CodeInstance
        if ci.owner === nothing && ci.max_world >= walk.started && ci.min_world <= walk.world && ci.invoke != walk.interpreter
            if isdefined(ci, :edges)
                found = true
                rc_note_edges!(walk, ci.edges)
                trace = has_read_traces() ? find_read_trace(ci) : nothing
                if trace !== nothing
                    foreach(binding -> rc_note_binding!(walk, binding), trace.globals)
                end
            elseif ci.invoke != C_NULL
                walk.why = string("the code of ", mi, " does not name what it uses")
            end
        end
        ci = isdefined(ci, :next) ? ci.next : nothing
    end
    found || mi.def isa Method || (walk.why = "a compiled expression does not name what it uses")
    return nothing
end

# One object that the runtime recorded.
rc_note_use!(walk::RcUseWalk, mi::Core.MethodInstance) = rc_note_instance!(walk, mi)
rc_note_use!(walk::RcUseWalk, binding::Core.Binding) = rc_note_binding!(walk, binding)
# The evaluation listed the names of the module.
function rc_note_use!(walk::RcUseWalk, mod::Module)
    for (other, name) in keys(walk.places.names)
        other === mod && rc_note_name!(walk, mod, name)
    end
    return nothing
end
rc_note_use!(walk::RcUseWalk, @nospecialize(query)) = rc_note_query!(walk, query)

# Whether type inference ran in an evaluation that used the things `used`.
function rc_infers(used::Vector{Any})
    for thing in used
        thing isa Core.MethodInstance || continue
        method = thing.def
        method isa Method && rc_is_of_compiler(method.module) && return true
    end
    return false
end

# What the evaluation of the things `used`, the record of the runtime of an
# evaluation that started in the world `started`, used of after `place`.
function rc_later_uses(places::RcPlaces, place::RcPlace, used::Vector{Any}, started::UInt)
    interpreter = unsafe_load(cglobal(:jl_fptr_interpret_call_addr, Ptr{Cvoid}))
    walk = RcUseWalk(places, place, started, Base.get_world_counter(), interpreter, rc_infers(used), Base.IdSet{Any}(),
                     Core.MethodInstance[], Method[], RcBindingName[], "")
    for thing in used
        rc_note_use!(walk, thing)
    end
    while !isempty(walk.queue) && isempty(walk.why)
        rc_note_code!(walk, pop!(walk.queue))
    end
    return RcLaterUses(walk.methods, walk.names, walk.why)
end

# Run `evaluate` with the record of uses of the runtime. Answer its value, the
# objects that the runtime recorded, and the world in which it started.
function rc_with_uses(evaluate)
    holder = Any[Memory{Any}(undef, 32)]
    started = Base.get_world_counter()
    ccall(:jl_set_use_record, Cvoid, (Any,), holder)
    value = try
        evaluate()
    finally
        ccall(:jl_set_use_record, Cvoid, (Any,), nothing)
    end
    table = holder[1]::Memory{Any}
    used = Any[table[slot] for slot in 1:2:length(table) if isassigned(table, slot) && isassigned(table, slot + 1)]
    return value, used, started
end

# ── the check ───────────────────────────────────────────────────────────────

# An expression of the edit in the check.
#   id        - of its change
#   left_out  - the names that the print of a statement leaves out: the items
#               after it give them to its module, and a whole build has none of
#               them at the place of the statement
#   known     - the names of the module of before the first evaluation of a
#               statement, or `nothing` for another expression
#   whole     - its prints in the whole program
#   later     - what its evaluation in the whole program used of after it
struct RcOrdered
    candidate::RcCandidate
    id::String
    mod::Module
    place::RcPlace
    left_out::Set{Symbol}
    known::Union{Nothing, RcModuleNames}
    whole::Tuple{UInt, UInt}
    later::RcLaterUses
end

# The prints of the candidate, as `rc_candidate_prints` gives them, and what its
# evaluation used of after `place`.
function rc_ordered_prints(places::RcPlaces, candidate::RcCandidate, mod::Module, place::RcPlace, left_out::Set{Symbol},
                           known::Union{Nothing, RcModuleNames}, problems::Vector{String})
    rc_has_use_record() || return (rc_candidate_prints(candidate, mod, nothing, problems; left_out = left_out, known = known),
                                   RcLaterUses(Method[], RcBindingName[], "this Julia has no record of uses"))
    outer = RC_WAITING[]
    waiting = RcWaiting[]
    RC_WAITING[] = waiting
    part, used, started = try
        rc_with_uses(() -> rc_candidate_start(candidate, mod, nothing, problems; left_out = left_out, known = known))
    finally
        RC_WAITING[] = outer
    end
    # The record does not hold a call that finds no method, and a later method
    # can be why it finds none.
    later = part.value isa Exception || any(call -> call[1] isa Exception, part.calls) ?
            RcLaterUses(Method[], RcBindingName[], "the evaluation throws") : rc_later_uses(places, place, used, started)
    return rc_candidate_finish(candidate, part, rc_settle_waiting(waiting), problems), later
end

# Take the methods and the names out of the program, each one by itself, and
# answer how many of them were in it. A name leaves as the name of an
# expression that left does: the module is then as one that never bound the
# name. This runs only in the process of a check, which writes nothing.
function rc_hide!(places::RcPlaces, methods::Vector{Method}, names::Vector{RcBindingName})
    count = 0
    for method in methods
        method in places.hidden && continue
        push!(places.hidden, method)
        count += 1
        # A method that the table holds no more stays as it is.
        try
            Base.delete_method(method)
        catch
        end
    end
    for (mod, name) in names
        (mod, name) in places.hidden_names && continue
        push!(places.hidden_names, (mod, name))
        count += 1
        Base.invokelatest(Base.binding_kind, mod, name) in RC_OWN_KINDS && Base.delete_binding(mod, name)
    end
    return count
end

# Take each method and each name of after `place` out of the program.
function rc_hide_after!(places::RcPlaces, place::RcPlace)
    methods = Method[]
    for item in places.items
        isempty(item.methods) || rc_order(places.order, item) <= place || append!(methods, item.methods)
    end
    return rc_hide!(places, methods, RcBindingName[name for (name, first) in places.names if first > place])
end

# The prints of the expression in a program that holds nothing of what comes
# after it and that its evaluation uses. A thing that the check took out for an
# expression of after this one comes after this one too.
function rc_prints_at_place!(places::RcPlaces, ordered::RcOrdered, problems::Vector{String})
    prints, later = ordered.whole, ordered.later
    isempty(later.why) && isempty(later.methods) && isempty(later.names) && return prints
    for round in 1:RC_ORDER_ROUNDS
        isempty(later.why) || break
        hidden = rc_hide!(places, later.methods, later.names)
        round > 1 && hidden == 0 && return prints
        prints, later = rc_ordered_prints(places, ordered.candidate, ordered.mod, ordered.place, ordered.left_out, ordered.known, problems)
    end
    push!(problems, string(rc_where(ordered.candidate.item), " ", rc_what(ordered.candidate.item),
                           ": the check of its place takes each later method and name out of the program: ",
                           isempty(later.why) ? "it uses other later things after each one that left" : later.why))
    return rc_long_prints_at_place!(places, ordered, problems)
end

# The prints of the expression in a program that holds nothing of what comes
# after it.
function rc_long_prints_at_place!(places::RcPlaces, ordered::RcOrdered, problems::Vector{String})
    rc_hide_after!(places, ordered.place)
    return rc_candidate_prints(ordered.candidate, ordered.mod, nothing, problems; left_out = ordered.left_out, known = ordered.known)
end

# Whether the prints `alone` of the expression at its place are another result
# than that in the whole program. A result that differs between two evaluations
# of the same program is no result of the load order.
rc_is_early(ordered::RcOrdered, alone::Tuple{UInt, UInt}, problems::Vector{String}) =
    alone != ordered.whole &&
    rc_candidate_prints(ordered.candidate, ordered.mod, nothing, problems; left_out = ordered.left_out, known = ordered.known) == alone

# The check of each candidate that the apply evaluates with a text of the
# edit, at the end of the trial: write to `report` a line `early <index> <id>`
# for each one whose result at its place is not its result in the whole program,
# and a line `ordered <count> <later> <differ> <methods> <names> <seconds>` at
# the end: the count of the expressions, how many of them used something of
# after their place, how many differ, and how many methods and names left the
# program. A line `unordered <text>` tells of a check that fails. With
# `RC_RECORD_CHECK`, the long way runs too, and a line `misordered <index>` names
# each expression with another answer. The candidates go from the last one to the
# first one, so each method leaves the program one time. The check ends the
# trial: the copy holds a part of the program after it.
function rc_order_check!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate},
                         problems::Vector{String})
    edited = rc_edited_candidates(evaluation, candidates)
    isempty(edited) && return nothing
    try
        checked = RcOrdered[]
        early = Set{Int}()
        used_later = 0
        seconds = @elapsed begin
            places = rc_places(evaluation)
            for (candidate, id) in edited
                mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, candidate.item))
                mod === nothing && continue
                place = rc_order(places.order, candidate.item)
                left_out = Set{Symbol}()
                if candidate.statement
                    for ((other, name), first) in places.names
                        other === mod && first > place && push!(left_out, name)
                    end
                end
                known = candidate.statement ? rc_module_names(mod) : nothing
                whole, later = rc_ordered_prints(places, candidate, mod, place, left_out, known, problems)
                push!(checked, RcOrdered(candidate, id, mod, place, left_out, known, whole, later))
            end
            for ordered in Iterators.reverse(checked)
                later = ordered.later
                isempty(later.why) && isempty(later.methods) && isempty(later.names) || (used_later += 1)
                rc_is_early(ordered, rc_prints_at_place!(places, ordered, problems), problems) || continue
                push!(early, ordered.candidate.index)
                println(report, "early ", ordered.candidate.index, " ", ordered.id)
            end
        end
        println(report, "ordered ", length(checked), " ", used_later, " ", length(early), " ", length(places.hidden), " ",
                length(places.hidden_names), " ", round(seconds; digits = 2))
        RC_RECORD_CHECK[] || return nothing
        for ordered in Iterators.reverse(checked)
            is_early = rc_is_early(ordered, rc_long_prints_at_place!(places, ordered, problems), problems)
            is_early == (ordered.candidate.index in early) || println(report, "misordered ", ordered.candidate.index)
        end
    catch e
        println(report, "unordered ", first(split(sprint(showerror, e), '\n')))
    end
    return nothing
end
