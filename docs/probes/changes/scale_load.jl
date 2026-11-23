# The program with the image of the first build loads the file of changes and
# runs its entry.
#   julia --sysimage=<image of the app> scale_load.jl <out>
const T0 = time_ns()
const OUT = ARGS[1]
loaded(name::Symbol) = only(m for m in Base.loaded_modules_array() if nameof(m) === name)
marked(mods) = (list = Method[]; Base.visit(m -> (m.module in mods && (m.did_scan_source & 0x4) != 0 && push!(list, m)), Core.methodtable); list)
function load_changes(out::String)
    ji = joinpath(out, "Changes.ji"); so = joinpath(out, "Changes.so")
    header = open(io -> (Base.isvalid_cache_header(io); Base.parse_cache_header(io, ji)), ji)
    depmods = Any[]
    for (key, build_id) in header[3]
        M = Base.maybe_loaded_precompile(key, build_id)
        M === nothing && (M = Base.maybe_root_module(key))
        M === nothing && error("no module for $key")
        push!(depmods, M)
    end
    t1 = time_ns()
    sv = ccall(:jl_restore_package_image_from_file, Any, (Cstring, Any, Cint, Cstring, Cint), so, depmods, false, "Changes", false)
    sv isa Exception && throw(sv)
    t2 = time_ns()
    internal = sv[3]::Vector{Any}
    Changes = (sv[1]::Vector{Any})[1]::Module
    bindings = Base.invokelatest(getglobal, Changes, :BINDINGS)::Vector{Any}
    if !isempty(bindings)
        mods = Set{Module}(e[1] for e in bindings)
        marked_before = Set{Method}(marked(mods))
        k = findfirst(==(:min_world), fieldnames(Core.BindingPartition))
        for (mod, name, kind, value) in bindings
            b = convert(Core.Binding, GlobalRef(mod, name))
            old = Base.lookup_binding_partition(Base.get_world_counter(), b)
            ccall(:jl_replace_binding, Ptr{Cvoid}, (Any, Any, Any, Cint), b, old, value, kind) == C_NULL && error("no replace of $mod.$name")
            unsafe_store!(Ptr{UInt}(pointer_from_objref(b.partitions)) + fieldoffset(Core.BindingPartition, k), Base.get_require_world())
        end
        for m in marked(mods)
            m in marked_before || (@atomic m.did_scan_source &= ~0x04)
        end
    end
    t2b = time_ns()
    Base.ReinferUtils.insert_backedges_typeinf(internal)
    t3 = time_ns()
    for x in internal
        x isa Core.CodeInstance && x.max_world != typemax(UInt) && !occursin("Main.", string(x.def.def isa Method ? x.def.specTypes : x.def)) && println(stderr, "SL not valid: ", x.def.def isa Method ? x.def.specTypes : x.def)
    end
    cis = count(x -> x isa Core.CodeInstance, internal)
    valid = count(x -> x isa Core.CodeInstance && x.max_world == typemax(UInt), internal)
    return (header_ms = (t1 - T0) / 1e6, restore_ms = (t2 - t1) / 1e6, names_ms = (t2b - t2) / 1e6, names = length(bindings), check_ms = (t3 - t2b) / 1e6, code_instances = cis, valid = valid,
            methods = count(x -> x isa Method, internal))
end
r = isfile(joinpath(OUT, "Changes.so")) ? load_changes(OUT) : nothing
Base.invokelatest(getglobal(loaded(:GenApp), :julia_main))
println(stderr, "SL changes: ", r)
