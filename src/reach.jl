# The reach of an edit: the candidates of the replay whose result the edit can
# change. The trial compares only those (`rc_trial!`).
#
# The rule works with names, as the ledger does: a name is a symbol of the
# source, with no module.
#   - An item *names* each symbol of its text (`SourceDiff.all_names`).
#   - An item *gives* names: its own name, and the name of each method that the
#     program holds for it (a macro or an `eval` gives methods that its text
#     does not show). A method of a function that is not of the tracked
#     packages (`Base.show(io, x::T)`), a constructor and a method of a callable
#     object have callers that do not name them: such a method gives the
#     tracked types of its signature, and a caller has its value from an item
#     that names the type. It does not give the name of its function: most
#     code names `show` or `length`, and none of it calls this method with no
#     value of the type. An expression that is no definition (a statement, a
#     call of a macro) gives each name of its text that a tracked module binds:
#     it can write the value of that name, or define it.
#   - A name is *touched* when a changed, new or removed item gives it, when
#     the edit removes it, or when an item that names a touched name gives it:
#     the function of a method that calls a changed function can behave in
#     another way.
#   - The evaluation of an item *reads* its load names, when the item is
#     loaded: the macros that it calls and the names of its signature, fields
#     or initializer (a candidate that expands), the names of its initializer,
#     each name of its text (a generated method, a statement).
#   - A candidate is *reached* when its load names hold a touched name.
#
# Names do not bound each evaluation, so the rule takes more in these cases:
#   - A candidate that is an `eval` statement, and a candidate that can run a
#     function that looks a name up when it runs (`RC_LOOKUP_NAMES`), is
#     always reached, and what it gives is always touched.
#   - The evaluation of a change in the trial can run code, and that code can
#     write a value that another candidate reads: the initializer of a constant
#     that fills a table. The trial compares the values that can change in place
#     (`values.jl`). When a change wrote one whose name is not touched, the
#     trial ends, and it runs again with each candidate (`rc_reach_missing`).
#   - A method of a function of another package for no tracked type has
#     callers that no name shows. When such a method is changed or names a
#     touched name, each candidate is reached, as with no rule. The same holds
#     for a change of an `include` or a module, and for a changed expression
#     that is no definition and no plain statement.
#   - A changed `export`, `using` or `import` line changes how names resolve.
#     It touches the names of the line, and for a `using` of a whole module the
#     names that the module shows (`rc_reach_line_names`). When the program
#     does not hold that module, each candidate is reached.
#   - The evaluation of a change can define a method or bind a constant that
#     the text does not show. The trial looks at what each evaluation of a
#     change defined: a name that is not touched ends the trial in the same
#     way.
#
# The record of the image (`record.jl`) tells more than the names do, so the rule
# serves only the candidates with no record. An edit of a program whose
# candidates all have one has no reach.
#
# What the rule does not see: a value that code of another package holds and
# gives back with no name of the tracked sources. A candidate with no tracked
# name in its initializer is no candidate either (`rc_candidates`).
#
# `RC_REACH_CHECK` is the check of the rule: the trial compares each candidate
# as with no rule, and it reports each candidate that differs and that the rule
# did not reach. The gates run with it.

# The functions that look a name, a method or a type up when they run: a call
# of one of them reads what no name of the caller shows.
const RC_LOOKUP_NAMES = Set{Symbol}([
    :eval, Symbol("@eval"), :getfield, :getglobal, :getproperty, :isdefined, :isdefinedglobal, :isconst,
    :names, :methods, :methodswith, :hasmethod, :applicable, :which, :subtypes, :invokelatest, :invoke_in_world,
    :include, :include_string, :evalfile, Symbol("@__MODULE__"), :__module__, :parentmodule, :binding_module])

# Whether the trial compares each candidate and reports what the rule missed.
const RC_REACH_CHECK = Ref(false)

# The methods that the evaluation of a change of a trial defines: the method
# filter records each one while this holds a list.
const RC_REACH_DEFINED = Ref{Union{Nothing, Vector{Method}}}(nothing)

# The reach of the edit of one trial.
#   whole       - each candidate is reached; `why` says why
#   touched     - the touched names
#   candidates  - the index of the item of each reached candidate
#   namers      - the indices of the items that name each name
#   tracked     - the root modules of the tracked packages
struct RcReach
    whole::Bool
    why::String
    touched::Set{Symbol}
    candidates::Set{Int}
    namers::Dict{Symbol, Vector{Int}}
    tracked::Base.IdSet{Module}
end
rc_reach_whole(why::String) =
    RcReach(true, why, Set{Symbol}(), Set{Int}(), Dict{Symbol, Vector{Int}}(), Base.IdSet{Module}())

# The root modules of the tracked packages: the first module of the path of
# each item, and the module that an item with no path defines (the main file of
# a package).
function rc_reach_tracked(evaluation::RcEvaluation)
    names = Set{Symbol}()
    for item in evaluation.items
        path = rc_module_path(evaluation.roots, item)
        if !isempty(path)
            push!(names, path[1])
        elseif item.kind === :module && item.name !== nothing
            push!(names, item.name)
        end
    end
    tracked = Base.IdSet{Module}()
    for name in names
        mod = rc_module_or_nothing(Symbol[name])
        mod === nothing || push!(tracked, mod)
    end
    return tracked
end

# Add to `out` the name of each type of a tracked package that the type `t`
# holds. The type of a function `f` has the name `#f`: it adds `f`. The `where`
# levels of a type are no depth: the type of a closure has one for each
# variable that it captures, and a closure of real code captures more than 12.
function rc_reach_type_names!(out::Vector{Symbol}, @nospecialize(t), tracked::Base.IdSet{Module}, depth::Int = 0)
    depth > 12 && return nothing
    while t isa UnionAll
        rc_reach_type_names!(out, t.var.ub, tracked, depth + 1)
        t = t.body
    end
    if t isa DataType
        if Base.moduleroot(t.name.module) in tracked
            name = String(t.name.name)
            push!(out, startswith(name, '#') ? Symbol(SubString(name, 2)) : t.name.name)
        end
        for parameter in t.parameters
            rc_reach_type_names!(out, parameter, tracked, depth + 1)
        end
    elseif t isa Union
        rc_reach_type_names!(out, t.a, tracked, depth + 1)
        rc_reach_type_names!(out, t.b, tracked, depth + 1)
    elseif t isa TypeVar
        rc_reach_type_names!(out, t.ub, tracked, depth + 1)
    elseif t isa Core.TypeofVararg
        isdefined(t, :T) && rc_reach_type_names!(out, t.T, tracked, depth + 1)
    elseif t isa APART_TYPE_EGAL || t isa APART_TYPE_EQ
        # `Type{T}` is a kind of its own on Julia master.
        rc_reach_type_names!(out, t.T, tracked, depth + 1)
    end
    return nothing
end

# Add to `out` the names that the method gives. Answer false when no name
# bounds its callers: a method of a function of another package for no type of
# a tracked package. A method that Julia makes for a keyword call has the
# function of the call in its signature.
function rc_reach_method_gives!(out::Vector{Symbol}, method::Method, tracked::Base.IdSet{Module})
    callee = (Base.unwrap_unionall(method.sig)::DataType).parameters[1]
    if callee isa DataType && isdefined(callee, :instance) && Base.moduleroot(callee.name.module) in tracked
        push!(out, method.name)
        return true
    end
    count = length(out)
    rc_reach_type_names!(out, method.sig, tracked)
    return length(out) > count
end

# The module that owns the value `f`, a function or a type; `nothing` for
# another value.
function rc_reach_owner(@nospecialize(f))
    f isa Function && return (typeof(f)::DataType).name.module
    if f isa Type
        type = Base.unwrap_unionall(f)
        type isa DataType && return type.name.module
    end
    return nothing
end

# The value of the name or of the path `A.b` in the module `mod`, in a `Some`,
# or `nothing` when the module does not hold it.
function rc_reach_resolve(mod::Union{Module, Nothing}, @nospecialize(path))
    mod === nothing && return nothing
    if path isa Symbol
        Base.invokelatest(isdefined, mod, path) || return nothing
        return Some{Any}(Base.invokelatest(getglobal, mod, path))
    end
    path isa Expr && path.head === :. && length(path.args) == 2 && path.args[2] isa QuoteNode || return nothing
    outer = rc_reach_resolve(mod, path.args[1])
    outer === nothing && return nothing
    inner = something(outer)
    name = (path.args[2]::QuoteNode).value
    inner isa Module && name isa Symbol || return nothing
    return rc_reach_resolve(inner, name)
end

# Add to `out` the names that a method definition gives by its text, when the
# program holds no method for it: an item of the edit. `mod` is its module, or
# `nothing`; `type_names` are the names of the types of the ledger. A new
# function, and a function or a type of a tracked package, give their name.
# Each other form gives the tracked types of its signature. Answer false when
# no name bounds the callers.
function rc_reach_text_gives!(out::Vector{Symbol}, item::RcItem, mod::Union{Module, Nothing},
                              tracked::Base.IdSet{Module}, type_names::Set{Symbol})
    definition = SourceDiff.definition(item.entry.expr)
    definition isa Expr && !isempty(definition.args) || return true
    signature = definition.args[1]
    while signature isa Expr && (signature.head === :where || (signature.head === :(::) && length(signature.args) == 2 &&
                                                              signature.args[1] isa Expr && signature.args[1].head in (:call, :where)))
        signature = signature.args[1]
    end
    callee = signature isa Expr && signature.head === :call ? signature.args[1] : signature
    callee isa Expr && callee.head === :curly && (callee = callee.args[1])
    value = rc_reach_resolve(mod, callee)
    # A plain name that the module does not hold is a new function.
    if value === nothing && callee isa Symbol
        push!(out, callee)
        return true
    end
    if value !== nothing
        owner = rc_reach_owner(something(value))
        # A function or a type of a tracked package: its name bounds the callers.
        if owner !== nothing && Base.moduleroot(owner) in tracked
            item.name === nothing || push!(out, item.name)
            return true
        end
    end
    names = Set{Symbol}()
    signature isa Expr && SourceDiff.signature_names!(names, signature)
    callee isa Expr && SourceDiff.names!(names, callee)
    count = length(out)
    for name in names
        name in type_names && push!(out, name)
    end
    return length(out) > count
end

# The names that the item gives, and whether a name bounds its callers.
# `names` are the names of its text, `mod` is its module.
function rc_reach_gives(item::RcItem, names::Set{Symbol}, mod::Union{Module, Nothing}, tracked::Base.IdSet{Module},
                        type_names::Set{Symbol})
    out = Symbol[]
    bounded = true
    # A method definition gives the name of its function through its methods.
    item.name === nothing || item.kind === :method || push!(out, item.name)
    for method in item.methods
        rc_reach_method_gives!(out, method, tracked) || (bounded = false)
    end
    if isempty(item.methods) && item.kind === :method
        rc_reach_text_gives!(out, item, mod, tracked, type_names) || (bounded = false)
    end
    if item.kind === :other && mod !== nothing
        for name in names
            Base.invokelatest(isdefined, mod, name) || continue
            Base.moduleroot(Base.invokelatest(Base.binding_module, mod, name)) in tracked && push!(out, name)
        end
    end
    return unique!(out), bounded
end

# The names that the evaluation of the item reads when it is loaded, or
# `nothing` for an item that runs no code then. `candidate` is the candidate of
# the item, or `nothing`.
function rc_reach_load_names(item::RcItem, candidate::Union{RcCandidate, Nothing}, names::Set{Symbol})
    item.kind === :other && return names
    candidate === nothing && return nothing
    (candidate.statement || candidate.generated) && return names
    load = Set{Symbol}()
    if candidate.expands
        union!(load, SourceDiff.macro_heads(item.entry.expr))
        union!(load, SourceDiff.type_level_names(item.entry.expr))
    end
    candidate.initializer === nothing || union!(load, SourceDiff.all_names(candidate.initializer))
    return load
end

# Whether a change of the item changes more than names show: what the program
# holds (`include`, a module), or an expression that is no definition and no
# plain statement.
rc_reach_is_wide(item::RcItem) =
    item.kind in (:include, :dependency, :module) || (item.kind === :other && !rc_is_plain_statement(item))

# The names whose meaning a change of the `export`, `using` or `import` line
# `item` of the module `mod` can change: the names of the line, and for a
# `using` of a whole module the names that the module shows now. `nothing`
# when the program does not hold a used module, or the module of the line: no
# list bounds the names then. An item of another kind gives no name here.
function rc_reach_line_names(item::RcItem, mod::Union{Module, Nothing})
    item.kind in (:export, :using) || return Symbol[]
    e = item.entry.expr
    e isa Expr || return nothing
    item.kind === :export && return Symbol[name for name in e.args if name isa Symbol]
    parts = rc_using_parts(e)
    out = copy(parts.imported)
    for target in parts.used
        mod === nothing && return nothing
        used = Base.invokelatest(rc_import_target, mod, target)
        used === nothing && return nothing
        append!(out, Base.invokelatest(names, used)::Vector{Symbol})
    end
    return out
end

# Each name that the items give which name one of `seeds`, on and on.
function rc_reach_closure(seeds, namers::Dict{Symbol, Vector{Int}}, gives::Vector{Vector{Symbol}})
    seen = Set{Symbol}(seeds)
    pending = collect(Symbol, seeds)
    visited = BitSet()
    while !isempty(pending)
        for index in get(namers, pop!(pending), ())
            index in visited && continue
            push!(visited, index)
            for name in gives[index]
                name in seen && continue
                push!(seen, name)
                push!(pending, name)
            end
        end
    end
    return seen
end

"""
    rc_reach(evaluation, candidates) -> RcReach

The candidates that the changes of the queue of `evaluation` can reach, before
the trial evaluates the first change. The rule needs the ledger of each file;
with a part of the ledger, and when the rule fails, each candidate is reached.
"""
function rc_reach(evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    evaluation.whole_ledger || return rc_reach_whole("the ledger holds only the changed files")
    try
        return rc_reach_names(evaluation, candidates)
    catch e
        return rc_reach_whole(string("the rule failed: ", first(split(sprint(showerror, e), '\n'))))
    end
end

function rc_reach_names(evaluation::RcEvaluation, candidates::Vector{RcCandidate})
    items = evaluation.items
    tracked = rc_reach_tracked(evaluation)
    type_names = Set{Symbol}(item.name for item in items if item.kind === :type && item.name !== nothing)
    modules = Dict{Vector{Symbol}, Union{Module, Nothing}}()
    module_of(item) = get!(() -> rc_module_or_nothing(rc_module_path(evaluation.roots, item)), modules,
                           rc_module_path(evaluation.roots, item))
    count = length(items)
    names = Vector{Set{Symbol}}(undef, count)
    gives = Vector{Vector{Symbol}}(undef, count)
    bounded = trues(count)
    namers = Dict{Symbol, Vector{Int}}()
    for (index, item) in enumerate(items)
        names[index] = SourceDiff.all_names(item.entry.expr)
        gives[index], bounded[index] = rc_reach_gives(item, names[index], module_of(item), tracked, type_names)
        for name in names[index]
            push!(get!(() -> Int[], namers, name), index)
        end
    end
    index_of = IdDict{RcItem, Int}(item => index for (index, item) in enumerate(items))
    candidate_of = Dict{Int, RcCandidate}(candidate.index => candidate for candidate in candidates)
    load = Dict{Int, Set{Symbol}}()
    for (index, item) in enumerate(items)
        read = rc_reach_load_names(item, get(candidate_of, index, nothing), names[index])
        read === nothing || (load[index] = read)
    end
    # The names that the edit touches first.
    seeds = Symbol[]
    wide = Ref{Union{Nothing, String}}(nothing)
    widen!(item::RcItem, why::String) =
        wide[] === nothing && (wide[] = string(rc_where(item), " ", rc_what(item), " ", why); nothing)
    # A changed line of names touches its names, of now and of before the edit.
    function touch_line!(item::RcItem, mod, when::String)
        line = rc_reach_line_names(item, mod)
        line === nothing ? widen!(item, string(when, "uses a module that the program does not hold")) : append!(seeds, line)
        return nothing
    end
    function touch_old!(old::RcItem, mod)
        rc_reach_is_wide(old) && widen!(old, "of before the edit is no definition and no plain statement")
        touch_line!(old, mod, "of before the edit ")
        given, is_bounded = rc_reach_gives(old, SourceDiff.all_names(old.entry.expr), mod, tracked, type_names)
        is_bounded || widen!(old, string("of before the edit has callers that no name shows (",
                                         join((string(method.sig) for method in old.methods
                                               if !rc_reach_method_gives!(Symbol[], method, tracked)), "; "), ")"))
        append!(seeds, given)
    end
    for change in evaluation.queue.changes
        item = change.item
        mod = item === nothing ? nothing : module_of(item)
        if item !== nothing
            rc_reach_is_wide(item) && widen!(item, "is no definition and no plain statement")
            touch_line!(item, mod, "")
            index = get(index_of, item, 0)
            if index == 0
                touch_old!(item, mod)
            else
                bounded[index] || widen!(item, "has callers that no name shows")
                append!(seeds, gives[index])
            end
        end
        for old in change.old_items
            old === item || touch_old!(old, mod)
        end
        for method in change.old_methods
            rc_reach_method_gives!(seeds, method, tracked) ||
                wide[] === nothing && (wide[] = string("a method of ", method.name, " of before the edit has callers that no name shows"))
        end
    end
    for removal in evaluation.removals
        for old in removal.old_items
            touch_old!(old, nothing)
        end
        for method in removal.old_methods
            rc_reach_method_gives!(seeds, method, tracked) ||
                wide[] === nothing && (wide[] = string("a removed method of ", method.name, " has callers that no name shows"))
        end
    end
    for removal in evaluation.names
        push!(seeds, removal.name)
    end
    wide[] === nothing || return rc_reach_whole(wide[]::String)
    touched = Set{Symbol}()
    pending = Symbol[]
    touch!(name::Symbol) = name in touched || (push!(touched, name); push!(pending, name); nothing)
    foreach(touch!, seeds)
    # The candidates that are reached with each edit.
    loaded = BitSet()
    lookups = rc_reach_closure(RC_LOOKUP_NAMES, namers, gives)
    for candidate in candidates
        read = load[candidate.index]
        candidate.statement || !isdisjoint(read, lookups) || continue
        push!(loaded, candidate.index)
        bounded[candidate.index] || return rc_reach_whole(string(rc_where(candidate.item), " ", rc_what(candidate.item),
                                                                 " is reached with each edit, and has callers that no name shows"))
        foreach(touch!, gives[candidate.index])
        println("rc: reach: ", rc_where(candidate.item), " ", rc_what(candidate.item), " is reached with each edit")
    end
    always = length(loaded)
    named = BitSet()
    while !isempty(pending)
        name = pop!(pending)
        for index in get(namers, name, ())
            if !(index in named)
                push!(named, index)
                bounded[index] || return rc_reach_whole(string(rc_where(items[index]), " ", rc_what(items[index]),
                                                               " names ", name, ", and has callers that no name shows"))
                foreach(touch!, gives[index])
            end
            index in loaded && continue
            read = get(load, index, nothing)
            read !== nothing && name in read || continue
            push!(loaded, index)
            println("rc: reach: ", rc_where(items[index]), " ", rc_what(items[index]), " reads ", name)
        end
    end
    reached = Set{Int}(candidate.index for candidate in candidates if candidate.index in loaded)
    return RcReach(false, string(always, " with each edit"), touched, reached, namers, tracked)
end

# The name that the evaluation of a change gave and that the rule did not
# touch, or `nothing`: a global whose value the evaluation changed (`changed`),
# a method that the evaluation defined (`defined`), or a constant of the module
# of the change that has another value than in `world`. A name that no item
# names has no reader. A name with `#` is made by Julia for a closure or the
# body of a keyword method.
function rc_reach_missing(reach::RcReach, evaluation::RcEvaluation, change::RcChange, changed::Vector{Core.Binding},
                          defined::Vector{Method}, world::UInt)
    missed(name::Symbol) = !(name in reach.touched) && haskey(reach.namers, name) && !('#' in String(name))
    for binding in changed
        missed(binding.globalref.name) && return binding.globalref.name
    end
    for method in defined
        given = Symbol[]
        rc_reach_method_gives!(given, method, reach.tracked) || return method.name
        # A method of a function of another package is known by its types:
        # one touched type is enough.
        any(name -> name in reach.touched, given) && continue
        index = findfirst(missed, given)
        index === nothing || return given[index]
    end
    item = change.item
    item === nothing && return nothing
    mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, item))
    mod === nothing && return nothing
    for (name, _) in Base.invokelatest(rc_rebound_constants, mod, world)
        missed(name) && return name
    end
    return nothing
end
