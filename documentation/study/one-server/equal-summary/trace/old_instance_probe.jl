# A probe of the audit of the reads (README.md, "The audit: each place that reads a callee", door
# D3). Does kept code run the old body of a changed method, when the old method instance has no
# machine code at the change? Each case has a callee, whose body the probe replaces, and a caller
# that names the callee. The old callee makes the caller return 2, the new callee 200. No callee
# has a constant result, and the probe shows that the summary of the new code is equal to the
# summary of the old code. After the change, the mode `keep` makes the ended code of the caller
# valid again, as `keep!` of `holder-tree/stop.jl` does. The mode `stock` does not. The probe writes
# no jump.
#
# The mode `forward` is the mode `keep` with a forward: before the call, each valid old code
# instance of the callee that has no machine code gets the machine code of new code for the same
# types (`forward!`). Does the kept caller then run the new body?
#
# After the call of the caller, each mode also calls the runtime with each old method instance of
# the callee (`jl_invoke`), as machine code does that holds the method instance.
#
# The case `second` comes last. Its callee calls a second function, and a second change gives that
# function a new body. The second change ends the old code of the callee. In the mode `forward`,
# the probe writes a jump at each old entry of the instance of the new callee, as `write_jumps!` of
# `holder-tree/stop.jl` does, and the rule of decision 7 of the plan of the doors: the ended code of
# the old method instance becomes valid again and leads to the new code (`hold_old_code!`). The
# second argument `without-rule` leaves the rule out. Run the probe with the Julia of the branch
# read-trace:
#
#   julia --startup-file=no old_instance_probe.jl stock
#   julia --startup-file=no old_instance_probe.jl keep
#   julia --startup-file=no old_instance_probe.jl forward
#   julia --startup-file=no old_instance_probe.jl forward without-rule
#
# The mode `julia` is for the Julia of the branch current-code, in which a call of a world runs the
# code of the method in its place. It is the mode `keep` with a jump at each old entry of the
# callee, as `write_jumps!` of `holder-tree/stop.jl` writes them, and no forward. The cases `copy`
# and `nospecialize` run in each mode. The mode `julia` also calls the caller of the case `later`
# in the world before the change, and gives the time of one call through the rule:
#
#   julia --startup-file=no old_instance_probe.jl julia

# 1. ran: the caller and the callee ran before the change, so both have machine code.
@noinline callee_ran(x::Int) = x
caller_ran(x::Int) = callee_ran(x) * 2

# 2. dispatch: the types of the call do not give the type parameter of the callee, so the call goes
#    through dispatch. The caller names the callee in its edges. Both ran before the change.
@noinline callee_dispatch(x::T) where {T} = x isa Int ? x : 0
caller_dispatch(r::Base.RefValue{Any}) = callee_dispatch(r[]) * 2

# 3. compiled: the caller ran before the change, and the call did not. The callee has machine code
#    all the same: the compile of a caller also compiles each callee that it calls directly
#    (`add_codeinsts_to_jit!`).
@noinline callee_compiled(x::Int) = x
caller_compiled(run::Bool, x::Int) = run ? callee_compiled(x) * 2 : 0

# 4. later: inference stored the code of the caller with its source, and nothing compiled the caller
#    or the callee before the change.
@noinline callee_later(x::Int) = x
caller_later(x::Int) = callee_later(x) * 2

# 5. second: as `later`, and the callee calls a second function directly. The old second function
#    and the old callee make the caller return 2. A new callee multiplies by 100, and a new second
#    function by 10.
@noinline second(x::Int) = x
@noinline callee_second(x::Int) = second(x)
caller_second(x::Int) = callee_second(x) * 2

# 6. copy: the caller calls a member directly, and the code of the member holds a copy of the
#    callee. The change ends the code of the member, and its method stays. Inference stored the code
#    of the caller and of the member with their source, and nothing compiled them before the change.
callee_copy(x::Int) = x
member_copy(x::Int) = callee_copy(x) * 2
caller_copy(x::Int) = @noinline member_copy(x)

# 7. nospecialize: the signature of the callee is not concrete, as the signatures of the members
#    that stopped T4 of the plan of the doors. Inference stored the code of the caller with its
#    source, and nothing compiled the caller or the callee before the change.
@noinline callee_nospecialize(@nospecialize(x)) = x isa Int ? x : 0
caller_nospecialize(x::Int) = callee_nospecialize(x) * 2

const OPEN = typemax(UInt)

function has_source(ci::Core.CodeInstance)
    isdefined(ci, :inferred) || return false
    inferred = ci.inferred
    return inferred isa String || inferred isa Core.CodeInfo
end

function list_code(mi::Core.MethodInstance)
    found = Core.CodeInstance[]
    isdefined(mi, :cache) || return found
    ci = mi.cache
    while true
        ci.owner === nothing && push!(found, ci)
        isdefined(ci, :next) || return found
        ci = ci.next
    end
end

function describe_code(ci::Core.CodeInstance)
    return string(ci.max_world == OPEN ? "valid" : "ended", UInt(getfield(ci, :specptr)) != 0 ? ", machine code" : ", no machine code",
                  has_source(ci) ? ", source" : ", no source")
end

function describe_instances(method::Method)
    lines = String[]
    for mi in Base.specializations(method)
        codes = list_code(mi)
        states = isempty(codes) ? "no code instance" : join(map(describe_code, codes), "; ")
        push!(lines, string("      ", mi.specTypes, ": ", states))
    end
    return isempty(lines) ? "      no method instance" : join(lines, '\n')
end

# How the code of the caller names the callee: the `:invoke` statements of its source with the kind
# of their first argument, the calls through dispatch, and the kind of each edge.
function describe_names(caller::Core.MethodInstance, callee::Method)
    source = only(Base.code_typed_by_type(Tuple{caller.specTypes.parameters...}; optimize = true))[1]
    lines = String[]
    for statement in source.code
        statement isa Expr || continue
        if statement.head === :invoke
            target = statement.args[1]
            mi = target isa Core.CodeInstance ? Base.get_ci_mi(target) : target
            mi.def === callee || continue
            push!(lines, string("      statement: a direct call, with a ", target isa Core.CodeInstance ? "code instance" : "method instance",
                                " of ", mi.specTypes))
        elseif statement.head === :call && occursin(string(callee.name), string(statement.args[1]))
            push!(lines, "      statement: a call through dispatch")
        end
    end
    for ci in list_code(caller)
        isdefined(ci, :edges) || continue
        for edge in ci.edges
            mi = edge isa Core.CodeInstance ? Base.get_ci_mi(edge) : edge
            (mi isa Core.MethodInstance && mi.def === callee) || continue
            push!(lines, string("      edge: a ", edge isa Core.CodeInstance ? "code instance" : "method instance", " of ", mi.specTypes))
        end
    end
    return isempty(lines) ? "      nothing" : join(lines, '\n')
end

# The first difference between the summaries of two code instances, as `find_summary_difference`
# of `holder-tree/stop.jl` tests them, or "equal".
function compare_summary(old::Core.CodeInstance, new::Core.CodeInstance)
    old.rettype === new.rettype || return "the result type differs"
    old.exctype === new.exctype || return "the exception type differs"
    old.ipo_purity_bits == new.ipo_purity_bits || return "the effects differ"
    isdefined(old, :rettype_const) == isdefined(new, :rettype_const) || return "the constant result differs"
    isdefined(old, :rettype_const) && old.rettype_const !== new.rettype_const && return "the constant result differs"
    return "equal"
end

# For each method instance of the old method `old` with a code instance: the summary of new code
# of the method `new` for the same types, against the summary of the old code.
function describe_summaries(old::Method, new::Method)
    lines = String[]
    for mi in Base.specializations(old)
        codes = list_code(mi)
        isempty(codes) && continue
        new_mi = Base.specialize_method(new, mi.specTypes, mi.sparam_vals)
        new_ci = Base.Compiler.typeinf_ext_toplevel(new_mi, Base.get_world_counter(), Base.Compiler.SOURCE_MODE_NOT_REQUIRED,
                                                    Base.Compiler.TRIM_NO)
        push!(lines, string("      ", mi.specTypes, ": ", new_ci isa Core.CodeInstance ? compare_summary(codes[1], new_ci) : "no new code"))
    end
    return join(lines, '\n')
end

function keep!(mi::Core.MethodInstance)
    for ci in list_code(mi)
        ci.max_world == OPEN || @atomic :monotonic ci.max_world = OPEN
    end
    return nothing
end

const FORM = 0x03   # the flags of a code instance for the form of the call of its machine code

# The valid code instance of `mi` with machine code, or `nothing`.
function find_compiled(mi::Core.MethodInstance)
    for ci in list_code(mi)
        ci.max_world == OPEN && getfield(ci, :invoke) != C_NULL && return ci
    end
    return nothing
end

# The forward: give each valid old code instance of the method `old` that has no machine code the
# machine code of new code of the method `new` for the same types: the entry, the form of the call
# and the pointer of the call. The compiler and the runtime then find machine code at the old code
# instance, and do not compile the old body. Answers a line for each code instance.
function forward!(old::Method, new::Method)
    lines = String[]
    for mi in Base.specializations(old)
        codes = list_code(mi)
        isempty(codes) && continue
        new_mi = Base.specialize_method(new, mi.specTypes, mi.sparam_vals)
        precompile(new_mi)
        new_ci = find_compiled(new_mi)
        for ci in codes
            state = "written"
            if ci.max_world != OPEN
                state = "not written, the old code is ended"
            elseif getfield(ci, :invoke) != C_NULL
                state = "not written, the old code has machine code"
            elseif new_ci === nothing
                state = "not written, the new code has no machine code"
            else
                @atomic ci.specptr = getfield(new_ci, :specptr)
                @atomic ci.flags = (ci.flags & ~FORM) | (new_ci.flags & FORM)
                @atomic ci.invoke = getfield(new_ci, :invoke)
            end
            push!(lines, string("      ", mi.specTypes, ": ", state))
        end
    end
    return join(lines, '\n')
end

# Call the runtime with the method instance `mi` of `f`, as machine code does that holds the method
# instance of its callee.
call_runtime(f, mi::Core.MethodInstance, arguments::Vector{Any}) =
    ccall(:jl_invoke, Any, (Any, Ptr{Any}, UInt32, Any), f, arguments, length(arguments), mi)

# A line for each method instance of the old method `old` with a code instance: what a call of the
# runtime with it returns for the argument 1.
function describe_runtime_calls(f, old::Method)
    lines = String[]
    for mi in Base.specializations(old)
        isempty(list_code(mi)) && continue
        result = Base.invokelatest(call_runtime, f, mi, Any[1])
        push!(lines, string("      ", mi.specTypes, ": returns ", result, ", the ", result == 1 ? "old" : result == 100 ? "new" : "unknown", " body"))
    end
    return join(lines, '\n')
end

struct Case
    name::String
    caller::Function
    caller_types::Any    # the types of the arguments of the caller
    callee::Function
    callee_types::Any    # the types of the signature of the callee
    arguments::Tuple     # the arguments of the call after the change
end

const CASES = Case[
    Case("ran", caller_ran, Tuple{Int}, callee_ran, Tuple{Int}, (1,)),
    Case("dispatch", caller_dispatch, Tuple{Base.RefValue{Any}}, callee_dispatch, Tuple{Any}, (Base.RefValue{Any}(1),)),
    Case("compiled", caller_compiled, Tuple{Bool, Int}, callee_compiled, Tuple{Int}, (true, 1)),
    Case("later", caller_later, Tuple{Int}, callee_later, Tuple{Int}, (1,)),
    Case("copy", caller_copy, Tuple{Int}, callee_copy, Tuple{Int}, (1,)),
    Case("nospecialize", caller_nospecialize, Tuple{Int}, callee_nospecialize, Tuple{Any}, (1,)),
]

const O_RDWR = Cint(2)

# A jump of 14 bytes at `entry` to `target`, written through /proc/self/mem, as `write_jump!` of
# `holder-tree/stop.jl` writes it. Answers what the probe did.
function write_jump!(entry::UInt, target::UInt)
    entry % 16 == 0 || return "no jump, the entry is not at a multiple of 16 bytes"
    memory = ccall(:open, Cint, (Cstring, Cint), "/proc/self/mem", O_RDWR)
    memory < 0 && return "no jump, the probe can not open /proc/self/mem"
    bytes = UInt8[0xff, 0x25, 0x00, 0x00, 0x00, 0x00]
    append!(bytes, reinterpret(UInt8, [UInt64(target)]))
    written = ccall(:pwrite, Cssize_t, (Cint, Ptr{UInt8}, Csize_t, Int64), memory, bytes, length(bytes), Int64(entry))
    ccall(:close, Cint, (Cint,), memory)
    return written == length(bytes) ? "a jump" : "no jump, the write failed"
end

# The jumps of the mode `julia`: for each old code instance of the method `old` with machine code, a
# jump at its entry to the entry of new code of the method `new` for the same types, as
# `write_jumps!` of `holder-tree/stop.jl` writes them. Answers a line for each code instance.
function jump_old_code!(old::Method, new::Method)
    lines = String[]
    for mi in Base.specializations(old)
        codes = list_code(mi)
        isempty(codes) && continue
        new_mi = Base.specialize_method(new, mi.specTypes, mi.sparam_vals)
        precompile(new_mi)
        new_ci = find_compiled(new_mi)
        for ci in codes
            entry = UInt(getfield(ci, :specptr))
            state = if entry == 0
                "no jump, the old code has no machine code"
            elseif new_ci === nothing
                "no jump, the new code has no machine code"
            elseif (ci.flags & FORM) != (new_ci.flags & FORM)
                "no jump, the new code has another form of the call"
            else
                write_jump!(entry, UInt(getfield(new_ci, :specptr)))
            end
            push!(lines, string("      ", mi.specTypes, ": ", state))
        end
    end
    return isempty(lines) ? "      no old code" : join(lines, '\n')
end

find_method(f, types) = which(f, types)
find_caller(case::Case) = Base.method_instance(case.caller, case.caller_types)

mode = ARGS[1]
println("mode ", mode)

# before the change
caller_ran(1)
caller_dispatch(Base.RefValue{Any}(1))
caller_compiled(false, 1)
Base.Compiler.typeinf_ext_toplevel(Base.method_instance(caller_later, Tuple{Int}), Base.get_world_counter(),
                                   Base.Compiler.SOURCE_MODE_GET_SOURCE, Base.Compiler.TRIM_NO)
Base.Compiler.typeinf_ext_toplevel(Base.method_instance(caller_second, Tuple{Int}), Base.get_world_counter(),
                                   Base.Compiler.SOURCE_MODE_GET_SOURCE, Base.Compiler.TRIM_NO)
Base.Compiler.typeinf_ext_toplevel(Base.method_instance(caller_copy, Tuple{Int}), Base.get_world_counter(),
                                   Base.Compiler.SOURCE_MODE_GET_SOURCE, Base.Compiler.TRIM_NO)
Base.Compiler.typeinf_ext_toplevel(Base.method_instance(caller_nospecialize, Tuple{Int}), Base.get_world_counter(),
                                   Base.Compiler.SOURCE_MODE_GET_SOURCE, Base.Compiler.TRIM_NO)
const BEFORE = Base.get_world_counter()
const MEMBER_COPY = Base.method_instance(member_copy, Tuple{Int})
const SECOND_CALLER = Base.method_instance(caller_second, Tuple{Int})
const SECOND_OLD = which(callee_second, (Int,))
const SECOND_OLD_INSTANCE = Base.method_instance(callee_second, Tuple{Int})

const OLD_METHODS = Method[find_method(case.callee, case.callee_types) for case in CASES]
for (case, old) in zip(CASES, OLD_METHODS)
    println("case ", case.name)
    println("  before the change")
    println("    the code of the caller: ", join(map(describe_code, list_code(find_caller(case))), "; "))
    println("    the caller names the callee:")
    println(describe_names(find_caller(case), old))
    println("    the method instances of the callee:")
    println(describe_instances(old))
end

# the change: a new body for each callee
@eval @noinline callee_ran(x::Int) = x * 100
@eval @noinline callee_dispatch(x::T) where {T} = x isa Int ? x * 100 : 0
@eval @noinline callee_compiled(x::Int) = x * 100
@eval @noinline callee_later(x::Int) = x * 100
@eval callee_copy(x::Int) = x * 100
@eval @noinline callee_nospecialize(@nospecialize(x)) = x isa Int ? x * 100 : 0

for (case, old) in zip(CASES, OLD_METHODS)
    println("case ", case.name)
    println("  after the change")
    caller = find_caller(case)
    println("    the code of the caller: ", join(map(describe_code, list_code(caller)), "; "))
    if case.name == "copy"
        println("    the code of the member: ", join(map(describe_code, list_code(MEMBER_COPY)), "; "))
    end
    println("    the method instances of the old method of the callee:")
    println(describe_instances(old))
    if mode == "forward"
        println("    the forward for each old code instance of the callee:")
        println(forward!(old, find_method(case.callee, case.callee_types)))
    elseif mode == "julia"
        println("    the jump at each old entry of the callee:")
        println(jump_old_code!(old, find_method(case.callee, case.callee_types)))
    end
    if mode != "stock"
        keep!(caller)
        println("    the code of the caller after the keep: ", join(map(describe_code, list_code(caller)), "; "))
    end
    result = Base.invokelatest(case.caller, case.arguments...)
    println("    the caller returns ", result, ": the ", result == 2 ? "old" : result == 200 ? "new" : "unknown", " body of the callee")
    println("    the code of the caller after the call: ", join(map(describe_code, list_code(caller)), "; "))
    println("    the method instances of the old method of the callee after the call:")
    println(describe_instances(old))
    println("    a call of the runtime with each of them:")
    println(describe_runtime_calls(case.callee, old))
    println("    the summary of new code for each of them, against the old code:")
    println(describe_summaries(old, find_method(case.callee, case.callee_types)))
end

# ── the case `old world`: the caller of the case `later` in the world before the change ──────────

if mode == "julia"
    println("case old world")
    let result = Base.invoke_in_world(BEFORE, caller_later, 1)
        println("    the caller returns ", result, ": the ", result == 2 ? "old" : result == 200 ? "new" : "unknown", " body of the callee")
    end
    for mi in Base.specializations(OLD_METHODS[4])
        isempty(list_code(mi)) && continue
        result = Base.invoke_in_world(BEFORE, call_runtime, callee_later, mi, Any[1])
        println("    a call of the runtime with ", mi.specTypes, " returns ", result, ": the ",
                result == 1 ? "old" : result == 100 ? "new" : "unknown", " body")
    end
end

# ── the time of one call through the rule ────────────────────────────────────────────────────────

# The time of one call of `f(i)`, in nanoseconds, as the best of 5 runs of `n` calls. The call is
# not inlined, so it runs the machine code of `f`.
function time_one_call(f, n::Int)
    best = typemax(UInt64)
    for _ in 1:5
        total = 0
        start = time_ns()
        for i in 1:n
            total += @noinline f(i)
        end
        best = min(best, time_ns() - start)
        total == 0 && println("    no calls")
    end
    return best / n
end

# New callers of the new code, for the comparison of the time.
caller_later_new(x::Int) = callee_later(x) * 2
caller_nospecialize_new(x::Int) = callee_nospecialize(x) * 2
caller_copy_new(x::Int) = @noinline member_copy(x)

if mode == "julia"
    println("the time of one call")
    for (name, kept, new) in (("later", caller_later, caller_later_new), ("copy", caller_copy, caller_copy_new),
                              ("nospecialize", caller_nospecialize, caller_nospecialize_new))
        kept_time = Base.invokelatest(time_one_call, kept, 1_000_000)
        new_time = Base.invokelatest(time_one_call, new, 1_000_000)
        println("    ", name, ": the kept caller ", round(kept_time; digits = 1), " ns, a new caller ", round(new_time; digits = 1), " ns")
    end
end

# ── the case `second`: a second change ends the old code of the callee ───────────────────────────

# The rule of decision 6 for each ended code instance of `mi` with machine code: a jump at its entry
# to the entry of `new`. Answers a line for each code instance, and the entries with a jump.
function jump_old_entries!(mi::Core.MethodInstance, new::Core.CodeInstance)
    lines = String[]
    entries = UInt[]
    target = UInt(getfield(new, :specptr))
    for ci in list_code(mi)
        ci === new && continue
        entry = UInt(getfield(ci, :specptr))
        if ci.max_world == OPEN || entry == 0 || entry in entries
            continue
        elseif (ci.flags & FORM) != (new.flags & FORM)
            push!(lines, "      no jump, the new code has another form of the call")
        else
            state = write_jump!(entry, target)
            state == "a jump" && push!(entries, entry)
            push!(lines, string("      ", state, " at an ended entry of ", mi.specTypes))
        end
    end
    return join(lines, '\n'), entries
end

# The rule of decision 7: make the ended code of the old method instance `mi` valid again, and make
# the rule of decision 6 true for it: an entry that has no jump gets one, and code with no machine
# code gets the forward to `new`. Answers a line for each code instance.
function hold_old_code!(mi::Core.MethodInstance, new::Core.CodeInstance, jumped::Vector{UInt})
    lines = String[]
    for ci in list_code(mi)
        ci.max_world == OPEN && continue
        @atomic :monotonic ci.max_world = OPEN
        entry = UInt(getfield(ci, :specptr))
        state = if entry == 0
            @atomic ci.specptr = getfield(new, :specptr)
            @atomic ci.flags = (ci.flags & ~FORM) | (new.flags & FORM)
            @atomic ci.invoke = getfield(new, :invoke)
            "valid again, with the forward"
        elseif entry in jumped
            "valid again, its entry has a jump"
        elseif (ci.flags & FORM) != (new.flags & FORM)
            "valid again, no jump: the new code has another form of the call"
        else
            "valid again, with " * write_jump!(entry, UInt(getfield(new, :specptr)))
        end
        push!(lines, string("      ", mi.specTypes, ": ", state))
    end
    return isempty(lines) ? "      no ended code" : join(lines, '\n')
end

name_second_result(result, unit) =
    result == 1000 * unit ? "the two new bodies" : result == 100 * unit ? "the new callee and the old second function" :
    result == 10 * unit ? "the old callee and the new second function" : result == unit ? "the two old bodies" : "unknown bodies"

rule = !(length(ARGS) >= 2 && ARGS[2] == "without-rule")
println("case second", mode == "forward" ? (rule ? ", with the rule of decision 7" : ", without the rule of decision 7") : "")
println("  before the first change")
println("    the code of the caller: ", join(map(describe_code, list_code(SECOND_CALLER)), "; "))
println("    the method instances of the callee:")
println(describe_instances(SECOND_OLD))

@eval @noinline callee_second(x::Int) = second(x) * 100
const SECOND_NEW = which(callee_second, (Int,))
println("  after the first change")
if mode == "forward"
    println("    the forward for each old code instance of the callee:")
    println(forward!(SECOND_OLD, SECOND_NEW))
end
mode == "stock" || keep!(SECOND_CALLER)
println("    the code of the caller: ", join(map(describe_code, list_code(SECOND_CALLER)), "; "))

@eval @noinline second(x::Int) = x * 10
const SECOND_MEMBER = Base.specialize_method(SECOND_NEW, SECOND_OLD_INSTANCE.specTypes, SECOND_OLD_INSTANCE.sparam_vals)
println("  after the second change")
println("    the code of the caller: ", join(map(describe_code, list_code(SECOND_CALLER)), "; "))
println("    the method instances of the old method of the callee:")
println(describe_instances(SECOND_OLD))
println("    the method instances of the new method of the callee:")
println(describe_instances(SECOND_NEW))
precompile(SECOND_MEMBER)
let new = find_compiled(SECOND_MEMBER)
    jumped = UInt[]
    if new === nothing
        println("    the member has no new machine code")
    elseif mode == "forward"
        lines, jumped = jump_old_entries!(SECOND_MEMBER, new)
        println("    the jumps at the old entries of the member:")
        println(isempty(lines) ? "      no ended entry" : lines)
        if rule
            println("    the rule of decision 7 for the old method instance of the callee:")
            println(hold_old_code!(SECOND_OLD_INSTANCE, new, jumped))
        end
    end
end
mode == "stock" || keep!(SECOND_CALLER)
let result = Base.invokelatest(caller_second, 1)
    println("    the caller returns ", result, ": ", name_second_result(result, 2))
end
println("    the code of the caller after the call: ", join(map(describe_code, list_code(SECOND_CALLER)), "; "))
println("    the method instances of the old method of the callee after the call:")
println(describe_instances(SECOND_OLD))
for (what, mi) in (("the old method instance", SECOND_OLD_INSTANCE), ("the member", SECOND_MEMBER))
    result = Base.invokelatest(call_runtime, callee_second, mi, Any[1])
    println("    a call of the runtime with ", what, " returns ", result, ": ", name_second_result(result, 1))
end
