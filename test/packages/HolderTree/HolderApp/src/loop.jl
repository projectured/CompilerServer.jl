for (name, value) in ((:one_more, 1), (:two_more, 2))
    @eval @noinline $name(x::Int) = x + $value
end
