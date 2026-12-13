# The package whose function gets a new body. `rate` is the function that changes. `price` calls
# it with a direct call in the machine code of this image, and `total` calls `price`.
module JumpProbe

@noinline rate(x::Float64) = x * 3.14

@noinline price(n::Int, x::Float64) = n * rate(x)

@noinline total(n::Int, x::Float64) = price(n, x) + 1.0

precompile(rate, (Float64,))
precompile(price, (Int, Float64))
precompile(total, (Int, Float64))

end
