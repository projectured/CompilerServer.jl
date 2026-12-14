module GeneratorProbe

const TICKS = Ref(0)

macro scale()
    return 1
end

# The function that the change gives a new body with an equal summary.
@noinline step(x::Int) = x

# A function with an effect, so that inference does not run a call of it at compile time.
@noinline tick(x::Int) = (TICKS[] += 1; x)

# The case `made`: the generated body calls `step` and uses the macro.
@generated function made(x)
    return :(step(x) * @scale())
end

# The case `constant`: the generated body uses the macro and does not call `step`. The caller
# calls the generated function with a constant argument, and calls `step` itself with an argument
# that is not constant, so that inference does not run `step` at compile time.
@generated function made_apart(x)
    return :(tick(x) * @scale())
end

call_constant(y::Int) = made_apart(1) + step(y)

precompile(made, (Int,))
precompile(made_apart, (Int,))
precompile(call_constant, (Int,))

end
