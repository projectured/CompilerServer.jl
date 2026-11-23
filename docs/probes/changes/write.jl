# A process that loaded P from its package file edits one function and writes
# only the changes, as a package file of the module `Changes`.
using P
const OUT = ARGS[1]
const OUT_O = joinpath(OUT, "Changes.o.a")
const OUT_JI = joinpath(OUT, "Changes.ji")
const NEWLY = Any[]    # the runtime does not keep the list alive
in_image(@nospecialize(x)) = ccall(:jl_object_in_image, UInt8, (Any,), x) != 0
function set_option!(name::Symbol, value)
    index = findfirst(==(name), fieldnames(Base.JLOptions))
    T = fieldtype(Base.JLOptions, index)
    p = Ptr{T}(cglobal(:jl_options, Base.JLOptions)) + fieldoffset(Base.JLOptions, index)
    unsafe_store!(p, value isa String ? pointer(value) : T(value))
end
# The session starts: the module of the changes is the module of the build, so
# each new root of a method gets its key.
function begin_session()
    set_option!(:incremental, 1)
    set_option!(:outputji, OUT_JI)
    m = Core.eval(Base.__toplevel__, :(module Changes
        const METHODS = Any[]
        const BINDINGS = Any[]
    end))
    set_option!(:outputji, C_NULL)
    set_option!(:incremental, 0)
    return m
end
const Changes = begin_session()
const KIND = length(ARGS) > 1 ? ARGS[2] : "body"
const EDITS = Dict(
    "body" => [:(f(x) = x + 10)],
    "closure" => [:(f(x) = sum(y -> y + x, (10, 0)))],
    "newname" => [:(k(x) = x + 10), :(f(x) = k(x))],
    "struct" => [:(struct S; a::Float64; end), :(s(x::S) = x.a + 1)],
    "const" => [:(const LIMIT = 10), :(f(x) = x + LIMIT)],
)
println("write: before the edit: ", P.h([1, 2, 3]))
for ex in EDITS[KIND]
    Core.eval(P, ex)
end
println("write: after the edit (", KIND, "): ", Base.invokelatest(P.h, [1, 2, 3]))
precompile(P.main, ())

# The new methods and the new code instances of the modules of images.
function new_code()
    methods_new = Any[]; cis = Any[]
    Base.visit(Core.methodtable) do m
        m.module === P || return
        begin
            in_image(m) || push!(methods_new, m)
            for mi in Base.specializations(m)
                isdefined(mi, :cache) || continue
                ci = mi.cache
                while true
                    if !in_image(ci) && ci.max_world == typemax(UInt) && ci.owner === nothing
                        push!(cis, ci)
                    end
                    isdefined(ci, :next) || break
                    ci = ci.next
                end
            end
        end
    end
    return methods_new, cis
end
function write_changes()
    methods_new, cis = new_code()
    println("write: new methods: ", length(methods_new), ", new code instances: ", length(cis))
    for ci in cis
        println("write:   ", ci.def.def.name, " ", ci.def.specTypes, " inferred: ", isdefined(ci, :inferred) && ci.inferred !== nothing)
    end
    append!(Changes.METHODS, methods_new)
    for m in methods_new
        println("write:   new method ", m.sig)
    end
    # The names of the module whose meaning the session made or changed.
    for name in Base.unsorted_names(P; all = true, imported = true)
        b = convert(Core.Binding, GlobalRef(P, name))
        isdefined(b, :partitions) || continue
        p = b.partitions
        (in_image(p) || p.max_world != typemax(UInt)) && continue
        kind = Base.binding_kind(p)
        println("write:   binding ", name, " kind ", kind, " new binding: ", !in_image(b), " restriction: ", isdefined(p, :restriction) ? typeof(p.restriction) : nothing)
        Base.is_defined_const_binding(kind) || continue
        push!(Changes.BINDINGS, (P, name, Int(kind), p.restriction))
    end
    println("write: bindings to carry: ", length(Changes.BINDINGS))
    println("write: build id of Changes: ", Base.module_build_id(Changes))
    # The code instances that the package file must hold.
    ccall(:jl_set_newly_inferred, Cvoid, (Any,), NEWLY)
    ccall(:jl_tag_newly_inferred_enable, Cvoid, ())
    for ci in cis
        ccall(:jl_push_newly_inferred, Cvoid, (Any,), ci)
    end
    ccall(:jl_tag_newly_inferred_disable, Cvoid, ())
    ccall(:jl_set_session_methods, Cvoid, (Any,), Changes.METHODS)
    set_option!(:incremental, 1)
    set_option!(:outputo, OUT_O)
    set_option!(:outputji, OUT_JI)
    exit(0)    # the exit of Julia closes its listeners and writes the output
end
write_changes()
