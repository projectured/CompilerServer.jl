module AtomicCopyProbe

mutable struct Box
    @atomic x::Int
end

add_value(a::Int, b::Int) = a + b
apply_noinline(a::Int, b::Int) = @noinline add_value(a, b)

change_direct!(box::Box, y::Int) = @atomic box.x add_value y
change_through!(box::Box, y::Int) = @atomic box.x apply_noinline y

# A chain of calls below the function of an atomic modify: `apply_chain` is the function of the
# modify, and `level_1`, `level_2` and `level_3` are the callees of each level below it.
level_3(a::Int, b::Int) = a + b
level_2(a::Int, b::Int) = @noinline level_3(a, b)
level_1(a::Int, b::Int) = @noinline level_2(a, b)
apply_chain(a::Int, b::Int) = @noinline level_1(a, b)

change_chain!(box::Box, y::Int) = @atomic box.x apply_chain y

precompile(change_direct!, (Box, Int))
precompile(change_through!, (Box, Int))
precompile(change_chain!, (Box, Int))

end
