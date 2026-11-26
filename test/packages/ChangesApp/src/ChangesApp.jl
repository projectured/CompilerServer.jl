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

# The modules of the cases of names: `Names` gives names and shows two of
# them, `Reader` reads them through a `using`, and `Apart` uses no module of
# the package.
module Names
export shown, LIMIT
shown(x) = x + 100
hidden(x) = x + 200
later(x) = x + 300
const LIMIT = 5
end

module Reader
using ..Names
using ..Names: hidden
read_shown(x) = shown(x)
read_hidden(x) = hidden(x)
read_limit() = LIMIT
end

module Apart
read_later(x) = x
end

precompile(h, (Vector{Int},))
precompile(s_of_one, ())
precompile(d_of_one, ())
precompile(Reader.read_shown, (Int,))
precompile(Reader.read_hidden, (Int,))
precompile(Reader.read_limit, ())
precompile(Apart.read_later, (Int,))

end
