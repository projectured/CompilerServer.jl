# A probe of the read of the places that the audit did not read (README.md, "The read of the
# places that the audit did not read", the generator path). Does the code of a generated function
# depend on the body of a macro that its generated body uses, with no edge and no trace entry?
#
# The generator of `made` returns a body that calls `step` and uses the macro `@scale`. No
# generator of this Julia caches its code, so each inference of `made(::Int)` runs the generator
# again, and the lowering expands `@scale` in a world after the definition. The old macro makes
# `made(1)` return 1, the new macro 100. The change gives `step` a new body with an equal summary.
#
# After the change, the mode `stock` calls `made(1)` as Julia does. The mode `keep` first makes
# the ended code of `made` valid again, as `keep!` of `holder-tree/stop.jl` does. The second
# argument `macro-only` changes the macro and not `step`. Run the probe with the Julia of the
# branch current-code; `JULIA_USE_FLISP_LOWERING=1` gives the standard generator in place of the
# generator of JuliaLowering:
#
#   julia --startup-file=no generator_macro_probe.jl stock
#   julia --startup-file=no generator_macro_probe.jl keep
#   julia --startup-file=no generator_macro_probe.jl stock macro-only
#   JULIA_USE_FLISP_LOWERING=1 julia --startup-file=no generator_macro_probe.jl keep

const MODE = get(ARGS, 1, "stock")
const MACRO_ONLY = get(ARGS, 2, "") == "macro-only"
const OPEN = typemax(UInt)

macro scale()
    return 1
end

@noinline step(x::Int) = x

@generated function made(x)
    return :(step(x) * @scale())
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

function describe(f, types)
    lines = String[]
    for m in methods(f, types), mi in Base.specializations(m)
        for ci in list_code(mi)
            push!(lines, string("    ", mi.specTypes, " of the method of world ", m.primary_world, ": ",
                                ci.max_world == OPEN ? "valid" : "ended",
                                UInt(getfield(ci, :specptr)) != 0 ? ", machine code" : ", no machine code",
                                ", result type ", ci.rettype, ", effects bits ", ci.ipo_purity_bits))
        end
    end
    return isempty(lines) ? "    no code instance" : join(lines, '\n')
end

function keep!(f, types)
    for m in methods(f, types), mi in Base.specializations(m), ci in list_code(mi)
        ci.max_world == OPEN || @atomic :monotonic ci.max_world = OPEN
    end
    return nothing
end

println("mode: ", MODE, MACRO_ONLY ? ", the macro only" : "")
println("the generator of made: ", typeof(only(methods(made)).generator))
println("before the change: made(1) = ", made(1))
println("  the code of made:\n", describe(made, (Int,)))

old_step = only(methods(step, (Int,)))
@eval macro scale()
    return 100
end
MACRO_ONLY || @eval @noinline step(x::Int) = identity(x)

println("after the change:")
println("  the code of made:\n", describe(made, (Int,)))
MODE == "keep" && keep!(made, (Int,))
println("  made(1) = ", made(1))
println("  the code of made after the call:\n", describe(made, (Int,)))
if !MACRO_ONLY
    step(1)
    println("  the code of step (the old method and the new method):")
    for mi in Base.specializations(old_step), ci in list_code(mi)
        println("    old: result type ", ci.rettype, ", effects bits ", ci.ipo_purity_bits,
                ", constant result ", isdefined(ci, :rettype_const))
    end
    println(describe(step, (Int,)))
end
