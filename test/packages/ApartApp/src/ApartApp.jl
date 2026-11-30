# The code of the test of compile apart: each part holds a form whose objects
# need a key of their own in another process.
module ApartApp

# A struct with a type parameter, an inner constructor and an outer constructor.
struct Pair2{T}
    a::T
    b::T
    Pair2{T}(a, b) where {T} = new{T}(a, b)
end
Pair2(a::T, b::T) where {T} = Pair2{T}(a, b)

# Constants that are not plain bits.
const NAMES = Set([:a, :b, :c])
const TABLE = Dict(:one => 1, :two => 2)

# Constants that inference folds into the code.
const LIMIT = 3
const ORIGIN = Pair2(1, 2)

@generated twice(x) = :(x * 2)

# A constant that only a callee two calls deep reads: its caller calls it, and
# does not inline it.
const DEPTH = 100
@noinline deep_b(x::Int) = x + DEPTH
@noinline deep_a(x::Int) = 2 * deep_b(x)

# Variables of a `let` block that a global function uses: lowering puts them in
# the roots of the method.
let count::Int = 0, seen::Vector{Symbol} = Symbol[]
    global function remember!(s::Symbol)
        count += 1
        s in seen || push!(seen, s)
        return (count, copy(seen))
    end
end

scale(x; by = 2, plus = 1) = by * x + plus

function total(xs::Vector{Int})
    sum = 0
    foreach(x -> (sum += x), xs)
    return sum
end

describe(@nospecialize(x)) = string(typeof(x), ":", x)

function run(n::Int)
    p = Pair2(n, n + 1)
    q = Pair2{Any}(n, :x)
    r = (remember!(:a), remember!(:b), remember!(:a))
    return (10 * p.a + p.b, q.b, r, scale(n; by = 3), total(collect(1:n)), describe(p.a) * describe(q.a),
            :a in NAMES && !(:z in NAMES), get(TABLE, :two, 0), string(MIME("text/plain")),
            Base.TwicePrecision{Float64}(1.0, 0.5).lo, min(n, LIMIT), ORIGIN.a, twice(n), deep_a(n))
end

end
