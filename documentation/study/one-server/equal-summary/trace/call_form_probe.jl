# The form of the entry of a method instance before and after a change that keeps the signature
# and changes the count of the type parameters of the method.
#
# `Tuple{typeof(f), Vector{T}} where T` and `Tuple{typeof(f), Vector}` are equal types, so the
# second method replaces the first. For a method instance whose types are not concrete, the old
# method needs no type parameter and the new method needs one at run time. The case `f` has a
# specialized entry before the change. The case `h` has a boxed result and four arguments that
# need a box, so its entry before the change takes the form `args`, and the flag of a specialized
# entry is clear before and after the change.
#
# Run it with the Julia of the branch `current-code`:
#     julia --startup-file=no call_form_probe.jl

const ARGS_ENTRY = unsafe_load(cglobal(:jl_fptr_args_addr, Ptr{Cvoid}))
const SPARAM_ENTRY = unsafe_load(cglobal(:jl_fptr_sparam_addr, Ptr{Cvoid}))
const CONST_ENTRY = unsafe_load(cglobal(:jl_fptr_const_return_addr, Ptr{Cvoid}))

# The form of the entry of `code`: the kind of its pointer of the call.
function get_entry_form(code::Core.CodeInstance)
    pointer = code.invoke
    pointer == ARGS_ENTRY && return "args"
    pointer == SPARAM_ENTRY && return "sparam"
    pointer == CONST_ENTRY && return "const"
    pointer == C_NULL && return "none"
    return "specsig"
end

function describe_instances(label::String, method::Method)
    for mi in Base.specializations(method)
        code = isdefined(mi, :cache) ? string(get_entry_form(mi.cache), " flags=", mi.cache.flags) : "no code"
        println(label, ": ", mi.specTypes, " sparams=", mi.sparam_vals, " ", code)
    end
end

println("the signatures are equal types: ", (Tuple{typeof(identity), Vector{T}} where T) == Tuple{typeof(identity), Vector})

println("--- f: a specialized entry before the change")
@noinline f(@nospecialize(x::Vector)) = length(x)
g(x) = f(x)
g(Any[1]); g([1, 2])
old_f = only(methods(f))
describe_instances("old", old_f)
@noinline f(@nospecialize(x::Vector{T})) where {T} = length(x) + 100
println("the second method replaces the first: ", length(methods(f)) == 1 && only(methods(f)) !== old_f)

println("--- h: the entry form args before the change")
@noinline h(@nospecialize(x::Vector), @nospecialize(a), @nospecialize(b), @nospecialize(c)) = x
precompile(h, (Vector, Any, Any, Any))
describe_instances("old", only(methods(h)))
@noinline h(@nospecialize(x::Vector{T}), @nospecialize(a), @nospecialize(b), @nospecialize(c)) where {T} = x
println("precompile of the new method for the old types: ", precompile(h, (Vector, Any, Any, Any)))
match = only(Base._methods_by_ftype(Tuple{typeof(h), Vector, Any, Any, Any}, -1, Base.get_world_counter()))
mi = Base.specialize_method(match)
println("the new instance for the old types: ", mi.specTypes, " sparams=", mi.sparam_vals)
code = Base.Compiler.typeinf_ext_toplevel(Base.Compiler.NativeInterpreter(), mi, Base.Compiler.SOURCE_MODE_ABI)
println("its code after inference: ", code === nothing ? "none" : string(get_entry_form(code), " flags=", code.flags))
