struct Point
    x::Int
    y::Int
end

@noinline make_point(x::Int) = Point(x, 2x)
@noinline weight(p::Point) = p.x + p.y
