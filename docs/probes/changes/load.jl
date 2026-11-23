# A new process loads P from its package file, and then the file of changes.
using P
const OUT = ARGS[1]
const MODE = length(ARGS) > 1 ? ARGS[2] : "stock"
println("load: P.h before the changes: ", P.h([1, 2, 3]))
ji = joinpath(OUT, "Changes.ji"); so = joinpath(OUT, "Changes.so")
header = open(io -> (Base.isvalid_cache_header(io); Base.parse_cache_header(io, ji)), ji)
required = header[3]
depmods = Any[]
for (key, build_id) in required
    M = Base.maybe_loaded_precompile(key, build_id)
    M === nothing && (M = Base.maybe_root_module(key))
    M === nothing && error("no module for $key")
    push!(depmods, M)
end
println("load: dependency modules: ", length(depmods), "; modules of the file: ", header[1])
t = time_ns()
sv = ccall(:jl_restore_package_image_from_file, Any, (Cstring, Any, Cint, Cstring, Cint), so, depmods, false, "Changes", false)
sv isa Exception && throw(sv)
internal = sv[3]::Vector{Any}
println("load: restored; internal objects: ", length(internal), " (", count(x -> x isa Core.CodeInstance, internal), " code instances, ", count(x -> x isa Method, internal), " methods)")
Changes = (sv[1]::Vector{Any})[1]::Module
if MODE == "insert"
    for m in Changes.METHODS
        ccall(:jl_method_table_insert, Cvoid, (Any, Any, Ptr{Cvoid}), Core.methodtable, m, C_NULL)
    end
end
if MODE == "stock"
    Base.ReinferUtils.insert_backedges_typeinf(internal)
else
    # Install the names that the file carries, with the stock replace of a
    # binding (it makes the code that read the old meaning invalid). Then check
    # the code of the file with the world of now as the world of the images:
    # the file was written with these names.
    # A replace of a name marks each method of the module that reads the name:
    # code of a package file for it is not trusted. The code of this file was
    # compiled with the new meaning, so the marks of these replaces go again.
    marked(mods) = (list = Method[]; Base.visit(m -> (m.module in mods && (m.did_scan_source & 0x4) != 0 && push!(list, m)), Core.methodtable); list)
    mods = Set{Module}(e[1] for e in Changes.BINDINGS)
    marked_before = Set{Method}(marked(mods))
    for (mod, name, kind, value) in Changes.BINDINGS
        b = convert(Core.Binding, GlobalRef(mod, name))
        old = Base.lookup_binding_partition(Base.get_world_counter(), b)
        r = ccall(:jl_replace_binding, Ptr{Cvoid}, (Any, Any, Any, Cint), b, old, value, kind)
        # The file was written with this meaning of the name: for its code the
        # name has it since the world of the images.
        p = b.partitions
        k = findfirst(==(:min_world), fieldnames(Core.BindingPartition))
        unsafe_store!(Ptr{UInt}(pointer_from_objref(p)) + fieldoffset(Core.BindingPartition, k), Base.get_require_world())
        println("load:   binding ", name, " installed: ", r != C_NULL)
    end
    for m in marked(mods)
        m in marked_before || (@atomic m.did_scan_source &= ~0x04)
    end
    Base.ReinferUtils.insert_backedges_typeinf(internal)
end
println("load: the load took ", round((time_ns() - t) / 1e6; digits = 2), " ms")
valid = count(x -> x isa Core.CodeInstance && x.max_world == typemax(UInt), internal)
println("load: valid code instances: ", valid)
for x in internal
    x isa Core.CodeInstance && x.max_world != typemax(UInt) && println("load:   not valid: ", x.def.def isa Method ? x.def.specTypes : x.def)
end
println("load: P.h after the changes: ", Base.invokelatest(P.h, [1, 2, 3]))
Base.invokelatest(P.main)
# A specialization of the edited method that the file of changes does not hold.
try
    println("load: P.f(1.5) = ", Base.invokelatest(P.f, 1.5))
catch e
    println("load: P.f(1.5) fails: ", sprint(showerror, e))
end
println("load: names of P: ", sort!(filter(n -> !(n in (:P, :eval, :include)), names(P; all = true))))
