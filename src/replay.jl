# The replay of an apply: the items whose text an edit leaves as it is, and
# whose evaluation gives another result after the edit.
#
# An evaluation has a result when Julia runs code for it: the expansion of a
# macro call, the value of an initializer, the body that a generator answers,
# and the methods and the names of an `eval` statement. The ledger compares the text of
# an item, so it does not see an item whose text stays and whose result
# changes, because a function that the macro, the initializer, the generator
# or the statement runs has other code.
#
# The replay does such an evaluation again and compares the two results:
#   - a *candidate* is an item with a result that tracked code can change
#     (`rc_candidates`);
#   - the *print* of a result is a number that two results of the same
#     structure share (`rc_print`); it reads the fields of a value and calls
#     no method of the program;
#   - the *trial* takes the print of each candidate, applies the changes of
#     the edit, and takes the print of each candidate again at its place in
#     the load order (`rc_trial!`). A candidate whose print differs is
#     evaluated at once, as a change, so the candidates after it see its new
#     result. A whole build gives an item the code that it loads before the
#     item, and the trial gives it the same.
# The trial runs in a copy of the process (`rc_in_copy`). It writes the items
# that differ, and the process applies the edit with those items among its
# changes (`rc_replay!`). Nothing that the trial evaluates stays in the
# process: no second effect of an initializer, no type of a closure, no
# compiled code. The copy runs code that has no machine code in the
# interpreter: it evaluates only to compare, and each evaluation of a top-level
# expression makes new closure types, whose compile would be most of its time.
#
# A generated method has a pass of its own at the end of the trial, in the
# program of after the changes: its generator runs at a call and not at the
# evaluation of its definition, so it sees the whole program. The pass runs the
# generator in the world of now for each specialization that the method has,
# and compares the body with the one of before the changes
# (`rc_staged_print`). A method whose body differs is a change: its evaluation
# gives a new method, and the code of the old body leaves the program.
#
# An item that the edit moves has one more result that its text does not show:
# a macro can put the place of its call into its expansion, as a log macro does
# with the line. The trial compares the expansion of each moved item that holds
# a macro call at its place of before and at its place of now
# (`rc_moved_difference`), and an item that differs is a change of the edit.
#
# The replay runs in a world that holds the whole program, and a whole build
# evaluates an item in a world that holds the items before it. Both prints of
# a candidate see the same world, so the difference shows only when an edit
# changes a method that is more specific than the one that the item called
# when it was loaded.
#
# The apply has the same limit: it evaluates an item again in a process that
# holds the whole program, and a live process can not give the item the state
# of its place in the load order. So the items that the apply evaluates again
# with the text of before have a check (`rc_again_check!`): each one is
# evaluated in a second copy, in the state of before the changes, and the
# methods that it defines there must be the methods that the program holds for
# it. An item that fails reads something that the apply can not give it again:
# a definition that comes after it, a counter, the time. The apply refuses,
# and a whole build evaluates the item at its place.
#
# An item whose text the edit changes has no result of before for its text of
# now. Its text of before has one, so the check takes that text too: when the
# text of before does not define again what the program holds for it, the item
# reads what the apply can not give it, and its edit is refused.
#
# The text of now of such an item, and the text of a new item, have a check of
# their own at the end of the trial (`rc_order_check!`). The copy takes the
# result of the item in the whole program, then takes out of the program each
# method that an item after it in the load order defined, and each name that a
# later `const`, `global` or type gives its module, and takes the result again.
# A whole build gives the item the second program, so an item whose two
# results differ is a refusal. The check takes no value out that a later
# statement wrote: a read of such a value is not found.

# ── the print of a result ───────────────────────────────────────────────────

# The number of each object that a print names by its identity: a type name, a
# module, a method. Two types of the same name are two objects after a
# redefinition, and their names have the same hash, so the number comes from
# this table and not from `objectid`.
#
# An object of the system image has its place in the image as its number (an
# odd number): each process from one image gives it the same number, so a
# print of one process compares with a print of another (the results of the
# image, `rc_results!`). An object that the process made has a number of the
# process (an even number), and so does an object of a package image, except in
# a tree (`RC_IN_TREE`).
const RC_IDENTITIES = IdDict{Any, Int}()
const RC_MADE = Ref(0)

function rc_identity(@nospecialize(x))
    number = get(RC_IDENTITIES, x, 0)::Int
    number == 0 || return number
    number = rc_image_place(x)
    number == 0 && (number = (RC_MADE[] += 1) << 1)
    RC_IDENTITIES[x] = number
    return number
end

# Whether this process is one of a tree of holders (`holder.jl`). Each process of a
# tree is a fork of one root, so each image has the same address in all of them.
# The heap of a holder is frozen, so a collection in a fork reads only what the
# fork made.
const RC_IN_TREE = Ref(false)

# The place of the object in the system image, as an odd number: its distance
# from the module `Core`, which each system image holds. 0 for an object that
# the system image does not hold. In a tree (`RC_IN_TREE`), an object of a
# package image has a place too.
function rc_image_place(@nospecialize(x))
    ccall(:jl_object_in_image, UInt8, (Any,), x) != 0 || return 0
    ccall(:jl_object_in_image, UInt8, (Any,), Core) != 0 || return 0
    RC_IN_TREE[] ||
        ccall(:jl_external_blob_index, Csize_t, (Any,), x) == ccall(:jl_external_blob_index, Csize_t, (Any,), Core) || return 0
    distance = Int(UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), x))) - Int(UInt(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), Core)))
    return (distance << 1) | 1
end

# The print of each type that has no free variable and that no evaluation of
# the replay made, and the print of each name.
const RC_TYPE_PRINTS = IdDict{Any, UInt}()
const RC_NAME_PRINTS = Dict{Symbol, UInt}()

const RC_SEED_NAME = 0x6e616d65 % UInt
const RC_SEED_STRING = 0x73747269 % UInt
const RC_SEED_LINE = 0x6c696e65 % UInt
const RC_SEED_REFERENCE = 0x72656665 % UInt
const RC_SEED_IDENTITY = 0x6964656e % UInt
const RC_SEED_SEEN = 0x7365656e % UInt
const RC_SEED_UNDEFINED = 0x756e6465 % UInt
const RC_SEED_TYPE = 0x74797065 % UInt
const RC_SEED_DEFINED = 0x64656669 % UInt
const RC_SEED_UNION = 0x756e696f % UInt
const RC_SEED_BOTTOM = 0x626f7474 % UInt
const RC_SEED_ERROR = 0x6572726f % UInt
const RC_SEED_LIMIT = 0x6c696d69 % UInt
const RC_SEED_GENERATED = 0x67656e65 % UInt
const RC_SEED_CODE = 0x636f6465 % UInt
const RC_SEED_QUOTE = 0x71756f74 % UInt

# The most objects that one print reads. A larger result has the print of the
# limit, so it compares equal, and the trial names it in its report.
const RC_PRINT_LIMIT = 4_000_000

struct RcPrintLimit <: Exception end

# One walk of a result.
#   seen       - the mutable objects of the walk, numbered in the order of the
#                first visit: a cycle ends, and a shared part prints as shared
#   defined    - the methods that the evaluation of the result defined, by the
#                name of the type that they belong to
#   variables  - the type variables of the `where` clauses that the walk is
#                inside, the innermost last
#   count      - the objects that the walk read
mutable struct RcPrinter
    seen::IdDict{Any, Int}
    defined::IdDict{Any, Vector{Method}}
    variables::Vector{TypeVar}
    count::Int
end
RcPrinter() = RcPrinter(IdDict{Any, Int}(), IdDict{Any, Vector{Method}}(), TypeVar[], 0)

# A printer for a result whose evaluation defined `methods`: the functions of
# a top-level `->`, of a `do` block and of a comprehension.
function RcPrinter(methods::Vector{Method})
    printer = RcPrinter()
    for method in methods
        self = Base.unwrap_unionall(Base.unwrap_unionall(method.sig).parameters[1])
        self isa DataType && push!(get!(printer.defined, self.name, Method[]), method)
    end
    return printer
end

# The print of a name. A name that Julia generates holds a counter, which
# differs between two evaluations: `##x#281`, `#12#x`, `#5#6`. Its print leaves
# the digits out.
function rc_name_print(name::Symbol)
    return get!(RC_NAME_PRINTS, name) do
        text = String(name)
        hash('#' in text ? filter(!isdigit, text) : text, RC_SEED_NAME)
    end
end

const RcPlainNumber = Union{Bool, Int8, Int16, Int32, Int64, Int128, UInt8, UInt16, UInt32, UInt64, UInt128,
                            Float16, Float32, Float64, Char}

function rc_plain_print(values::Union{Array{T}, Memory{T}}, print::UInt) where {T}
    for index in eachindex(values)
        print = hash(@inbounds(values[index]), print)
    end
    return print
end

# The print of `x`: equal for two values of the same structure. The walk reads
# fields, elements and the pairs of a `Dict`, and calls no method of the
# program, so it runs in any world. What counts as the same:
#   - a type, a module and a method are the same object; a type that the
#     evaluation itself made counts by the code of its methods;
#   - a line number is no difference, because the lines of an item move with
#     an edit above it;
#   - a pointer, a task, a weak reference, a file stream and a lock count by
#     their type only: a lock of Base has a field that it never sets.
function rc_print(printer::RcPrinter, @nospecialize(x))::UInt
    (printer.count += 1) > RC_PRINT_LIMIT && throw(RcPrintLimit())
    x isa Symbol && return rc_name_print(x)
    x isa String && return hash(x, RC_SEED_STRING)
    x isa LineNumberNode && return RC_SEED_LINE
    x isa Type && return rc_type_print(printer, x)
    if x isa TypeVar
        # A variable of a `where` clause around it counts by the depth of the
        # clause, so two types that differ in the names of their variables
        # only have one print.
        index = findlast(variable -> variable === x, printer.variables)
        index === nothing || return hash(length(printer.variables) - index, RC_SEED_SEEN)
        return hash(rc_print(printer, x.ub), hash(rc_print(printer, x.lb), rc_name_print(x.name)))
    end
    x isa GlobalRef && return hash(rc_name_print(x.name), hash(rc_identity(x.mod), RC_SEED_REFERENCE))
    if x isa Module || x isa Method || x isa Core.MethodInstance || x isa Core.CodeInstance ||
       x isa Core.TypeName || x isa Core.Binding
        return hash(rc_identity(x), RC_SEED_IDENTITY)
    end
    type_print = rc_type_print(printer, typeof(x))
    (x isa BigInt || x isa BigFloat) && return hash(x, type_print)
    (x isa Ptr || x isa Task || x isa WeakRef || x isa IOStream || x isa Base.AbstractLock) && return type_print
    if ismutable(x)
        number = get(printer.seen, x, 0)
        number > 0 && return hash(number, RC_SEED_SEEN)
        printer.seen[x] = length(printer.seen) + 1
    end
    if x isa Dict || x isa IdDict
        # The order of the pairs follows the hash of the keys, which can be
        # an address: the sum does not depend on the order.
        sum = UInt(0)
        for (key, value) in x
            sum += hash(rc_print(printer, value), rc_print(printer, key))
        end
        return hash(sum, hash(length(x), type_print))
    elseif x isa Array || x isa Memory
        print = hash(size(x), type_print)
        if x isa Array{<:RcPlainNumber} || x isa Memory{<:RcPlainNumber}
            printer.count += length(x)
            return rc_plain_print(x, print)
        end
        for index in eachindex(x)
            print = hash(isassigned(x, index) ? rc_print(printer, x[index]) : RC_SEED_UNDEFINED, print)
        end
        return print
    elseif x isa Core.SimpleVector
        print = hash(length(x), type_print)
        for index in 1:length(x)
            print = hash(isassigned(x, index) ? rc_print(printer, x[index]) : RC_SEED_UNDEFINED, print)
        end
        return print
    end
    count = nfields(x)
    # A value with no field is a number of a primitive type, or the one value
    # of its type, whose `objectid` is the hash of the name of the type.
    count == 0 && return isbits(x) && sizeof(x) > 0 ? hash(objectid(x), type_print) : type_print
    type = typeof(x)
    print = type_print
    for index in 1:count
        if !isdefined(x, index)
            print = hash(RC_SEED_UNDEFINED, print)
        elseif Base.isfieldatomic(type, index)
            print = hash(rc_print(printer, getfield(x, index, :sequentially_consistent)), print)
        else
            print = hash(rc_print(printer, getfield(x, index)), print)
        end
    end
    return print
end

# The print of the code that an expansion gives: its expressions, names and
# quoted values by their structure, and each other value by `rc_print`. An
# expansion is a tree of some thousand nodes, and the walk of `rc_print` numbers
# each mutable object that it reads and prints the type of each one; here an
# expression costs one hash. A part that the tree holds two times prints two
# times: code has no identity.
function rc_code_print(printer::RcPrinter, @nospecialize(x))::UInt
    if x isa Expr
        (printer.count += 1) > RC_PRINT_LIMIT && throw(RcPrintLimit())
        print = hash(rc_name_print(x.head), RC_SEED_CODE)
        for argument in x.args
            print = hash(rc_code_print(printer, argument), print)
        end
        return hash(length(x.args), print)
    end
    x isa Symbol && return rc_name_print(x)
    x isa LineNumberNode && return RC_SEED_LINE
    x isa QuoteNode && return hash(rc_code_print(printer, x.value), RC_SEED_QUOTE)
    return rc_print(printer, x)
end

# The print of a type: the identity of its name and the prints of its
# parameters. The table `RC_TYPE_PRINTS` keeps the print of a type with no free
# variable, for a walk whose evaluation defined no method: the print of such a
# type depends on nothing else.
function rc_type_print(printer::RcPrinter, @nospecialize(type))::UInt
    if type isa DataType
        cache = isempty(printer.defined)
        if cache
            cached = get(RC_TYPE_PRINTS, type, nothing)
            cached === nothing || return cached::UInt
        end
        methods = get(printer.defined, type.name, nothing)
        print = methods === nothing ? hash(rc_identity(type.name), RC_SEED_TYPE) :
                rc_defined_print(printer, type.name, methods)
        for parameter in type.parameters
            print = hash(rc_print(printer, parameter), print)
        end
        cache && !Base.has_free_typevars(type) && (RC_TYPE_PRINTS[type] = print)
        return print
    elseif type isa UnionAll
        variable = type.var
        bounds = hash(rc_print(printer, variable.ub), rc_print(printer, variable.lb))
        push!(printer.variables, variable)
        body = rc_print(printer, type.body)
        pop!(printer.variables)
        return hash(body, bounds)
    elseif type isa Union
        sum = UInt(0)
        for part in Base.uniontypes(type)
            sum += rc_print(printer, part)
        end
        return hash(sum, RC_SEED_UNION)
    end
    return RC_SEED_BOTTOM
end

# The lowered code of a method, as objects that no other read of it shares. A
# method keeps its code packed, and each read unpacks a new copy; a method that
# a process defined while it ran new code in the interpreter keeps the code
# itself, and each read answers that one object. A walk that reads the code of
# a method two times must print it the same way in both cases, and it prints a
# mutable object that it saw before as seen.
function rc_method_code(method::Method)
    source = Base.uncompressed_ir(method)
    return (method.source isa Core.CodeInfo ? copy(source) : source).code
end

# The print of a type on which the evaluation of the result defined methods:
# its name, and the signature and the code of each of those methods. Each
# evaluation of a top-level `->` makes a new type, and two such types of the
# same code are the same result.
function rc_defined_print(printer::RcPrinter, name::Core.TypeName, methods::Vector{Method})
    number = get(printer.seen, name, 0)
    number > 0 && return hash(number, RC_SEED_SEEN)
    printer.seen[name] = length(printer.seen) + 1
    print = hash(rc_name_print(name.name), RC_SEED_DEFINED)
    for method in methods
        code = rc_method_code(method)
        print = hash(rc_print(printer, code), hash(rc_print(printer, method.sig), print))
    end
    return print
end

# ── the candidates ──────────────────────────────────────────────────────────

# One item with a result that the replay compares.
#   index        - of the item in the ledger
#   expands      - the item calls a tracked macro
#   initializer  - the expression that gives the binding of the item its
#                  value, when it runs code and names a tracked name; else
#                  `nothing`
#   generated    - the item defines a generated method: its text is a
#                  `@generated` method, or a method that the program holds
#                  for it has a generator, as one that a statement or the
#                  expansion of a macro defines
#   statement    - the item is a statement that defines through `eval`
struct RcCandidate
    index::Int
    item::RcItem
    expands::Bool
    initializer::Any
    generated::Bool
    statement::Bool
end

const RC_NAMED_KINDS = (:method, :other, :type, :const, :global, :module)
const RC_CANDIDATE_KINDS = (:method, :macro, :other, :type, :const, :global)

# The candidates of the ledger `items`, in the load order. The macros and the
# names are tracked by their name alone, with no module: a candidate with no
# need costs its print, and never a wrong result.
function rc_candidates(items::Vector{RcItem}, order::RcLoadOrder)
    macros = Set{Symbol}()
    names = Set{Symbol}()
    for item in items
        item.name === nothing && continue
        if item.kind === :macro
            push!(macros, item.name)
        elseif item.kind in RC_NAMED_KINDS
            push!(names, item.name)
        end
    end
    candidates = RcCandidate[]
    for (index, item) in enumerate(items)
        item.kind in RC_CANDIDATE_KINDS || continue
        e = item.entry.expr
        heads = SourceDiff.macro_heads(e)
        expands = !isdisjoint(heads, macros)
        initializer = item.kind in RC_BINDING_KINDS ? SourceDiff.initializer(e) : nothing
        if initializer !== nothing
            SourceDiff.runs_code(initializer) &&
                !isdisjoint(SourceDiff.all_names(initializer), names) || (initializer = nothing)
        end
        generated = item.kind === :method && Symbol("@generated") in heads ||
                    any(method -> isdefined(method, :generator), item.methods)
        statement = item.kind === :other && (Symbol("@eval") in heads || :eval in SourceDiff.all_names(e))
        expands || initializer !== nothing || generated || statement || continue
        push!(candidates, RcCandidate(index, item, expands, initializer, generated, statement))
    end
    sort!(candidates; by = candidate -> rc_order(order, candidate.item))
    return candidates
end

# The expression with each line counted from `start`, the first line of its
# item. A macro can put the line of its call into its expansion, and the line
# of an item moves with an edit above it.
rc_relative_lines(@nospecialize(x), start::Int) = x
rc_relative_lines(node::LineNumberNode, start::Int) = LineNumberNode(node.line - start + 1, node.file)
function rc_relative_lines(e::Expr, start::Int)
    relative = Expr(e.head)
    for argument in e.args
        push!(relative.args, rc_relative_lines(argument, start))
    end
    return relative
end

# ── the results of the image ────────────────────────────────────────────────

# The results of the candidates in the program of the image, by the key of
# each form (`rc_form_keys`), or `nothing`: the file of the results of the
# base folder, which a process from the image wrote one time (`rc_results!`).
# The trial of an edit takes a result from here in place of an evaluation of
# the form in the program of before the edit. With `RC_STORED_CHECK`, the trial
# computes each such result too, and it reports each one that differs.
const RC_STORED = Ref{Union{Nothing, Dict{UInt, Tuple{UInt, UInt}}}}(nothing)
const RC_STORED_CHECK = Ref(false)

# The results of the image that the last trial of this process ended: the keys of
# the forms whose record the edit touched, or `nothing` for each form. A
# process that applies a later edit on top of this one must not take them
# (`rc_forget_results!`).
const RC_ENDED_RESULTS = Ref{Union{Nothing, Set{UInt}}}(nothing)

const RC_SEED_FORM = 0x666f726d % UInt

# The print of a parsed expression with its lines: each process gives the same
# number for the same text at the same lines of the same file.
function rc_form_print(@nospecialize(x), print::UInt)::UInt
    if x isa Expr
        print = hash(String(x.head), hash(length(x.args), print))
        for argument in x.args
            print = rc_form_print(argument, print)
        end
        return print
    end
    x isa Symbol && return hash(String(x), hash(0x01, print))
    x isa LineNumberNode && return hash(x.line, hash(string(x.file), hash(0x02, print)))
    x isa QuoteNode && return rc_form_print(x.value, hash(0x03, print))
    x isa String && return hash(x, hash(0x04, print))
    x isa GlobalRef && return hash(String(x.name), hash(join(fullname(x.mod), '.'), hash(0x05, print)))
    return hash(repr(x), hash(string(typeof(x)), hash(0x06, print)))
end

# The key of the result of each candidate, by the index of its item: the file
# of the form, its module, its expression with the lines counted from its
# first line, and what the trial compares of it. A result depends on nothing
# else of the sources of the form. Two candidates of one key have no key: the
# place in the load order tells them apart, and a key does not hold it.
function rc_form_keys(candidates::Vector{RcCandidate}, roots::Vector{Vector{Symbol}})
    form_keys = Dict{Int, UInt}()
    counts = Dict{UInt, Int}()
    for candidate in candidates
        item = candidate.item
        key = hash(item.path, RC_SEED_FORM)
        for name in rc_module_path(roots, item)
            key = hash(String(name), key)
        end
        key = hash((candidate.expands, candidate.initializer !== nothing, candidate.statement), key)
        key = rc_form_print(rc_relative_lines(item.entry.expr, item.entry.lines.start), key)
        form_keys[candidate.index] = key
        counts[key] = get(counts, key, 0) + 1
    end
    filter!(pair -> counts[pair.second] == 1, form_keys)
    return form_keys
end

# The methods that an evaluation of the trial defined: the filter of
# `jl_method_def` records each one.
const RC_DEFINED = Method[]
rc_record_method(method::Method, ::UInt) = (push!(RC_DEFINED, method); false)

# The filter of an `eval` statement of the trial: each method is recorded, and
# a method of the same code is kept, as in the apply, so a statement that
# defines what the table holds changes nothing.
rc_record_and_keep_method(method::Method, world::UInt) = (push!(RC_DEFINED, method); rc_method_filter(method, world))

# Print the result of `evaluate`, a function of a printer. An evaluation that
# throws has the print of the type of its exception: an item that threw before
# the edit and throws after it has the same result. `problems` gets a line for
# a result that passes the limit of a print.
function rc_guarded_print(evaluate, printer::RcPrinter, problems::Vector{String}, what::String)
    try
        return evaluate(printer)::UInt
    catch e
        e isa RcPrintLimit || return hash(rc_identity(typeof(e)), RC_SEED_ERROR)
        push!(problems, string(what, " is too large to compare"))
        return RC_SEED_LIMIT
    end
end

# The specializations of the generated methods among `methods`: a generator
# gave a body for each of them, and code can hold that body.
function rc_staged_instances(methods::Vector{Method})
    instances = Core.MethodInstance[]
    for method in methods
        isdefined(method, :generator) || continue
        for mi in Base.specializations(method)
            push!(instances, mi)
        end
    end
    return instances
end

# The print of the bodies that the generators give now for the specializations
# `instances`: the expression that each generator answers for the types of a
# specialization, before it is lowered, so it holds no line, no world and no
# type of a closure. Julia runs the generator of a method in the world in which
# the method was defined, so the method itself always gives its body of then.
# The print runs the generator in the world of now: it is the body that a new
# definition of the method gives, and that a whole build has. A generator that
# throws, and a specialization that it can not run for, have a print of their
# own.
function rc_staged_print(instances::Vector{Core.MethodInstance}, problems::Vector{String}, what::String)
    world = Base.get_world_counter()
    print = RC_SEED_GENERATED
    for mi in instances
        body = rc_guarded_print(RcPrinter(), problems, what) do printer
            Base.Compiler.may_invoke_generator(mi) || return RC_SEED_UNDEFINED
            types = Base.unwrap_unionall(mi.specTypes).parameters
            result = rc_generated_body(mi.def::Method, world, mi.sparam_vals..., types...)
            rc_print(printer, result isa Core.CodeInfo ? result.code : result)
        end
        print = hash(body, print)
    end
    return print
end

# A candidate whose prints are started: the print of its expansion, the value
# of its initializer (in a `Some`, or the exception of an evaluation that
# throws; `nothing` for a candidate with no initializer), the place of that
# evaluation in the list of `RC_WAITING` (0 for none), the print of the
# definitions of a statement, and the value and the place of each call that
# its expansion runs at the top level (`rc_expansion_calls!`).
struct RcStarted
    expansion::UInt
    value::Any
    waiting::Int
    result::UInt
    calls::Vector{Tuple{Any, Int}}
end

# Whether the evaluation of the expression `e` runs a call. A literal, a name,
# a type application and a quoted value run none. A definition of a function
# runs none either: its body runs at a call.
function rc_runs_call(@nospecialize(e))
    e isa Expr || return false
    e.head in (:quote, :inert, :meta, :function, :->, :struct, :abstract, :primitive, :macro) && return false
    e.head === :(=) && e.args[1] isa Expr && (e.args[1]::Expr).head in (:call, :where) && return false
    e.head in (:call, :macrocall, :do, :comprehension, :generator, :typed_comprehension, :ref, :let, :for, :while, :try) &&
        return true
    e.head === :. && return !(length(e.args) == 2 && e.args[2] isa QuoteNode && !rc_runs_call(e.args[1]))
    return any(rc_runs_call, e.args)
end

# The expressions that the evaluation of the expansion `e` runs at its top
# level and whose value the program keeps or uses: the value of a constant or
# of a global that holds a call, and a call. The definitions of an expansion
# depend on its text and on the types that it names; these expressions depend
# also on what the functions that they call do. `@document` gives each struct
# a constant whose type holds a call of a function of types.
function rc_expansion_calls!(found::Vector{Any}, @nospecialize(e))
    e isa Expr || return found
    if e.head === :block || e.head === :toplevel
        for argument in e.args
            rc_expansion_calls!(found, argument)
        end
    elseif e.head === :const || e.head === :global
        for argument in e.args
            argument isa Expr && argument.head === :(=) && rc_runs_call(argument.args[2]) && push!(found, argument.args[2])
        end
    elseif e.head === :(=)
        e.args[1] isa Symbol && rc_runs_call(e.args[2]) && push!(found, e.args[2])
    elseif e.head === :call
        push!(found, e)
    end
    return found
end

# Start the prints of the candidate in the module `mod`: the print of the
# expansion of its expression, and the evaluation of its initializer, which
# joins the list of `RC_WAITING` (the caller holds one, and gives the methods
# of the list to `rc_candidate_finish`). A statement is evaluated and printed
# here, under a filter that records its methods; `filter` is the filter of the
# trial, which is installed again after it. The print of the definitions of a
# statement leaves out the names of `left_out`.
function rc_candidate_start(candidate::RcCandidate, mod::Module, filter, problems::Vector{String};
                            left_out::Set{Symbol} = Set{Symbol}())
    item = candidate.item
    what = string(rc_where(item), " ", rc_what(item))
    expansion = UInt(0)
    calls = Tuple{Any, Int}[]
    if candidate.expands
        expanded = Ref{Any}(nothing)
        expansion = rc_guarded_print(RcPrinter(), problems, what) do printer
            relative = rc_relative_lines(item.entry.expr, item.entry.lines.start)
            expanded[] = rc_with_fresh_log_ids(() -> Base.invokelatest(macroexpand, mod, relative))
            rc_code_print(printer, expanded[])
        end
        # An equal expansion gives an equal result only when the calls that
        # it runs give equal values: each one is evaluated alone.
        if candidate.initializer === nothing && !candidate.statement
            for call in rc_expansion_calls!(Any[], expanded[])
                push!(calls, rc_waiting_evaluation(mod, item, call))
            end
        end
    end
    if candidate.initializer !== nothing
        value, place = rc_waiting_evaluation(mod, item, candidate.initializer)
        return RcStarted(expansion, value, place, UInt(0), calls)
    elseif candidate.statement
        # The methods of a statement pass through the filter at once: the
        # statement stays in the program.
        waiting = RC_WAITING[]
        RC_WAITING[] = nothing
        try
            value = rc_recorded_evaluation(mod, item, item.entry.expr, rc_record_and_keep_method, filter)
            rc_take_kept!()
            result = value isa Some ? rc_guarded_print(printer -> rc_definitions_print(printer, mod, copy(RC_DEFINED), left_out),
                                                       RcPrinter(copy(RC_DEFINED)), problems, what) :
                     hash(rc_identity(typeof(value)), RC_SEED_ERROR)
            return RcStarted(expansion, nothing, 0, result, calls)
        finally
            RC_WAITING[] = waiting
        end
    end
    return RcStarted(expansion, nothing, 0, UInt(0), calls)
end

# Evaluate the expression `e` of the item in `mod`, as an evaluation that waits
# for its methods (`RC_WAITING` holds a list). Answer the value in a `Some`, or
# the exception of an evaluation that throws, and the place of the evaluation in
# the list (0 when it did not join).
function rc_waiting_evaluation(mod::Module, item::RcItem, e)
    waiting = RC_WAITING[]::Vector{RcWaiting}
    count = length(waiting)
    value = try
        Some{Any}(rc_with_fresh_log_ids(() -> rc_evaluate_at(mod, item, e)))
    catch exception
        exception
    end
    return (value, length(waiting) > count ? length(waiting) : 0)
end

# The prints of a started candidate: of its expansion, and of the value of its
# initializer or of the definitions of its statement. `methods` holds the
# methods of each evaluation of the list that the candidate joined
# (`rc_settle_waiting`): the functions of a top-level `->`, of a `do` block and
# of a comprehension of the initializer print by their code.
function rc_candidate_finish(candidate::RcCandidate, started::RcStarted, methods::Vector{Vector{Method}},
                             problems::Vector{String})
    item = candidate.item
    what = string(rc_where(item), " ", rc_what(item))
    value_print(value, place::Int) =
        value isa Some ? rc_guarded_print(printer -> rc_print(printer, something(value)),
                                          RcPrinter(place == 0 ? Method[] : methods[place]), problems, what) :
        hash(rc_identity(typeof(value)), RC_SEED_ERROR)
    result = started.value === nothing ? started.result : value_print(started.value, started.waiting)
    for (value, place) in started.calls
        result = hash(value_print(value, place), result)
    end
    return (started.expansion, result)
end

# The prints of the candidate in the module `mod`, with a walk of the method
# table of its own (`rc_candidate_start`, `rc_candidate_finish`).
function rc_candidate_prints(candidate::RcCandidate, mod::Module, filter, problems::Vector{String};
                             left_out::Set{Symbol} = Set{Symbol}())
    outer = RC_WAITING[]
    waiting = RcWaiting[]
    RC_WAITING[] = waiting
    started = try
        rc_candidate_start(candidate, mod, filter, problems; left_out = left_out)
    finally
        RC_WAITING[] = outer
    end
    return rc_candidate_finish(candidate, started, rc_settle_waiting(waiting), problems)
end

# Evaluate `e`, the expression of the item or its initializer, in `mod` under
# the filter `record`, which fills `RC_DEFINED`, and install `filter` again.
# The evaluation has the place of the item, as that of the apply has: a method
# that it defines, or that the filter keeps for it, has the item as its definer.
# Answer the value in a `Some`, or the exception of an evaluation that throws.
function rc_recorded_evaluation(mod::Module, item::RcItem, e, record, filter)
    empty!(RC_DEFINED)
    rc_install_filter(record)
    try
        return Some{Any}(rc_with_fresh_log_ids(() -> rc_evaluate_at(mod, item, e)))
    catch exception
        return exception
    finally
        rc_install_filter(filter)
    end
end

# The print of what a statement defined in `mod`: its methods, the names that
# the module exports, and the names that it binds, except the names of
# `left_out`. A name that Julia generates is left out: each evaluation of a
# top-level `->` binds a new one.
function rc_definitions_print(printer::RcPrinter, mod::Module, methods::Vector{Method},
                              left_out::Set{Symbol} = Set{Symbol}())
    print = RC_SEED_DEFINED
    for method in methods
        print = hash(rc_print(printer, method.sig), print)
    end
    for name in Base.invokelatest(names, mod)
        name in left_out || (print = hash(rc_name_print(name), print))
    end
    for name in Base.invokelatest(names, mod; all = true)
        '#' in String(name) || name in left_out || (print = hash(rc_name_print(name), print))
    end
    return print
end

# ── the moved expressions ───────────────────────────────────────────────────

# Whether the moved expression expands to other code at its place of now than
# at its place of before the edit. A line number node prints the same at each
# line, so the two prints differ when a macro put the line or the file of its
# call into the expansion as a value: a log macro, `@__LINE__`.
function rc_moved_difference(moved::RcMoved, evaluation::RcEvaluation, problems::Vector{String})
    item = moved.item
    mod = rc_module_or_nothing(rc_module_path(evaluation.roots, item))
    mod === nothing && return false
    what = string(rc_where(item), " ", rc_what(item))
    before = rc_expansion_print(mod, moved.old, problems, what)
    return rc_expansion_print(mod, item.entry.expr, problems, what) != before
end

# The print of the expansion of `e` in `mod`, with no docstring.
function rc_expansion_print(mod::Module, e, problems::Vector{String}, what::String)
    return rc_guarded_print(RcPrinter(), problems, what) do printer
        stripped = SourceDiff.without_docstrings(e)
        rc_code_print(printer, rc_with_fresh_log_ids(() -> Base.invokelatest(macroexpand, mod, stripped)))
    end
end

# ── the trial ───────────────────────────────────────────────────────────────

# How the result of a candidate differs, or `nothing`. `before` holds the
# prints of the candidate of before the changes.
#   'e'  the expansion gives other code
#   'v'  the initializer gives another value
#   'c'  a call that the expansion runs at its top level gives another value
#   's'  the statement defines a method of other code, or binds or exports
#        another name; the trial keeps what the statement did
#   'g'  a generator runs in the world of its method, so a method that a
#        change made is new to it
# The trial names one more, for a moved expression (`rc_moved_difference`):
#   'l'  the expansion holds the place of the expression
function rc_candidate_difference(candidate::RcCandidate, before::Dict{Int, Tuple{UInt, UInt}},
                                 evaluation::RcEvaluation, problems::Vector{String})
    item = candidate.item
    mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, item))
    mod === nothing && return nothing
    old = get(before, candidate.index, nothing)
    if old !== nothing
        now = rc_candidate_prints(candidate, mod, rc_method_filter, problems)
        if now != old
            # A result that differs between two evaluations of the same world is
            # no result of the edit: a counter, a clock, a random number.
            if rc_candidate_prints(candidate, mod, rc_method_filter, problems) != now
                push!(problems, string(rc_where(item), " ", rc_what(item),
                                       " gives another result at each evaluation; it stays as it is"))
                return nothing
            end
            return now[1] != old[1] ? 'e' : candidate.statement ? 's' : candidate.initializer === nothing ? 'c' : 'v'
        end
    end
    # A generated method has its own pass at the end of the trial.
    return nothing
end

# The first candidate that differs in the run of candidates from `next` on
# whose place in the load order is before `limit` (`nothing`: to the end), with
# how it differs, and the index of the candidate after it; `nothing` and the
# index after the run when none differs. The initializers of the run are
# evaluated first, and one walk of the method table finds the methods of all
# of them. A statement stays in the program, so it ends the run before it, and
# it is a run of its own. A candidate that the record of the image spares
# (`rc_is_spared!` of `sparing`) is not compared; with the check of the record
# it is.
function rc_run_differences(candidates::Vector{RcCandidate}, next::Int, @nospecialize(limit), active::Set{Int},
                            before::Dict{Int, Tuple{UInt, UInt}}, evaluation::RcEvaluation, problems::Vector{String},
                            sparing)
    queue = evaluation.queue
    order = queue.order
    is_in_run(candidate::RcCandidate) = limit === nothing || rc_order(order, candidate.item) < limit
    is_compared(candidate::RcCandidate) = candidate.index in active && !(objectid(candidate.item) in queue.queued) &&
                                          haskey(before, candidate.index) &&
                                          (!rc_is_spared!(sparing, candidate) || RC_RECORD_CHECK[])
    first_candidate = candidates[next]
    if first_candidate.statement
        how = is_compared(first_candidate) ? rc_candidate_difference(first_candidate, before, evaluation, problems) : nothing
        return next + 1, how === nothing ? nothing : (first_candidate, how)
    end
    last = next
    while last < length(candidates) && is_in_run(candidates[last + 1]) && !candidates[last + 1].statement
        last += 1
    end
    waiting = RcWaiting[]
    started = Tuple{Int, RcCandidate, Module, RcStarted}[]
    outer = RC_WAITING[]
    RC_WAITING[] = waiting
    try
        for index in next:last
            candidate = candidates[index]
            is_compared(candidate) || continue
            mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, candidate.item))
            mod === nothing && continue
            push!(started, (index, candidate, mod, rc_candidate_start(candidate, mod, rc_method_filter, problems)))
        end
    finally
        RC_WAITING[] = outer
    end
    methods = rc_settle_waiting(waiting)
    for (index, candidate, mod, part) in started
        now = rc_candidate_finish(candidate, part, methods, problems)
        old = before[candidate.index]
        now == old && continue
        # A result that differs between two evaluations of the same world is
        # no result of the edit: a counter, a clock, a random number.
        if rc_candidate_prints(candidate, mod, rc_method_filter, problems) != now
            push!(problems, string(rc_where(candidate.item), " ", rc_what(candidate.item),
                                   " gives another result at each evaluation; it stays as it is"))
            continue
        end
        return index + 1, (candidate, now[1] != old[1] ? 'e' : candidate.initializer === nothing ? 'c' : 'v')
    end
    return last + 1, nothing
end

# The prints of the values of the tracked globals, by the index of the item
# that defines each one.
function rc_global_prints(evaluation::RcEvaluation)
    prints = Dict{Int, UInt}()
    problems = String[]
    for (index, item) in enumerate(evaluation.items)
        item.kind in RC_BINDING_KINDS && item.name !== nothing || continue
        mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, item))
        mod === nothing && continue
        Base.invokelatest(isdefined, mod, item.name) || continue
        value = Base.invokelatest(getglobal, mod, item.name)
        prints[index] = rc_guarded_print(printer -> rc_print(printer, value), RcPrinter(), problems, "")
    end
    return prints
end

# The check of the statement group of an apply (D3), before the changes: the
# definitions of the group are evaluated again with the statements of before
# the edit, as the apply does it with the statements of the edit, and each
# tracked global must have the value that it had. Then the definitions and the
# statements that name the globals make their state, and the apply can make it
# again. Answer `nothing`, or the refusal: a global that gets another value has
# a writer that the rebuild does not find.
function rc_check_statement_group(evaluation::RcEvaluation)
    group = evaluation.group::RcStatementGroup
    before = rc_global_prints(evaluation)
    items = RcItem[item for item in evaluation.items if !any(statement -> statement === item, group.new)]
    append!(items, group.old)
    queue = RcQueue(evaluation.queue.order)
    check = RcEvaluation(items, evaluation.roots, evaluation.tracked, queue, RcChange[], String[], nothing, RcMoved[],
                         RcNameRemoval[])
    for definition in group.definitions
        rc_enqueue!(queue, RcChange("S1", definition, ""))
    end
    rc_install_filter(rc_method_filter)
    try
        while queue.cursor < length(queue.changes)
            rc_evaluate_next!(check) || return first(check.refusals)
        end
    catch e
        statement = first(group.old)
        return string("S1 ", rc_where(statement), " ", rc_what(statement),
                      ": the statements of before the edit can not run again: ", first(split(sprint(showerror, e), '\n')))
    finally
        rc_install_filter(nothing)
        rc_take_kept!()
    end
    after = rc_global_prints(evaluation)
    for index in sort!(collect(keys(before)))
        get(after, index, before[index]) == before[index] && continue
        item = evaluation.items[index]
        return string("S1 ", rc_where(item), " ", rc_what(item),
                      ": its value does not come back when the definitions and the statements of the changed group are evaluated again")
    end
    return nothing
end

# The trial of an apply: write to `report` a line `differs <index> <how>` for
# each moved item whose expansion holds its place, and for each candidate whose
# result the changes of `evaluation` change. The trial evaluates the changes of
# the queue as the apply does, and each item that differs, so it runs in a copy
# and never in the process that writes an image.
#
# A candidate has a print of before the changes when the edit can reach it
# (`rc_reach`), and a change comes before it in the load order or the apply
# removes a method: no other candidate can differ. A line `problem <text>` names a candidate that the trial can not
# compare, and a line `stopped <text>` the error or the refusal that ends the
# trial early; the apply of the process meets the same one. A line
# `refuse <text>` is the refusal of the check of the statement group, or of a
# statement that can export a name that leaves an export line, which
# the apply of the process takes as its own. A line `again <index> <id>` names
# a change that evaluates an item with the text of before; the process checks
# each one in a second copy (`rc_again_check!`), with the text of before of
# each item that the edit changes. A line `early <index> <id>` names an item
# with a text of the edit whose result differs in a program with nothing after
# it (`rc_order_check!`). A line `reach <whole> <touched> <reached> <checked>
# <text>` tells what the rule of the reach gave (`rc_reach`); with `whole`, the
# trial takes each candidate, as it does when it runs again after a line
# `wide <name>`. With the check of the rule, a line `unreached <index> <how>`
# names a candidate that differs and that the rule left out. The trial starts
# with an empty storage of the task, and its part after the changes with
# another empty one.
# The first half of a trial: the prints of the candidates of `active` in the
# program as it is, into `before`. A generated method is no part of it.
#
# A statement can do more in the whole program than it did when its package
# was loaded: a loop that exports the names of a module finds the names of the
# files after it. Each statement of `active` runs once before the prints, so
# the prints hold what the statements do here.
#
# With `stored`, the results of the image, a candidate whose key it holds
# takes its prints from there. The program gets the state of those results
# first: each statement that the edit leaves as it is runs once, as it did in
# the process that wrote the results. With the check of the stored results,
# each candidate is evaluated too. `form_keys` holds the key of each form
# (`rc_form_keys`). With `recorder`, the evaluation of each candidate runs with
# the record of uses (`rc_recorded_uses`). Answer the count of the candidates
# whose key `stored` holds, and the candidates whose prints differ from it.
function rc_first_half!(before::Dict{Int, Tuple{UInt, UInt}}, candidates::Vector{RcCandidate}, active::Set{Int},
                        evaluation::RcEvaluation, problems::Vector{String},
                        stored::Union{Nothing, Dict{UInt, Tuple{UInt, UInt}}}, form_keys::Dict{Int, UInt},
                        recorder = nothing)
    queue = evaluation.queue
    check = RC_STORED_CHECK[]
    for candidate in candidates
        candidate.statement || continue
        (stored === nothing ? candidate.index in active : !(objectid(candidate.item) in queue.queued)) || continue
        mod = rc_module_or_nothing(rc_module_path(evaluation.roots, candidate.item))
        mod === nothing && continue
        rc_recorded_evaluation(mod, candidate.item, candidate.item.entry.expr, rc_record_and_keep_method, nothing)
        rc_take_kept!()
    end
    taken = 0
    differing = Int[]
    result_of(candidate::RcCandidate) = stored === nothing || !haskey(form_keys, candidate.index) ? nothing :
                                        get(stored, form_keys[candidate.index], nothing)
    # The initializers of all candidates are evaluated first, and one walk of
    # the method table finds the methods of all of them.
    waiting = RcWaiting[]
    started = Tuple{RcCandidate, RcStarted}[]
    RC_WAITING[] = waiting
    try
        for candidate in candidates
            candidate.index in active || continue
            candidate.expands || candidate.initializer !== nothing || candidate.statement || continue
            result = result_of(candidate)
            if result !== nothing && !check
                before[candidate.index] = result
                taken += 1
                continue
            end
            mod = rc_module_or_nothing(rc_module_path(evaluation.roots, candidate.item))
            mod === nothing && continue
            push!(started, (candidate, rc_recorded_uses(() -> rc_candidate_start(candidate, mod, nothing, problems),
                                                        recorder, candidate.index)))
        end
    finally
        RC_WAITING[] = nothing
    end
    methods = rc_settle_waiting(waiting)
    for (candidate, part) in started
        prints = rc_candidate_finish(candidate, part, methods, problems)
        before[candidate.index] = prints
        result = result_of(candidate)
        result === nothing && continue
        taken += 1
        result == prints || push!(differing, candidate.index)
    end
    return taken, differing
end

# The results of the image: write to `report` a line `result <key>
# <expansion> <value>` for each candidate of the program as it is, with the
# key of its form (`rc_form_keys`) and its two prints, as hexadecimal numbers.
# A process from an image runs it one time, with the sources of the image and
# no change, and the trial of each edit then takes these results in place of
# its first half (`RC_STORED`). It evaluates each candidate, so it runs in a
# copy, as a trial does. A line `problem <text>` names a candidate with no
# print, and a line `done <candidates> <results> <seconds>` ends the report.
# With `recorder`, a recorder that runs (`rc_record_start!`), the evaluation of
# each candidate has its record of uses, and the report holds the record of
# each form (`rc_record_report!`).
function rc_results!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate}, recorder = nothing)
    return rc_with_empty_task_storage() do
        rc_with_fresh_log_ids() do
            problems = String[]
            before = Dict{Int, Tuple{UInt, UInt}}()
            active = Set{Int}(candidate.index for candidate in candidates)
            form_keys = rc_form_keys(candidates, evaluation.roots)
            # The names that the image shows, before a statement runs again.
            image_shown = recorder === nothing ? nothing : Base.invokelatest(rc_shown_names, rc_program_paths(evaluation))
            seconds = @elapsed rc_first_half!(before, candidates, active, evaluation, problems, nothing, form_keys, recorder)
            rc_record_stop!(recorder)
            results = 0
            for candidate in candidates
                haskey(before, candidate.index) && haskey(form_keys, candidate.index) || continue
                expansion, value = before[candidate.index]
                println(report, "result ", string(form_keys[candidate.index]; base = 16), " ", string(expansion; base = 16), " ",
                        string(value; base = 16))
                results += 1
            end
            for problem in unique!(problems)
                println(report, "problem ", problem)
            end
            if recorder !== nothing
                rc_record_report!(report, recorder, form_keys)
                # The statement names, last of all: their replays change each
                # module of this copy.
                try
                    rc_shown_record!(report, evaluation, candidates, image_shown)
                catch e
                    println(report, "use replay open ", first(split(sprint(showerror, e), '\n')))
                end
            end
            println(report, "done ", length(candidates), " ", results, " ", round(seconds; digits = 2))
            return nothing
        end
    end
end

function rc_trial!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate}, whole::Bool)
    return rc_with_empty_task_storage() do
        rc_with_fresh_log_ids(() -> rc_trial_parts!(report, evaluation, candidates, whole))
    end
end

# Evaluate the next change of the queue in the trial. Answer `:ok`, `:stopped`
# for a refusal, or `:wide` when the evaluation gave a name that the rule of the
# reach did not touch (`rc_reach_missing`): the trial then ends, and it runs
# again with each candidate. `reach` is the `RcReach` of the trial and
# `sparing` its `RcSparing` or `nothing`, types of the files that come after
# this one: the sparing gets the methods that the change defined and replaced.
function rc_trial_evaluate!(report::IO, evaluation::RcEvaluation, reach, indices::IdDict{RcItem, Int}, sparing)
    queue = evaluation.queue
    change = queue.changes[queue.cursor + 1]
    rc_is_evaluated_again(evaluation, change) && haskey(indices, change.item) &&
        println(report, "again ", indices[change.item], " ", change.id)
    world = Base.get_world_counter()
    defined = Method[]
    RC_REACH_DEFINED[] = defined
    evaluated = try
        rc_evaluate_next!(evaluation)
    finally
        RC_REACH_DEFINED[] = nothing
    end
    if !evaluated
        println(report, "stopped ", first(evaluation.refusals))
        return :stopped
    end
    # A method whose definition the filter did not keep is no method of the
    # program: the method of before stays in its place, and it answers the
    # signature. A signature with no one answer has a new method.
    now = Base.get_world_counter()
    is_live(method::Method) = (match = Base._which(method.sig; world = now, raise = false);
                               match === nothing || match.method === method)
    rc_spare_change!(sparing, change, filter(is_live, defined), change.old_methods)
    reach.whole && return :ok
    missing = rc_reach_missing(reach, evaluation, change, get(indices, change.item, 0), defined, world)
    missing === nothing && return :ok
    println(report, "wide ", missing)
    return :wide
end

function rc_trial_parts!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate}, whole::Bool)
    queue = evaluation.queue
    order = queue.order
    problems = String[]
    if evaluation.group !== nothing
        refusal = rc_check_statement_group(evaluation)
        if refusal !== nothing
            println(report, "refuse ", refusal)
            return nothing
        end
    end
    # A moved expression whose expansion holds its place is a change of the
    # edit, in the queue before the first change is looked for.
    differs = 0
    for moved in evaluation.moved
        objectid(moved.item) in queue.queued && continue
        rc_moved_difference(moved, evaluation, problems) || continue
        differs += 1
        println(report, "differs ", findfirst(item -> item === moved.item, evaluation.items), " l")
        rc_enqueue!(queue, rc_replay_change(moved.item, 'l'))
    end
    before = Dict{Int, Tuple{UInt, UInt}}()
    staged = Dict{Int, Tuple{Vector{Core.MethodInstance}, UInt}}()
    active = Set{Int}()
    # The candidates that the edit can reach (`rc_reach`). With the check of
    # the rule, the trial compares each candidate, and `unreached` holds the
    # ones that the rule left out.
    reach = whole ? rc_reach_whole("the trial runs again") : rc_reach(evaluation, candidates)
    check = RC_REACH_CHECK[]
    unreached = Set{Int}()
    is_reached(candidate::RcCandidate) = reach.whole || candidate.index in reach.candidates ||
                                         (check && (push!(unreached, candidate.index); true))
    first_change = isempty(queue.changes) ? nothing : minimum(change -> rc_order(order, change.item), queue.changes)
    for candidate in candidates
        isempty(evaluation.removals) && isempty(evaluation.names) &&
            (first_change === nothing || rc_order(order, candidate.item) < first_change) && continue
        objectid(candidate.item) in queue.queued && continue
        is_reached(candidate) && push!(active, candidate.index)
    end
    taken, stored_differing = 0, Int[]
    form_keys = RC_STORED[] === nothing ? Dict{Int, UInt}() : rc_form_keys(candidates, evaluation.roots)
    t_before = @elapsed begin
        taken, stored_differing = rc_first_half!(before, candidates, active, evaluation, problems, RC_STORED[], form_keys)
        # The bodies of the generated methods of before the changes, for each
        # specialization that they have. The place of a generated method in the
        # load order does not count: its generator runs at a call.
        for candidate in candidates
            candidate.generated || continue
            objectid(candidate.item) in queue.queued && continue
            is_reached(candidate) || continue
            instances = rc_staged_instances(candidate.item.methods)
            isempty(instances) && continue
            staged[candidate.index] = (instances, rc_staged_print(instances, problems, string(rc_where(candidate.item), " ",
                                                                                               rc_what(candidate.item))))
        end
    end
    next = 1
    indices = IdDict{RcItem, Int}(item => index for (index, item) in enumerate(evaluation.items))
    # The part before this line evaluated the code of before the changes, and
    # the part after it evaluates the code of after them: the storage of the
    # task and the registry of the log ids are empty again, as they are for the
    # apply (`rc_with_empty_task_storage`, `rc_with_fresh_log_ids`).
    current_task().storage = nothing
    empty!(Base.CoreLogging._log_record_ids)
    # The candidates that the record of the image spares (`rc_trial_sparing`), from
    # the program of before the changes. A record that can not be read spares
    # none.
    sparing = try
        rc_trial_sparing(candidates, form_keys, reach.whole)
    catch e
        push!(problems, string("the record of the image is not used: ", first(split(sprint(showerror, e), '\n'))))
        nothing
    end
    stopped = false
    # The replay of the shown names of an edit that takes a name out of an
    # export line (`rc_shown_start!`), or `nothing`.
    replay = nothing
    t_trial = @elapsed try
        replay = rc_shown_start!(report, evaluation, candidates)
        rc_delete_removals!(evaluation)
        rc_spare_removals!(sparing, evaluation)
        rc_install_filter(rc_method_filter)
        while true
            change = queue.cursor < length(queue.changes) ? queue.changes[queue.cursor + 1] : nothing
            candidate = next <= length(candidates) ? candidates[next] : nothing
            change === nothing && candidate === nothing && break
            if candidate !== nothing &&
               (change === nothing || rc_order(order, candidate.item) < rc_order(order, change.item))
                # The candidates up to the next change, or up to the first one
                # that differs: a difference is a change of the queue, and the
                # candidates after it see that change.
                limit = change === nothing ? nothing : rc_order(order, change.item)
                first_of_run = candidate
                next, found = rc_run_differences(candidates, next, limit, active, before, evaluation, problems, sparing)
                if rc_shown_given_back!(replay)
                    # A candidate that is no statement leaves nothing in the
                    # program of the apply, so the apply would not show the
                    # name.
                    if !first_of_run.statement
                        println(report, "refuse C3 ", rc_where(first_of_run.item), " ", rc_what(first_of_run.item),
                                ": a name that the edit takes out of its module is there again after the evaluation of ",
                                "this candidate or of one after it, and the apply evaluates none of them")
                        stopped = true
                        break
                    end
                    # The statement showed again a name that left. With the
                    # prints of before the edit it still differs from the
                    # program of the apply, which does not show the name.
                    found === nothing && (found = (first_of_run, 's'))
                end
                # With no replay of the shown names: a statement that exports the
                # names that it lists (the names of the modules of a package,
                # by a loop) exports a name that leaves an export line by this
                # edit, and the evaluation of the statement again takes no
                # export back. So its prints of now are those of before, and a
                # load of the edited sources does not show the name. The trial
                # can not tell what such a statement shows: the apply refuses
                # the edit.
                no_replay = rc_shown_missing(replay)
                if no_replay !== nothing && found === nothing && first_of_run.statement && first_of_run.index in active &&
                   !(objectid(first_of_run.item) in queue.queued) && rc_lists_other_names(sparing, first_of_run.index)
                    println(report, "refuse C3 ", rc_where(first_of_run.item), " ", rc_what(first_of_run.item),
                            ": a name leaves an export line, and this statement lists the names of a module; ",
                            "it can export the name, and its evaluation takes no export back; ",
                            "the replay of the shown names did not run: ", no_replay)
                    stopped = true
                    break
                end
                found === nothing && continue
                candidate, how = found
                differs += 1
                println(report, "differs ", candidate.index, " ", how)
                candidate.index in unreached && println(report, "unreached ", candidate.index, " ", how)
                sparing !== nothing && candidate.index in sparing.spared &&
                    println(report, "unrecorded ", candidate.index, " ", how)
                # A statement that differs stays in the program as it ran, and
                # no record holds what it wrote.
                how == 's' && rc_spare_end!(sparing, "a statement gives another result")
                how == 's' || rc_enqueue!(queue, rc_replay_change(candidate.item, how))
            else
                if rc_trial_evaluate!(report, evaluation, reach, indices, sparing) !== :ok
                    stopped = true
                    break
                end
                # A change that shows again a name that left shows it in the
                # apply too.
                rc_shown_given_back!(replay)
            end
        end
        # The generated methods, in the whole program of after the changes: a
        # method whose generator gives another body now for a specialization
        # that it has is a change, and its evaluation takes the code of the old
        # body out of the program. A method with a generator that gives a new
        # body at each run (the type of a closure) is a change each time. The
        # pass runs again after its changes, until no body differs.
        pending = RcCandidate[candidate for candidate in candidates if haskey(staged, candidate.index)]
        while !stopped && !isempty(pending)
            found = false
            for candidate in pending
                objectid(candidate.item) in queue.queued && continue
                instances, old = staged[candidate.index]
                rc_staged_print(instances, problems, string(rc_where(candidate.item), " ", rc_what(candidate.item))) == old && continue
                differs += 1
                println(report, "differs ", candidate.index, " g")
                candidate.index in unreached && println(report, "unreached ", candidate.index, " g")
                rc_enqueue!(queue, rc_replay_change(candidate.item, 'g'))
                found = true
            end
            found || break
            while queue.cursor < length(queue.changes)
                if rc_trial_evaluate!(report, evaluation, reach, indices, sparing) !== :ok
                    stopped = true
                    break
                end
            end
            filter!(candidate -> !(objectid(candidate.item) in queue.queued), pending)
        end
        # The program after the changes shows the names that its statements
        # show (`rc_shown_end!`).
        unsettled = stopped ? nothing : rc_shown_end!(report, replay, evaluation, candidates)
        if unsettled !== nothing
            println(report, "refuse C3 the shown names of the modules: the statements of the program after the edit do not ",
                    "show the names that the program shows: ", unsettled)
            stopped = true
        end
    catch e
        println(report, "stopped ", first(split(sprint(showerror, e), '\n')))
        stopped = true
    finally
        rc_install_filter(nothing)
    end
    stopped || rc_order_check!(report, evaluation, candidates, problems)
    for problem in unique!(problems)
        println(report, "problem ", problem)
    end
    println(report, "reach ", reach.whole ? 1 : 0, " ", length(reach.touched), " ", length(reach.candidates), " ",
            length(unreached), " ", reach.why)
    for index in stored_differing
        println(report, "stored ", index)
    end
    rc_sparing_report!(report, sparing)
    rc_ended_report!(report, sparing, UInt[form_keys[candidate.index] for candidate in candidates
                                           if objectid(candidate.item) in queue.queued && haskey(form_keys, candidate.index)])
    println(report, "done ", length(candidates), " ", length(active), " ", differs, " ",
            round(t_before; digits = 2), " ", round(t_trial; digits = 2), " ", length(evaluation.moved), " ", taken)
    return nothing
end

# ── the text of the edit at its place in the load order ─────────────────────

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

# The kinds of the items whose name the check of the load order takes out.
const RC_HIDDEN_KINDS = (:const, :global, :type)

# The first place in the load order of each name that an item of a kind of
# `RC_HIDDEN_KINDS` gives its module, by the path of the module and the name.
rc_first_places(evaluation::RcEvaluation) = rc_first_places(evaluation.items, evaluation.roots, evaluation.queue.order)
function rc_first_places(items::Vector{RcItem}, roots::Vector{Vector{Symbol}}, order::RcLoadOrder)
    first = Dict{Tuple{Vector{Symbol}, Symbol}, Tuple{Vararg{Int}}}()
    for item in items
        item.kind in RC_HIDDEN_KINDS && item.name !== nothing || continue
        key = (rc_module_path(roots, item), item.name::Symbol)
        place = rc_order(order, item)
        haskey(first, key) && first[key] <= place || (first[key] = place)
    end
    return first
end

# Take out of the program each method that an item after `place` in the load
# order defined, and each name that such an item gives its module when no item
# at or before `place` gives it (`first_places`). A name leaves as the name of
# an expression that left does: the module is then as one that never bound
# the name. Each method and each name leaves by itself.
# `hidden` and `hidden_names` hold what is out; a method that the table holds
# no more stays as it is.
function rc_hide_after!(evaluation::RcEvaluation, place, hidden::Base.IdSet{Method},
                        first_places::Dict{Tuple{Vector{Symbol}, Symbol}, Tuple{Vararg{Int}}},
                        hidden_names::Set{Tuple{Vector{Symbol}, Symbol}})
    order = evaluation.queue.order
    leaving = Dict{Vector{Symbol}, Vector{Any}}()
    disabled = Any[]
    for item in evaluation.items
        rc_order(order, item) > place || continue
        for method in item.methods
            method in hidden && continue
            push!(hidden, method)
            push!(disabled, method)
        end
        item.kind in RC_HIDDEN_KINDS && item.name !== nothing || continue
        key = (rc_module_path(evaluation.roots, item), item.name::Symbol)
        key in hidden_names && continue
        first_places[key] > place || continue
        push!(hidden_names, key)
        push!(get!(() -> Any[], leaving, key[1]), key[2])
    end
    # Stock Julia has no batch: each method leaves by its own deletion, which
    # leaves a disabled one as it is. This runs only in the process of a check,
    # which writes nothing.
    for method in disabled
        try
            Base.delete_method(method)
        catch
        end
    end
    for (path, names) in leaving
        mod = Base.invokelatest(rc_module_or_nothing, path)
        mod === nothing && continue
        own = Any[name for name in names if Base.invokelatest(Base.binding_kind, mod, name) in RC_OWN_KINDS]
        # Stock Julia has no batch of names: each one leaves by
        # `Base.delete_binding`, which invalidates the code that names it.
        for name in own
            Base.delete_binding(mod, name)
        end
    end
    return nothing
end

# Whether the code `x` names one of the bindings `names` of the module `mod`.
rc_names_any(@nospecialize(x), mod::Module, names::Set{Symbol}) =
    x isa GlobalRef ? x.mod === mod && x.name in names :
    x isa Expr ? any(argument -> rc_names_any(argument, mod, names), x.args) :
    x isa Union{Core.ReturnNode, Core.GotoIfNot, Core.PiNode} ?
        any(i -> isdefined(x, i) && rc_names_any(getfield(x, i), mod, names), 1:nfields(x)) : false

# Invalidate the code of the methods of `mod` that names one of the bindings
# `bindings` of it, as the invalidation of each binding does it
# (`invalidate_method_for_globalref!` of the compiler), in one pass over the
# methods of the module whose code names a binding of it: each code instance
# of a method whose source names one of them, and each code instance with an
# edge to one of them.
function rc_invalidate_named!(mod::Module, bindings::Vector{Any}, world::UInt)
    isempty(bindings) && return 0
    names = Set{Symbol}(binding.globalref.name for binding in bindings)
    set = Base.IdSet{Any}(bindings)
    invalidated = 0
    for i in 1:ccall(:jl_module_scanned_methods_length, Csize_t, (Any,), mod)
        method = ccall(:jl_module_scanned_methods_getindex, Any, (Any, Csize_t), mod, i)::Method
        all = false
        if isdefined(method, :source) && method.source isa Union{Core.CodeInfo, String}
            all = any(statement -> rc_names_any(statement, mod, names), Base._uncompressed_ir(method).code)
        end
        for mi in Base.specializations(method)
            mi isa Core.MethodInstance && isdefined(mi, :cache) || continue
            ci = mi.cache
            while true
                if ci.max_world > world &&
                   (all || isdefined(ci, :edges) && any(i -> isassigned(ci.edges, i) && ci.edges[i] in set, eachindex(ci.edges)))
                    ccall(:jl_invalidate_code_instance, Cvoid, (Any, UInt), ci, world)
                    invalidated += 1
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
        end
    end
    return invalidated
end

# The check of each candidate that the apply evaluates with a text of the
# edit, at the end of the trial: write to `report` a line `early <index> <id>`
# for each one whose result in a program that holds no method and no name of
# the items after it is not its result in the whole program, and a line
# `ordered <count> <differ> <methods> <seconds> <names>` at the end, or a line
# `unordered <text>` for a check that fails. The candidates go from the last
# one to the first one, so each method leaves the program one time. A result
# that differs between two evaluations of the same program is no result of the
# load order. The check ends the trial: the copy holds a part of the program
# after it.
function rc_order_check!(report::IO, evaluation::RcEvaluation, candidates::Vector{RcCandidate},
                         problems::Vector{String})
    edited = rc_edited_candidates(evaluation, candidates)
    isempty(edited) && return nothing
    order = evaluation.queue.order
    try
        module_of(candidate) = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, candidate.item))
        # The names that the items after a candidate give its module: the check
        # takes them out, and a whole build has none of them at the place of the
        # candidate, so the print of a statement leaves them out in both
        # programs.
        first_places = rc_first_places(evaluation)
        later_names(candidate) = (path = rc_module_path(evaluation.roots, candidate.item);
                                  place = rc_order(order, candidate.item);
                                  Set{Symbol}(key[2] for (key, first) in first_places if key[1] == path && first > place))
        whole = Dict{Int, Tuple{UInt, UInt}}()
        left_out = Dict{Int, Set{Symbol}}()
        for (candidate, _) in edited
            mod = module_of(candidate)
            mod === nothing && continue
            left_out[candidate.index] = candidate.statement ? later_names(candidate) : Set{Symbol}()
            whole[candidate.index] = rc_candidate_prints(candidate, mod, nothing, problems;
                                                         left_out = left_out[candidate.index])
        end
        hidden = Base.IdSet{Method}()
        hidden_names = Set{Tuple{Vector{Symbol}, Symbol}}()
        differ = 0
        seconds = @elapsed for (candidate, id) in Iterators.reverse(edited)
            haskey(whole, candidate.index) || continue
            mod = module_of(candidate)
            rc_hide_after!(evaluation, rc_order(order, candidate.item), hidden, first_places, hidden_names)
            alone = rc_candidate_prints(candidate, mod, nothing, problems; left_out = left_out[candidate.index])
            alone == whole[candidate.index] && continue
            rc_candidate_prints(candidate, mod, nothing, problems; left_out = left_out[candidate.index]) == alone || continue
            differ += 1
            println(report, "early ", candidate.index, " ", id)
        end
        println(report, "ordered ", length(edited), " ", differ, " ", length(hidden), " ", round(seconds; digits = 2), " ",
                length(hidden_names))
    catch e
        println(report, "unordered ", first(split(sprint(showerror, e), '\n')))
    end
    return nothing
end

# Whether the change evaluates an item with the text of before at its place of
# before: a dependent, a candidate whose result differs, a moved expression.
# Its old item is the item itself. A `using`, an `export`, an `include` and the
# header of a module define no method. An item that comes at another place of
# the load order (H4, `order_moved`) is not at its place of before, whatever
# change evaluates it, so the check of the load order takes it, as it takes a
# text of the edit (`rc_edited_candidates`).
const RC_AGAIN_KINDS = (:method, :macro, :other, :type, :const, :global)
rc_is_evaluated_again(evaluation::RcEvaluation, change::RcChange) =
    change.item !== nothing && !(change.item in evaluation.order_moved) && change.item.kind in RC_AGAIN_KINDS &&
    length(change.old_items) == 1 && change.old_items[1] === change.item

# The print of the methods of one evaluation: the same for two evaluations
# that define methods of the same signatures and the same code. A type on
# which these methods are defined counts by their code (`RcPrinter`), so a
# function with no name has the same print at each evaluation. The methods are
# put in the order of the text of their signatures, with the counters of the
# generated names left out, so the order of their definition is no difference,
# and each method has a walk of its own.
function rc_methods_print(methods::Vector{Method}, problems::Vector{String}, what::String)
    sorted = sort(methods; by = method -> replace(Base.invokelatest(string, method.sig), r"#+s?\d+" => "#"))
    sum = UInt(0)
    for method in sorted
        sum += rc_guarded_print(RcPrinter(sorted), problems, what) do printer
            code = isdefined(method, :source) ? rc_method_code(method) : nothing
            hash(rc_print(printer, code), rc_print(printer, method.sig))
        end
    end
    return hash(length(sorted), sum)
end

# One expression of before the edit that the check evaluates again
# (`rc_again_check!`).
#   item    - holds the expression, its place, and the methods that the
#             program holds for it
#   home    - an item of the edited sources in the same module; a refusal
#             names the expression by it
#   id      - of the change
#   edited  - the edit changes the text of the item, so the apply evaluates
#             the text of now and never this one
struct RcAgain
    item::RcItem
    home::RcItem
    id::String
    edited::Bool
end

# The text of before of each item that a change of the queue replaces with
# another text, when the program holds methods for it: the methods are what
# the check compares.
function rc_edited_checks(evaluation::RcEvaluation)
    checks = RcAgain[]
    seen = Base.IdSet{RcItem}()
    for change in evaluation.queue.changes
        home = change.item
        home === nothing && continue
        for old in change.old_items
            old === home && continue
            old.kind in RC_AGAIN_KINDS && !isempty(old.methods) || continue
            old in seen && continue
            push!(seen, old)
            push!(checks, RcAgain(old, home, change.id, true))
        end
    end
    return checks
end

# The check of the expressions of before the edit, in the state of before the
# changes: write to `report` a line `unlike <position> methods` for each one
# that does not define the methods that the program holds for it, a line
# `unlike <position> throws <exception>` for each one that throws, and a line
# `checked <count> <unlike> <seconds>` at the end. `checks` is in the load
# order, and a position counts in it. A moved item is evaluated with its
# expression of before, which holds its lines of before. An item after one
# that differs can differ because of it: the evaluation of the first one stays
# in this fork.
function rc_again_check!(report::IO, evaluation::RcEvaluation, checks::Vector{RcAgain})
    problems = String[]
    moved = IdDict{RcItem, Any}(move.item => move.old for move in evaluation.moved)
    unlike = 0
    seconds = @elapsed for (position, check) in enumerate(checks)
        item = check.item
        mod = Base.invokelatest(rc_module_or_nothing, rc_module_path(evaluation.roots, check.home))
        mod === nothing && continue
        what = string(rc_where(item), " ", rc_what(item))
        held = rc_methods_print(item.methods, problems, what)
        value = rc_recorded_evaluation(mod, item, get(moved, item, item.entry.expr), rc_record_and_keep_method, nothing)
        rc_take_kept!()
        if !(value isa Some)
            unlike += 1
            println(report, "unlike ", position, " throws ", nameof(typeof(value)))
        elseif rc_methods_print(copy(RC_DEFINED), problems, what) != held
            unlike += 1
            println(report, "unlike ", position, " methods")
        end
    end
    for problem in unique!(problems)
        println(report, "problem ", problem)
    end
    println(report, "checked ", length(checks), " ", unlike, " ", round(seconds; digits = 2))
    return nothing
end

# Why the check refuses the expression: `how` is what the check wrote for it.
function rc_again_refusal(check::RcAgain, how::AbstractString)
    throws = startswith(how, "throws ")
    if check.edited
        throws && return string("its expression of before the edit ", how, " when the program of before the edit ",
                                "evaluates it again, so no check tells what the edited expression reads")
        return string("its expression of before the edit, evaluated again in the program of before the edit, ",
                      "defines other methods than the program holds for it, so its evaluation reads what comes after it")
    end
    throws && return string("its evaluation ", how, " in the program of before the edit")
    return "its evaluation in the program of before the edit defines other methods than the program holds for it"
end

# Run the check of the expressions of before the edit in a copy, and add a
# refusal for the first one that the check names. `again` holds the index and
# the id of the change of each item that the apply evaluates again, as the
# trial wrote them; the text of before of each item that the edit changes
# joins them (`rc_edited_checks`). What the evaluations of the check print
# goes to the file `log`. A check that ends with no answer is a refusal: the
# apply would evaluate those items with no check.
function rc_check_again!(evaluation::RcEvaluation, again::Vector{Tuple{Int, String}}, log::String)
    order = evaluation.queue.order
    checks = RcAgain[RcAgain(evaluation.items[index], evaluation.items[index], id, false)
                     for (index, id) in Dict{Int, String}(again)]
    append!(checks, rc_edited_checks(evaluation))
    isempty(checks) && return nothing
    sort!(checks; by = check -> rc_order(order, check.home))
    report = rc_in_copy(log) do io
        rc_with_empty_task_storage(() -> rc_again_check!(io, evaluation, checks))
    end
    if report === nothing
        home = first(checks).home
        push!(evaluation.refusals, string(first(checks).id, " ", rc_where(home), " ", rc_what(home),
                                          ": the check of the expressions of before the edit ended with no answer, see ",
                                          log))
        return nothing
    end
    unlike = 0
    for line in split(report, '\n'; keepempty = false)
        parts = split(line, ' '; limit = 3)
        if parts[1] == "unlike"
            # The first item in the load order is the one to name: the check
            # keeps what it evaluated, so an item after it can differ because
            # of it.
            unlike += 1
            check = checks[parse(Int, parts[2])]
            home = check.home
            if unlike == 1
                push!(evaluation.refusals, string(check.id, " ", rc_where(home), " ", rc_what(home), ": ",
                                                  rc_again_refusal(check, parts[3]),
                                                  "; only a whole build evaluates it at its place in the load order"))
            else
                println("rc: replay: after it, ", rc_where(home), " ", rc_what(home), " differs too")
            end
        elseif parts[1] == "problem"
            println("rc: replay: ", SubString(line, 9))
        elseif parts[1] == "checked"
            numbers = split(line, ' ')
            println("rc: replay: ", numbers[2], " expressions of before the edit were evaluated again in the program of ",
                    "before the edit, ", count(check -> check.edited, checks), " of them replaced by the edit; ",
                    numbers[3], " differ; ", numbers[4], " s")
        end
    end
    return nothing
end

# The change that evaluates again a candidate whose result differs.
function rc_replay_change(item::RcItem, how::Char)
    how == 'e' && return RcChange("D1", item, "expands to other code")
    how == 'v' && return RcChange(item.kind === :const ? "C1" : "C2", item, "the initializer gives another value")
    how == 'g' && return RcChange("A6", item, "the generator can run other code")
    how == 'l' && return RcChange("D1", item, "expands to other code at its new place")
    how == 'c' && return RcChange("D1", item, "a call of its expansion gives another value")
    return RcChange("D2", item, "defines other methods or names")
end

# ── a check in a copy of the process ──────────────────────────────────────

# The trial and the checks of the replay change the program, so each one runs
# in a copy of the process, which ends after its answer (`rc_in_copy`). The
# copy is a fork where the process can fork (`rc_fork_handle`), and else a new
# process that loads the program again (`rc_in_process`).

# The way of the copies: `:auto` is a fork where the process can fork;
# `:process` is a new process in each case.
const RC_COPY_WAY = Ref(:auto)

const RC_O_RDWR = Cint(0o2)
const RC_O_SYNC = Cint(0o4010000)
const RC_O_CLOEXEC = Cint(0o2000000)

# The handle through which the JIT of this process writes new machine code, or
# -1 when the process can not fork for a check.
#
# A fork copies no memory: parent and child share each page until one of them
# writes to it, so a write of the child to normal memory never reaches the
# parent. The JIT of Julia is the exception on Linux. It opens `/proc/self/mem`
# once, when it starts, and writes each new function through that handle. After
# a fork, the handle of the child still names the memory of the parent: code
# that the child compiles would go into the parent, and the child would have
# nothing at that place. So the child gives the handle its own memory before it
# does other work (`rc_in_fork`).
#
# A process can fork for a check when it has that handle (Linux, and a JIT that
# writes through `/proc/self/mem`) and one Julia thread (`--threads=1`): a
# thread that the child does not have could hold a lock at the fork, and a task
# for it would never run.
function rc_fork_handle()
    Sys.islinux() && RC_COPY_WAY[] === :auto || return Cint(-1)
    Threads.nthreads(:default) + Threads.nthreads(:interactive) == 1 || return Cint(-1)
    target = string("/proc/", getpid(), "/mem")
    for name in readdir("/proc/self/fd")
        link = try
            readlink(joinpath("/proc/self/fd", name))
        catch
            continue
        end
        link == target && return parse(Cint, name)
    end
    return Cint(-1)
end

# In a fork, first of all: give the handle of the JIT (`rc_fork_handle`) the
# memory of this process. The fork ends when it can not.
function rc_own_jit_memory!(handle::Cint)
    own = @ccall open("/proc/self/mem"::Cstring, (RC_O_RDWR | RC_O_SYNC | RC_O_CLOEXEC)::Cint; 0::Cint)::Cint
    (own >= 0 && ccall(:dup3, Cint, (Cint, Cint, Cint), own, handle, RC_O_CLOEXEC) == handle) ||
        ccall(:_exit, Cvoid, (Cint,), 3)
    ccall(:close, Cint, (Cint,), own)
    return nothing
end

const RC_PR_SET_PDEATHSIG = Cint(1)
const RC_SIGKILL = Culong(9)

# In a fork: end when the process `parent` that made it ends. A fork has work
# only for that process, and it holds a copy of its memory. The system ends
# the fork when the parent ends after this call, and a parent that ended
# before it is found by its number.
function rc_end_with_parent!(parent::Cint)
    @ccall prctl(RC_PR_SET_PDEATHSIG::Cint; RC_SIGKILL::Culong)::Cint
    ccall(:getppid, Cint, ()) == parent || ccall(:_exit, Cvoid, (Cint,), 4)
    return nothing
end

# The functions of this package that this process ran in the interpreter: the
# signature of each specialization with a code instance of the interpreter.
# The image of a program that takes files of changes holds the machine code of
# what a copy runs (`rc_warm`), so a copy of a process from that image has none.
function rc_interpreted()
    # The entry of the interpreter is no public symbol. A new function has no
    # machine code: in a process that does not compile, its call gives its code
    # instance that entry. A process that compiles has no interpreted function
    # to report.
    Base.JLOptions().compile_enabled == 3 || return String[]
    probe = Core.eval(Module(), :(probe() = nothing))
    Base.invokelatest(probe)
    interpreter = first(Base.specializations(only(methods(probe)))).cache.invoke
    found = String[]
    rc_each_live_method() do method
        Base.moduleroot(method.module) === @__MODULE__() || return nothing
        for mi in Base.specializations(method)
            mi isa Core.MethodInstance || continue
            ci = isdefined(mi, :cache) ? mi.cache : nothing
            while ci isa Core.CodeInstance
                if ci.invoke == interpreter
                    push!(found, string(mi.specTypes))
                    break
                end
                ci = isdefined(ci, :next) ? ci.next : nothing
            end
        end
        return nothing
    end
    return sort!(found)
end

# Write to `log` the line `rc: copy: interpreted <count>` and one line for each
# function of `rc_interpreted`. A copy does it with the check of a gate
# (`RC_REACH_CHECK`), and a gate reads the count.
function rc_report_interpreted(log::IO)
    found = rc_interpreted()
    println(log, "rc: copy: interpreted ", length(found), " functions of this package")
    for signature in found
        println(log, "rc: copy: interpreted: ", signature)
    end
    return nothing
end

# The options of Julia that put a process in the output mode: with one of them
# the process writes an image or a package file at its end, and
# `jl_generating_output` answers 1.
const RC_OUTPUT_OPTIONS = (:outputo, :outputbc, :outputunoptbc, :outputji, :outputasm)

# Whether the id of an object that this process makes depends on the output
# mode: with `--deterministic-object-ids=yes`, Julia gives such an object a
# fixed id in the output mode and an id from its address outside it. An object
# of an image has the id that the image stores, in each mode.
rc_has_deterministic_ids() = Base.JLOptions().deterministic_object_ids != 0

# In a copy: leave the output mode, and answer whether the copy left it. A copy
# writes no image. Code can ask for the mode (the workload of a package runs
# only in it), so an expression can give another result in the output mode
# than outside it. The results of an image come from a copy of a process
# outside the output mode (`rc_image_results`), and the trial of each process
# compares with them: so a copy evaluates outside the output mode, also the
# copy of a process that writes an image.
#
# A copy of a process with deterministic object ids stays in the output mode:
# outside it each object that the process made has another id, and each table
# by object id that the process filled before the copy (the queue of the apply,
# an `IdDict`) finds no key there. So a process that writes an image and
# compares with the results of an image runs with ids from addresses
# (`executable_next_image!`).
function rc_leave_output_mode!()
    rc_has_deterministic_ids() && return false
    for name in RC_OUTPUT_OPTIONS
        changes_set_option!(name, C_NULL)
    end
    return true
end

# Run `produce(io)` in a fork of the process, and answer the text that it wrote
# to `io`, or `nothing` when the fork ends with no answer. `handle` is the
# handle of the JIT (`rc_fork_handle`). What the fork prints goes to the file
# `output`: Julia keeps its own copies of the standard streams, so the streams
# of Julia are redirected, and the descriptors with them. The fork starts with
# the collector off: it does not have the threads of the collector, and it ends
# after its answer. A replay of the shown names turns the collector on
# (`rc_collect_in_copy!`), and so does each fork of a tree. The fork leaves through `_exit`: it never comes back
# into the caller, and it runs no exit hook of the process. The fork leaves the
# output mode when the ids of the objects allow it (`rc_leave_output_mode!`),
# and it ends with this process (`rc_end_with_parent!`).
function rc_in_fork(@nospecialize(produce), output::String, handle::Cint)
    pipe = zeros(Cint, 2)
    ccall(:pipe, Cint, (Ptr{Cint},), pipe) == 0 || error("rc: pipe: ", Libc.strerror())
    flush(stdout)
    flush(stderr)
    parent = ccall(:getpid, Cint, ())
    pid = ccall(:fork, Cint, ())
    if pid == 0
        rc_own_jit_memory!(handle)
        rc_end_with_parent!(parent)
        status = 1
        try
            GC.enable(false)
            # The copy evaluates expressions only to compare their results, and
            # it ends after its answer. Code that has no machine code runs in
            # the interpreter: a compile would be work for nothing. An
            # expression at the top level makes new closure types at each
            # evaluation, and each one would compile again.
            changes_set_option!(:compile_enabled, 3)
            rc_leave_output_mode!()
            ccall(:close, Cint, (Cint,), pipe[1])
            log = open(output, "w")
            redirect_stdout(log)
            redirect_stderr(log)
            try
                RC_IN_TREE[] && rc_collect_in_copy!()
                io = IOBuffer()
                produce(io)
                rc_write_all(pipe[2], String(take!(io)))
                status = 0
                RC_REACH_CHECK[] && rc_report_interpreted(log)
            catch e
                showerror(log, e, catch_backtrace())
            finally
                flush(log)
            end
        catch
        end
        ccall(:_exit, Cvoid, (Cint,), status)
    end
    ccall(:close, Cint, (Cint,), pipe[2])
    if pid < 0
        ccall(:close, Cint, (Cint,), pipe[1])
        return nothing
    end
    data = UInt8[]
    chunk = Vector{UInt8}(undef, 1 << 16)
    while true
        count = ccall(:read, Cssize_t, (Cint, Ptr{UInt8}, Csize_t), pipe[1], chunk, length(chunk))
        count < 0 && Libc.errno() == Libc.EINTR && continue
        count > 0 || break
        append!(data, view(chunk, 1:count))
    end
    ccall(:close, Cint, (Cint,), pipe[1])
    status = Ref{Cint}(0)
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
    return status[] == 0 ? String(data) : nothing
end

# Run `produce(io)`, a check of the apply, in a copy of the process, and answer
# what it wrote to `io`, or `nothing` when the copy failed. What the check
# prints goes to the file `output`.
function rc_in_copy(@nospecialize(produce), output::String)
    # The process of a check, in the way with new processes: a check answers
    # there.
    RC_CHECK_PROCESS[] === nothing || return rc_in_process(produce, output)
    handle = rc_fork_handle()
    handle < 0 && return rc_in_process(produce, output)
    answer = rc_in_fork(produce, output, handle)
    push!(RC_ANSWERS, answer)
    return answer
end

# ── a check in a process of its own ───────────────────────────────────────

# The way of a process that can not fork. The process of a check is a new one.
# It loads the program of the request from the stored copies, runs the same
# apply up to the same check, writes the answer, and exits. The apply changes
# nothing in the program before its checks end, so the new process reaches the
# state that the server has at that check. A check before it in the same apply
# takes the answer that the server got.

# The request of the apply that runs now, and the answers of its checks so far.
const RC_REQUEST = Ref{Union{Nothing, String}}(nothing)
const RC_ANSWERS = Union{Nothing, String}[]

# In the process of a check: the index of the check that it answers, the
# answers of the checks before it, and the file of its answer.
struct RcCheckProcess
    target::Int
    answers::Vector{Union{Nothing, String}}
    answer::String
end
const RC_CHECK_PROCESS = Ref{Union{Nothing, RcCheckProcess}}(nothing)

# Run `produce(io)`, a check of the apply, in a process of its own, and answer
# what it wrote to `io`, or `nothing` when the process failed. What the check
# prints goes to the file `output`.
function rc_in_process(produce, output::String)
    index = length(RC_ANSWERS) + 1
    check = RC_CHECK_PROCESS[]
    check === nothing || return rc_answer_check(produce, output, index, check)
    request = RC_REQUEST[]
    request === nothing && error("CompilerServer: a check outside an apply")
    dir = mktempdir()
    try
        for (i, answer) in enumerate(RC_ANSWERS)
            answer === nothing || write(joinpath(dir, "answer-$i"), answer)
        end
        answer_file = joinpath(dir, "answer")
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join(LOAD_PATH, Sys.iswindows() ? ';' : ':')
        env["JULIA_DEPOT_PATH"] = join(DEPOT_PATH, Sys.iswindows() ? ';' : ':')
        script = "using CompilerServer; CompilerServer.rc_check_main(ARGS)"
        cmd = `$(Base.julia_cmd()) --startup-file=no --project=$(something(Base.active_project(), "@.")) -e $script
               $request $index $dir $answer_file`
        ok = success(pipeline(setenv(cmd, env); stdout = devnull, stderr = devnull))
        answer = ok && isfile(answer_file) ? read(answer_file, String) : nothing
        push!(RC_ANSWERS, answer)
        return answer
    finally
        rm(dir; recursive = true, force = true)
    end
end

# In the process of a check: give a check before the target the answer of the
# server, and answer the target check, write it, and end the process.
function rc_answer_check(produce, output::String, index::Int, check::RcCheckProcess)
    if index < check.target
        answer = check.answers[index]
        push!(RC_ANSWERS, answer)
        return answer
    end
    status = 1
    try
        log = open(output, "w")
        redirect_stdout(log)
        redirect_stderr(log)
        try
            io = IOBuffer()
            produce(io)
            write(check.answer, take!(io))
            status = 0
        catch e
            showerror(log, e, catch_backtrace())
        finally
            flush(log)
        end
    catch
    end
    exit(status)
end

# The entry of the process of a check: `request index dir answer`.
function rc_check_main(args::Vector{String})
    request, index, dir, answer = args[1], parse(Int, args[2]), args[3], args[4]
    answers = Union{Nothing, String}[]
    for i in 1:(index - 1)
        file = joinpath(dir, "answer-$i")
        push!(answers, isfile(file) ? read(file, String) : nothing)
    end
    RC_CHECK_PROCESS[] = RcCheckProcess(index, answers, answer)
    rc_apply_request(request; keep_ledger = false)
    # The apply ended before the check: there is no answer.
    exit(2)
end

# Run the trial of the apply in a copy, and add to the queue of `evaluation`
# the change of each candidate that the trial names, and to its refusals the
# refusal of the check of the statement group. What the evaluations of the
# trial print goes to the file `log`: the apply prints the same for each
# change, and a candidate printed it in the whole build. The trial evaluates
# each change of the queue, so it runs for each apply that has one: an edit
# that can not be evaluated stops in the copy, and the process stays as it
# was (decision D4). Answer the error or the refusal that stopped the trial
# early, also for a trial that ends with no answer, or `nothing`.
function rc_replay!(evaluation::RcEvaluation, log::String)
    t0 = time()
    stopped = nothing
    candidates = rc_candidates(evaluation.items, evaluation.queue.order)
    RC_SHOWN_OUTPUT[] = string(log, ".shown")
    report = rc_in_copy(io -> rc_trial!(io, evaluation, candidates, false), log)
    report === nothing && return string("the trial ended with no answer, see ", log)
    # The evaluation of a change gave a name that the rule of the reach did
    # not touch: this trial left out candidates that can differ. The trial
    # runs again with each candidate.
    wide = findfirst(line -> startswith(line, "wide "), split(report, '\n'))
    if wide !== nothing
        println("rc: replay: the rule of the reach did not touch the name ", SubString(split(report, '\n')[wide], 6),
                ", which the evaluation of a change gave; the trial runs again with each candidate")
        RC_SHOWN_OUTPUT[] = string(log, ".whole.shown")
        report = rc_in_copy(io -> rc_trial!(io, evaluation, candidates, true), string(log, ".whole"))
        report === nothing && return string("the trial ended with no answer, see ", log, ".whole")
    end
    again = Tuple{Int, String}[]
    # With no line `bounded`, the trial ended the results of each form.
    RC_ENDED_RESULTS[] = nothing
    # The names of export lines that stay and the shown names that leave, by
    # the replay of the shown names of the trial (`rc_shown_start!`).
    kept, taken = RcShown[], RcShown[]
    for line in split(report, '\n'; keepempty = false)
        parts = split(line, ' '; limit = 3)
        if parts[1] == "differs"
            item = evaluation.items[parse(Int, parts[2])]
            how = parts[3][1]
            rc_enqueue!(evaluation.queue, rc_replay_change(item, how))
        elseif parts[1] == "again"
            push!(again, (parse(Int, parts[2]), String(parts[3])))
        elseif parts[1] == "keeps"
            push!(kept, rc_read_shown(SubString(line, 7)))
            println("rc: replay: shown names: ", SubString(line, 7), " stays, a statement shows it")
        elseif parts[1] == "takes"
            push!(taken, rc_read_shown(SubString(line, 7)))
            println("rc: replay: shown names: ", SubString(line, 7), " leaves, no statement shows it")
        elseif parts[1] == "replayed"
            numbers = split(line, ' ')
            println("rc: replay: shown names: the replay hid ", numbers[2], " names of export lines that leave and ",
                    numbers[3], " statement names of the same name; ", numbers[4], " names of export lines stay and ",
                    numbers[5], " statement names leave; ", numbers[6], " s")
        elseif parts[1] == "settled"
            numbers = split(line, ' ')
            println("rc: replay: shown names: the program shows the same names after the replay of its ", numbers[2],
                    " statement names; ", numbers[3], " s")
        elseif parts[1] == "early"
            item = evaluation.items[parse(Int, parts[2])]
            push!(evaluation.refusals, string(parts[3], " ", rc_where(item), " ", rc_what(item),
                                              ": its evaluation gives another result in a program that holds no method ",
                                              "and no name of what comes after it; only a whole build evaluates it at its ",
                                              "place in the load order"))
        elseif parts[1] == "ordered"
            numbers = split(line, ' ')
            println("rc: replay: ", numbers[2], " expressions of the edit were evaluated again with no method and no ",
                    "name of what comes after them (", numbers[4], " methods, ", numbers[6], " names), ", numbers[3],
                    " differ; ", numbers[5], " s")
        elseif parts[1] == "unordered"
            push!(evaluation.refusals, string("the check of the load order of the expressions of the edit failed: ",
                                              SubString(line, 11), "; see ", log))
        elseif parts[1] == "refuse"
            push!(evaluation.refusals, String(SubString(line, 8)))
        elseif parts[1] == "problem"
            println("rc: replay: ", SubString(line, 9))
        elseif parts[1] == "unreached"
            item = evaluation.items[parse(Int, parts[2])]
            println("rc: replay: REACH MISS: ", rc_where(item), " ", rc_what(item), " differs (", parts[3],
                    "), and the rule of the reach left it out")
        elseif parts[1] == "reach"
            numbers = split(line, ' '; limit = 6)
            println("rc: replay: reach: ", numbers[2] == "1" ? string("each candidate, because ", numbers[6]) :
                    string(numbers[3], " names touched, ", numbers[4], " candidates reached (", numbers[6], ")"),
                    RC_REACH_CHECK[] ? string("; the check compared ", numbers[5], " more") : "")
        elseif parts[1] == "stopped"
            stopped = String(SubString(line, 9))
            println("rc: replay: stopped: ", stopped)
        elseif parts[1] == "unrecorded"
            item = evaluation.items[parse(Int, parts[2])]
            println("rc: replay: RECORD MISS: ", rc_where(item), " ", rc_what(item), " differs (", parts[3],
                    "), and the record of the image spared it")
        elseif parts[1] == "record"
            numbers = split(line, ' '; limit = 8)
            println("rc: replay: record: ", numbers[5], " candidates spared of ", numbers[3], " with a record (",
                    numbers[4], " forms of the image are open), ", numbers[6], " entries touched, ", numbers[7], " s",
                    numbers[2] == "1" ? "" : string("; the rule ended: ", numbers[8]),
                    RC_RECORD_CHECK[] ? "; the check compared each spared candidate" : "")
        elseif parts[1] == "bounded"
            RC_ENDED_RESULTS[] = Set{UInt}()
        elseif parts[1] == "ended"
            push!(RC_ENDED_RESULTS[]::Set{UInt}, parse(UInt, parts[2]; base = 16))
        elseif parts[1] == "touched"
            println("rc: replay: record: touched, in ", parts[2], " candidates: ", parts[3])
        elseif parts[1] == "stored"
            item = evaluation.items[parse(Int, parts[2])]
            println("rc: replay: STORED MISS: ", rc_where(item), " ", rc_what(item),
                    " gives another result in this process than the results of the image hold")
        elseif parts[1] == "done"
            numbers = split(line, ' ')
            println("rc: replay: ", numbers[2], " candidates, ", numbers[3], " compared, ", numbers[7],
                    " moved, ", numbers[4], " differ; prints ", numbers[5], " s, trial ", numbers[6], " s, in all ",
                    round(time() - t0; digits = 2), " s; ", numbers[8], " results of the image",
                    RC_STORED_CHECK[] ? " (each one computed too, by the check)" : "")
        end
    end
    rc_settle_removals!(evaluation.names, kept, taken)
    stopped === nothing && isempty(evaluation.refusals) && rc_check_again!(evaluation, again, string(log, ".again"))
    return stopped
end

# ── the results of the image, by a process from it ──────────────────────────

# The results of the candidates of the program that this process holds, by
# the key of each form: the sources are the files `files`, read from their
# copies `copies`, which are the sources of the image of the process. A copy
# of the process evaluates the candidates (`rc_results!`), with its output in
# the file `log`. Answer the results, the count of the candidates and the
# seconds of the evaluations; or `nothing` when the process can not fork, or
# when its copy failed.
function rc_image_results(files::Vector{String}, roots::Vector{Vector{Symbol}}, copies::Vector{String}, log::String)
    handle = rc_fork_handle()
    handle < 0 && return nothing
    # The record of uses runs from here to the end of the copy, when Julia has
    # it: the copy inherits what this process compiles from here on, and the
    # queries of the inference of that code.
    recorder = rc_has_use_record() ? RcRecorder() : nothing
    rc_record_start!(recorder)
    candidates = RcCandidate[]
    report = try
        rc_warm()
        items, _ = rc_old_items(files, copies, eachindex(files))
        RC_LEDGER_CACHE[] = nothing
        queue = RcQueue(rc_load_order(files, roots, items, true))
        evaluation = RcEvaluation(items, roots, Set(files), queue, RcChange[], String[], nothing, RcMoved[], RcNameRemoval[])
        evaluation.whole_ledger = true
        candidates = rc_candidates(items, queue.order)
        rc_in_fork(io -> rc_results!(io, evaluation, candidates, recorder), log, handle)
    finally
        rc_record_stop!(recorder)
    end
    report === nothing && return nothing
    results = Dict{UInt, Tuple{UInt, UInt}}()
    record = String[]
    seconds = 0.0
    done = false
    for line in split(report, '\n'; keepempty = false)
        parts = split(line, ' ')
        if parts[1] == "result"
            results[parse(UInt, parts[2]; base = 16)] = (parse(UInt, parts[3]; base = 16), parse(UInt, parts[4]; base = 16))
        elseif parts[1] == "use"
            push!(record, String(SubString(line, 5)))
        elseif parts[1] == "problem"
            println("rc: results: ", SubString(line, 9))
        elseif parts[1] == "done"
            seconds = parse(Float64, parts[4])
            done = true
        end
    end
    done || return nothing
    return (results = results, record = record, candidates = length(candidates), seconds = seconds)
end
