# The generated test project of the measurements: three packages in a chain,
# `GenLow` below `GenMid` below `GenApp`, from a seed and a size. The same seed and
# size give the same files on each version of Julia.
#
# The generator makes a model of the project first, and prints the files from the
# model. The model holds the packages, their files, and each top-level form of a
# file with its shape and the parameters of the shape. A shape has two rules that
# stand side by side in this file: the text of the form (`gen_text`), and the value
# of a call of the function that the form defines (`gen_value`). So the generator
# knows what each call gives, and it writes the expected values of the tests from
# the model alone. A form names each other definition that it uses in its
# parameters, so the model knows who calls whom.
#
# Each package is made of units: a unit is a small group of definitions of one
# kind, with names that carry the number of the unit. The kinds are the code that
# matters for parts: parametric types, generic functions with many
# specializations, closures, keyword arguments, generated functions, macros,
# constants (a `Dict`, and an `IdDict` keyed by objects), docstrings, methods
# that extend a function of the package below, a C-callable entry, and a
# precompile workload. The workload of the project calls each unit and prints
# one line of checksums, with no timings.
#
#   julia bench/generate.jl <folder> [seed] [small|medium]

const GEN_SIZES = (small = 8, medium = 36)    # units in each file group of a package
const GEN_PACKAGES = ("GenLow", "GenMid", "GenApp")

# ── Random numbers ──────────────────────────────────────────────────────────

# The random numbers of the generator (SplitMix64). The generator does not use the
# `Random` library: its streams can differ between two versions of Julia.
mutable struct GenRandom
    state::UInt64
end

function gen_next!(random::GenRandom)
    random.state += 0x9e3779b97f4a7c15
    z = random.state
    z = (z ⊻ (z >> 30)) * 0xbf58476d1ce4e5b9
    z = (z ⊻ (z >> 27)) * 0x94d049bb133111eb
    return z ⊻ (z >> 31)
end

gen_pick!(random::GenRandom, range) = range[1 + Int(gen_next!(random) % UInt64(length(range)))]

# A hash of a text that is the same on each version of Julia (FNV-1a).
function gen_hash(text::String)
    h = 0xcbf29ce484222325
    for byte in codeunits(text)
        h = (h ⊻ byte) * 0x100000001b3
    end
    return h
end

# A deterministic UUID for a package of a seed.
function gen_uuid(seed::Integer, name::String)
    hex = string(gen_hash("$seed:$name:first"); base = 16, pad = 16) * string(gen_hash("$seed:$name:second"); base = 16, pad = 16)
    return string(hex[1:8], "-", hex[9:12], "-4", hex[14:16], "-8", hex[18:20], "-", hex[21:32])
end

# ── The model ───────────────────────────────────────────────────────────────

# A top-level form of a file. `shape` selects the two rules of the form. `name` is
# the name that the form defines; for a method it is the name of the function.
# `params` holds the parameters of the shape, and names each other definition that
# the form uses. `gap` is a blank line before the form.
mutable struct GenForm
    shape::Symbol
    name::String
    params::Dict{Symbol, Any}
    doc::String
    comment::String
    gap::Bool
end

GenForm(shape::Symbol, name::String; doc::String = "", comment::String = "", gap::Bool = false, params...) =
    GenForm(shape, name, Dict{Symbol, Any}(params), doc, comment, gap)

mutable struct GenFile
    name::String
    forms::Vector{GenForm}
end

# A value in a call of the workload or of a test: a literal with its text, a call of
# a function of a package, a function of a package as a value, a call of a value
# that is a function, and a field of an object.
abstract type GenExpr end
struct GenLiteral <: GenExpr
    text::String
    value::Any
end
struct GenCall <: GenExpr
    owner::String
    name::String
    args::Vector{GenExpr}
    kwargs::Vector{Pair{Symbol, GenExpr}}
end
struct GenReference <: GenExpr
    owner::String
    name::String
end
struct GenApply <: GenExpr
    callee::GenExpr
    args::Vector{GenExpr}
end
struct GenField <: GenExpr
    object::GenExpr
    field::Symbol
end

# The calls of one unit of a package: the calls of the workload, the calls of the
# session of use, and the calls that the tests check.
mutable struct GenUnit
    number::Int
    calls::Vector{GenExpr}
    session_calls::Vector{GenExpr}
    checks::Vector{GenExpr}
end

# A package: its name, each package below it in load order, its files (the first one
# is the file of the module) and its units.
mutable struct GenPackage
    name::String
    deps::Vector{String}
    files::Vector{GenFile}
    units::Vector{GenUnit}
end

mutable struct GenModel
    seed::Int
    size::Symbol
    packages::Vector{GenPackage}
end

# ── The text of a value ─────────────────────────────────────────────────────

gen_show(value::Integer) = string(value)
gen_show(value::AbstractFloat) = string(value)
gen_show(value::Rational) = string(numerator(value), "//", denominator(value))
gen_show(value::Symbol) = string(":", value)
gen_show(value::Vector) = string("[", join((gen_show(item) for item in value), ", "), "]")
gen_show(value::Tuple) = string("(", join((gen_show(item) for item in value), ", "), length(value) == 1 ? ",)" : ")")

gen_literal(value) = GenLiteral(gen_show(value), value)
gen_typed(type::Type, value) = GenLiteral(string(type, "(", gen_show(value), ")"), type(value))
gen_typed(type::Type, value::Vector) = GenLiteral(string(type, gen_show(value)), type[value...])

gen_expr(value::GenExpr) = value
gen_expr(value) = gen_literal(value)

gen_call(owner::String, name::String, args...; kwargs...) =
    GenCall(owner, name, GenExpr[gen_expr(arg) for arg in args], Pair{Symbol, GenExpr}[key => gen_expr(value) for (key, value) in kwargs])
gen_apply(callee::GenExpr, args...) = GenApply(callee, GenExpr[gen_expr(arg) for arg in args])

gen_text(expr::GenLiteral) = expr.text
gen_text(expr::GenReference) = string(expr.owner, ".", expr.name)
gen_text(expr::GenApply) = string(gen_text(expr.callee), "(", join((gen_text(arg) for arg in expr.args), ", "), ")")
gen_text(expr::GenField) = string(gen_text(expr.object), ".", expr.field)
function gen_text(expr::GenCall)
    args = join((gen_text(arg) for arg in expr.args), ", ")
    kwargs = join((string(key, " = ", gen_text(value)) for (key, value) in expr.kwargs), ", ")
    return string(expr.owner, ".", expr.name, "(", args, isempty(kwargs) ? "" : "; " * kwargs, ")")
end

# ── The value of a call ─────────────────────────────────────────────────────

# An object of a type of the project, in the generator.
mutable struct GenObject
    type::String
    fields::Dict{Symbol, Any}
end

# The definitions of a model by the package and the name: the forms that a call can
# select, by the package that owns the function, and each form of a package.
struct GenIndex
    model::GenModel
    callables::Dict{Tuple{String, String}, Vector{Tuple{GenPackage, GenForm}}}
    forms::Dict{Tuple{String, String}, Vector{GenForm}}
end

# The place of a value rule: the index, and the package of the form of the rule.
struct GenContext
    index::GenIndex
    package::GenPackage
end

gen_qualify(package::String, name::String) = occursin('.', name) ? name : string(package, ".", name)

# The value of a call of a definition by its name, from the package of the rule.
function (context::GenContext)(name::String, args...; kwargs...)
    owner, short = split(gen_qualify(context.package.name, name), '.')
    return gen_value(context.index, String(owner), String(short), args...; kwargs...)
end

# The form of the package of the rule that defines `name`, of the shape `shape`.
gen_find(context::GenContext, name::String, shape::Symbol) =
    only(form for form in context.index.forms[(context.package.name, name)] if form.shape === shape)

# A form with a value rule has a method of `gen_value` for its shape. A rule for an
# argument of one number type wins over a rule for each argument, and a rule for an
# object of a type of the project (the parameter `on`) wins over both.
gen_rank(::Val) = 1
const GEN_CALLABLE = Dict{Symbol, Bool}()
gen_is_callable(form::GenForm) = get!(GEN_CALLABLE, form.shape) do
    !isempty(methods(gen_value, Tuple{Val{form.shape}, GenContext, GenForm, Vararg{Any}}))
end

function gen_index(model::GenModel)
    index = GenIndex(model, Dict(), Dict())
    for package in model.packages, file in package.files, form in file.forms
        push!(get!(() -> GenForm[], index.forms, (package.name, form.name)), form)
        gen_is_callable(form) || continue
        owner = get(form.params, :owner, package.name)
        push!(get!(() -> Tuple{GenPackage, GenForm}[], index.callables, (owner, form.name)), (package, form))
    end
    return index
end

function gen_value(index::GenIndex, owner::String, name::String, args...; kwargs...)
    best, best_rank = nothing, 0
    for (package, form) in get(index.callables, (owner, name), ())
        shape = Val(form.shape)
        rank = gen_rank(shape)
        if haskey(form.params, :on)
            !isempty(args) && args[1] isa GenObject && args[1].type == gen_qualify(package.name, form.params[:on]) || continue
            rank = 3
        end
        applicable(gen_value, shape, GenContext(index, package), form, args...) || continue
        rank > best_rank && ((best, best_rank) = ((package, form), rank))
    end
    best === nothing && error("the model has no method of $owner.$name for ", map(typeof, args))
    package, form = best
    return gen_value(Val(form.shape), GenContext(index, package), form, args...; kwargs...)
end

gen_value(index::GenIndex, expr::GenLiteral) = expr.value
gen_value(index::GenIndex, expr::GenReference) = (args...) -> gen_value(index, expr.owner, expr.name, args...)
gen_value(index::GenIndex, expr::GenApply) = gen_value(index, expr.callee)((gen_value(index, arg) for arg in expr.args)...)
gen_value(index::GenIndex, expr::GenField) = gen_value(index, expr.object).fields[expr.field]
gen_value(index::GenIndex, expr::GenCall) =
    gen_value(index, expr.owner, expr.name, (gen_value(index, arg) for arg in expr.args)...;
              (key => gen_value(index, value) for (key, value) in expr.kwargs)...)

# ── The shapes: the text of a form, and the value of a call ─────────────────

gen_object(context::GenContext, form::GenForm, fields...) =
    GenObject(gen_qualify(context.package.name, form.name), Dict{Symbol, Any}(fields))

# The kind `types`.
gen_text(::Val{:box_struct}, model, package, form) = "struct $(form.name){T}\n    x::T\n    tag::Int\nend"
gen_value(::Val{:box_struct}, context, form, x, tag) = gen_object(context, form, :x => x, :tag => tag)
gen_text(::Val{:box_outer}, model, package, form) = "$(form.name)(x) = $(form.name)(x, $(form.params[:k]))"
gen_value(::Val{:box_outer}, context, form, x) = context(form.name, x, form.params[:k])
gen_text(::Val{:boxsum}, model, package, form) = "$(form.name)(b::$(form.params[:on])) = b.x + b.tag"
gen_value(::Val{:boxsum}, context, form, b) = b.fields[:x] + b.fields[:tag]
gen_text(::Val{:combine}, model, package, form) =
    "$(form.name)(a::$(form.params[:on]), b::$(form.params[:on])) = $(form.params[:on])(a.x + b.x, a.tag * b.tag)"
gen_value(::Val{:combine}, context, form, a, b) =
    context(form.params[:on], a.fields[:x] + b.fields[:x], a.fields[:tag] * b.fields[:tag])
gen_text(::Val{:counter_struct}, model, package, form) = "mutable struct $(form.name)\n    n::$(form.params[:field_type])\nend"
gen_value(::Val{:counter_struct}, context, form, n) = gen_object(context, form, :n => n)
gen_text(::Val{:bump}, model, package, form) = "$(form.name)(c::$(form.params[:on])) = (c.n += $(form.params[:k]); c)"
gen_value(::Val{:bump}, context, form, c) = (c.fields[:n] += form.params[:k]; c)

# The kind `generic`.
gen_text(::Val{:leaf}, model, package, form) = "$(form.name)(x) = x * $(form.params[:k]) + 1"
gen_value(::Val{:leaf}, context, form, x) = x * form.params[:k] + 1
gen_text(::Val{:inl}, model, package, form) = "$(form.name)(x) = x + $(form.params[:k])"
gen_value(::Val{:inl}, context, form, x) = x + form.params[:k]
gen_text(::Val{:twice}, model, package, form) = "$(form.name)(x) = $(form.params[:callee])($(form.params[:callee])(x))"
gen_value(::Val{:twice}, context, form, x) = context(form.params[:callee], context(form.params[:callee], x))
gen_text(::Val{:poly}, model, package, form) = "$(form.name)(x) = sum(j -> $(form.params[:callee])(x)^j, 1:3)"
gen_value(::Val{:poly}, context, form, x) = sum(j -> context(form.params[:callee], x)^j, 1:3)
gen_text(::Val{:pick_integer}, model, package, form) = "$(form.name)(x::Integer) = $(form.params[:callee])(x)"
gen_value(::Val{:pick_integer}, context, form, x::Integer) = context(form.params[:callee], x)
gen_rank(::Val{:pick_integer}) = 2
gen_text(::Val{:pick_float}, model, package, form) = "$(form.name)(x::AbstractFloat) = $(form.params[:callee])(x) / 2"
gen_value(::Val{:pick_float}, context, form, x::AbstractFloat) = context(form.params[:callee], x) / 2
gen_rank(::Val{:pick_float}) = 2
gen_text(::Val{:pick_any}, model, package, form) = "$(form.name)(x) = $(form.params[:callee])(x)"
gen_value(::Val{:pick_any}, context, form, x) = context(form.params[:callee], x)

# The kind `deep`.
gen_text(::Val{:deep_bottom}, model, package, form) = "$(form.name)(x) = x + $(form.params[:k])"
gen_value(::Val{:deep_bottom}, context, form, x) = x + form.params[:k]
gen_text(::Val{:deep_double}, model, package, form) = "$(form.name)(x) = $(form.params[:callee])(x) * 2"
gen_value(::Val{:deep_double}, context, form, x) = context(form.params[:callee], x) * 2
gen_text(::Val{:deep_sum}, model, package, form) = "$(form.name)(x) = $(form.params[:callee])(x) + $(form.params[:second])(x)"
gen_value(::Val{:deep_sum}, context, form, x) = context(form.params[:callee], x) + context(form.params[:second], x)
gen_text(::Val{:deep_less}, model, package, form) = "$(form.name)(x) = $(form.params[:callee])(x) - 1"
gen_value(::Val{:deep_less}, context, form, x) = context(form.params[:callee], x) - 1
gen_text(::Val{:deep_top}, model, package, form) = "@noinline $(form.name)(x) = $(form.params[:callee])(x) * 3"
gen_value(::Val{:deep_top}, context, form, x) = context(form.params[:callee], x) * 3

# The kind `closures`.
gen_text(::Val{:adder}, model, package, form) = "$(form.name)(n) = x -> x + n + $(form.params[:k])"
gen_value(::Val{:adder}, context, form, n) = x -> x + n + form.params[:k]
gen_text(::Val{:mapsum}, model, package, form) = "$(form.name)(v) = sum(map(y -> y * y + $(form.params[:k]), v))"
gen_value(::Val{:mapsum}, context, form, v) = sum(map(y -> y * y + form.params[:k], v))
gen_text(::Val{:compose}, model, package, form) = "$(form.name)(f, g) = x -> f(g(x))"
gen_value(::Val{:compose}, context, form, f, g) = x -> f(g(x))
gen_text(::Val{:apply}, model, package, form) = "$(form.name)(v) = foldl((a, b) -> a + b * $(form.params[:k]), v; init = 0)"
gen_value(::Val{:apply}, context, form, v) = foldl((a, b) -> a + b * form.params[:k], v; init = 0)

# The kind `keywords`.
gen_text(::Val{:kw}, model, package, form) = "$(form.name)(x; scale = $(form.params[:k]), shift = 0) = scale * x + shift"
gen_value(::Val{:kw}, context, form, x; scale = form.params[:k], shift = 0) = scale * x + shift
gen_text(::Val{:kwall}, model, package, form) = "$(form.name)(xs...; offset = $(form.params[:k])) = sum(xs) + offset"
gen_value(::Val{:kwall}, context, form, xs...; offset = form.params[:k]) = sum(xs) + offset

# The kind `generated`.
gen_text(::Val{:gen}, model, package, form) = string(
    "@generated function $(form.name)(x::NTuple{N, T}) where {N, T}\n",
    "    terms = [:(x[\$j] * \$j) for j in 1:N]\n",
    "    return :(+(\$(terms...)) + $(form.params[:k]))\n",
    "end")
gen_value(::Val{:gen}, context, form, x::Tuple) = +((x[j] * j for j in 1:length(x))...) + form.params[:k]

# The kind `macros`.
gen_text(::Val{:times_macro}, model, package, form) =
    "macro $(form.name)(ex)\n    return :(\$(esc(ex)) * $(form.params[:k]))\nend"
gen_text(::Val{:usemacro}, model, package, form) = "$(form.name)(x) = @$(form.params[:expander])(x + 1)"
gen_value(::Val{:usemacro}, context, form, x) = (x + 1) * gen_find(context, form.params[:expander], :times_macro).params[:k]

# The kind `constants`.
function gen_text(::Val{:table}, model, package, form)
    k = form.params[:k]
    return "const $(form.name) = Dict(:a => $k, :b => $(k + 1), :c => $(k + 2))"
end
gen_text(::Val{:keys}, model, package, form) = "const $(form.name) = [$(form.params[:type])(j) for j in 1:3]"
gen_text(::Val{:seen_table}, model, package, form) =
    "const $(form.name) = IdDict{Any, Int}($(form.params[:keys])[j] => j for j in 1:3)"
gen_text(::Val{:lookup}, model, package, form) = "$(form.name)(s::Symbol) = get($(form.params[:table]), s, 0)"
function gen_value(::Val{:lookup}, context, form, s::Symbol)
    k = gen_find(context, form.params[:table], :table).params[:k]
    return get(Dict(:a => k, :b => k + 1, :c => k + 2), s, 0)
end
gen_text(::Val{:seen}, model, package, form) = "$(form.name)(j) = $(form.params[:table])[$(form.params[:keys])[j]]"
gen_value(::Val{:seen}, context, form, j) = j

# The kind `extend`: a method of a function of the package below, for a type of
# this package.
gen_text(::Val{:thing_struct}, model, package, form) = "struct $(form.name)\n    v::Int\nend"
gen_value(::Val{:thing_struct}, context, form, v) = gen_object(context, form, :v => v)
gen_text(::Val{:extend_boxsum}, model, package, form) =
    "$(form.params[:owner]).$(form.name)(t::$(form.params[:on])) = t.v * $(form.params[:k])"
gen_value(::Val{:extend_boxsum}, context, form, t) = t.fields[:v] * form.params[:k]
gen_text(::Val{:extend_pick}, model, package, form) =
    "$(form.params[:owner]).$(form.name)(t::$(form.params[:on])) = $(form.params[:callee])(t.v)"
gen_value(::Val{:extend_pick}, context, form, t) = context(form.params[:callee], t.fields[:v])
gen_text(::Val{:usebelow}, model, package, form) =
    "$(form.name)(x) = $(form.params[:callee])(x) + $(form.params[:second])($(form.params[:type])(x))"
gen_value(::Val{:usebelow}, context, form, x) =
    context(form.params[:callee], x) + context(form.params[:second], context(form.params[:type], x))

# The forms of the file of a module.
gen_text(::Val{:import}, model, package, form) = "import $(form.name)"
gen_text(::Val{:include}, model, package, form) = "include(\"$(form.name)\")"
gen_text(::Val{:fixed}, model, package, form) = form.params[:text]
gen_text(::Val{:session}, model, package, form) = string(
    "session() = hash((", join((gen_text(call) for other in model.packages for unit in other.units for call in unit.session_calls), ", "),
    ",), hash(report()))")
gen_text(::Val{:painters}, model, package, form) = "const PAINTERS = Any[$(join(form.params[:functions], ", "))]"
gen_text(::Val{:report}, model, package, form) = string(
    form.name, "() = hash((", join((gen_text(call) for call in package.units[form.params[:unit]].calls), ", "), ",))")
gen_text(::Val{:reports}, model, package, form) = "const REPORTS = ($(join((string("report", unit.number) for unit in package.units), ", ")),)"
gen_text(::Val{:report_all}, model, package, form) = "report() = string(foldl((h, f) -> hash(f(), h), REPORTS; init = UInt(0)))"
# What the precompile workload of the application runs after the workload of each
# package.
const GEN_APPLICATION_WORKLOAD = """
    # The session of use is the recording of the application: the writer
    # runs it once, and compiles the run for each kind of stream that the
    # standard output of a process can be. So a run of the application
    # compiles nothing.
    run_to(IOBuffer(), 2)
    for T in (Base.TTY, Base.PipeEndpoint, IOStream)
        precompile(run_to, (T, Int))
    end
    # The recorded list: the calls that a recording of the session
    # (`--trace-compile`) has and that the run above does not keep. A
    # package file keeps the code of a callee of a dynamic call only
    # when a statement names it.
    precompile(julia_main, ())
    precompile(&, (Int, UInt32))
    for T in (Base.TTY, Base.PipeEndpoint, IOStream), X in (UInt64, Float64, Int)
        precompile(print, (T, X))
    end
    precompile(repr, (Char,))
    precompile(setproperty!, (Module, Symbol, String))"""

function gen_text(::Val{:precompile_workload}, model, package, form)
    extra = form.params[:application] ? "\n" * replace(GEN_APPLICATION_WORKLOAD, r"^"m => "    ") : ""
    return """
        if ccall(:jl_generating_output, Cint, ()) == 1 && get(ENV, "GEN_WORKLOAD", "yes") == "yes"
            report()
            # The recorded list of this package: the calls of a recording of the
            # session of the application (`--trace-compile`) to a method of this
            # package. The frames call these functions with dynamic dispatch, and
            # the code of the workload inlines them.
            for f in ($(join(form.params[:functions], ", ")),)
                precompile(f, (Int,))
            end$extra
        end"""
end

# ── The model of a seed and a size ──────────────────────────────────────────

const GEN_KINDS = (:types, :generic, :deep, :closures, :keywords, :generated, :macros, :constants, :extend)

# The forms of one kind for unit `i` of the package `p`, with the constant `k` of
# the unit. `below` is the package below, or `nothing`.
function gen_unit_forms(kind::Symbol, p::String, i::Int, below, k::Int)
    if kind === :types
        return [GenForm(:box_struct, "Box$i"; gap = true, doc = "    Box$i{T}\n\nA box of unit $i of $p."),
                GenForm(:box_outer, "Box$i"; k),
                GenForm(:boxsum, "boxsum$i"; on = "Box$i"),
                GenForm(:combine, "combine$i"; on = "Box$i"),
                GenForm(:counter_struct, "Counter$i"; field_type = "Int"),
                GenForm(:bump, "bump$(i)!"; on = "Counter$i", k)]
    elseif kind === :generic
        return [GenForm(:leaf, "leaf$i"; gap = true, k),
                GenForm(:inl, "inl$i"; comment = "# A small function that many callers inline.", k),
                GenForm(:twice, "twice$i"; callee = "inl$i"),
                GenForm(:poly, "poly$i"; callee = "leaf$i"),
                GenForm(:pick_integer, "pick$i"; callee = "leaf$i"),
                GenForm(:pick_float, "pick$i"; callee = "leaf$i"),
                GenForm(:pick_any, "pick$i"; callee = "twice$i")]
    elseif kind === :deep
        return [GenForm(:deep_bottom, "deepA$i"; gap = true, k,
                        comment = "# A chain of small functions that the top of the chain inlines."),
                GenForm(:deep_double, "deepB$i"; callee = "deepA$i"),
                GenForm(:deep_sum, "deepC$i"; callee = "deepB$i", second = "deepA$i"),
                GenForm(:deep_less, "deepD$i"; callee = "deepC$i"),
                GenForm(:deep_top, "deeptop$i"; callee = "deepD$i")]
    elseif kind === :closures
        return [GenForm(:adder, "adder$i"; gap = true, k),
                GenForm(:mapsum, "mapsum$i"; k),
                GenForm(:compose, "compose$i"),
                GenForm(:apply, "apply$i"; k)]
    elseif kind === :keywords
        return [GenForm(:kw, "kw$i"; gap = true, k), GenForm(:kwall, "kwall$i"; k)]
    elseif kind === :generated
        return [GenForm(:gen, "gen$i"; gap = true, k)]
    elseif kind === :macros
        return [GenForm(:times_macro, "times$i"; gap = true, k), GenForm(:usemacro, "usemacro$i"; expander = "times$i")]
    elseif kind === :constants
        return [GenForm(:table, "TABLE$i"; gap = true, k),
                GenForm(:keys, "KEYS$i"; type = "Counter$i"),
                GenForm(:seen_table, "SEEN$i"; keys = "KEYS$i",
                        comment = "# An `IdDict` keyed by mutable objects: its layout follows their ids."),
                GenForm(:lookup, "lookup$i"; table = "TABLE$i"),
                GenForm(:seen, "seen$i"; table = "SEEN$i", keys = "KEYS$i")]
    elseif kind === :extend && below !== nothing
        return [GenForm(:thing_struct, "Thing$i"; gap = true),
                GenForm(:extend_boxsum, "boxsum$i"; owner = below, on = "Thing$i", k),
                GenForm(:extend_pick, "pick$i"; owner = below, on = "Thing$i", callee = "$below.leaf$i"),
                GenForm(:usebelow, "usebelow$i"; callee = "$below.twice$i", second = "$below.boxsum$i", type = "Thing$i")]
    end
    return GenForm[]
end

# The calls of unit `i` of the package `p`: the workload, the session of use (with
# argument types that the workload does not use, so that they show what the
# workload covers), and the checks of the tests.
function gen_unit_calls(p::String, i::Int, below)
    call(name, args...; kwargs...) = gen_call(p, name, args...; kwargs...)
    calls = GenExpr[
        call("boxsum$i", call("Box$i", 3)), call("boxsum$i", call("combine$i", call("Box$i", 1.5), call("Box$i", 2.5))),
        GenField(call("bump$(i)!", call("Counter$i", 1)), :n),
        call("pick$i", 3), call("pick$i", 2.0), call("pick$i", 1//2), call("poly$i", 2), call("poly$i", 0.5),
        gen_apply(call("adder$i", 2), 3), call("mapsum$i", [1, 2, 3]), call("mapsum$i", [1.0, 2.0]),
        gen_apply(call("compose$i", GenReference(p, "leaf$i"), GenReference(p, "inl$i")), 4), call("apply$i", [1, 2, 3]),
        call("kw$i", 2), call("kw$i", 2.0; scale = 3), call("kwall$i", 1, 2, 3), call("kwall$i", 1.0, 2.0; offset = 1),
        call("gen$i", (1, 2, 3)), call("gen$i", (1.0, 2.0)), call("usemacro$i", 4), call("usemacro$i", 0.5),
        call("lookup$i", :b), call("seen$i", 2), call("deeptop$i", 2),
    ]
    session_calls = GenExpr[
        call("pick$i", gen_typed(Int32, 3)), call("poly$i", gen_typed(Float32, 0.5)), call("mapsum$i", gen_typed(Int16, [1, 2])),
        call("kw$i", 3; shift = 1), call("gen$i", (1, 2)), gen_apply(call("adder$i", gen_typed(Int8, 1)), 2),
        call("boxsum$i", call("Box$i", gen_typed(Int32, 2))), call("deeptop$i", gen_typed(Int32, 2)),
        call("usemacro$i", gen_typed(Int16, 3)),
    ]
    checks = GenExpr[
        calls[1:3]..., call("leaf$i", 3), call("inl$i", 3), call("twice$i", 3), call("poly$i", 2), call("pick$i", 3),
        call("pick$i", 2.0), call("pick$i", 1//2), calls[9:11]..., call("apply$i", [1, 2, 3]), calls[14:24]...,
    ]
    if below !== nothing
        extended = GenExpr[call("usebelow$i", 3), gen_call(below, "pick$i", call("Thing$i", 5))]
        append!(calls, extended)
        append!(checks, extended)
    end
    return GenUnit(i, calls, session_calls, checks)
end

# The forms of the application in the file of its module.
function gen_application_forms(units::Int)
    painters = [f for i in 1:units for f in ("GenLow.leaf$i", "GenMid.twice$i", "GenApp.deeptop$i")]
    fixed(name, text; comment = "") = GenForm(:fixed, name; gap = true, comment, text)
    return [
        fixed("genapp_main", "Base.@ccallable function genapp_main()::Cint\n    return Cint(length(GenApp.report()))\nend";
              comment = "# The C entry of the application."),
        GenForm(:session, "session"; gap = true,
                comment = "# The session of use: the calls of the workload, and calls with\n# argument types that the workload does not use."),
        GenForm(:painters, "PAINTERS"; gap = true, functions = painters,
                comment = "# The painters of a frame: a function of each unit, called with\n# dynamic dispatch, as the parts of a picture are."),
        fixed("frame!", """
            function frame!(pixels::Matrix{UInt32}, t::Int)
                n = length(PAINTERS)
                for j in axes(pixels, 2), i in axes(pixels, 1)
                    f = PAINTERS[mod1(i + j + t, n)]
                    pixels[i, j] = UInt32(f(i + t) & 0xffffff)
                end
                return pixels
            end"""),
        fixed("frames", """
            function frames(n::Int; width::Int = 320, height::Int = 200)
                pixels = zeros(UInt32, width, height)
                times = Float64[]
                for t in 1:n
                    t0 = time_ns()
                    frame!(pixels, t)
                    push!(times, (time_ns() - t0) / 1e6)
                end
                return times, hash(pixels)
            end"""; comment = "# The time of each frame in milliseconds, and a checksum of the picture."),
        fixed("peak_bytes", """
            function peak_bytes()
                if Sys.islinux()
                    for l in eachline("/proc/self/status")
                        startswith(l, "VmHWM:") && return parse(Int, split(l)[2]) * 1024
                    end
                end
                return Int(Sys.maxrss())
            end""";
              comment = "# The peak resident size of this process: `VmHWM` on Linux, which\n" *
                        "# starts again when the program starts. `Sys.maxrss()` holds the\n" *
                        "# peak of the parent process when that is larger."),
        fixed("trace_thrower", "@noinline trace_thrower(text::String) = parse(Int, text)";
              comment = "# A stack trace of an error in compiled code: the frames from the\n" *
                        "# error to this function, each with its name, the base name of its\n" *
                        "# file, its line, and a mark when the frame is inlined. A build\n" *
                        "# must keep them: Julia finds the inlined frames through the code\n" *
                        "# instance of the address of a frame."),
        GenForm(:fixed, "trace"; text = """
            function trace()
                try
                    trace_thrower(string("x", length(PAINTERS)))
                catch
                    frames = stacktrace(catch_backtrace())
                    last = something(findfirst(f -> f.func === :trace, frames), length(frames))
                    return join([string(f.func, "@", basename(string(f.file)), ":", f.line, f.inlined ? "i" : "")
                                 for f in frames[1:last]], ">")
                end
                return "none"
            end"""),
        fixed("run_to", """
            function run_to(io::IO, n::Int)
                println(io, "ready")
                flush(io)
                s = session()
                times, picture = frames(n)
                sorted = sort(times)
                println(io, "output ", GenLow.report(), " ", GenMid.report(), " ", report(), " ", s, " ", picture)
                println(io, "trace ", trace())
                println(io, "frames first ", times[1], " p50 ", sorted[cld(n, 2)], " p99 ", sorted[end], " maxrss ", peak_bytes())
                return Cint(0)
            end""";
              comment = "# A run of the application with `n` frames, on the stream `io`: a\n" *
                        "# line when it is ready, then the output (checksums only), a stack\n" *
                        "# trace and the measures of the frames."),
        fixed("julia_main", "julia_main()::Cint = run_to(stdout, 60)"; comment = "# The entry of the executable."),
    ]
end

# The model of the project of a seed and a size.
function gen_model(; seed::Integer = 1, size::Symbol = :small)
    units = getfield(GEN_SIZES, size)
    random = GenRandom(UInt64(seed))
    model = GenModel(seed, size, GenPackage[])
    warm = Dict("GenLow" => "leaf", "GenMid" => "twice", "GenApp" => "deeptop")
    for (n, p) in enumerate(GEN_PACKAGES)
        below = n == 1 ? nothing : GEN_PACKAGES[n - 1]
        deps = String[GEN_PACKAGES[1:n - 1]...]
        parts = GenFile[]
        for (f, kinds) in enumerate(((:types, :generic, :deep), (:closures, :keywords, :generated), (:macros, :constants, :extend)))
            forms = GenForm[]
            for i in 1:units, kind in kinds
                append!(forms, gen_unit_forms(kind, p, i, below, gen_pick!(random, 2:9)))
            end
            push!(parts, GenFile("part$f.jl", forms))
        end
        main = GenForm[GenForm(:import, d; gap = d == first(deps)) for d in deps]
        append!(main, [GenForm(:include, part.name; gap = part === first(parts)) for part in parts])
        p == "GenApp" && append!(main, gen_application_forms(units))
        for i in 1:units
            push!(main, GenForm(:report, "report$i"; unit = i, gap = i == 1,
                                comment = i == 1 ? "# The checksum of the calls of the workload of each unit, and of all units." : ""))
        end
        push!(main, GenForm(:reports, "REPORTS"), GenForm(:report_all, "report"))
        push!(main, GenForm(:precompile_workload, "workload"; gap = true, application = p == "GenApp",
                            functions = [string(warm[p], i) for i in 1:units],
                            comment = "# The precompile workload: the writer of the package file compiles what it calls.\n" *
                                      "# `GEN_WORKLOAD=no` skips it, for a measure of the source alone."))
        push!(model.packages, GenPackage(p, deps, [GenFile("$p.jl", main); parts], [gen_unit_calls(p, i, below) for i in 1:units]))
    end
    return model
end

# ── The files of a model ────────────────────────────────────────────────────

function gen_write_form(io::IO, model::GenModel, package::GenPackage, form::GenForm)
    form.gap && println(io)
    isempty(form.comment) || println(io, form.comment)
    isempty(form.doc) || println(io, "\"\"\"\n", form.doc, "\n\"\"\"")
    println(io, gen_text(Val(form.shape), model, package, form))
end

# The text of the file `file` of the package: the first file is the module.
function gen_file_text(model::GenModel, package::GenPackage, file::GenFile)
    io = IOBuffer()
    if file === first(package.files)
        println(io, "# Generated: package $(package.name), seed $(model.seed), size $(model.size).")
        println(io, "module $(package.name)")
        foreach(form -> gen_write_form(io, model, package, form), file.forms)
        println(io, "\nend")
    else
        number = findfirst(other -> other === file, package.files) - 1
        println(io, "# Generated: package $(package.name), file $number, seed $(model.seed), size $(model.size).")
        foreach(form -> gen_write_form(io, model, package, form), file.forms)
    end
    return String(take!(io))
end

# The manifest of a package of the project: its dependencies by their paths.
function gen_manifest(deps, uuids)
    text = "# Generated: the dependencies of the package by their paths.\n\nmanifest_format = \"2.0\"\n"
    for (n, d) in enumerate(deps)
        text *= "\n[[deps.$d]]\npath = \"../$d\"\nuuid = \"$(uuids[d])\"\nversion = \"0.1.0\"\n"
        n > 1 && (text *= "deps = [$(join(("\"$x\"" for x in deps[1:n-1]), ", "))]\n")
    end
    return text
end

# The tests of a unit of a package, with the value that the model gives for each
# check.
function gen_test_text(index::GenIndex, package::GenPackage, unit::GenUnit)
    owners = unique(vcat(package.name, [expr.owner for expr in unit.checks if expr isa GenCall]))
    others = [other.name for other in index.model.packages if other.name in owners && other.name != package.name]
    checks = [string(gen_text(check), " == ", gen_show(gen_value(index, check))) for check in unit.checks]
    return string("# Generated: the tests of unit $(unit.number) of $(package.name).\n",
                  "using Test, ", join([package.name; others], ", "), "\n\n",
                  "@testset \"$(package.name) unit $(unit.number)\" begin\n", join(("    @test " * check for check in checks), "\n"), "\nend\n")
end

# Write the files of the model into `folder` (which must not exist), and answer the
# path of the workload.
function gen_write(folder::String, model::GenModel)
    ispath(folder) && error("$folder exists")
    uuids = Dict(package.name => gen_uuid(model.seed, package.name) for package in model.packages)
    index = gen_index(model)
    for package in model.packages
        p, deps = package.name, package.deps
        dir = mkpath(joinpath(folder, p, "src"))
        write(joinpath(folder, p, "Project.toml"),
              "name = \"$p\"\nuuid = \"$(uuids[p])\"\nversion = \"0.1.0\"\n" *
              (isempty(deps) ? "" : "\n[deps]\n" * join(("$d = \"$(uuids[d])\"" for d in deps), "\n") * "\n"))
        isempty(deps) || write(joinpath(folder, p, "Manifest.toml"), gen_manifest(deps, uuids))
        for file in package.files
            write(joinpath(dir, file.name), gen_file_text(model, package, file))
        end
        tests = mkpath(joinpath(folder, p, "test"))
        write(joinpath(tests, "runtests.jl"), """
            # Generated: the tests of $p; each file holds the tests of one unit.
            for f in sort(filter(f -> startswith(f, "unit") && endswith(f, ".jl"), readdir(@__DIR__)))
                include(joinpath(@__DIR__, f))
            end
            """)
        for unit in package.units
            write(joinpath(tests, "unit$(unit.number).jl"), gen_test_text(index, package, unit))
        end
    end
    workload = joinpath(folder, "workload.jl")
    write(workload, """
        # The workload of the generated project: one line of checksums, and a run of
        # the application on a file, for the recording of the executable.
        using GenLow, GenMid, GenApp
        println(GenLow.report(), " ", GenMid.report(), " ", GenApp.report())
        mktemp() do path, io
            GenApp.run_to(io, 2)
        end
        """)
    # The recorded list of the executable: the calls of a recording of the session
    # that no run of the workload compiles. The standard output of a process is a
    # terminal, a pipe or a file, and the output of a number is a dynamic call for
    # each of them; the start code of the executable sets a global of a module.
    write(joinpath(folder, "statements.jl"), join(vcat(
        ["precompile(Tuple{typeof(Base.setproperty!), Module, Symbol, String})"],
        [string("precompile(Tuple{typeof(Base.print), ", T, ", ", X, "})") for T in ("Base.TTY", "Base.PipeEndpoint", "Base.IOStream")
                                                         for X in ("UInt64", "Float64", "Int64")]), "\n") * "\n")
    return workload
end

# Write the project into `folder` (which must not exist), and answer the names of
# the packages and the path of the workload.
function generate(folder::String; seed::Integer = 1, size::Symbol = :small)
    model = gen_model(; seed, size)
    workload = gen_write(folder, model)
    return (packages = GEN_PACKAGES, workload = workload, units = getfield(GEN_SIZES, size))
end

if abspath(PROGRAM_FILE) == @__FILE__
    folder = ARGS[1]
    seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 1
    size = length(ARGS) >= 3 ? Symbol(ARGS[3]) : :small
    r = generate(folder; seed, size)
    println("generated ", join(r.packages, ", "), " with ", r.units, " units in each file group, in ", folder)
end
