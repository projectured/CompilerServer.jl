module P
struct S
    a::Int
end
f(x) = x + 1
@noinline g(x::Int) = f(x) * 2
h(v::Vector{Int}) = sum(g, v)
s(x::S) = x.a + 1
main() = println("P.h = ", h([1, 2, 3]), ", P.s = ", s(S(1)))
precompile(h, (Vector{Int},))
precompile(main, ())
end
