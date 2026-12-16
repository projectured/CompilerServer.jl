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

# The size of a shape. Each method hides its result from the compiler.
size_of(shape, scale) = Base.inferencebarrier(0)
size_of(s::Span, scale::Number) = Base.inferencebarrier((s.high - s.low) * scale)
size_of(p::Point, scale::Number) = Base.inferencebarrier(p.x * scale)
