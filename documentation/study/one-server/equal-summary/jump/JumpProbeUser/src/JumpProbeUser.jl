# A package of another image. `cost` calls `JumpProbe.rate` across the two images.
module JumpProbeUser

using JumpProbe

@noinline cost(n::Int, x::Float64) = JumpProbe.rate(x) + n

precompile(cost, (Int, Float64))

end
