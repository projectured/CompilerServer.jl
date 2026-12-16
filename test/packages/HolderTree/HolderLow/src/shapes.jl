struct Point
    x::Int
    y::Int
end

@noinline make_point(x::Int) = Point(x, 2x)
@noinline weight(p::Point) = p.x + p.y

# An edit of one constructor keeps the other one.
struct Span
    low::Int
    high::Int
    Span(low::Int) = new(low, low + 1)
    Span(low::Int, high::Int) = new(low, high)
end
