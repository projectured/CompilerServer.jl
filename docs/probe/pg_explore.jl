# pg_explore.jl: the layout of the image in a process, and the header of an object of the image.
at = ccall(:jl_object_image_offset, Any, (Any,), Core)
base = UInt(pointer_from_objref(Core)) - UInt(at[2]) * 8
println(VERSION, "; image index ", at[1], "; base 0x", string(base; base = 16))
found = false
for line in eachline("/proc/self/maps")
    f = split(line; limit = 6)
    a, b = parse.(UInt, split(f[1], '-'); base = 16)
    path = length(f) >= 6 ? f[6] : ""
    if a <= base < b || (found && occursin("sys.so", path))
        global found = true
        println("  ", f[1], " ", f[2], " ", round((b - a) / 2^20; digits = 1), " MB  ", path)
    end
end
header(@nospecialize(x)) = unsafe_load(Ptr{UInt}(ccall(:jl_value_ptr, Ptr{Cvoid}, (Any,), x)) - 8)
for (name, x) in (("Core", Core), ("Int", Int), ("DataType", DataType), ("Vector", Vector), ("svec", Core.svec(1, 2)),
                  ("Base.Docs", Base.Docs), ("a method", first(methods(sin))), ("typename", Int.name))
    in_image = ccall(:jl_object_image_offset, Any, (Any,), x) !== nothing
    println("  header of ", name, ": 0x", string(header(x); base = 16), "; in the image: ", in_image)
end
println("  loaded modules with Gen: ", [k.name for (k, m) in Base.loaded_modules if startswith(k.name, "Gen") || k.name == "CompilerServer"])
println("  Main has GenApp: ", isdefined(Main, :GenApp))
G = first(m for (k, m) in Base.loaded_modules if k.name == "GenApp")
println("  PAINTERS: ", typeof(G.PAINTERS), " length ", length(G.PAINTERS), "; in the image: ", ccall(:jl_object_image_offset, Any, (Any,), G.PAINTERS) !== nothing,
        "; its memory in the image: ", ccall(:jl_object_image_offset, Any, (Any,), G.PAINTERS.ref.mem) !== nothing)
println("  names of GenLow: ", length(names(G.GenLow)), "; exported leaf1: ", Base.isexported(G.GenLow, :leaf1), "; leaf2 defined: ", isdefined(G.GenLow, :leaf2))
println("  soft-dirty: clear_refs writable: ", iswritable("/proc/self/clear_refs"))
