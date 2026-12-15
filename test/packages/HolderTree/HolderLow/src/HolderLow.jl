"""
The low package of the test of the holder. Its module has a docstring, so the
forms of its body are inside the expansion of a macro.
"""
module HolderLow

export scale, shown, Point, LIMIT

const LIMIT = 5

include("shapes.jl")

@noinline scale(x::Int) = x * 2

"""
A documented function.
"""
@noinline limit_of(x::Int) = min(x, LIMIT)

macro twice(e)
    :($(esc(e)) + $(esc(e)))
end

@noinline doubled(x::Int) = @twice x

@noinline shown(x::Int) = x + 100
@noinline hidden(x::Int) = x + 200

@noinline kind_of(x) = "any"
@noinline kind_of(x::Integer) = "integer"

for (name, value) in ((:one_more, 1), (:two_more, 2))
    @eval @noinline $name(x::Int) = x + $value
end

end
