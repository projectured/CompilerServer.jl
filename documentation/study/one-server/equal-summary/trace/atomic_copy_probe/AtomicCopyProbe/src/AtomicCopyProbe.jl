# The package of the probe of the copy that `ExpandAtomicModifyPass` makes.
#
# `change_direct!` gives `add_value` to an atomic modify as its function. The inline step copies
# `add_value` and writes a copy entry for it.
#
# `change_through!` gives `apply_noinline` to the atomic modify. `apply_noinline` calls `add_value`
# with a call-site `@noinline`, so the inferred code of `apply_noinline` holds an `:invoke` of
# `add_value`, and no inference step copies `add_value` into a caller.

module AtomicCopyProbe

mutable struct Box
    @atomic x::Int
end

add_value(a::Int, b::Int) = a + b

apply_noinline(a::Int, b::Int) = @noinline add_value(a, b)

change_direct!(box::Box, y::Int) = @atomic box.x add_value y

change_through!(box::Box, y::Int) = @atomic box.x apply_noinline y

precompile(change_direct!, (Box, Int))
precompile(change_through!, (Box, Int))

end
