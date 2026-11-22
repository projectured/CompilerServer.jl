# The format of the files of a store (the records of the parts and the manifests
# of the products), which only this package writes and reads.
#
# A system image saves each method instance that its writer made, and the
# provider runs in the writer of an image. Serialization dispatches on the type
# of each value that it writes, and on Julia master each `Type{X}` value has a
# kind of its own, so a record of a part made a specialization of Serialization
# for each such value. This codec takes each value with no specialization: one
# function looks at each value, with `@nospecialize`, and passes values only to
# builtins and to functions with `@nospecialize`.
#
# The bytes of a value: a tag, then the parts of the value.
#
# - A type: a data type is the reference of its type name (the path of its
#   module and the binding that holds it) and its parameters; the wrapper of a
#   type name is the reference of the type name, so it reads back as that very
#   object (a `UnionAll` is not interned); a type variable
#   inside its `UnionAll` is the index of its binder; a free type variable has
#   its name and its bounds, once; `Type{X}` and `Core.TypeEgal{X}` are `X`,
#   each with a tag of its own.
# - A module is the path of its names (`fullname`).
# - A struct is its type and its fields; a value of a bits type is its type and
#   its bytes; a singleton is its type.
# - A symbol, a string or a type that comes again is the index of its first
#   occurrence, so the bytes of a value are the same each time and stay small.
#
# A value that the codec can not take (an address that is not null, a type of a
# module that no path finds, a memory object) is an error: the check of a record
# then takes it out, as it takes out a value that does not read back.

const APART_CODEC_MAGIC = b"japart-codec 1\n"

const AC_NOTHING = 0x00
const AC_TRUE = 0x01
const AC_FALSE = 0x02
const AC_INT32 = 0x03
const AC_INT64 = 0x04
const AC_UINT32 = 0x05
const AC_UINT64 = 0x06
const AC_FLOAT64 = 0x07
const AC_STRING = 0x08
const AC_SYMBOL = 0x09
const AC_TUPLE = 0x0a
const AC_STRUCT = 0x0b
const AC_BITS = 0x0c
const AC_SINGLETON = 0x0d
const AC_VECTOR = 0x0e
const AC_DICT = 0x0f
const AC_MODULE = 0x10
const AC_DATATYPE = 0x11
const AC_UNIONALL = 0x12
const AC_UNION = 0x13
const AC_BOTTOM = 0x14
const AC_VARARG = 0x15
const AC_BOUND = 0x16
const AC_FREE = 0x17
const AC_FREE_AGAIN = 0x18
const AC_UNDEF = 0x19
const AC_AGAIN = 0x1a
const AC_GLOBALREF = 0x1b
const AC_REGEX = 0x1c
const AC_TYPE = 0x1d
const AC_BINDING = 0x1e
const AC_FUNCTION = 0x1f
const AC_TYPE_EGAL = 0x20
const AC_WRAPPER = 0x21
const AC_TYPE_VAR = 0x22
const AC_WRAPPER_VAR = 0x23

# The two kinds of a type value on Julia master: `Type{X}` of a signature
# (`TypeEq`), and the type of the value `X` itself, as dispatch takes it
# (`Core.TypeEgal{X}`, `Core.Typeof(X)`). Each has the field `T`. On a Julia with
# no such kinds, `Type{X}` is a data type.
const APART_TYPE_EQ = isdefined(Core, :TypeEq) ? getfield(Core, :TypeEq) : Union{}

# The mark of a part that is undefined (a field, an element, a part of a
# `Vararg`), which no value of a record is.
struct ApartUndefMark end
const APART_UNDEF = ApartUndefMark()

# The state of a write: the stream, the binders of the type variables around the
# value, the free type variables, and the index of each symbol, string and type
# that the stream has.
mutable struct ApartEncoder
    io::IOBuffer
    binders::Vector{TypeVar}
    free::IdDict{TypeVar, Int}
    again::IdDict{Any, Int}
    strings::Dict{String, Int}
    count::Int
    depth::Int
end
ApartEncoder() = ApartEncoder(IOBuffer(), TypeVar[], IdDict{TypeVar, Int}(), IdDict{Any, Int}(), Dict{String, Int}(), 0, 0)

mutable struct ApartDecoder
    io::IOBuffer
    binders::Vector{TypeVar}
    free::Vector{TypeVar}
    again::Vector{Any}
end

"""
    apart_encode(x) -> Vector{UInt8}

The bytes of `x` in the format of the files of a store. An error when the format
can not hold `x`.
"""
function apart_encode(@nospecialize(x))
    e = ApartEncoder()
    write(e.io, APART_CODEC_MAGIC)
    apart_encode!(e, x)
    return take!(e.io)
end

"""
    apart_decode(bytes) -> value

The value of the bytes of `apart_encode`. An error when the bytes are of another
format, or when a type or a module that they name is not in this process.
"""
function apart_decode(bytes::Vector{UInt8})
    io = IOBuffer(bytes)
    n = length(APART_CODEC_MAGIC)
    length(bytes) >= n && view(bytes, 1:n) == APART_CODEC_MAGIC || error("the bytes are not of the format of a store")
    seek(io, n)
    return apart_decode!(ApartDecoder(io, TypeVar[], TypeVar[], Any[]))
end

apart_write_count(io::IOBuffer, n::Integer) = write(io, UInt32(n))
apart_read_count(io::IOBuffer) = Int(read(io, UInt32))

function apart_write_text(io::IOBuffer, s::String)
    apart_write_count(io, ncodeunits(s))
    write(io, s)
end
apart_read_text(io::IOBuffer) = String(read(io, apart_read_count(io)))

# A symbol, a string or a type that the stream has: the index of its first
# occurrence. Answer whether it wrote the index.
function apart_encode_again!(e::ApartEncoder, @nospecialize(x))
    k = x isa String ? get(e.strings, x, 0) : get(e.again, x, 0)
    k == 0 && return false
    write(e.io, AC_AGAIN)
    apart_write_count(e.io, k)
    return true
end

# Note `x` as the next value that a later occurrence can name by its index.
function apart_note!(e::ApartEncoder, @nospecialize(x))
    e.count += 1
    x isa String ? (e.strings[x] = e.count) : (e.again[x] = e.count)
    return nothing
end

function apart_encode!(e::ApartEncoder, @nospecialize(x))
    io = e.io
    e.depth += 1
    e.depth > 5000 && error("the value is too deep for the format of a store")
    if x === nothing
        write(io, AC_NOTHING)
    elseif x === true
        write(io, AC_TRUE)
    elseif x === false
        write(io, AC_FALSE)
    elseif x isa Int32
        write(io, AC_INT32); write(io, x::Int32)
    elseif x isa Int64
        write(io, AC_INT64); write(io, x::Int64)
    elseif x isa UInt32
        write(io, AC_UINT32); write(io, x::UInt32)
    elseif x isa UInt64
        write(io, AC_UINT64); write(io, x::UInt64)
    elseif x isa Float64
        write(io, AC_FLOAT64); write(io, x::Float64)
    elseif x isa String || x isa Symbol
        if !apart_encode_again!(e, x)
            write(io, x isa String ? AC_STRING : AC_SYMBOL)
            apart_write_text(io, x isa String ? x : String(x::Symbol))
            apart_note!(e, x)
        end
    elseif x isa Tuple
        write(io, AC_TUPLE)
        apart_write_count(io, nfields(x))
        for i in 1:nfields(x)
            apart_encode!(e, getfield(x, i))
        end
    elseif x isa Module
        write(io, AC_MODULE)
        apart_encode_path!(e, x)
    elseif x isa TypeVar
        k = findlast(v -> v === x, e.binders)
        if k !== nothing
            write(io, AC_BOUND); apart_write_count(io, k)
        elseif haskey(e.free, x)
            write(io, AC_FREE_AGAIN); apart_write_count(io, e.free[x])
        elseif x === apart_type_var()
            e.free[x] = length(e.free) + 1
            write(io, AC_TYPE_VAR)
        else
            e.free[x] = length(e.free) + 1
            write(io, AC_FREE)
            apart_encode!(e, x.name); apart_encode!(e, x.lb); apart_encode!(e, x.ub)
        end
    elseif x isa Core.TypeofVararg
        write(io, AC_VARARG)
        isdefined(x, :T) ? apart_encode!(e, x.T) : write(io, AC_UNDEF)
        isdefined(x, :N) ? apart_encode!(e, x.N) : write(io, AC_UNDEF)
    elseif x isa Type
        apart_encode_type!(e, x)
    elseif x isa GlobalRef
        write(io, AC_GLOBALREF)
        apart_encode!(e, x.mod); apart_encode!(e, x.name)
    elseif x isa Regex
        write(io, AC_REGEX)
        apart_encode!(e, x.pattern); apart_encode!(e, x.compile_options); apart_encode!(e, x.match_options)
    elseif x isa Vector
        write(io, AC_VECTOR)
        apart_encode!(e, getfield(typeof(x), :parameters)[1])
        apart_write_count(io, length(x))
        for i in 1:length(x)
            isassigned(x, i) ? apart_encode!(e, x[i]) : write(io, AC_UNDEF)
        end
    elseif x isa Dict
        apart_encode_dict!(e, x)
    else
        apart_encode_struct!(e, x)
    end
    e.depth -= 1
    return nothing
end

# A type, by its structure: the bytes of a type are the same in each process
# that has it.
function apart_encode_type!(e::ApartEncoder, @nospecialize(t))
    io = e.io
    if t === Union{}
        write(io, AC_BOTTOM)
        return
    end
    # A type with a free type variable of the binders around it depends on them.
    context_free = isempty(e.binders)
    context_free && apart_encode_again!(e, t) && return
    if t isa APART_TYPE_EQ
        write(io, AC_TYPE)
        apart_encode!(e, getfield(t, :T))
    elseif t isa APART_TYPE_EGAL
        write(io, AC_TYPE_EGAL)
        apart_encode!(e, getfield(t, :T))
    elseif t isa UnionAll && (u = Base.unwrap_unionall(t); u isa DataType && u.name.wrapper === t)
        # The wrapper of a type name is that very object in each process: a
        # `UnionAll` is not interned, so a copy would be another object of an image.
        write(io, AC_WRAPPER)
        apart_encode_typename!(e, u.name)
    elseif t isa UnionAll
        write(io, AC_UNIONALL)
        v = t.var
        apart_encode!(e, v.name); apart_encode!(e, v.lb); apart_encode!(e, v.ub)
        push!(e.binders, v)
        apart_encode!(e, t.body)
        pop!(e.binders)
    elseif t isa Union
        write(io, AC_UNION)
        apart_encode!(e, t.a); apart_encode!(e, t.b)
    elseif t isa DataType
        write(io, AC_DATATYPE)
        apart_encode_typename!(e, t.name)
        params = t.parameters
        apart_write_count(io, length(params))
        for i in 1:length(params)
            q = params[i]
            if q isa TypeVar && !haskey(e.free, q) && apart_wrapper_var(t.name, i) === q && !apart_bound(e, q)
                e.free[q] = length(e.free) + 1
                write(io, AC_WRAPPER_VAR)
                apart_encode_typename!(e, t.name)
                apart_write_count(io, i)
            else
                apart_encode!(e, q)
            end
        end
    else
        error("the format of a store can not hold the type kind $(typeof(t))")
    end
    context_free && apart_note!(e, t)
    return
end

# A free type variable that is one object in each process: the variable of the
# wrapper `Type`, and the variable `i` of the wrapper of a type name. The body of
# a wrapper has them (`Type{T}`, `Array{T, N}`), and code can hold such a body as
# a constant; a type that Julia makes from a wrapper and its own variables is the
# body of the wrapper, that very object. Each other free type variable reads back
# as a new one.
apart_type_var() = (T = Type; T isa UnionAll ? T.var : nothing)

function apart_wrapper_var(tn::Core.TypeName, i::Int)
    w = tn.wrapper
    for _ in 2:i
        w isa UnionAll || return nothing
        w = w.body
    end
    return w isa UnionAll ? w.var : nothing
end

function apart_bound(e::ApartEncoder, v::TypeVar)
    for b in e.binders
        b === v && return true
    end
    return false
end

# The reference of a type name: the path of its module, and the binding of the
# module that holds the type, or the function whose type it is.
function apart_encode_typename!(e::ApartEncoder, tn::Core.TypeName)
    io = e.io
    mod = tn.module
    name = tn.name
    if isdefined(mod, name)
        w = getglobal(mod, name)
        if w isa Type && (u = Base.unwrap_unionall(w); u isa DataType && u.name === tn)
            write(io, AC_BINDING)
            apart_encode_path!(e, mod)
            apart_encode!(e, name)
            return
        end
    end
    s = isdefined(tn, :singletonname) ? tn.singletonname : nothing
    if s isa Symbol && isdefined(mod, s)
        f = getglobal(mod, s)
        if typeof(f).name === tn
            write(io, AC_FUNCTION)
            apart_encode_path!(e, mod)
            apart_encode!(e, s)
            return
        end
    end
    error("the format of a store can not name the type $(tn.name) of $(mod)")
end

function apart_encode_path!(e::ApartEncoder, mod::Module)
    path = fullname(mod)
    apart_write_count(e.io, length(path))
    for p in path
        apart_encode!(e, p)
    end
end

# A dictionary: its type and its pairs, in the order of the bytes of their keys,
# so that the bytes do not depend on the order of the insertions.
function apart_encode_dict!(e::ApartEncoder, @nospecialize(d))
    write(e.io, AC_DICT)
    apart_encode!(e, typeof(d))
    keys_bytes = Tuple{Vector{UInt8}, Any, Any}[]
    for (k, v) in d
        push!(keys_bytes, (apart_encode(k), k, v))
    end
    sort!(keys_bytes; by = first)
    apart_write_count(e.io, length(keys_bytes))
    for (_, k, v) in keys_bytes
        apart_encode!(e, k)
        apart_encode!(e, v)
    end
end

# Whether each address in the value `x` of a plain bits type is the null address.
function apart_null_addresses(@nospecialize(x))
    x isa Ptr && return UInt(x) == 0
    apart_holds_address(typeof(x)) || return true
    n = nfields(x)
    n == 0 && return false
    for i in 1:n
        apart_null_addresses(getfield(x, i)) || return false
    end
    return true
end

function apart_encode_struct!(e::ApartEncoder, @nospecialize(x))
    io = e.io
    T = typeof(x)
    T isa DataType || error("the format of a store can not hold a value of $(T)")
    x isa GenericMemory && error("the format of a store can not hold a memory object")
    if isdefined(T, :instance)
        write(io, AC_SINGLETON)
        apart_encode!(e, T)
    elseif isbitstype(T)
        # The fields of another struct come here one by one, so this sees each
        # address of a value. The null address is the same in each process.
        apart_holds_address(T) && !apart_null_addresses(x) &&
            error("the format of a store can not hold an address ($(T))")
        write(io, AC_BITS)
        apart_encode!(e, T)
        n = Core.sizeof(T)
        bytes = Vector{UInt8}(undef, n)
        GC.@preserve x bytes unsafe_copyto!(pointer(bytes), ccall(:jl_value_ptr, Ptr{UInt8}, (Any,), x), n)
        write(io, bytes)
    else
        write(io, AC_STRUCT)
        apart_encode!(e, T)
        n = nfields(x)
        apart_write_count(io, n)
        for i in 1:n
            isdefined(x, i) ? apart_encode!(e, getfield(x, i)) : write(io, AC_UNDEF)
        end
    end
end

function apart_decode!(d::ApartDecoder)
    io = d.io
    tag = read(io, UInt8)
    tag === AC_NOTHING && return nothing
    tag === AC_TRUE && return true
    tag === AC_FALSE && return false
    tag === AC_INT32 && return read(io, Int32)
    tag === AC_INT64 && return read(io, Int64)
    tag === AC_UINT32 && return read(io, UInt32)
    tag === AC_UINT64 && return read(io, UInt64)
    tag === AC_FLOAT64 && return read(io, Float64)
    if tag === AC_STRING || tag === AC_SYMBOL
        s = apart_read_text(io)
        x = tag === AC_STRING ? s : Symbol(s)
        push!(d.again, x)
        return x
    elseif tag === AC_AGAIN
        return d.again[apart_read_count(io)]
    elseif tag === AC_TUPLE
        n = apart_read_count(io)
        values = Vector{Any}(undef, n)
        for i in 1:n
            values[i] = apart_decode!(d)
        end
        return Core.tuple(values...)
    elseif tag === AC_MODULE
        return apart_decode_path!(d)
    elseif tag === AC_BOUND
        return d.binders[apart_read_count(io)]
    elseif tag === AC_FREE_AGAIN
        return d.free[apart_read_count(io)]
    elseif tag === AC_TYPE_VAR
        v = apart_type_var()::TypeVar
        push!(d.free, v)
        return v
    elseif tag === AC_WRAPPER_VAR
        w = apart_decode_typename!(d)
        v = apart_wrapper_var(Base.unwrap_unionall(w).name, apart_read_count(io))::TypeVar
        push!(d.free, v)
        return v
    elseif tag === AC_FREE
        name = apart_decode!(d)::Symbol
        lb = apart_decode!(d); ub = apart_decode!(d)
        v = TypeVar(name, lb, ub)
        push!(d.free, v)
        return v
    elseif tag === AC_VARARG
        t = apart_decode_part!(d)
        n = apart_decode_part!(d)
        t === APART_UNDEF && return Vararg
        return n === APART_UNDEF ? Core.apply_type(Vararg, t) : Core.apply_type(Vararg, t, n)
    elseif tag === AC_BOTTOM
        return Union{}
    elseif tag === AC_TYPE || tag === AC_TYPE_EGAL
        t = Core.apply_type(tag === AC_TYPE ? Type : APART_TYPE_EGAL, apart_decode!(d))
        isempty(d.binders) && push!(d.again, t)
        return t
    elseif tag === AC_UNIONALL
        name = apart_decode!(d)::Symbol
        lb = apart_decode!(d); ub = apart_decode!(d)
        v = TypeVar(name, lb, ub)
        push!(d.binders, v)
        body = apart_decode!(d)
        pop!(d.binders)
        t = UnionAll(v, body)
        isempty(d.binders) && push!(d.again, t)
        return t
    elseif tag === AC_UNION
        a = apart_decode!(d); b = apart_decode!(d)
        t = Core.apply_type(Union, a, b)
        isempty(d.binders) && push!(d.again, t)
        return t
    elseif tag === AC_WRAPPER
        w = apart_decode_typename!(d)
        t = Base.unwrap_unionall(w).name.wrapper
        isempty(d.binders) && push!(d.again, t)
        return t
    elseif tag === AC_DATATYPE
        w = apart_decode_typename!(d)
        n = apart_read_count(io)
        params = Vector{Any}(undef, n)
        for i in 1:n
            params[i] = apart_decode!(d)
        end
        # `Tuple{}` has no parameters, and its binding `Tuple` has one.
        t = n == 0 && w isa DataType && isempty(w.parameters) ? w : Core.apply_type(w, params...)
        isempty(d.binders) && push!(d.again, t)
        return t
    elseif tag === AC_GLOBALREF
        mod = apart_decode!(d)::Module
        return GlobalRef(mod, apart_decode!(d)::Symbol)
    elseif tag === AC_REGEX
        pattern = apart_decode!(d)::String
        return Regex(pattern, apart_decode!(d)::UInt32, apart_decode!(d)::UInt32)
    elseif tag === AC_VECTOR
        T = apart_decode!(d)
        n = apart_read_count(io)
        v = ccall(:jl_alloc_array_1d, Any, (Any, Csize_t), Core.apply_type(Array, T, 1), n)
        for i in 1:n
            x = apart_decode_part!(d)
            x === APART_UNDEF || setindex!(v, x, i)
        end
        return v
    elseif tag === AC_DICT
        T = apart_decode!(d)
        n = apart_read_count(io)
        dict = T()
        for _ in 1:n
            k = apart_decode!(d)
            dict[k] = apart_decode!(d)
        end
        return dict
    elseif tag === AC_SINGLETON
        return getfield(apart_decode!(d), :instance)
    elseif tag === AC_BITS
        T = apart_decode!(d)
        bytes = read(io, Core.sizeof(T))
        return GC.@preserve bytes ccall(:jl_new_bits, Any, (Any, Ptr{UInt8}), T, pointer(bytes))
    elseif tag === AC_STRUCT
        T = apart_decode!(d)
        n = apart_read_count(io)
        fields = Any[]
        undefined = false
        for i in 1:n
            x = apart_decode_part!(d)
            if x === APART_UNDEF
                undefined = true
            else
                undefined && error("the format of a store has a field after an undefined one")
                push!(fields, x)
            end
        end
        return ccall(:jl_new_structv, Any, (Any, Ptr{Any}, UInt32), T, fields, length(fields))
    end
    error("the format of a store has no tag $(tag)")
end

# A part that can be undefined: `APART_UNDEF` for that, or the value.
function apart_decode_part!(d::ApartDecoder)
    if peek(d.io, UInt8) === AC_UNDEF
        read(d.io, UInt8)
        return APART_UNDEF
    end
    return apart_decode!(d)
end

function apart_decode_path!(d::ApartDecoder)
    n = apart_read_count(d.io)
    path = Vector{Any}(undef, n)
    for i in 1:n
        path[i] = apart_decode!(d)
    end
    mod = apart_module(Core.tuple(path...))
    mod isa Module || error("the module $(join(path, '.')) is not in this process")
    return mod
end

function apart_decode_typename!(d::ApartDecoder)
    kind = read(d.io, UInt8)
    mod = apart_decode_path!(d)
    name = apart_decode!(d)::Symbol
    isdefined(mod, name) || error("$(mod) has no $(name)")
    x = getglobal(mod, name)
    kind === AC_BINDING && return x
    kind === AC_FUNCTION && return typeof(x)
    error("the format of a store has no kind $(kind) of a type name")
end
