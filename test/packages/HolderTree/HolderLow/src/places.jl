# What an expression gives at its place in the load order. The methods for an integer and the constant
# `PLACE_LATE` come after the expressions that can use them.
place_kind(x) = "any"
place_label(x) = "any"
read_late() = isdefined(@__MODULE__, :PLACE_LATE) ? PLACE_LATE : 0

macro label(x)
    return place_label(x)
end

const PLACE_KIND = place_kind("kind")
const PLACE_COUNT = length(place_kind("count"))
const PLACE_READ = length("read")
@noinline find_label() = @label "label"

place_kind(x::Integer) = "integer"
place_label(x::Integer) = "integer"
const PLACE_LATE = 3
