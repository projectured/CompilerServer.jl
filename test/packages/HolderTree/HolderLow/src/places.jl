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

# What a constant gives when the edit deletes or changes the method that it called: the method must leave the
# program before the evaluation of the constant.
moved_kind(x) = "any"
moved_kind(x::Integer) = "integer"
const MOVED_KIND = moved_kind(1)
moved_kind(x::String) = "text"

const KindShape = Point
alias_kind(x) = "any"
alias_kind(x::KindShape) = "shape"
const ALIAS_KIND = alias_kind(make_point(1))

late_kind(x) = "any"
late_kind(x::Integer) = "integer"
const LATE_KIND = late_kind(1)

passed_kind(x) = "any"
passed_kind(x::Integer) = "integer"
const PASSED_KIND = passed_kind(1)
