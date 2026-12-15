# The stock forms of the runtime functions that the reactive compiler of the
# fork adds to Julia. Julia master has none of them, so each one here is built
# from what master has: the world counter, the world in which a method was
# defined (`primary_world`), and `jl_object_in_image`.

# ── the place of the definer of a method ────────────────────────────────────

# The place of the top-level expression whose evaluation defined a method: its
# file and its first line. A Julia with the fields `toplevel_file` and
# `toplevel_line` of `Method` gives each method its place when the method is
# defined, and a package file holds it. With each other Julia a table keeps the
# place, and only a load from the sources fills it (`rc_marked_eval`). A method
# with no place has the empty symbol and the line 0.
const RC_METHOD_HAS_PLACE = hasfield(Method, :toplevel_file) && hasfield(Method, :toplevel_line)
const RC_DEFINER = IdDict{Method, Tuple{Symbol, Int32}}()

rc_definer(m::Method) =
    RC_METHOD_HAS_PLACE ? (getfield(m, :toplevel_file)::Symbol, getfield(m, :toplevel_line)::Int32) :
    get(RC_DEFINER, m, (Symbol(""), Int32(0)))
rc_toplevel_file(m::Method) = rc_definer(m)[1]
rc_toplevel_line(m::Method) = rc_definer(m)[2]

# Give `m` the place `file` and `line` of its definer. A place that the method
# has already is not stored again: the store would write the method for nothing.
function rc_set_definer!(m::Method, file::Symbol, line::Int32)
    if RC_METHOD_HAS_PLACE
        rc_definer(m) == (file, line) && return nothing
        setfield!(m, :toplevel_file, file)
        setfield!(m, :toplevel_line, line)
    else
        RC_DEFINER[m] = (file, line)
    end
    return nothing
end

rc_set_toplevel_file!(m::Method, file::Symbol) = rc_set_definer!(m, file, rc_toplevel_line(m))
rc_set_toplevel_line!(m::Method, line::Integer) = rc_set_definer!(m, rc_toplevel_file(m), Int32(line))

# Set a field of the place of `m`, the way the fork sets a field of `Method`.
function rc_set_place!(m::Method, field::Symbol, value)
    if field === :toplevel_file
        rc_set_toplevel_file!(m, value isa Symbol ? value : Symbol(value))
    elseif field === :toplevel_line
        rc_set_toplevel_line!(m, value)
    else
        setfield!(m, field, value)
    end
    return nothing
end

# ── the filter of the definitions ───────────────────────────────────────────

# The function that each method of an evaluation passes through after the
# evaluation, with the world before the evaluation: `filter(method, world)`.
# An answer of true keeps the method that `world` held for the signature, and
# deletes the new one. The fork asks its filter before it inserts a method;
# master has no such hook, so the filter runs after the fact.
const RC_FILTER = Ref{Any}(nothing)
rc_install_filter(f) = (RC_FILTER[] = f; nothing)

# ── the marks of an evaluation ──────────────────────────────────────────────

# A mark: the world when a top-level form started, and the place of the form.
struct RcMark
    world::UInt
    file::Symbol
    line::Int32
end

# The marks of the evaluation that runs, in the order of their worlds.
const RC_MARKS = RcMark[]

# How deep the marked evaluations are nested. Only the outermost one walks the
# methods, once, when it ends.
const RC_DEPTH = Ref(0)

rc_mark!(file::Symbol, line::Integer) =
    (push!(RC_MARKS, RcMark(Base.get_world_counter(), file, Int32(line))); nothing)

rc_world_of(m::Method) = @atomic :monotonic m.primary_world

# The live methods that the session defined after the world `from` and up to
# the world `to`, in the order of their worlds. A method of a cache file is
# not one: a `using` in the evaluation loads it, and nothing defines it.
function rc_methods_defined(from::UInt, to::UInt)
    found = Method[]
    from == to && return found
    rc_each_live_method() do m
        world = rc_world_of(m)
        from < world <= to && !rc_in_image(m) && push!(found, m)
    end
    return sort!(found; by = rc_world_of)
end

# A mark before each form of the body of each module block in `e`, also of a
# module under a docstring, with the place of the form. When `includes` is true, a top-level `include` call loads
# with marks too (`rc_include_marked`), also one with a `mapexpr` function.
function rc_with_marks(e, includes::Bool)
    e = rc_marked_include(e, includes)
    e isa Expr || return e
    if e.head === :module && length(e.args) == 3 && e.args[3] isa Expr && e.args[3].head === :block
        body = Any[]
        for form in e.args[3].args
            if form isa LineNumberNode
                push!(body, form)
                file = form.file === nothing ? Symbol("") : form.file
                push!(body, Expr(:call, GlobalRef(@__MODULE__, :rc_mark!), QuoteNode(file), form.line))
            else
                push!(body, rc_with_marks(form, includes))
            end
        end
        return Expr(:module, e.args[1], e.args[2], Expr(:block, body...))
    elseif e.head === :toplevel
        return Expr(:toplevel, Any[rc_with_marks(a, includes) for a in e.args]...)
    elseif e.head === :macrocall
        # A module under a docstring is an argument of `@doc`.
        return Expr(:macrocall, Any[a isa Expr && a.head === :module ? rc_with_marks(a, includes) : a for a in e.args]...)
    end
    return e
end

# Each `include(path)` and `include(mapexpr, path)` call of the top-level form
# `form`, as a call that loads the file with marks. A call inside the body of a
# function, of a macro, of an anonymous function or of a quote stays: it runs
# later, when no load runs. Each other form stays.
function rc_marked_include(form, includes::Bool)
    includes || return form
    form isa Expr || return form
    form.head in (:function, :macro, :->, :quote, :module) && return form
    form.head === :(=) && form.args[1] isa Expr && form.args[1].head in (:call, :where) && return form
    if form.head === :call && !isempty(form.args) && form.args[1] === :include && length(form.args) in (2, 3)
        here = Expr(:macrocall, Symbol("@__MODULE__"), nothing)
        marked = GlobalRef(@__MODULE__, :rc_include_marked)
        args = Any[rc_marked_include(a, includes) for a in form.args[2:end]]
        return length(args) == 1 ? Expr(:call, marked, here, args[1]) : Expr(:call, marked, here, args[2], args[1])
    end
    return Expr(form.head, Any[rc_marked_include(a, includes) for a in form.args]...)
end

# One evaluation that waits for its methods: its marks, and the worlds before
# and after it.
struct RcWaiting
    marks::Vector{RcMark}
    from::UInt
    to::UInt
end

# While this holds a list, the outermost marked evaluation does not look for
# its methods when it ends: it joins the list, and `rc_settle_waiting` finds
# the methods of all of them with one walk of the method table. The walk reads
# each method of the program, so one walk for each evaluation is the largest
# cost of a group of small evaluations.
const RC_WAITING = Ref{Union{Nothing, Vector{RcWaiting}}}(nothing)

# Evaluate `e` in `mod`, as the loader of a file does, with the place `file`
# and `line` before it, and with marks (`rc_with_marks`). When the outermost
# marked evaluation ends, each method that it defined gets the place of the
# last mark before its world, and then passes through the filter; or the
# evaluation waits for that (`RC_WAITING`).
function rc_marked_eval(mod::Module, file::Symbol, line::Integer, e; includes::Bool = false)
    outermost = RC_DEPTH[] == 0
    start = length(RC_MARKS)
    rc_mark!(file, line)
    from = RC_MARKS[end].world
    RC_DEPTH[] += 1
    try
        return Core.eval(mod, Expr(:toplevel, LineNumberNode(Int(line), file), rc_with_marks(e, includes)))
    finally
        RC_DEPTH[] -= 1
        if outermost
            waiting = RC_WAITING[]
            if waiting === nothing
                rc_settle!(start, from)
            else
                push!(waiting, RcWaiting(RC_MARKS[(start + 1):end], from, Base.get_world_counter()))
                resize!(RC_MARKS, start)
            end
        end
    end
end

# The methods of each evaluation of `waiting`, in the order of their worlds,
# found with one walk of the method table. Each method gets the place of the
# last mark of its evaluation before its world, as `rc_settle!` gives it. No
# filter sees the methods: the caller has them.
function rc_settle_waiting(waiting::Vector{RcWaiting})
    methods = Vector{Method}[Method[] for _ in waiting]
    isempty(waiting) && return methods
    k = 1
    i = 1
    for m in rc_methods_defined(first(waiting).from, last(waiting).to)
        world = rc_world_of(m)
        while k <= length(waiting) && world > waiting[k].to
            k += 1
            i = 1
        end
        k > length(waiting) && break
        world > waiting[k].from || continue
        marks = waiting[k].marks
        while i < length(marks) && marks[i + 1].world < world
            i += 1
        end
        rc_set_definer!(m, marks[i].file, marks[i].line)
        push!(methods[k], m)
    end
    return methods
end

# Give the place of its mark to each method that the evaluation defined since
# the world `from`, and pass each one through the filter. The marks from
# `start` on belong to this evaluation and leave the list.
function rc_settle!(start::Int, from::UInt)
    marks = RC_MARKS[(start + 1):end]
    resize!(RC_MARKS, start)
    defined = rc_methods_defined(from, Base.get_world_counter())
    i = 1
    for m in defined
        world = rc_world_of(m)
        while i < length(marks) && marks[i + 1].world < world
            i += 1
        end
        rc_set_definer!(m, marks[i].file, marks[i].line)
    end
    filter = RC_FILTER[]
    filter === nothing && return nothing
    for m in defined
        filter(m, from) && rc_delete_method(m)
    end
    return nothing
end
