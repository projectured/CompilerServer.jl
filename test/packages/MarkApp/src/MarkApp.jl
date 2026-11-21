module MarkApp
include("shapes.jl")
macro twice(name)
    esc(:($name(x) = 2x))
end
@twice doubled
for (n, k) in ((:three, 3), (:four, 4))
    @eval $n(x) = $k * x
end
end
