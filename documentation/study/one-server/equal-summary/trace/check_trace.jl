# The checks of the trace over the code of the package files of a sample (step S2 of the plan
# `a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`). Run it with the Julia of the
# branch read-trace, in the environment of the sample, with the names of its packages:
#
#   julia --startup-file=no --project=environment/all check_trace.jl ProjecturedPlatformTest CompilerServer
#
# It counts the code instances of the native compiler with a trace and with none, and checks each
# copy that the debug information shows: the inline step copied the code of each callee that the
# first level of the debug information of a caller names, so the trace of the caller must name
# that callee as a copy.

for name in ARGS
    Core.eval(Main, Expr(:using, Expr(:., Symbol(name))))
end

get_trace(result) = result isa Base.Compiler.ReadTrace ? result : nothing

function find_trace(ci::Core.CodeInstance)
    isdefined(ci, :analysis_results) || return nothing
    return Base.Compiler.traverse_analysis_results(get_trace, ci)
end

method_of(def) = def isa Core.MethodInstance ? def.def : def

function check_code(ci::Core.CodeInstance, counts::Dict{String, Int}, misses::Vector{String})
    trace = find_trace(ci)
    if trace === nothing
        counts[isdefined(ci, :edges) && !isempty(ci.edges) ? "no_trace_with_edges" : "no_trace_no_edges"] += 1
        return nothing
    end
    counts["with_trace"] += 1
    (isempty(trace.copies) && isempty(trace.values)) || (counts["with_read"] += 1)
    counts["copies"] += length(trace.copies)
    counts["values"] += length(trace.values)
    isdefined(ci, :debuginfo) || return nothing
    copied = Base.IdSet{Any}()
    for mi in trace.copies
        push!(copied, mi)
        push!(copied, mi.def)
    end
    for edge in ci.debuginfo.edges
        edge isa Core.DebugInfo || continue
        def = edge.def
        def isa Union{Core.MethodInstance, Method} || continue
        counts["inlined"] += 1
        (def in copied || method_of(def) in copied) && continue
        counts["inlined_not_in_trace"] += 1
        length(misses) < 20 && push!(misses, describe_miss(ci, trace, def))
    end
    return nothing
end

function find_inlined_defs(ci::Core.CodeInstance)
    defs = Any[]
    isdefined(ci, :debuginfo) || return defs
    for edge in ci.debuginfo.edges
        edge isa Core.DebugInfo && push!(defs, edge.def)
    end
    return defs
end

function describe_miss(ci::Core.CodeInstance, trace, def)
    io = IOBuffer()
    mi = Base.get_ci_mi(ci)
    println(io, mi, "  inlines  ", def)
    println(io, "      worlds ", ci.min_world, ":", ci.max_world, ", module ", mi.def isa Method ? mi.def.module : mi.def,
            ", source ", typeof(ci.inferred), ", edges ", length(ci.edges))
    println(io, "      copies ", collect(trace.copies))
    println(io, "      values ", collect(trace.values))
    println(io, "      inlined ", find_inlined_defs(ci))
    for copied in trace.copies
        isdefined(copied, :cache) || continue
        inner = Any[]
        code = copied.cache
        while true
            code.owner === nothing && append!(inner, find_inlined_defs(code))
            isdefined(code, :next) || break
            code = code.next
        end
        any(d -> d === def || method_of(d) === method_of(def), inner) &&
            println(io, "      the copy ", copied, " inlined it itself")
    end
    return String(take!(io))
end

function main()
    methods = Method[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    counts = Dict{String, Int}("with_trace" => 0, "with_read" => 0, "no_trace_with_edges" => 0, "no_trace_no_edges" => 0,
                               "copies" => 0, "values" => 0, "inlined" => 0, "inlined_not_in_trace" => 0)
    misses = String[]
    no_trace = String[]
    for m in methods, mi in Base.specializations(m)
        isdefined(mi, :cache) || continue
        ci = mi.cache
        while true
            if ci.owner === nothing
                before = counts["no_trace_with_edges"]
                check_code(ci, counts, misses)
                counts["no_trace_with_edges"] > before && length(no_trace) < 20 && push!(no_trace, string(mi))
            end
            isdefined(ci, :next) || break
            ci = ci.next
        end
    end
    for key in sort!(collect(keys(counts)))
        println(rpad(key, 24), counts[key])
    end
    println("code with edges and no trace, the first 20:")
    foreach(line -> println("  ", line), no_trace)
    println("inlined code that the trace does not name, the first 20:")
    foreach(line -> println("  ", line), misses)
    return nothing
end

main()
