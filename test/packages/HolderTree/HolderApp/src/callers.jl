# Each caller reads only the summary of its callee, so its code can stay when the
# body of the callee changes.
@noinline scale_more(x::Int) = scale(x) + 1
@noinline scale_most(x::Int) = scale_more(x) + scale_more(x + 1)
@noinline limit_more(x::Int) = limit_of(x) + 10
@noinline double_more(x::Int) = doubled(x) + 1
@noinline show_more(x::Int) = shown(x) + 1
@noinline hide_more(x::Int) = HolderLow.hidden(x) + 1
@noinline loop_more(x::Int) = one_more(x) + two_more(x)
@noinline weigh(x::Int) = weight(make_point(x))
@noinline read_limit() = LIMIT
@noinline read_named_limit() = NAMED
@noinline read_limit_of_module() = HolderLow.LIMIT + 1
@noinline add_limit_more(x::Int) = add_limit(x) + 1
@noinline read_level() = HolderLow.level
@noinline describe(x::Int) = string(kind_of(x), " ", kind_of(1.5))
@noinline has_hidden() = isdefined(@__MODULE__, :hidden)
@noinline find_line() = Int(only(methods(scale)).line)
@noinline count_names() = length(names(HolderLow))
@noinline find_high(x::Int) = HolderLow.Span(x).high
@noinline count_constructors() = length(methods(HolderLow.Span))
@noinline list_places() = string(HolderLow.PLACE_KIND, ' ', HolderLow.PLACE_COUNT, ' ', HolderLow.PLACE_READ, ' ', HolderLow.find_label(), ' ',
                                 HolderLow.MOVED_KIND, ' ', HolderLow.ALIAS_KIND, ' ', HolderLow.LATE_KIND, ' ', HolderLow.PASSED_KIND)
@noinline list_tables() = string(HolderLow.TABLE_FIRST, ' ', HolderLow.TABLE_SUM, ' ', HolderLow.TABLE_SIZE, ' ', HolderLow.sum_table(), ' ', HolderLow.table_level, ' ', HolderLow.TABLE_LEVEL)

# The compiler infers one method of `size_of` for this call, and the record names the two other ones only as
# methods. Julia does not end this code when such a method goes.
const SHAPES = Any[make_point(2), HolderLow.Span(1), "text", 3]
@noinline measure(@nospecialize(shape), @nospecialize(scale)) = string(HolderLow.size_of(shape, scale), ' ', limit_of(9))
find_size(x::Int) = measure(SHAPES[x], SHAPES[4])

# The compiler removes the call when `settle_again` always ends. With a recursion that does not end, the call
# gives an error.
@noinline drop_settled(x::Int) = (HolderLow.settle_again(x); 5)
function find_settled(x::Int)
    try
        return string(drop_settled(x))
    catch failure
        return string(typeof(failure))
    end
end

# Values that the load of the package computes with functions of `HolderLow`.
const SCALED = scale(4)
const KINDS = [kind_of(value) for value in (1, 1.5, "text")]
const WEIGHTS = Dict(size => weight(make_point(size)) for size in 1:3)
const LIMITED = Ref(limit_of(9))

list_results() = String[string("scale_most ", scale_most(3)), string("limit_more ", limit_more(9)),
                        string("double_more ", double_more(4)), string("show_more ", show_more(1)),
                        string("hide_more ", hide_more(1)), string("loop_more ", loop_more(1)), string("weigh ", weigh(3)), string("read_limit ", read_limit()),
                        string("read_named_limit ", read_named_limit()), string("read_limit_of_module ", read_limit_of_module()),
                        string("add_limit_more ", add_limit_more(1)), string("read_level ", read_level()),
                        string("describe ", describe(1)), string("has_hidden ", has_hidden()), string("find_line ", find_line()),
                        string("count_names ", count_names()), string("find_high ", find_high(1)),
                        string("count_constructors ", count_constructors()),
                        string("find_settled ", find_settled(0)), string("list_places ", list_places()),
                        string("list_tables ", list_tables()),
                        string("find_size ", find_size(1), ' ', find_size(2), ' ', find_size(3)),
                        string("values ", SCALED, ' ', KINDS, ' ', sort!(collect(WEIGHTS)), ' ', LIMITED[])]
