# A table that constants fill while the package loads, and constants that read it.
const TABLE = Dict{String, Int}()
register!(name::String, value::Int) = (TABLE[name] = value; value)
sum_table() = sum(values(TABLE))

const TABLE_FIRST = register!("first", 1)
const TABLE_SECOND = register!("second", 2)
const TABLE_SUM = sum_table()
const TABLE_SIZE = length(TABLE)

# A global that a constant reads.
global table_level::Int = 4
const TABLE_LEVEL = sum_table() + table_level
