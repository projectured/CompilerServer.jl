# The code of the probe of the passes of LLVM (N4 of the audit). Each callee has only direct
# calls from one caller in the same module, which is the best case for a pass that changes the
# form of the call of a function.
module PassProbe

# A callee with a specialized entry.
@noinline get_scaled(x::Int, y::Float64) = x * y + 1.0
compute_sum(n::Int) = get_scaled(n, 2.0) + get_scaled(n + 1, 3.0)

# A callee whose entry takes the form `args`: a boxed result and four arguments that need a box.
@noinline get_first(@nospecialize(a), @nospecialize(b), @nospecialize(c), @nospecialize(d)) = a
compute_first(v::Vector{Any}) = get_first(v[1], v[2], v[3], v[4])

# The function of an atomic modify, which codegen copies into the module of its caller.
mutable struct Counter
    @atomic n::Int
end
@noinline add_twice(a::Int, b::Int) = a + 2b
make_step!(c::Counter) = @atomic c.n add_twice 3

function run_all()
    counter = Counter(0)
    make_step!(counter)
    return (compute_sum(3), compute_first(Any[1, 2, 3, 4]), counter.n)
end

precompile(compute_sum, (Int,))
precompile(compute_first, (Vector{Any},))
precompile(make_step!, (Counter,))
precompile(run_all, ())

end
