# A probe of the trace in a cycle of calls (step S2 of the plan
# `a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`). The functions copy the form of
# `==(::WeakRef, ::Module)`: the caller inlines a callee that calls the caller again. Run it with the
# Julia of the branch read-trace:
#
#   julia --startup-file=no cycle_probe.jl

struct Box
    value::Any
end
box_equal(box::Box, other) = box_isequal(box.value, other)
box_isequal(x, y) = box_compare(x, y)::Bool
box_compare(x, y) = x === y
box_compare(x::Box, y) = box_equal(x, y)

get_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing

function show_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return println(mi, ": no code")
    ci = mi.cache
    while true
        if ci.owner === nothing
            trace = isdefined(ci, :analysis_results) ?
                Base.Compiler.traverse_analysis_results(get_trace, ci) : nothing
            inlined = Any[edge.def for edge in ci.debuginfo.edges if edge isa Core.DebugInfo]
            println(mi)
            println("    copies  ", trace === nothing ? "no trace" : collect(trace.copies))
            println("    values  ", trace === nothing ? "no trace" : collect(trace.values))
            println("    inlined ", inlined)
        end
        isdefined(ci, :next) || break
        ci = ci.next
    end
end

function show_cached(f, types)
    mi = Base.method_instance(f, types)
    mi === nothing ? println(f, types, ": no instance") : show_code(mi)
end

precompile(box_equal, (Box, Module))
for (f, types) in ((box_equal, (Box, Module)), (box_isequal, (Any, Module)), (box_compare, (Any, Module)),
                   (box_compare, (Box, Module)))
    show_cached(f, types)
end
println("-- in the image --")
show_cached(==, (WeakRef, Module))
show_cached(isequal, (Any, Module))

# A new method ends the code of the image, so that the compiler of this process infers it again.
struct Other end
Base.isequal(::Other, ::Module) = false
order = get(ARGS, 1, "caller")
println("-- inferred again, ", order, " first --")
if order == "caller"
    precompile(==, (WeakRef, Module))
    precompile(isequal, (Any, Module))
else
    precompile(isequal, (Any, Module))
    precompile(==, (WeakRef, Module))
end
show_cached(==, (WeakRef, Module))
show_cached(isequal, (Any, Module))
