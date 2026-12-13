# The package of the probe of the trace. `price` reads each of its callees in one way, and the
# trace of its code must show each read:
# - `rate` is only called, so `price` reads its summary and nothing more;
# - the inline step copies `scale`;
# - `table(6)` runs at compile time, so `price` holds a value of its run;
# - `pick(true, x)` is inferred again with the constant `true`, a work with no code instance
#   of its own; that work runs `offset(3)` at compile time.
module TraceProbe

@noinline rate(x::Float64) = x * 3.14

scale(x::Float64) = x * 2.0

@noinline table(n::Int) = n * n + 1

@noinline offset(n::Int) = n + 1

Base.@constprop :aggressive @noinline pick(flag::Bool, x::Float64) = flag ? offset(3) : x

price(x::Float64) = rate(x) + scale(x) + table(6) + pick(true, x)

precompile(price, (Float64,))

end
