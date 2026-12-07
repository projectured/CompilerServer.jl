# The generated test project of the measurements, from a seed and a size. The same
# seed and size give the same files on each version of Julia.
#
# The packages have roles, in a graph: one low package under all others (`GenLow`),
# middle packages (`GenMid`, `GenMid2`), part packages (`GenPart1`, …) and one
# application above all (`GenApp`). A part depends on the low package, on a middle
# package and on parts before it.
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
# The low package holds what all code calls: wide functions that each package gives
# a method for each of its types, a macro that defines a type with its constructor,
# its methods of two wide functions and its entry in the table of its package, the
# helper functions of the macro, and a walk over a tree of such types.
#
# Each package is made of units, one file for each unit. A unit holds small groups
# of definitions with names that carry the number of the unit, and a number belongs
# to one unit of the project. The groups are the code that matters for parts:
# parametric types, generic functions with many specializations, closures, keyword
# arguments, generated functions, macros, constants (a `Dict`, and an `IdDict`
# keyed by objects), docstrings, methods that extend a function of a package below,
# types by the macro of the low package with their methods of the wide functions,
# and functions that call functions of the packages below. A caller takes each
# callee from the functions that exist before it, and an early function is taken
# more often than a late one: a few helpers get many callers, and most get few.
# The file of a module has code that runs at the load: a loop that defines
# functions, a loop that exports names, and the entry of the package in a table of
# the low package. The application has a C-callable entry, and each package has a
# precompile workload. The workload of the project calls each unit and prints one
# line of checksums, with no timings.
#
#   julia bench/generate.jl <folder> [seed] [small|medium]

# The units of each package, the middle packages and the part packages of a size.
const GEN_SIZES = (small = (units = 6, middles = 1, parts = 2), medium = (units = 12, middles = 2, parts = 4))

import TOML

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

# A package: its name, its role (`:low`, `:middle`, `:part` or `:application`), each
# package that it depends on directly in load order, its files (the first one is
# the file of the module), its units, and the names of other packages that its
# code writes with no package name: a `using` or `import` line brings each one.
mutable struct GenPackage
    name::String
    role::Symbol
    deps::Vector{String}
    files::Vector{GenFile}
    units::Vector{GenUnit}
    visible::Set{String}
    imported::Set{String}
    aliases::Dict{String, String}
end

# The name `name` of a definition as the code of `package` writes it: with no
# package name for a definition of the package itself and for a visible name.
function gen_ref(package::GenPackage, name::String)
    occursin('.', name) || return name
    haskey(package.aliases, name) && return package.aliases[name]
    owner, short = split(name, '.')
    return owner == package.name || name in package.visible ? String(short) : name
end

# The name `name` of a function or of a macro as the form `form` of `package` needs
# it at the load of its file: the head of a method definition, or the call of a
# macro. It has no package name for a name of the package itself, and when a line
# before the form in the load order of the files brings the name: an `import` line
# for a method definition, a `using` or `import` line for a macro. `gen_refresh!`
# notes this in the parameter `early` of the form.
function gen_early_ref(package::GenPackage, form::GenForm, name::String)
    owner, short = split(name, '.')
    return owner == package.name || get(form.params, :early, false) ? String(short) : name
end

# What the builder of a model keeps while it makes the packages in load order, and
# what a later edit of the model needs: the random numbers, the next number of a
# unit and of a definition that an edit adds, and what the code of a later unit can
# use: the functions of one number argument and the types by the macro, each with
# its package, in the order of their making. `focus` holds the names of the files
# that an edit takes its places from first; with no name, each file fits.
mutable struct GenBuilder
    random::GenRandom
    next_unit::Int
    next_added::Int
    functions::Vector{Tuple{String, String}}
    nodes::Vector{Tuple{String, String}}
    units::Dict{String, Vector{Int}}
    focus::Vector{String}
end

# A model of the project: the seed and the size, the packages in load order, the
# state of its builder, the count of the commits of a history that it holds, and
# the names of the edits that it holds on top of them, in their order.
mutable struct GenModel
    seed::Int
    size::Symbol
    packages::Vector{GenPackage}
    builder::GenBuilder
    history::Int
    edits::Vector{String}
end

# ── The text of a value ─────────────────────────────────────────────────────

gen_show(value::Integer) = string(value)
gen_show(value::AbstractFloat) = string(value)
gen_show(value::Rational) = string(numerator(value), "//", denominator(value))
gen_show(value::Symbol) = string(":", value)
gen_show(value::AbstractString) = repr(value)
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

# A value rule that a form gives to the calls of a name: the package and the form,
# and the rule.
struct GenEntry
    package::GenPackage
    form::GenForm
    rule::Symbol
end

# The definitions of a model by the package and the name: the rules that a call can
# select, by the package that owns the function; the rules for an object of one
# type of the project, by that type; and each form of a package.
struct GenIndex
    model::GenModel
    callables::Dict{Tuple{String, String}, Vector{GenEntry}}
    typed::Dict{Tuple{String, String, String}, GenEntry}
    forms::Dict{Tuple{String, String}, Vector{GenForm}}
end

# The place of a value rule: the index, the package of the form of the rule, and
# the name that the call names.
struct GenContext
    index::GenIndex
    package::GenPackage
    name::String
end

gen_qualify(package::String, name::String) = occursin('.', name) ? name : string(package, ".", name)

# The value of a call of a definition by its name, from the package of the rule.
function (context::GenContext)(name::String, args...; kwargs...)
    owner, short = split(gen_qualify(context.package.name, name), '.')
    return gen_value(context.index, String(owner), String(short), args...; kwargs...)
end

# The form of the package `package` that defines `name`, of the shape `shape`.
gen_find(context::GenContext, name::String, shape::Symbol; package::String = context.package.name) =
    only(form for form in context.index.forms[(package, name)] if form.shape === shape)

# A rule for an argument of one number type wins over a rule for each argument.
gen_rank(::Val) = 1

const GEN_HAS_RULE = Dict{Symbol, Bool}()
gen_has_rule(shape::Symbol) = get!(GEN_HAS_RULE, shape) do
    !isempty(methods(gen_value, Tuple{Val{shape}, GenContext, GenForm, Vararg{Any}}))
end

# The rules that a form gives: for each one the package that owns the function,
# the name, the rule, and the type of the project that the first argument must
# have (the parameter `on`), or `nothing`. A form with a value rule of its shape
# gives that rule to the calls of its name.
function gen_provides(::Val, package::GenPackage, form::GenForm)
    gen_has_rule(form.shape) || return ()
    return ((get(form.params, :owner, package.name), form.name, form.shape, get(form.params, :on, nothing)),)
end

function gen_index(model::GenModel)
    index = GenIndex(model, Dict(), Dict(), Dict())
    for package in model.packages, file in package.files, form in file.forms
        push!(get!(() -> GenForm[], index.forms, (package.name, form.name)), form)
        for (owner, name, rule, on) in gen_provides(Val(form.shape), package, form)
            entry = GenEntry(package, form, rule)
            if on === nothing
                push!(get!(() -> GenEntry[], index.callables, (owner, name)), entry)
            else
                index.typed[(owner, name, gen_qualify(package.name, on))] = entry
            end
        end
    end
    return index
end

# The value of a call: the rule for the type of the first argument when that is an
# object of the project and a rule for its type exists, and else the rule of the
# highest rank that takes the arguments.
function gen_value(index::GenIndex, owner::String, name::String, args...; kwargs...)
    best, best_rank = nothing, 0
    if !isempty(args) && args[1] isa GenObject
        best = get(index.typed, (owner, name, args[1].type), nothing)
    end
    if best === nothing
        for entry in get(index.callables, (owner, name), ())
            rule = Val(entry.rule)
            applicable(gen_value, rule, GenContext(index, entry.package, name), entry.form, args...) || continue
            rank = gen_rank(rule)
            rank > best_rank && ((best, best_rank) = (entry, rank))
        end
    end
    best === nothing && error("the model has no method of $owner.$name for ", map(typeof, args))
    return gen_value(Val(best.rule), GenContext(index, best.package, name), best.form, args...; kwargs...)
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

# The argument of a function of one argument: an edit can give it a type.
gen_argument(form::GenForm) = haskey(form.params, :annotation) ? string("x::", form.params[:annotation]) : "x"

# The kind `generic`. An edit can give a leaf a text: its body then holds a
# string, and its value stays the same.
gen_leaf_text(form::GenForm) =
    haskey(form.params, :text) ? string(" + sizeof(", repr(form.params[:text]), ") - ", sizeof(form.params[:text])) : ""
gen_text(::Val{:leaf}, model, package, form) =
    "$(form.name)($(gen_argument(form))) = x * $(form.params[:k])$(gen_leaf_text(form)) + 1"
gen_value(::Val{:leaf}, context, form, x) = x * form.params[:k] + 1
gen_text(::Val{:inl}, model, package, form) = string(form.name, "(", gen_argument(form), ") = ",
                                                    haskey(form.params, :core) ? string(gen_ref(package, form.params[:core]), "(x)") : "x",
                                                    " + ", form.params[:k])
gen_value(::Val{:inl}, context, form, x) = (haskey(form.params, :core) ? context(form.params[:core], x) : x) + form.params[:k]
gen_text(::Val{:twice}, model, package, form) =
    "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))($(gen_ref(package, form.params[:callee]))(x))"
gen_value(::Val{:twice}, context, form, x) = context(form.params[:callee], context(form.params[:callee], x))
gen_text(::Val{:poly}, model, package, form) = "$(form.name)(x) = sum(j -> $(gen_ref(package, form.params[:callee]))(x)^j, 1:3)"
gen_value(::Val{:poly}, context, form, x) = sum(j -> context(form.params[:callee], x)^j, 1:3)
gen_text(::Val{:pick_integer}, model, package, form) = "$(form.name)(x::Integer) = $(gen_ref(package, form.params[:callee]))(x)"
gen_value(::Val{:pick_integer}, context, form, x::Integer) = context(form.params[:callee], x)
gen_rank(::Val{:pick_integer}) = 2
gen_text(::Val{:pick_float}, model, package, form) = "$(form.name)(x::AbstractFloat) = $(gen_ref(package, form.params[:callee]))(x) / 2"
gen_value(::Val{:pick_float}, context, form, x::AbstractFloat) = context(form.params[:callee], x) / 2
gen_rank(::Val{:pick_float}) = 2
gen_text(::Val{:pick_any}, model, package, form) = "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x)"
gen_value(::Val{:pick_any}, context, form, x) = context(form.params[:callee], x)

# The kind `deep`.
# The bottom of the chain calls the top of the core chain of the low package.
gen_text(::Val{:deep_bottom}, model, package, form) =
    string(form.name, "(x) = ", haskey(form.params, :core) ? string(gen_ref(package, form.params[:core]), "(x)") : "x", " + ", form.params[:k])
gen_value(::Val{:deep_bottom}, context, form, x) = (haskey(form.params, :core) ? context(form.params[:core], x) : x) + form.params[:k]
gen_text(::Val{:deep_double}, model, package, form) = "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x) * 2"
gen_value(::Val{:deep_double}, context, form, x) = context(form.params[:callee], x) * 2
gen_text(::Val{:deep_sum}, model, package, form) =
    "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x) + $(gen_ref(package, form.params[:second]))(x)"
gen_value(::Val{:deep_sum}, context, form, x) = context(form.params[:callee], x) + context(form.params[:second], x)
gen_text(::Val{:deep_less}, model, package, form) = "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x) - 1"
gen_value(::Val{:deep_less}, context, form, x) = context(form.params[:callee], x) - 1
gen_text(::Val{:deep_top}, model, package, form) = "@noinline $(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x) * 3"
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
gen_text(::Val{:times_macro}, model, package, form) = string(
    "macro $(form.name)(ex)\n    return :(\$(esc(ex)) * $(form.params[:k])", haskey(form.params, :plus) ? " + $(form.params[:plus])" : "", ")\nend")
gen_text(::Val{:usemacro}, model, package, form) = "$(form.name)(x) = @$(form.params[:expander])(x + 1)"
function gen_value(::Val{:usemacro}, context, form, x)
    expander = gen_find(context, form.params[:expander], :times_macro)
    return (x + 1) * expander.params[:k] + get(expander.params, :plus, 0)
end

# The kind `constants`.
function gen_text(::Val{:table}, model, package, form)
    k = form.params[:k]
    return "const $(form.name) = Dict(:a => $(get(form.params, :a, k)), :b => $(k + 1), :c => $(k + 2))"
end
gen_text(::Val{:keys}, model, package, form) = "const $(form.name) = [$(form.params[:type])(j) for j in 1:3]"
gen_text(::Val{:seen_table}, model, package, form) =
    "const $(form.name) = IdDict{Any, Int}($(form.params[:keys])[j] => j for j in 1:3)"
gen_text(::Val{:lookup}, model, package, form) = "$(form.name)(s::Symbol) = get($(form.params[:table]), s, 0)"
function gen_value(::Val{:lookup}, context, form, s::Symbol)
    table = gen_find(context, form.params[:table], :table)
    k = table.params[:k]
    return get(Dict(:a => get(table.params, :a, k), :b => k + 1, :c => k + 2), s, 0)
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
    "$(form.params[:owner]).$(form.name)(t::$(form.params[:on])) = $(gen_ref(package, form.params[:callee]))(t.v)"
gen_value(::Val{:extend_pick}, context, form, t) = context(form.params[:callee], t.fields[:v])
gen_text(::Val{:usebelow}, model, package, form) =
    "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(x) + $(gen_ref(package, form.params[:second]))($(form.params[:type])(x))"
gen_value(::Val{:usebelow}, context, form, x) =
    context(form.params[:callee], x) + context(form.params[:second], context(form.params[:type], x))

# The types by the macro of the low package, and the wide functions. The macro
# defines a type with its constructor, its methods of the wide functions `kind`
# and `children`, and its entry in the table `NODES` of the package of the call.
gen_text(::Val{:abstract_node}, model, package, form) = "abstract type $(form.name) end"
gen_text(::Val{:declaration}, model, package, form) = "function $(form.name) end"
gen_text(::Val{:node_code}, model, package, form) = "$(form.name)(code::Int) = code * $(form.params[:k]) + 1"
gen_value(::Val{:node_code}, context, form, code::Int) = code * form.params[:k] + 1
gen_text(::Val{:node_definition}, model, package, form) = """
    function $(form.name)(name::Symbol, code::Int)
        type = esc(name)
        return quote
            Base.@__doc__ struct \$type <: Node
                value::Int
                parts::Vector{Node}
            end
            \$type(value::Int) = \$type(value, Node[])
            GenLow.kind(::\$type) = \$(node_code(code))
            GenLow.children(node::\$type) = node.parts
            \$(esc(:NODES))[\$(QuoteNode(name))] = \$type
            nothing
        end
    end"""
gen_text(::Val{:node_macro}, model, package, form) = "macro $(form.name)(name, code)\n    return node_definition(name, code)\nend"
gen_text(::Val{:node}, model, package, form) = "$(gen_early_ref(package, form, "GenLow.@node")) $(form.name) $(form.params[:code])"
gen_value(::Val{:node}, context, form, value::Int) = gen_object(context, form, :value => value, :parts => Any[])
gen_value(::Val{:node}, context, form, value::Int, parts::Vector) = gen_object(context, form, :value => value, :parts => parts)
gen_provides(::Val{:node}, package::GenPackage, form::GenForm) =
    ((package.name, form.name, :node, nothing), ("GenLow", "kind", :node_kind, form.name), ("GenLow", "children", :node_children, form.name))
gen_value(::Val{:node_kind}, context, form, node) = context("GenLow.node_code", form.params[:code])
gen_value(::Val{:node_children}, context, form, node) = node.fields[:parts]
gen_text(::Val{:weight_method}, model, package, form) = string(
    form.params[:qualified] ? "GenLow.weight" : gen_early_ref(package, form, "GenLow.weight"),
    "(node::$(form.params[:on])) = node.value * $(form.params[:k]) + $(gen_ref(package, form.params[:callee]))(node.value)")
gen_value(::Val{:weight_method}, context, form, node) =
    node.fields[:value] * form.params[:k] + context(form.params[:callee], node.fields[:value])
gen_text(::Val{:render_method}, model, package, form) = string(
    gen_early_ref(package, form, "GenLow.render"), "(node::$(form.params[:on])) = ", gen_ref(package, "GenLow.weight"), "(node) + ",
    gen_ref(package, "GenLow.kind"), "(node) * $(form.params[:k])")
gen_value(::Val{:render_method}, context, form, node) =
    context("GenLow.weight", node) + context("GenLow.kind", node) * form.params[:k]
gen_text(::Val{:total}, model, package, form) = "$(form.name)(node::Node) = weight(node) + sum($(form.name), children(node); init = 0)"
gen_value(::Val{:total}, context, form, node::GenObject) =
    context("GenLow.weight", node) + sum((context(form.name, part) for part in node.fields[:parts]); init = 0)
gen_text(::Val{:count_nodes}, model, package, form) = "$(form.name)(node::Node) = 1 + sum($(form.name), children(node); init = 0)"
gen_value(::Val{:count_nodes}, context, form, node::GenObject) =
    1 + sum((context(form.name, part) for part in node.fields[:parts]); init = 0)
function gen_text(::Val{:tree}, model, package, form)
    parts = join((string(gen_ref(package, type), "(", value, ")") for (type, value) in form.params[:parts]), ", ")
    return "$(form.name)() = $(form.params[:root])($(form.params[:value]), $(gen_ref(package, "GenLow.Node"))[$parts])"
end
gen_value(::Val{:tree}, context, form) =
    context(form.params[:root], form.params[:value], Any[context(type, value) for (type, value) in form.params[:parts]])

# The core chain of the low package.
gen_text(::Val{:core_step}, model, package, form) =
    string(form.name, "(x) = ", haskey(form.params, :callee) ? string(form.params[:callee], "(x)") : "x", " + ", form.params[:k])
gen_value(::Val{:core_step}, context, form, x) =
    (haskey(form.params, :callee) ? context(form.params[:callee], x) : x) + form.params[:k]

# The functions that call functions of the packages below.
gen_text(::Val{:caller_sum}, model, package, form) =
    "$(form.name)($(gen_argument(form))) = $(gen_ref(package, form.params[:callee]))(x) + $(gen_ref(package, form.params[:second]))(x)"
gen_value(::Val{:caller_sum}, context, form, x) = context(form.params[:callee], x) + context(form.params[:second], x)
gen_text(::Val{:caller_chain}, model, package, form) =
    "$(form.name)($(gen_argument(form))) = $(gen_ref(package, form.params[:callee]))($(gen_ref(package, form.params[:second]))(x)) + $(form.params[:k])"
gen_value(::Val{:caller_chain}, context, form, x) = context(form.params[:callee], context(form.params[:second], x)) + form.params[:k]
gen_text(::Val{:caller_kw}, model, package, form) =
    "$(form.name)(x; bias = $(form.params[:k])) = $(gen_ref(package, form.params[:callee]))(x) + bias"
gen_value(::Val{:caller_kw}, context, form, x; bias = form.params[:k]) = context(form.params[:callee], x) + bias
gen_text(::Val{:hook_method}, model, package, form) =
    "$(form.name)(x::Integer) = $(gen_ref(package, form.params[:callee]))(x) + $(form.params[:k])"
gen_value(::Val{:hook_method}, context, form, x::Integer) = context(form.params[:callee], x) + form.params[:k]

# The lines of names, and the code that runs at the load of a package.
gen_text(::Val{:using_names}, model, package, form) = "using $(form.name): $(join(form.params[:names], ", "))"
gen_text(::Val{:import_names}, model, package, form) = "import $(form.name): $(join(form.params[:names], ", "))"
gen_text(::Val{:using_module}, model, package, form) = "using $(form.name)"
gen_text(::Val{:export_names}, model, package, form) = "export $(join(form.params[:names], ", "))"
gen_text(::Val{:nodes_table}, model, package, form) = "const $(form.name) = Dict{Symbol, Any}()"
gen_text(::Val{:node_count}, model, package, form) = "$(form.name)() = length(NODES)"
gen_value(::Val{:node_count}, context, form) =
    count(other -> other.shape === :node, (other for file in context.package.files for other in file.forms))
gen_text(::Val{:registry}, model, package, form) = "const $(form.name) = Dict{Symbol, Int}()"
gen_text(::Val{:registered}, model, package, form) = "$(form.name)(key::Symbol) = get(REGISTRY, key, 0)"
gen_value(::Val{:registered}, context, form, key::Symbol) =
    gen_find(context, "__init__", :init; package = String(key)).params[:count]
gen_text(::Val{:init}, model, package, form) =
    "function __init__()\n    $(gen_ref(package, "GenLow.REGISTRY"))[:$(package.name)] = $(form.params[:count])\nend"
gen_text(::Val{:loop_functions}, model, package, form) = string(
    "for (name, factor) in (", join(("(:$name, $factor)" for (name, factor) in form.params[:functions]), ", "), ")\n",
    "    @eval \$name(x) = x * \$factor\nend")
gen_provides(::Val{:loop_functions}, package::GenPackage, form::GenForm) =
    Tuple((package.name, name, :looped, nothing) for (name, factor) in form.params[:functions])
gen_value(::Val{:looped}, context, form, x) = x * only(factor for (name, factor) in form.params[:functions] if name == context.name)
gen_text(::Val{:loop_exports}, model, package, form) =
    "for name in ($(join((":$name" for name in form.params[:names]), ", ")),)\n    @eval export \$name\nend"
gen_text(::Val{:loop_names_shared}, model, package, form) = string(
    "module $(form.name)\n",
    join(("using ..$name\n" for name in form.params[:modules])),
    "module Names\n",
    join(("using ...$name\n" for name in form.params[:modules])),
    "for _m in (", join(form.params[:modules], ", "), ", parentmodule(@__MODULE__))\n",
    "    Core.eval(@__MODULE__, Expr(:export, (s for s in names(_m) if s !== nameof(_m))...))\nend\n",
    "end\n",
    "for _n in (:Names,)\n",
    "    _m = getfield(@__MODULE__, _n)\n",
    "    Core.eval(@__MODULE__, Expr(:export, (s for s in names(_m) if s !== _n)...))\nend\n",
    "end\n",
    "for _n in (:$(form.name),)\n",
    "    _m = getfield(@__MODULE__, _n)\n",
    "    Core.eval(@__MODULE__, Expr(:export, (s for s in names(_m) if s !== _n)...))\nend")
gen_text(::Val{:loop_names_kept}, model, package, form) = string(
    "const $(form.name) = Symbol[]\n",
    "for _n in (", join((":$name" for name in form.params[:modules]), ", "), ",)\n",
    "    _m = getfield(@__MODULE__, _n)\n",
    "    Core.eval(@__MODULE__, Expr(:export, (s for s in names(_m) if s !== _n)...))\n",
    "    for s in names(_m)\n",
    "        s in $(form.name) || push!($(form.name), s)\n",
    "    end\nend")

# The definitions that an edit adds: a method for a text argument, a line that
# gives a name of another package another name, a function that reads a table
# through a function of another package, a constant with its reader, and a type
# with a function of it.
gen_text(::Val{:string_method}, model, package, form) =
    "$(gen_early_ref(package, form, string(form.params[:owner], ".", form.name)))(x::AbstractString) = length(x)"
gen_value(::Val{:string_method}, context, form, x::AbstractString) = length(x)
gen_rank(::Val{:string_method}) = 2
gen_text(::Val{:using_alias}, model, package, form) = "using $(form.name): $(form.params[:name]) as $(form.params[:alias])"
gen_text(::Val{:table_reader}, model, package, form) = "$(form.name)(x) = $(gen_ref(package, form.params[:callee]))(:b) + x"
gen_value(::Val{:table_reader}, context, form, x) = context(form.params[:callee], :b) + x
gen_text(::Val{:number_constant}, model, package, form) = "const $(form.name) = $(form.params[:k])"
gen_text(::Val{:constant_reader}, model, package, form) = "$(form.name)(x) = x + $(form.params[:constant])"
gen_value(::Val{:constant_reader}, context, form, x) = x + gen_find(context, form.params[:constant], :number_constant).params[:k]
gen_text(::Val{:plain_struct}, model, package, form) = "struct $(form.name)\n    v::$(form.params[:field_type])\nend"
gen_value(::Val{:plain_struct}, context, form, v) = gen_object(context, form, :v => v)
gen_text(::Val{:plain_measure}, model, package, form) = "$(form.name)(item::$(form.params[:on])) = item.v * $(form.params[:k])"
gen_value(::Val{:plain_measure}, context, form, item) = item.fields[:v] * form.params[:k]

# The walk of the application over one tree of each package.
gen_text(::Val{:forest}, model, package, form) =
    "$(form.name)() = $(gen_ref(package, "GenLow.Node"))[$(join((string(gen_ref(package, tree), "()") for tree in form.params[:trees]), ", "))]"
gen_value(::Val{:forest}, context, form) = Any[context(tree) for tree in form.params[:trees]]
gen_text(::Val{:walk}, model, package, form) = "$(form.name)() = sum($(gen_ref(package, "GenLow.total")), $(form.params[:forest])())"
gen_value(::Val{:walk}, context, form) = sum(context("GenLow.total", tree) for tree in context(form.params[:forest]))

# The forms of the file of a module.
gen_text(::Val{:import}, model, package, form) = "import $(form.name)"
# The run of the application. The reports of the packages are one text before the
# output line, so that the call of the output takes the same arguments for each
# count of packages: the recorded list of the executable covers it.
gen_text(::Val{:run_to}, model, package, form) = """
    function run_to(io::IO, n::Int)
        println(io, "ready")
        flush(io)
        s = session()
        times, picture = frames(n)
        sorted = sort(times)
        reports = join(($(join((other.name == package.name ? "report()" : "$(other.name).report()" for other in model.packages), ", "))), ' ')
        println(io, "output ", reports, " ", s, " ", picture)
        println(io, "trace ", trace())
        println(io, "frames first ", times[1], " p50 ", sorted[cld(n, 2)], " p99 ", sorted[end], " maxrss ", peak_bytes())
        return Cint(0)
    end"""
gen_text(::Val{:include}, model, package, form) = "include(\"$(form.name)\")"
gen_text(::Val{:fixed}, model, package, form) = form.params[:text]
gen_text(::Val{:session}, model, package, form) = string(
    "session() = hash((", join((gen_text(call) for other in model.packages for unit in other.units for call in unit.session_calls), ", "),
    ",), hash(report()))")
gen_text(::Val{:painters}, model, package, form) = "const PAINTERS = Any[$(join(form.params[:functions], ", "))]"
gen_text(::Val{:report}, model, package, form) = string(
    form.name, "() = hash((", join((gen_text(call) for call in only(unit for unit in package.units if unit.number == form.params[:unit]).calls), ", "), ",))")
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

# One of `items` that the package `p` can use: an item of the package itself or
# of a package in `deps`. An early item is taken more often than a late one: the
# item at the place `n` of the usable ones has the weight 1/n.
# With `hub`, one choice in `GEN_CORE_SHARE` is `hub`: the top of the core chain of
# the low package, which almost all code calls.
function gen_take!(builder::GenBuilder, items::Vector{Tuple{String, String}}, p::String, deps::Vector{String};
                   hub::Union{Nothing, String} = nothing)
    hub === nothing || gen_pick!(builder.random, 1:GEN_CORE_SHARE) == 1 && return hub
    usable = [name for (name, owner) in items if owner == p || owner in deps]
    weights = [1_000_000 ÷ n for n in 1:length(usable)]
    point = Int(gen_next!(builder.random) % UInt64(sum(weights)))
    for (name, weight) in zip(usable, weights)
        point < weight && return name
        point -= weight
    end
    return last(usable)
end

# The forms of the nine kinds of a unit with the number `i` of the package `p`.
# `target` is the package and the number of a unit of a package below, whose
# functions the unit extends, or `nothing`.
function gen_kind_forms(kind::Symbol, p::String, i::Int, target, k::Int)
    if kind === :types
        return [GenForm(:box_struct, "Box$i"; gap = true, doc = "    Box$i{T}\n\nA box of unit $i of $p."),
                GenForm(:box_outer, "Box$i"; k),
                GenForm(:boxsum, "boxsum$i"; on = "Box$i"),
                GenForm(:combine, "combine$i"; on = "Box$i"),
                GenForm(:counter_struct, "Counter$i"; field_type = "Int"),
                GenForm(:bump, "bump$(i)!"; on = "Counter$i", k)]
    elseif kind === :generic
        return [GenForm(:leaf, "leaf$i"; gap = true, k),
                GenForm(:inl, "inl$i"; comment = "# A small function that many callers inline.", k, core = GEN_CORE_HUB),
                GenForm(:twice, "twice$i"; callee = "inl$i"),
                GenForm(:poly, "poly$i"; callee = "leaf$i", doc = "The sum of three powers of `leaf$i`."),
                GenForm(:pick_integer, "pick$i"; callee = "leaf$i"),
                GenForm(:pick_float, "pick$i"; callee = "leaf$i"),
                GenForm(:pick_any, "pick$i"; callee = "twice$i")]
    elseif kind === :deep
        return [GenForm(:deep_bottom, "deepA$i"; gap = true, k, core = GEN_CORE_HUB,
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
        return [GenForm(:kw, "kw$i"; gap = true, k, doc = "A scaled and shifted `x`."), GenForm(:kwall, "kwall$i"; k)]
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
    elseif kind === :extend && target !== nothing
        below, j = target
        return [GenForm(:thing_struct, "Thing$i"; gap = true),
                GenForm(:extend_boxsum, "boxsum$j"; owner = below, on = "Thing$i", k),
                GenForm(:extend_pick, "pick$j"; owner = below, on = "Thing$i", callee = "$below.leaf$j"),
                GenForm(:usebelow, "usebelow$i"; callee = "$below.twice$j", second = "$below.boxsum$j", type = "Thing$i")]
    end
    return GenForm[]
end

const GEN_KINDS = (:types, :generic, :deep, :closures, :keywords, :generated, :macros, :constants, :extend)

# The calls of the nine kinds of unit `i` of the package `p`: the workload, the
# session of use (with argument types that the workload does not use, so that they
# show what the workload covers), and the checks of the tests.
function gen_kind_calls(p::String, i::Int, target)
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
    if target !== nothing
        below, j = target
        extended = GenExpr[call("usebelow$i", 3), gen_call(below, "pick$j", call("Thing$i", 5))]
        append!(calls, extended)
        append!(checks, extended)
    end
    return GenUnit(i, calls, session_calls, checks)
end

# The two files and the calls of the next unit of the package `p`, which depends on
# `deps`: the file of the nine kinds, and the file of the types by the macro with
# the functions that call functions before them.
function gen_unit!(builder::GenBuilder, p::String, deps::Vector{String})
    random = builder.random
    i = builder.next_unit
    builder.next_unit += 1
    q(name) = string(p, ".", name)
    take(items) = gen_take!(builder, items, p, deps; hub = items === builder.functions ? GEN_CORE_HUB : nothing)
    targets = [(dep, j) for dep in deps for j in builder.units[dep]]
    target = isempty(targets) ? nothing : gen_pick!(random, targets)
    forms = GenForm[GenForm(:export_names, "export"; gap = true, names = ["leaf$i", "twice$i", "kw$i"]),
                    GenForm(:declaration, "hook$i")]
    for kind in GEN_KINDS
        append!(forms, gen_kind_forms(kind, p, i, target, gen_pick!(random, 2:9)))
    end
    unit = gen_kind_calls(p, i, target)
    # The functions of one number argument of the nine kinds.
    own = [(q(name), p) for name in ("leaf$i", "inl$i", "twice$i", "deepA$i", "deepB$i", "deepC$i", "deepD$i", "deeptop$i",
                                    "usemacro$i", "kw$i")]
    append!(builder.functions, own)
    # Three types by the macro, each with its methods of two wide functions.
    types = ["Alpha$i", "Beta$i", "Gamma$i"]
    more = GenForm[GenForm(:export_names, "export"; gap = true, names = ["Alpha$i", "tree$i", "hook$i"])]
    for (n, type) in enumerate(types)
        push!(more, GenForm(:node, type; gap = n == 1, code = gen_pick!(random, 1:9), doc = "A node of unit $i of $p."))
    end
    for (n, type) in enumerate(types)
        push!(more, GenForm(:weight_method, "weight"; owner = "GenLow", on = type, k = gen_pick!(random, 2:9),
                            callee = take(builder.functions), qualified = n == 1))
        n < 3 && push!(more, GenForm(:render_method, "render"; owner = "GenLow", on = type, k = gen_pick!(random, 2:9)))
    end
    parts = Tuple{String, Int}[(q("Beta$i"), gen_pick!(random, 1:9)), (q("Gamma$i"), gen_pick!(random, 1:9))]
    isempty(builder.nodes) || push!(parts, (take(builder.nodes), gen_pick!(random, 1:9)))
    push!(more, GenForm(:tree, "tree$i"; root = "Alpha$i", value = gen_pick!(random, 1:9), parts,
                         doc = "A tree of the nodes of unit $i, and of a node of a unit before it."))
    append!(builder.nodes, [(q(type), p) for type in types])
    # The functions that call functions of the packages below, and of this package.
    callers = [GenForm(:caller_sum, "caller$(i)a"; gap = true, callee = take(builder.functions), second = take(builder.functions),
                       doc = "The sum of two functions that exist before unit $i."),
               GenForm(:caller_chain, "caller$(i)b"; callee = take(builder.functions), second = take(builder.functions),
                       k = gen_pick!(random, 2:9)),
               GenForm(:caller_kw, "caller$(i)c"; callee = take(builder.functions), k = gen_pick!(random, 2:9)),
               GenForm(:hook_method, "hook$i"; callee = take(builder.functions), k = gen_pick!(random, 2:9))]
    append!(more, callers)
    append!(builder.functions, [(q("caller$(i)a"), p), (q("caller$(i)b"), p), (q("caller$(i)c"), p)])
    # The lines of names of the file: the macro and the type of the low package, the
    # wide functions that the file extends, and the names of one package that the
    # callers of the file call.
    if p != "GenLow"
        called = unique(String[form.params[key] for form in [forms; more] for key in (:callee, :second)
                               if haskey(form.params, key) && occursin('.', form.params[key]) && !startswith(form.params[key], p * ".")])
        lines = [GenForm(:using_names, "GenLow"; gap = true, names = ["@node", "Node"]),
                 GenForm(:import_names, "GenLow"; names = ["weight", "render"])]
        if !isempty(called)
            owner = String(first(split(first(called), '.')))
            push!(lines, GenForm(:using_names, owner; names = [String(last(split(name, '.'))) for name in called if startswith(name, owner * ".")]))
        end
        forms = [lines; forms]
    end
    call(name, args...; kwargs...) = gen_call(p, name, args...; kwargs...)
    low(name, args...) = gen_call("GenLow", name, args...)
    added = GenExpr[low("total", call("tree$i")), low("count_nodes", call("tree$i")), low("render", call("Alpha$i", 2)),
                    low("kind", call("Beta$i", 1)), low("weight", call("Gamma$i", 3)),
                    call("caller$(i)a", 3), call("caller$(i)a", 2.0), call("caller$(i)b", 2), call("caller$(i)c", 4),
                    call("caller$(i)c", 1.5; bias = 2), call("hook$i", 2)]
    append!(unit.calls, added)
    append!(unit.checks, added)
    append!(unit.session_calls, GenExpr[call("caller$(i)a", gen_typed(Int32, 3)), call("caller$(i)b", gen_typed(Float32, 0.5))])
    push!(builder.units[p], i)
    return [GenFile("unit$i.jl", forms), GenFile("tree$i.jl", more)], unit
end

# The forms of the application in the file of its module.
function gen_application_forms(painters::Vector{String}, trees::Vector{String})
    fixed(name, text; comment = "") = GenForm(:fixed, name; gap = true, comment, text)
    return [
        fixed("genapp_main", "Base.@ccallable function genapp_main()::Cint\n    return Cint(length(GenApp.report()))\nend";
              comment = "# The C entry of the application."),
        GenForm(:session, "session"; gap = true,
                comment = "# The session of use: the calls of the workload, and calls with\n# argument types that the workload does not use."),
        GenForm(:painters, "PAINTERS"; gap = true, functions = painters,
                comment = "# The painters of a frame: a function of each unit, called with\n# dynamic dispatch, as the parts of a picture are."),
        GenForm(:forest, "forest"; gap = true, trees,
                comment = "# The walk of the application: the weight of one tree of each package."),
        GenForm(:walk, "walk"; forest = "forest"),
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
        GenForm(:run_to, "run_to"; gap = true,
                comment = "# A run of the application with `n` frames, on the stream `io`: a\n" *
                          "# line when it is ready, then the output (checksums only), a stack\n" *
                          "# trace and the measures of the frames."),
        fixed("julia_main", "julia_main()::Cint = run_to(stdout, 60)"; comment = "# The entry of the executable."),
    ]
end

# Set, for each package of the model, the names of other packages that its code
# writes with no package name: each name of a `using` or `import` line, each name
# that a package exports when the package uses the whole of it, and each name that
# a `using` line gives another name.
function gen_refresh!(model::GenModel)
    exported = Dict{String, Set{String}}()
    for package in model.packages, file in package.files, form in file.forms
        form.shape in (:export_names, :loop_exports) || continue
        union!(get!(() -> Set{String}(), exported, package.name), (string(package.name, ".", name) for name in form.params[:names]))
    end
    for package in model.packages
        empty!(package.visible); empty!(package.imported); empty!(package.aliases)
        for file in package.files, form in file.forms
            if form.shape in (:using_names, :import_names)
                names = [string(form.name, ".", name) for name in form.params[:names]]
                union!(package.visible, names)
                form.shape === :import_names && union!(package.imported, names)
            elseif form.shape === :using_module
                union!(package.visible, get(exported, form.name, ()))
            elseif form.shape === :using_alias
                package.aliases[string(form.name, ".", form.params[:name])] = form.params[:alias]
            end
        end
        # The names that a line brings before a form, in the load order of the files:
        # the forms of the file of the module, and at an `include` line the forms of
        # that file.
        used, imported = Set{String}(), Set{String}()
        files = Dict(file.name => file for file in package.files)
        ordered = GenForm[]
        for form in first(package.files).forms
            push!(ordered, form)
            form.shape === :include && haskey(files, form.name) && append!(ordered, files[form.name].forms)
        end
        for form in ordered
            if form.shape in (:using_names, :import_names)
                names = [string(form.name, ".", name) for name in form.params[:names]]
                union!(used, names)
                form.shape === :import_names && union!(imported, names)
            elseif form.shape === :node
                form.params[:early] = "GenLow.@node" in used
            elseif form.shape in (:weight_method, :render_method, :string_method)
                form.params[:early] = string(form.params[:owner], ".", form.name) in imported
            end
        end
    end
    return model
end

# The packages of a size in load order: for each one its name, its role and the
# packages that it depends on directly.
function gen_package_plan(size::Symbol, random::GenRandom)
    spec = getfield(GEN_SIZES, size)
    plan = Tuple{String, Symbol, Vector{String}}[("GenLow", :low, String[])]
    middles = [n == 1 ? "GenMid" : "GenMid$n" for n in 1:spec.middles]
    for (n, name) in enumerate(middles)
        push!(plan, (name, :middle, ["GenLow"; middles[1:n - 1]]))
    end
    parts = ["GenPart$n" for n in 1:spec.parts]
    for (n, name) in enumerate(parts)
        deps = ["GenLow", n == 1 ? last(middles) : gen_pick!(random, middles)]
        n > 2 && gen_pick!(random, 0:1) == 1 && push!(deps, gen_pick!(random, parts[1:n - 2]))
        n > 1 && push!(deps, parts[n - 1])
        push!(plan, (name, :part, [other for (other, _, _) in plan if other in deps]))
    end
    push!(plan, ("GenApp", :application, [name for (name, _, _) in plan]))
    return plan
end

# The core chain of the low package: `GEN_CORE_LENGTH` functions, each of which calls
# the next one, and the share of the choices of a callee that take its top. An edit
# of a function of the chain ends the code of each caller of its top, as an edit of
# the functions of the reactive cell of projectured ends a large part of its code.
const GEN_CORE_LENGTH = 16
const GEN_CORE_SHARE = 2
const GEN_CORE_HUB = "GenLow.core1"

# The forms of the low package that all code uses: the core chain, the wide
# functions, the macro that defines a type with its helper functions, the walk over
# a tree, and the table that each package fills at its load.
function gen_low_forms(random::GenRandom)
    core = [GenForm(:core_step, "core$n"; gap = n == 1, k = gen_pick!(random, 2:9),
                    (n < GEN_CORE_LENGTH ? (callee = "core$(n + 1)",) : ())...,
                    comment = n == 1 ? "# The core chain: almost all code calls its top." : "")
            for n in 1:GEN_CORE_LENGTH]
    return GenForm[core...,
            GenForm(:abstract_node, "Node"; gap = true, doc = "A node of a tree. A type by the macro `@node` is a node."),
            GenForm(:declaration, "kind"; comment = "# The wide functions: each package gives a method for each of its types."),
            GenForm(:declaration, "children"), GenForm(:declaration, "weight"), GenForm(:declaration, "render"),
            GenForm(:node_code, "node_code"; gap = true, k = gen_pick!(random, 2:9),
                    comment = "# The helper functions of the macro: they run when a call of the macro expands."),
            GenForm(:node_definition, "node_definition"),
            GenForm(:node_macro, "node"; doc = "    @node Name code\n\nDefine the node type `Name` with its constructor, its kind and its children,\nand put it into the table `NODES` of the module of the call."),
            GenForm(:total, "total"; gap = true, doc = "The weight of a node and of each node below it."),
            GenForm(:count_nodes, "count_nodes"),
            GenForm(:registry, "REGISTRY"; gap = true, comment = "# The table that each package fills at its load."),
            GenForm(:registered, "registered")]
end

# The function of a unit that the frames of the application call and that the
# precompile workload names, by the role of the package.
gen_warm_name(role::Symbol, i::Int) = string(role === :low ? "leaf" : role === :application ? "deeptop" : "twice", i)

# Make the package `p` with the role `role`, which depends on `deps`, and add it to
# the model. `number` is the number of the package in the names of the functions of
# its loop. `painters` and `trees` get the names that the application needs from the
# package; the application gets its forms from them. `unit_count` is the count of
# its units, which is the count of the size with no argument.
function gen_add_package!(model::GenModel, number::Int, p::String, role::Symbol, deps::Vector{String},
                          painters::Vector{String}, trees::Vector{String};
                          unit_count::Int = getfield(GEN_SIZES, model.size).units)
    builder, random = model.builder, model.builder.random
    builder.units[p] = Int[]
    main = GenForm[GenForm(:import, d; gap = d == first(deps)) for d in deps]
    p == "GenLow" || push!(main, GenForm(:using_module, "GenLow"))
    # The application exports each exported name of the low package and of its
    # first part package again, with three loops of the form of projectured, in
    # its module `Kernel`. The loop of the module `Names` there exports the names
    # of the two packages and of `Kernel`, as the kernel module of projectured
    # exports the names of each module of its package and of the package. The
    # loop of `Kernel` exports the names of `Names`, and the loop of the
    # application exports the names of `Kernel`. So `Names` and `Kernel` show each
    # other the names, and each loop gives the same names when it runs again in
    # the loaded program. An export that comes in one of the two packages, or
    # that leaves it, then changes what the loops do, and their text stays. The
    # low package has loops of its own, and the part package has none.
    # A second loop does the same for the first middle package, and it keeps each
    # name in a list. So an export that comes there makes the loop write the data
    # of a global: no file of changes carries that.
    role === :application &&
        push!(main, GenForm(:loop_names_shared, "Kernel"; modules = vcat("GenLow", filter(startswith("GenPart"), deps)[1:1]), gap = true,
                            comment = "# Code that runs at the load: the loop of the module `Names` exports each\n# exported name of the low package, of the first part package and of the\n# module `Kernel` again, the loop of `Kernel` exports each name of `Names`\n# again, and a loop of this package exports each name of `Kernel` again."),
              GenForm(:loop_names_kept, "KEPT_NAMES"; modules = ["GenMid"], gap = true,
                      comment = "# A loop that exports each exported name of the first middle package again, and\n# that keeps the names in a list."))
    push!(main, GenForm(:nodes_table, "NODES"; gap = true, comment = "# The table of the types by the macro `@node` of this package."))
    # The low package has code that runs at the load: projectured has 11 such loops
    # in 81 packages.
    looped = role === :low ? [("looped$(number)a", gen_pick!(random, 2:9)), ("looped$(number)b", gen_pick!(random, 2:9))] :
             Tuple{String, Int}[]
    if !isempty(looped)
        push!(main, GenForm(:loop_functions, "looped$number"; functions = looped,
                            comment = "# Code that runs at the load: a loop that defines functions, and a loop that\n# exports their names."),
              GenForm(:loop_exports, "exports$number"; names = [name for (name, _) in looped]))
        append!(builder.functions, [(string(p, ".", name), p) for (name, _) in looped])
    end
    files, units = GenFile[], GenUnit[]
    if p == "GenLow"
        push!(files, GenFile("nodes.jl", gen_low_forms(random)))
    end
    for _ in 1:unit_count
        made, unit = gen_unit!(builder, p, deps)
        append!(files, made)
        push!(units, unit)
    end
    # The reports of the units are a file of their own, so that a new call of a unit
    # changes that file and not the file of the module.
    reports = GenForm[]
    for unit in units
        first_unit = unit === first(units)
        push!(reports, GenForm(:report, "report$(unit.number)"; unit = unit.number, gap = first_unit,
                               comment = first_unit ? "# The checksum of the calls of the workload of each unit, and of all units." : ""))
    end
    push!(reports, GenForm(:reports, "REPORTS"), GenForm(:report_all, "report"))
    push!(files, GenFile("reports.jl", reports))
    append!(main, [GenForm(:include, file.name; gap = file === first(files)) for file in files])
    push!(main, GenForm(:node_count, "node_count"; gap = true),
          GenForm(:init, "__init__"; count = length(units), comment = "# The entry of this package in the table of the low package."))
    append!(painters, [string(p, ".", gen_warm_name(role, unit.number)) for unit in units])
    push!(trees, string(p, ".tree", first(units).number))
    role === :application && append!(main, gen_application_forms(painters, trees))
    push!(main, GenForm(:precompile_workload, "workload"; gap = true, application = role === :application,
                        functions = [gen_warm_name(role, unit.number) for unit in units],
                        comment = "# The precompile workload: the writer of the package file compiles what it calls.\n" *
                                  "# `GEN_WORKLOAD=no` skips it, for a measure of the source alone."))
    # The calls of the package as a whole go to its first unit.
    whole = GenExpr[gen_call(p, "node_count"), gen_call("GenLow", "registered", Symbol(p))]
    isempty(looped) || append!(whole, [gen_call(p, first(looped)[1], 3), gen_call(p, last(looped)[1], 1.5)])
    role === :application && push!(whole, gen_call(p, "walk"))
    role === :low && append!(whole, [gen_call(p, "core1", 3), gen_call(p, "core1", 2.5)])
    append!(first(units).calls, whole)
    append!(first(units).checks, whole)
    package = GenPackage(p, role, deps, [GenFile("$p.jl", main); files], units, Set{String}(), Set{String}(), Dict{String, String}())
    push!(model.packages, package)
    return package
end

# The model of the project of a seed and a size.
function gen_model(; seed::Integer = 1, size::Symbol = :small)
    random = GenRandom(UInt64(seed))
    builder = GenBuilder(random, 1, 1, Tuple{String, String}[], Tuple{String, String}[], Dict{String, Vector{Int}}(), String[])
    model = GenModel(seed, size, GenPackage[], builder, 0, String[])
    painters, trees = String[], String[]
    for (number, (p, role, deps)) in enumerate(gen_package_plan(size, random))
        gen_add_package!(model, number, p, role, deps, painters, trees)
    end
    gen_refresh!(model)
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
        println(io, "# Generated: package $(package.name), file $(file.name), seed $(model.seed), size $(model.size).")
        foreach(form -> gen_write_form(io, model, package, form), file.forms)
    end
    return String(take!(io))
end

# The packages that `package` depends on, directly or through another package, in
# load order.
function gen_closure(model::GenModel, package::GenPackage)
    found = Set{String}()
    visit(name) = name in found || (push!(found, name); foreach(visit, only(other for other in model.packages if other.name == name).deps))
    foreach(visit, package.deps)
    return [other for other in model.packages if other.name in found]
end

# The manifest of a package of the project: each package below it by its path.
function gen_manifest(model::GenModel, package::GenPackage, uuids)
    text = "# Generated: the dependencies of the package by their paths.\n\nmanifest_format = \"2.0\"\n"
    for other in gen_closure(model, package)
        text *= "\n[[deps.$(other.name)]]\npath = \"../$(other.name)\"\nuuid = \"$(uuids[other.name])\"\nversion = \"0.1.0\"\n"
        isempty(other.deps) || (text *= "deps = [$(join(("\"$name\"" for name in other.deps), ", "))]\n")
    end
    return text
end

# Each package that the text of a call names.
gen_owners!(found::Set{String}, expr::GenLiteral) = found
gen_owners!(found::Set{String}, expr::GenReference) = push!(found, expr.owner)
gen_owners!(found::Set{String}, expr::GenField) = gen_owners!(found, expr.object)
gen_owners!(found::Set{String}, expr::GenApply) = (gen_owners!(found, expr.callee); foreach(arg -> gen_owners!(found, arg), expr.args); found)
function gen_owners!(found::Set{String}, expr::GenCall)
    push!(found, expr.owner)
    foreach(arg -> gen_owners!(found, arg), expr.args)
    foreach(pair -> gen_owners!(found, pair.second), expr.kwargs)
    return found
end

# The identifier of the `Test` library of Julia.
const GEN_TEST_UUID = "8dfed614-e22c-5e08-85e1-65c5234f0b40"

gen_test_name(package::GenPackage) = string(package.name, "Test")
gen_part_name(unit::GenUnit) = string("unit", unit.number)

# The packages that the checks of the units of `package` name, with the package
# itself first.
function gen_test_deps(model::GenModel, package::GenPackage)
    owners = Set{String}()
    foreach(check -> gen_owners!(owners, check), (check for unit in package.units for check in unit.checks))
    return [package.name; [other.name for other in model.packages if other.name in owners && other.name != package.name]]
end

# A part of the test package of a package: a function that tests one unit, with
# the value that the model gives for each check.
function gen_part_text(index::GenIndex, package::GenPackage, unit::GenUnit)
    checks = [string(gen_text(check), " == ", gen_show(gen_value(index, check))) for check in unit.checks]
    return string("# Generated: the tests of unit $(unit.number) of $(package.name).\n",
                  "function test_$(gen_part_name(unit))()\n",
                  "    @testset \"$(package.name) unit $(unit.number)\" begin\n",
                  join(("        @test " * check for check in checks), "\n"), "\n    end\nend\n")
end

# The module of the test package of a package: its parts by their names.
function gen_test_module_text(model::GenModel, package::GenPackage)
    parts = [gen_part_name(unit) for unit in package.units]
    return string(
        "# Generated: the tests of $(package.name). Each part tests one unit of the package.\n",
        "module $(gen_test_name(package))\n\n",
        "using Test\n", join(("import $name\n" for name in gen_test_deps(model, package))), "\n",
        join(("include(\"$part.jl\")\n" for part in parts)), "\n",
        "# The parts of the package: the name of a part and its function. The table holds\n",
        "# each function as a `Function`, so that a run of one part compiles only that part.\n",
        "const PARTS = Pair{Symbol, Function}[", join((":$part => test_$part" for part in parts), ", "), "]\n\n",
        "run_part(name::Symbol) = last(PARTS[findfirst(part -> first(part) === name, PARTS)])()\n",
        "run_all() = foreach(part -> last(part)(), PARTS)\n\n",
        "end\n")
end

# The description of the project, which each tool reads: the packages in load
# order with their roles, files, units and test parts, the application and its
# entries, the workload, and the definitions of the first unit of each package
# that a tool can edit.
function gen_description(model::GenModel)
    list(items) = string("[", join(("\"$item\"" for item in items), ", "), "]")
    io = IOBuffer()
    println(io, "# Generated: the description of the project. A tool reads the project from this file.")
    println(io, "seed = $(model.seed)\nsize = \"$(model.size)\"\nworkload = \"workload.jl\"\nstatements = \"statements.jl\"")
    println(io, "# The commits of the history and the edits on top of them that the files hold.")
    println(io, "history = $(model.history)\nedits = $(list(model.edits))")
    application = only(package for package in model.packages if package.role === :application)
    println(io, "\n[application]\npackage = \"$(application.name)\"\nentry = \"julia_main\"\nc_entry = \"genapp_main\"\nrun = \"run_to\"")
    for package in model.packages
        println(io, "\n[[packages]]\nname = \"$(package.name)\"\nrole = \"$(package.role)\"\ndeps = $(list(package.deps))")
        println(io, "files = $(list(file.name for file in package.files))")
        println(io, "units = [$(join((unit.number for unit in package.units), ", "))]")
        println(io, "test = \"$(gen_test_name(package))\"\nparts = $(list(gen_part_name(unit) for unit in package.units))")
    end
    for package in model.packages, file in package.files[2:end], form in file.forms
        number = first(package.units).number
        file.name in ("nodes.jl", "unit$number.jl", "tree$number.jl") && form.shape in GEN_TARGET_SHAPES || continue
        println(io, "\n[[targets]]\nshape = \"$(form.shape)\"\npackage = \"$(package.name)\"\nfile = \"$(package.name)/src/$(file.name)\"\nname = \"$(form.name)\"")
    end
    return String(take!(io))
end

# The description of the project of a seed and a size, as `description.toml` of its
# folder holds it, with no folder.
gen_model_description(; seed::Integer = 1, size::Symbol = :small) = TOML.parse(gen_description(gen_model(; seed, size)))

# The shapes of the definitions that the description lists as targets of an edit.
const GEN_TARGET_SHAPES = (:leaf, :inl, :deep_bottom, :deep_top, :kw, :times_macro, :table, :counter_struct, :box_struct, :usebelow,
                           :node_code, :node, :weight_method, :caller_sum, :caller_kw)

# The files of the model: the path of each file in the folder of the project, and
# its text.
function gen_files(model::GenModel)
    gen_refresh!(model)
    files = Pair{String, String}[]
    uuids = Dict(package.name => gen_uuid(model.seed, package.name) for package in model.packages)
    index = gen_index(model)
    for package in model.packages
        p, deps = package.name, package.deps
        push!(files, joinpath(p, "Project.toml") =>
              "name = \"$p\"\nuuid = \"$(uuids[p])\"\nversion = \"0.1.0\"\n" *
              (isempty(deps) ? "" : "\n[deps]\n" * join(("$d = \"$(uuids[d])\"" for d in deps), "\n") * "\n"))
        isempty(deps) || push!(files, joinpath(p, "Manifest.toml") => gen_manifest(model, package, uuids))
        for file in package.files
            push!(files, joinpath(p, "src", file.name) => gen_file_text(model, package, file))
        end
        test = gen_test_name(package)
        uuids[test] = gen_uuid(model.seed, test)
        push!(files, joinpath(test, "Project.toml") =>
              "name = \"$test\"\nuuid = \"$(uuids[test])\"\nversion = \"0.1.0\"\n\n[deps]\n" *
              join(("$d = \"$(uuids[d])\"\n" for d in gen_test_deps(model, package))) * "Test = \"$GEN_TEST_UUID\"\n")
        push!(files, joinpath(test, "src", "$test.jl") => gen_test_module_text(model, package))
        for unit in package.units
            push!(files, joinpath(test, "src", "$(gen_part_name(unit)).jl") => gen_part_text(index, package, unit))
        end
    end
    push!(files, "description.toml" => gen_description(model))
    push!(files, "workload.jl" => """
        # The workload of the generated project: one line of checksums, and a run of
        # the application on a file, for the recording of the executable.
        using $(join((package.name for package in model.packages), ", "))
        println($(join(("$(package.name).report()" for package in model.packages), ", \" \", ")))
        mktemp() do path, io
            GenApp.run_to(io, 2)
        end
        """)
    # The recorded list of the executable: the calls of a recording of the session
    # that no run of the workload compiles. The standard output of a process is a
    # terminal, a pipe or a file, and the output of a number is a dynamic call for
    # each of them; the start code of the executable sets a global of a module.
    push!(files, "statements.jl" => join(vcat(
        ["precompile(Tuple{typeof(Base.setproperty!), Module, Symbol, String})"],
        [string("precompile(Tuple{typeof(Base.print), ", T, ", ", X, "})") for T in ("Base.TTY", "Base.PipeEndpoint", "Base.IOStream")
                                                         for X in ("UInt64", "Float64", "Int64")]), "\n") * "\n")
    return files
end

# Write the files of the model into `folder` (which must not exist), and answer the
# path of the workload.
function gen_write(folder::String, model::GenModel)
    ispath(folder) && error("$folder exists")
    for (path, text) in gen_files(model)
        mkpath(dirname(joinpath(folder, path)))
        write(joinpath(folder, path), text)
    end
    return joinpath(folder, "workload.jl")
end

# The generated files that `folder` holds now, by their paths in the folder: each
# file of a folder with a `Project.toml`, and the files of the project beside them.
function gen_read_files(folder::String)
    found = Dict{String, String}()
    for name in readdir(folder)
        path = joinpath(folder, name)
        if isdir(path) && isfile(joinpath(path, "Project.toml"))
            for (root, _, files) in walkdir(path), file in files
                found[relpath(joinpath(root, file), folder)] = read(joinpath(root, file), String)
            end
        elseif name in ("description.toml", "workload.jl", "statements.jl")
            found[name] = read(path, String)
        end
    end
    return found
end

# Make the files of `folder` the files of the model: write each file with another
# text, and remove each generated file that the model does not have. Answer what
# the changed files held before, with `nothing` for a file that did not exist.
function gen_sync!(folder::String, model::GenModel)
    before = Dict{String, Union{Nothing, String}}()
    old = gen_read_files(folder)
    new = Dict(gen_files(model))
    for (path, text) in new
        get(old, path, nothing) == text && continue
        before[path] = get(old, path, nothing)
        mkpath(dirname(joinpath(folder, path)))
        write(joinpath(folder, path), text)
    end
    for (path, text) in old
        haskey(new, path) && continue
        before[path] = text
        rm(joinpath(folder, path))
    end
    return before
end

# Give the files of `folder` the texts of `before`, which `gen_sync!` answered.
function gen_restore!(folder::String, before::Dict{String, Union{Nothing, String}})
    for (path, text) in before
        if text === nothing
            rm(joinpath(folder, path); force = true)
        else
            mkpath(dirname(joinpath(folder, path)))
            write(joinpath(folder, path), text)
        end
    end
    return nothing
end

# Write the project into `folder` (which must not exist), and answer the names of
# the packages and the path of the workload.
function generate(folder::String; seed::Integer = 1, size::Symbol = :small)
    model = gen_model(; seed, size)
    workload = gen_write(folder, model)
    return (packages = Tuple(package.name for package in model.packages), workload = workload, units = getfield(GEN_SIZES, size).units)
end

if abspath(PROGRAM_FILE) == @__FILE__
    folder = ARGS[1]
    seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 1
    size = length(ARGS) >= 3 ? Symbol(ARGS[3]) : :small
    r = generate(folder; seed, size)
    println("generated ", join(r.packages, ", "), " with ", r.units, " units in each file group, in ", folder)
end
