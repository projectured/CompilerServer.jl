# A check of the rules of the list of the stop (`stop.jl`), in one process.
#
# The first part makes a change of a small program and computes the list with `compute_stop`. The
# program has a changed function in a recursion group, a changed function that stores an exception
# type, and a changed function with a plain result. It has generated functions that call the
# changed function with a plain result, and callers that hold a frame of a generated function
# with a constant argument. The change gives each changed function an equal body, as a change of
# the sample does, and it changes a macro of two generated bodies.
#
# The second part checks each rule alone, on data that the check makes: the recursion group, the
# edge that names an instance, the exception, a quiet member, a callee with no code, the
# generators, and the new code of a file that names a member with no jump (N6). It also checks the
# compare of two results of a run of a generator.
#
# The third part checks the compare of a refined result as an object (N5 of the audit).
#
# Run it with the Julia of the branch `generated-bodies`, whose compiler stores a trace with the
# results of the runs of the generators, and gives a caller of the current world the current
# code, as the stop needs:
#     julia --startup-file=no check_rules.jl

include(joinpath(@__DIR__, "stop.jl"))

const FAILED = Ref(0)

function check(what::String, passed::Bool)
    println(passed ? "pass  " : "FAIL  ", what)
    passed || (FAILED[] += 1)
    return nothing
end

# ── a change of a small program ─────────────────────────────────────────────

@noinline recursion_a(x::Int) = x > 0 ? recursion_b(x - 1) + 1 : 0
@noinline recursion_b(x::Int) = x > 0 ? recursion_a(x - 1) + 2 : 0
@noinline throws(x::Int) = x > 0 ? x : throw(ArgumentError("not positive"))
@noinline calls_throws(x::Int) = throws(x) + 1
@noinline plain(x::Int) = x + 1
@noinline calls_plain(x::Int) = plain(x) * 2
# D6: the generated bodies of `generated_caller` and `generated_scaled` call the changed `plain`.
# The generated bodies of `generated_apart` and `generated_scaled_apart` call no changed function,
# and `calls_generated_copy` and `calls_scaled_copy` hold a frame of one of them with a constant
# argument. The bodies of `generated_scaled` and `generated_scaled_apart` use the macro
# `@check_scale`, which the change gives another result. The effect of `count_call` stops a run at
# compile time.
const CALLS = Ref(0)
@noinline count_call(x::Int) = (CALLS[] += 1; x)
macro check_scale()
    return 1
end
@generated generated_caller(x) = :(plain(x) + 1)
@generated generated_apart(x) = :(count_call(x) + 1)
@noinline calls_generated_copy(y::Int) = generated_apart(1) + plain(y)
@generated generated_scaled(x) = :(plain(x) * @check_scale())
@generated generated_scaled_apart(x) = :(count_call(x) * @check_scale())
@noinline calls_scaled_copy(y::Int) = generated_scaled_apart(1) + plain(y)

instance(f) = Base.method_instance(f, Tuple{Int})

function describe(stop::Stop, mi::Core.MethodInstance)
    return mi in stop.list ? "list" : mi in stop.kept ? "kept" : haskey(stop.cone, mi) ? "cone" : "outside"
end

# Whether a note of `stop` says that a rule put `mi` into the list for the reason `key`, with the
# method instance `read` of an entry of the trace.
function has_rule_note(stop::Stop, key::String, mi::Core.MethodInstance, read::Core.MethodInstance)
    return string("rule\t", key, "\t", mi, "\t", read) in stop.notes
end

# Whether a note of `stop` names `mi` as a member that a rule of the generators put into the list.
function has_generator_note(stop::Stop, mi::Core.MethodInstance)
    for note in stop.notes
        startswith(note, "rule\tstop_generator") && occursin(string("\t", mi, "\t"), note) && return true
    end
    return false
end

recursion_a(3), calls_throws(2), calls_plain(1), generated_caller(1), calls_generated_copy(1)
generated_scaled(1), calls_scaled_copy(1)
const WORLD = Base.get_world_counter()
const OLD_THROWS = instance(throws)
const OLD_PLAIN = instance(plain)
const CHANGED = Base.IdSet{Any}(Any[which(recursion_a, (Int,)), which(throws, (Int,)), which(plain, (Int,)),
                                    only(methods(var"@check_scale"))])

@noinline recursion_a(x::Int) = (nothing; x > 0 ? recursion_b(x - 1) + 1 : 0)
@noinline throws(x::Int) = (nothing; x > 0 ? x : throw(ArgumentError("not positive")))
@noinline plain(x::Int) = (nothing; x + 1)
macro check_scale()
    return 100
end

let stop = compute_stop(WORLD, CHANGED)
    println("counts: ", join((string(key, "=", stop.counts[key]) for key in sort!(collect(keys(stop.counts)))), " "))
    for note in stop.notes
        println("note: ", note)
    end
    b, caller_of_throws, caller_of_plain = instance(recursion_b), instance(calls_throws), instance(calls_plain)
    check("the caller in the recursion group of a changed function is in the list ($(describe(stop, b)))", b in stop.list)
    check("the recursion group is found (stop_recursion_groups = $(stop.counts["stop_recursion_groups"]))",
          stop.counts["stop_recursion_groups"] >= 1)
    check("the caller of a changed function that stores an exception type is in the list " *
          "($(describe(stop, caller_of_throws)), stop_exception = $(stop.counts["stop_exception"]))",
          caller_of_throws in stop.list && stop.counts["stop_exception"] >= 1)
    # In one process no code is in an image, so each caller is in the list as quiet code. A rule
    # makes quiet code a member, and the count of quiet code goes down for each one. The quiet code
    # is the caller of `plain`, and the two members whose generators give the same body.
    check("no rule reaches the caller of a changed function with a plain result ($(describe(stop, caller_of_plain)), " *
          "stop_in_no_image = $(stop.counts["stop_in_no_image"]))",
          stop.counts["stop_in_no_image"] == 3 && !any(note -> endswith(note, string(caller_of_plain)), stop.notes))
    check("no method instance of the cone has no trace (stop_no_trace = $(stop.counts["stop_no_trace"]))",
          stop.counts["stop_no_trace"] == 0)
    check("D6: each generated method instance of the cone has the body of its own instance " *
          "(stop_generator = $(stop.counts["stop_generator"]))", stop.counts["stop_generator"] == 0)
    check("D6: the rule keeps a generated method instance of the cone whose generator gives the same body " *
          "($(describe(stop, instance(generated_caller))))", !has_generator_note(stop, instance(generated_caller)))
    check("D6: a generated method instance of the cone whose generator gives another body is in the list",
          has_rule_note(stop, "stop_generator_body", instance(generated_scaled), instance(generated_scaled)))
    check("D6: generated method instances outside the cone stay outside",
          !haskey(stop.cone, instance(generated_apart)) && !haskey(stop.cone, instance(generated_scaled_apart)))
    check("D6: the rule keeps a member with a frame of a generated instance whose generator gives the same body " *
          "($(describe(stop, instance(calls_generated_copy))))", !has_generator_note(stop, instance(calls_generated_copy)))
    check("D6: a member with a frame of a generated instance whose generator gives another body is in the list",
          has_rule_note(stop, "stop_generator_body", instance(calls_scaled_copy), instance(generated_scaled_apart)))
    check("D6: the counts of the rule (stop_generator_body = $(stop.counts["stop_generator_body"]), " *
          "stop_generator_limit = $(stop.counts["stop_generator_limit"]), " *
          "stop_generator_runs = $(stop.counts["stop_generator_runs"]))",
          stop.counts["stop_generator_body"] == 2 && stop.counts["stop_generator_limit"] == 0 &&
          stop.counts["stop_generator_runs"] == 4)
end

# ── each rule alone ─────────────────────────────────────────────────────────

for name in (:unit_1, :unit_2, :unit_3, :unit_4, :unit_5, :unit_6, :unit_7, :unit_8, :unit_9, :unit_10, :unit_11,
             :unit_12, :unit_13, :unit_14)
    @eval @noinline $name(x::Int) = x
end

function make_work(members::Vector{Any}, quiet::Vector{Any})
    counts = Dict{String, Int}()
    for key in STOP_REASONS
        counts[key] = 0
    end
    work = ListWork(Base.IdSet{Any}(members), Base.IdSet{Any}(), copy(members), counts, String[])
    for mi in quiet
        push!(work.list, mi)
        push!(work.quiet, mi)
        counts["stop_in_no_image"] += 1
    end
    return work
end

make_data() = RuleData(Base.IdDict{Any, Vector{Core.CodeInstance}}(), Base.IdDict{Any, Vector{Core.CodeInstance}}(),
                       Base.IdDict{Any, Vector{Core.MethodInstance}}(), Base.IdDict{Any, Vector{Core.MethodInstance}}(),
                       Base.IdDict{Any, Vector{Core.MethodInstance}}(), Base.IdDict{Any, Vector{Any}}())

let u = [instance(getfield(Main, Symbol("unit_", i))) for i in 1:14]
    code_of_throws = first(list_code(OLD_THROWS, UInt(0), true))
    code_of_plain = first(list_code(OLD_PLAIN, UInt(0), true))
    data = make_data()
    # N1: a group of 1 and 2, with 1 a member
    group = Any[u[1], u[2]]
    data.group_of[u[1]] = group
    data.group_of[u[2]] = group
    # N2: 4 names the member 3 as an instance
    data.named[u[3]] = [u[4]]
    # D1: 5 stores an exception type, and 6 calls it; 7 stores none, and 8 calls it
    data.cone[u[5]] = Core.CodeInstance[code_of_throws]
    data.callers[u[5]] = [u[6]]
    data.cone[u[7]] = Core.CodeInstance[code_of_plain]
    data.callers[u[7]] = [u[8]]
    println("exception types: ", code_of_throws.exctype, ", ", code_of_plain.exctype)
    # the copy: 9 is quiet and holds a copy of the member 1; 11 is quiet and names 12 as an instance
    data.copiers[u[1]] = [u[9]]
    data.named[u[11]] = [u[12]]
    work = make_work(Any[u[1], u[3], u[5], u[7]], Any[u[9], u[11]])
    add_by_rules!(work, data)
    check("N1: the other method instance of a group with a member goes into the list", u[2] in work.list)
    check("N2: a method instance that names a member as an instance goes into the list", u[4] in work.list)
    check("D1: a caller of a member that stores an exception type goes into the list", u[6] in work.list)
    check("D1: a caller of a member that stores no exception type stays out of the list", !(u[8] in work.list))
    check("a quiet member that a rule reaches starts its rules", u[9] in work.list && !(u[9] in work.quiet))
    check("a quiet member that no rule reaches stays quiet and starts no rule", u[11] in work.quiet && !(u[12] in work.list))
    check("the counts of the rules (recursion $(work.counts["stop_recursion"]), instance edge $(work.counts["stop_instance_edge"]), " *
          "exception $(work.counts["stop_exception"]), copy $(work.counts["stop_copy"]), quiet $(work.counts["stop_in_no_image"]))",
          work.counts["stop_recursion"] == 1 && work.counts["stop_instance_edge"] == 1 && work.counts["stop_exception"] == 1 &&
          work.counts["stop_copy"] == 1 && work.counts["stop_in_no_image"] == 1)
    # D2: 13 names an instance of a changed method that has no code from before the change
    changed = Base.IdSet{Any}(Any[u[14].def])
    callers = Base.IdDict{Any, Vector{Core.MethodInstance}}(u[14] => [u[13]])
    old_codes = Base.IdDict{Any, Vector{Core.CodeInstance}}()
    check("D2: a caller of an instance of a changed method with no code goes into the list",
          u[13] in find_no_code_callers(callers, changed, old_codes))
    old_codes[u[14]] = Core.CodeInstance[code_of_plain]
    check("D2: a caller of an instance of a changed method with code stays out", isempty(find_no_code_callers(callers, changed, old_codes)))
end

@generated generated_plain(x) = :(x + 1)

check("D6: a method with a generator has one", has_generator(which(generated_plain, (Int,))))
check("D6: a method with no generator has none", !has_generator(which(plain, (Int,))))
check("D6: the definition of a method instance of a thunk has none", !has_generator(Main))

# ── the rule of the generators on data that the check makes ─────────────────

make_runs() = GeneratorRuns(Base.IdDict{Any, Any}(), Base.IdDict{Any, Any}(), 0, UInt64(0))
make_trace(reads::Base.Compiler.GeneratedRead...) = Base.Compiler.ReadTrace(Core.svec(), Core.svec(), Core.svec(reads...))

let mi = instance(generated_plain), world = Base.get_world_counter()
    body = Base.Compiler.get_staged(mi, world)
    same = Base.Compiler.GeneratedRead(mi, Base.Compiler.READ_BODY, Base.Compiler.get_staged(mi, world))
    other = copy(body)
    other.code[1] = nothing
    check("D6: a member with a generator and no body of its own instance has no own body",
          !has_own_body(make_trace(), mi) && has_own_body(make_trace(same), mi))
    runs = make_runs()
    check("D6: an entry with the same body gives no reason", find_generator_reason(runs, make_trace(same)) == ("", nothing))
    check("D6: an entry with another body gives the reason of the body",
          find_generator_reason(runs, make_trace(Base.Compiler.GeneratedRead(mi, Base.Compiler.READ_BODY, other))) ==
          ("stop_generator_body", mi))
    check("D6: an entry of a run that gave no body, against a body, gives the reason of the body",
          find_generator_reason(runs, make_trace(Base.Compiler.GeneratedRead(mi, Base.Compiler.READ_BODY, nothing))) ==
          ("stop_generator_body", mi))
    check("D6: an entry of the limit method with the method that the run gives gives no reason",
          find_generator_reason(runs, make_trace(Base.Compiler.GeneratedRead(mi, Base.Compiler.READ_LIMIT_METHOD, nothing))) ==
          ("", nothing))
    check("D6: an entry of the limit method with another method gives the reason of the limit",
          find_generator_reason(runs, make_trace(Base.Compiler.GeneratedRead(mi, Base.Compiler.READ_LIMIT_METHOD,
                                                                             which(plain, (Int,))))) ==
          ("stop_generator_limit", mi))
    check("D6: the stop runs the generator of a method instance once (stop_generator_runs = $(runs.count))", runs.count == 1)
end

# ── the compare of two results of a run of a generator ──────────────────────

@generated function generated_loop(x)
    quote
        s = 0
        for i in 1:3
            s += x * @check_scale()
        end
        s
    end
end
@generated generated_array(x) = :(x, $([1, 2, 3]))
@generated generated_copied(x) = :(x, :(a + b))
@generated generated_quoted(x) = :(x, $(QuoteNode(:(a + b))))

# The statement of `body` with the head `head`, or `nothing`.
function find_statement(body::Core.CodeInfo, head::Symbol)
    for statement in body.code
        statement isa Expr && statement.head === head && return statement
    end
    return nothing
end

let world = Base.get_world_counter()
    run_twice(f) = (Base.Compiler.get_staged(instance(f), world), Base.Compiler.get_staged(instance(f), world))
    first_run, second_run = run_twice(generated_loop)
    check("compare: two runs of one generator give the same body", first_run !== second_run && is_same_body(first_run, second_run))
    other = copy(first_run)
    other.code[1] = nothing
    check("compare: a body with another statement is not the same", !is_same_body(first_run, other))
    check("compare: a body with an array in a statement is not the same", !is_same_body(run_twice(generated_array)...))
    copied_first, copied_second = run_twice(generated_copied)
    a, b = find_statement(copied_first, :copyast), find_statement(copied_second, :copyast)
    check("compare: the expressions under a :copyast of two runs are two objects",
          a !== nothing && b !== nothing && a.args[1].value !== b.args[1].value)
    check("compare: an expression under a :copyast compares part by part", is_same_body(copied_first, copied_second))
    check("compare: an expression that the generator puts in as a value is not the same",
          !is_same_body(run_twice(generated_quoted)...))
    check("compare: nothing is not the same as a body", !is_same_body(nothing, first_run) && !is_same_body(first_run, nothing))
    check("compare: nothing is the same as nothing", is_same_body(nothing, nothing))
    flag = copy(first_run)
    flag.has_image_globalref = !first_run.has_image_globalref
    check("compare: a body that differs only in the field has_image_globalref is the same", is_same_body(first_run, flag))
    check("compare: a DebugInfo is immutable, so === compares its fields", !ismutabletype(Core.DebugInfo))
end

# ── the new code of a file that names a member with no jump (N6) ────────────

for name in (:file_1, :file_2, :file_3, :file_4, :file_5, :file_6, :file_7)
    @eval @noinline $name(x::Int) = x
end

# A code instance of `mi` that is valid from this world on, with the edges `edges`.
make_code(mi::Core.MethodInstance, edges::Core.SimpleVector) =
    Core.CodeInstance(mi, nothing, Any, Any, nothing, nothing, zero(Int32), Base.get_world_counter(), OPEN, zero(UInt32),
                      Base.Compiler.NULL_ANALYSIS_RESULTS, nothing, edges)

# The same, in the cache of `mi`, so that `find_valid_code` finds it.
function make_cached_code(mi::Core.MethodInstance, edges::Core.SimpleVector)
    code = make_code(mi, edges)
    ccall(:jl_mi_cache_insert, Cvoid, (Any, Any), mi, code)
    return code
end

let f = [instance(getfield(Main, Symbol("file_", i))) for i in 1:7]
    # 1 and 2 are members with old machine code. 1 takes no jump. The new code of 2 names 1, and
    # 6 is a kept caller of 2.
    old_of_1 = make_code(f[1], Core.svec())
    names_instance = make_cached_code(f[2], Core.svec(f[1]))
    names_code = make_code(f[3], Core.svec(old_of_1))
    names_other = make_code(f[4], Core.svec(f[5]))
    kept_code = make_cached_code(f[6], Core.svec())
    names_second = make_code(f[7], Core.svec(f[2]))
    counts = Dict{String, Int}()
    stop = Stop(Base.get_world_counter(), Base.IdSet{Any}(), Base.IdDict{Any, Vector{Core.CodeInstance}}(f[6] => [kept_code]),
                Base.IdDict{Any, Vector{Core.CodeInstance}}(f[1] => [old_of_1], f[2] => [make_code(f[2], Core.svec())]),
                Base.IdSet{Any}(Any[f[1], f[2]]), Base.IdSet{Any}(Any[f[6]]),
                Base.IdDict{Any, Vector{Core.MethodInstance}}(f[2] => [f[6]]),
                Base.IdDict{Any, UInt}(kept_code => Base.get_world_counter()), counts, String[], Base.IdDict{Any, Any}(),
                Method[])
    internal = Any[names_instance, names_code, names_other, names_second, "an item that is no code instance"]
    end_file_code!(stop, internal, Core.MethodInstance[])
    check("N6: with no member with no jump, no code of the file ends (stop_file_code_ended = $(counts["stop_file_code_ended"]))",
          counts["stop_file_code_ended"] == 0 && names_instance.max_world == OPEN)
    end_file_code!(stop, internal, [f[1]])
    check("N6: a code instance of the file that names a member with no jump as an instance ends", names_instance.max_world != OPEN)
    check("N6: a code instance of the file that names a code instance of that member ends", names_code.max_world != OPEN)
    check("N6: a code instance of the file that names no such member stays valid", names_other.max_world == OPEN)
    check("N6: a member whose new code ended is a member with no jump: its kept caller ends again",
          !(f[6] in stop.kept) && kept_code.max_world != OPEN)
    check("N6: the code of the file that names that member ends too", names_second.max_world != OPEN)
    check("N6: the counts (stop_file_code_ended = $(counts["stop_file_code_ended"]), " *
          "stop_no_jump_again = $(counts["stop_no_jump_again"]))",
          counts["stop_file_code_ended"] == 3 && counts["stop_no_jump_again"] == 1)
end

# ── the refined result as an object (N5) ────────────────────────────────────

struct TwoFields
    a::Int
    b::Any
end

make_partial(fields::Vector{Any}) = Core._PartialStruct(TwoFields, Union{Nothing, Bool}[nothing, nothing], fields)

let lattice = Base.Compiler.fallback_ipo_lattice
    constant = make_partial(Any[Int, Core.Const(nothing)])
    plain_field = make_partial(Any[Int, Nothing])
    copy_of_constant = make_partial(Any[Int, Core.Const(nothing)])
    check("N5: two partial structs with Const(nothing) and Nothing in a field are equal as lattice elements",
          Base.Compiler.is_lattice_equal(lattice, constant, plain_field))
    check("N5: the compare of objects refuses them", !is_same_object_tree(constant, plain_field))
    check("N5: the compare of objects accepts two partial structs with the same fields in two vectors",
          constant !== copy_of_constant && is_same_object_tree(constant, copy_of_constant))
    check("N5: the compare of objects refuses two constants of two vectors with equal elements",
          !is_same_object_tree(Core.Const([1]), Core.Const([1])))
end

# Two inference runs of an equal body store two refined results: the compare must accept them.
@noinline gives_partial(x::Int) = (1, x)
gives_partial(1)
const OLD_PARTIAL = first(list_code(instance(gives_partial), UInt(0), true))
@noinline gives_partial(x::Int) = (nothing; (1, x))
gives_partial(1)
const NEW_PARTIAL = first(list_code(instance(gives_partial), UInt(0), true))

check("N5: the stored result of `(1, x)` is a partial struct ($(get_refined_kind(OLD_PARTIAL)))",
      get_refined_kind(OLD_PARTIAL) == "stop_refined_partial_struct")
check("N5: two inference runs of an equal body give the same refined result",
      OLD_PARTIAL !== NEW_PARTIAL && isempty(find_summary_difference(OLD_PARTIAL, NEW_PARTIAL)))

# ── the form of the entry (N3) ──────────────────────────────────────────────

# A boxed result and four arguments that need a box: the entry takes the form `args`. The second
# method has an equal signature and a type parameter, which the method instance of the old types
# needs at run time (the probe `equal-summary/trace/call_form_probe.jl`).
@noinline form_args(@nospecialize(x::Vector), @nospecialize(a), @nospecialize(b), @nospecialize(c)) = x
precompile(form_args, (Vector, Any, Any, Any))
const FORM_OLD_INSTANCE = Base.method_instance(form_args, Tuple{Vector, Any, Any, Any})
const FORM_OLD = first(list_code(FORM_OLD_INSTANCE, UInt(0), true))
@noinline form_args(@nospecialize(x::Vector{T}), @nospecialize(a), @nospecialize(b), @nospecialize(c)) where {T} = x
const FORM_NEW_INSTANCE = find_new_instance(Base.IdDict{Any, Any}(), FORM_OLD_INSTANCE)
const FORM_NEW = Base.Compiler.typeinf_ext_toplevel(Base.Compiler.NativeInterpreter(), FORM_NEW_INSTANCE,
                                                    Base.Compiler.SOURCE_MODE_ABI)
invoke(form_args, Tuple{Vector, Any, Any, Any}, Any[1], 1, 2, 3)
const FORM_RUN = find_valid_code(FORM_NEW_INSTANCE)

# An equal signature with no type parameter, before and after the change: the same form.
@noinline form_same(x::Int) = x + 1
form_same(1)
const SAME_OLD = first(list_code(instance(form_same), UInt(0), true))
@noinline form_same(x::Int) = (nothing; x + 1)
form_same(1)
const SAME_NEW = first(list_code(instance(form_same), UInt(0), true))

check("N3: the old entry takes the form args ($(get_entry_form(FORM_OLD)), flags $(FORM_OLD.flags))",
      get_entry_form(FORM_OLD) === :args && (FORM_OLD.flags & 0x1) == 0)
check("N3: the new instance for the old types is of the new method ($(FORM_NEW_INSTANCE.sparam_vals))",
      FORM_NEW_INSTANCE !== FORM_OLD_INSTANCE && FORM_NEW_INSTANCE.def !== FORM_OLD_INSTANCE.def)
check("N3: the old instance needs no type parameter, and the new one needs one",
      !needs_type_parameters(FORM_OLD_INSTANCE) && needs_type_parameters(FORM_NEW_INSTANCE))
check("N3: the types of the arguments are the same object",
      get_call_types(FORM_OLD) === get_call_types(FORM_NEW))
check("N3: the compare finds the other form of the code of inference ($(find_form_difference(FORM_OLD, FORM_NEW)))",
      !isempty(find_form_difference(FORM_OLD, FORM_NEW)))
check("N3: the compare finds the other form of the code that a run compiled " *
      "($(FORM_RUN === nothing ? "no code" : string(get_entry_form(FORM_RUN), ", ", find_form_difference(FORM_OLD, FORM_RUN))))",
      FORM_RUN === nothing || !isempty(find_form_difference(FORM_OLD, FORM_RUN)))
check("N3: two code instances of an equal signature with no type parameter have the same form " *
      "($(get_entry_form(SAME_OLD)), $(get_entry_form(SAME_NEW)))",
      SAME_OLD !== SAME_NEW && isempty(find_form_difference(SAME_OLD, SAME_NEW)))

println(FAILED[] == 0 ? "each check passes" : "$(FAILED[]) checks fail")
exit(FAILED[] == 0 ? 0 : 1)
