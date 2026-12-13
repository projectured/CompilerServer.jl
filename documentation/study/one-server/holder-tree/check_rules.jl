# A check of the rules of the list of the stop (`stop.jl`), in one process.
#
# The first part makes a change of a small program and computes the list with `compute_stop`. The
# program has a changed function in a recursion group, a changed function that stores an exception
# type, and a changed function with a plain result. The change gives each one an equal body, as a
# change of the sample does.
#
# The second part checks each rule alone, on data that the check makes: the recursion group, the
# edge that names an instance, the exception, a quiet member, a callee with no code, and a
# generator of its own.
#
# The third part checks the compare of a refined result as an object (N5 of the audit).
#
# Run it with the Julia of the branch `current-code`, whose compiler stores a trace and gives a
# caller of the current world the current code, as the stop needs:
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

instance(f) = Base.method_instance(f, Tuple{Int})

function describe(stop::Stop, mi::Core.MethodInstance)
    return mi in stop.list ? "list" : mi in stop.kept ? "kept" : haskey(stop.cone, mi) ? "cone" : "outside"
end

recursion_a(3), calls_throws(2), calls_plain(1)
const WORLD = Base.get_world_counter()
const OLD_THROWS = instance(throws)
const OLD_PLAIN = instance(plain)
const CHANGED = Base.IdSet{Any}(Any[which(recursion_a, (Int,)), which(throws, (Int,)), which(plain, (Int,))])

@noinline recursion_a(x::Int) = (nothing; x > 0 ? recursion_b(x - 1) + 1 : 0)
@noinline throws(x::Int) = (nothing; x > 0 ? x : throw(ArgumentError("not positive")))
@noinline plain(x::Int) = (nothing; x + 1)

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
    # makes quiet code a member, and the count of quiet code goes down for each one.
    check("no rule reaches the caller of a changed function with a plain result ($(describe(stop, caller_of_plain)), " *
          "stop_in_no_image = $(stop.counts["stop_in_no_image"]))",
          stop.counts["stop_in_no_image"] == 1 && !any(note -> endswith(note, string(caller_of_plain)), stop.notes))
    check("no method instance of the cone has no trace (stop_no_trace = $(stop.counts["stop_no_trace"]))",
          stop.counts["stop_no_trace"] == 0)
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

struct OwnGenerator
    inner::Any
end

let m = which(generated_plain, (Int,))
    check("D4: a standard generator is not one of its own", !has_own_generator(m))
    check("D4: a method with no generator has none of its own", !has_own_generator(which(plain, (Int,))))
    standard = m.generator
    try
        setfield!(m, :generator, OwnGenerator(standard))
        check("D4: a generator of another type is one of its own", has_own_generator(m))
    catch failure
        println("not checked: D4 with a generator of its own: ", sprint(showerror, failure))
    finally
        setfield!(m, :generator, standard)
    end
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

println(FAILED[] == 0 ? "each check passes" : "$(FAILED[]) checks fail")
exit(FAILED[] == 0 ? 0 : 1)
