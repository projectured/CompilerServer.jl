# The code of the test of a package file whose code comes from parts: the
# precompile statement puts `main(::Int)` and its callees into the package file.
module WriteApp

struct Point{T}
    x::T
    y::T
end
norm1(p::Point) = abs(p.x) + abs(p.y)

const ORIGIN = Point(0, 0)
const SCALE = 3
@noinline scaled(x::Int) = SCALE * x

let calls::Int = 0
    global function counted!()
        calls += 1
        return calls
    end
end

function main(n::Int)
    p = Point(n, -2n)
    return (norm1(p), scaled(n), counted!(), counted!(), string(p), ORIGIN.x, [k^2 for k in 1:n])
end

precompile(main, (Int,))

end
