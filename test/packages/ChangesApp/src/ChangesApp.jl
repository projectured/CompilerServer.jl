module ChangesApp

struct S
    a::Int
end

f(x) = x + 1
@noinline g(x::Int) = f(x) * 2
h(v::Vector{Int}) = sum(g, v)
s(x::S) = x.a + 1
s_of_one() = s(S(1))
d(x) = 1
d(x::Int) = 2
d_of_one() = d(1)

precompile(h, (Vector{Int},))
precompile(s_of_one, ())
precompile(d_of_one, ())

end
