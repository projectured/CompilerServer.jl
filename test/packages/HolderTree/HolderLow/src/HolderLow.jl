"""
The low package of the test of the holder. Its module has a docstring, so the
forms of its body are inside the expansion of a macro.
"""
module HolderLow

export scale, shown, Point, LIMIT

const LIMIT = 5

global level::Int = 3

include("shapes.jl")
include("places.jl")
include("tables.jl")

@noinline scale(x::Int) = x * 2

"""
A documented function.
"""
@noinline limit_of(x::Int) = min(x, LIMIT)

@inline add_limit(x::Int) = x + LIMIT

macro twice(e)
    :($(esc(e)) + $(esc(e)))
end

@noinline doubled(x::Int) = @twice x

@noinline shown(x::Int) = x + 100
@noinline hidden(x::Int) = x + 200

@noinline kind_of(x) = "any"
@noinline kind_of(x::Integer) = "integer"

# `settle_again` has no recursion. An edit of `settle` makes one.
@noinline settle(x::Int) = x > 0 ? 1 : 2
@noinline settle_again(x::Int) = settle(x)

end
