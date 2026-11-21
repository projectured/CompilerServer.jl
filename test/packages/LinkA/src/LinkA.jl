# The package below of the test of the cascade: LinkB names its types, its
# functions, its constants and a method of its function.
module LinkA

abstract type Shape end

struct Square <: Shape
    side::Float64
end

area(s::Square) = s.side^2
describe(s::Shape) = string(nameof(typeof(s)), " of area ", area(s))

const SCALE = 2.0
const NAMES = Dict(:square => "Square")

# LinkB does not call it.
helper(x) = x + 1

end
