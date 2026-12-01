# pg_facts.jl: the layouts of the runtime objects that the walk of the owners reads, in the Julia of the image.
for T in (Method, Core.MethodInstance, Core.CodeInstance, Core.TypeName, Core.MethodTable, Core.MethodCache,
          Core.TypeMapLevel, Core.TypeMapEntry, Core.Binding, Core.BindingPartition, DataType, Base.Docs.MultiDoc, Base.Docs.DocStr)
    println(T, " (", sizeof(T), " bytes): ", join((string(fieldname(T, i), "+", fieldoffset(T, i), Base.isfieldatomic(T, i) ? "a" : "") for i in 1:fieldcount(T)), " "))
end
println("Module: fields ", fieldcount(Module), "; sizeof gives ", try sizeof(Module) catch e; sprint(showerror, e) end)
println("typeof(Core.methodtable) = ", typeof(Core.methodtable))
println("Base.Docs.META = ", Base.Docs.META)
println("Vector{Any}: ", sizeof(Vector{Any}), " ", fieldnames(Vector{Any}), "; Memory{Any}: ", fieldnames(Memory{Any}), "; MemoryRef: ", fieldnames(MemoryRef{Any}))
println("IdDict: ", fieldnames(IdDict{Any,Any}), "; Dict: ", fieldnames(Dict{Symbol,Any}))
