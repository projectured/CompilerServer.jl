# The package above of the test of the cascade: its file names objects of LinkA
# by their offsets in the file of LinkA.
module LinkB

using LinkA

struct Circle <: LinkA.Shape
    r::Float64
end

# A method of a function of LinkA for a type of LinkB.
LinkA.area(c::Circle) = 3.0 * c.r^2

scaled(s) = LinkA.SCALE * LinkA.area(s)

# Instances of a type of LinkA in the heap of LinkB.
const SHAPES = LinkA.Shape[LinkA.Square(2.0), Circle(1.0)]

main() = join([LinkA.describe(s) * " scaled " * string(scaled(s)) * " " * LinkA.NAMES[:square] for s in SHAPES], "; ")

precompile(main, ())

end
