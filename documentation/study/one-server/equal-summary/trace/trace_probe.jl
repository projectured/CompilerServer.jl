# The probe of the trace that the compiler writes for each code instance (step S2 of the plan
# `a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md`).
#
#   julia --project=TREE/Compiler trace_probe.jl package
#       A Julia with a sysimage of before the change. The package `Compiler` of the tree TREE
#       is the compiler of the process, and the probe includes the source of TraceProbe.
#   julia --project=env trace_probe.jl image
#       The Julia of the branch read-trace. The code of TraceProbe comes from its package file.
#
# The probe prints the trace of `TraceProbe.price(::Float64)`, checks it against the reads that
# TraceProbe.jl names, and in the mode `image` counts the code instances of the process with a
# trace and with no trace.
const MODE = only(ARGS)

if MODE == "package"
    using InteractiveUtils, Compiler
    Core.eval(Main, :(@activate Compiler[:codegen]))
    include(joinpath(@__DIR__, "TraceProbe", "src", "TraceProbe.jl"))
    const C = Compiler
elseif MODE == "image"
    using TraceProbe
    const C = Base.Compiler
else
    error("the mode is package or image")
end

function find_instance(f, types::Tuple)
    signature = Tuple{typeof(f), types...}
    for mi in Base.specializations(which(f, types))
        mi.specTypes == signature && return mi
    end
    return nothing
end

function find_code(mi::Core.MethodInstance)
    isdefined(mi, :cache) || return nothing
    ci = mi.cache
    while true
        ci.owner === nothing && ci.max_world == typemax(UInt) && return ci
        isdefined(ci, :next) || return nothing
        ci = ci.next
    end
end

get_trace(ci::Core.CodeInstance) =
    C.traverse_analysis_results(result -> result isa C.ReadTrace ? result : nothing, ci)

show_callee(mi::Core.MethodInstance) = string(mi.def.module, ".", mi.def.name, " ", mi.specTypes)

function check_price()
    TraceProbe.price(1.5)
    ci = find_code(find_instance(TraceProbe.price, (Float64,)))
    ci === nothing && error("price has no valid code")
    trace = get_trace(ci)
    println("the edges of price: ", length(ci.edges))
    for edge in ci.edges
        println("  ", edge)
    end
    if trace === nothing
        println("price has no trace")
        return false
    end
    println("the copies of price: ", length(trace.copies))
    foreach(mi -> println("  ", show_callee(mi)), trace.copies)
    println("the values of price: ", length(trace.values))
    foreach(mi -> println("  ", show_callee(mi)), trace.values)
    names_of(list) = Set(mi.def.name for mi in list if mi.def.module === TraceProbe)
    copies = names_of(trace.copies)
    values = names_of(trace.values)
    checks = [
        ("rate is not in the trace", !(:rate in copies) && !(:rate in values)),
        ("scale is a copy", :scale in copies),
        ("table is a value", :table in values),
        ("pick is a copy", :pick in copies),
        ("offset is a value, from the work on pick", :offset in values),
    ]
    for (name, holds) in checks
        println(holds ? "pass: " : "FAIL: ", name)
    end
    return all(last, checks)
end

function count_traces()
    methods = Method[]
    Base.visit(Core.methodtable) do m
        push!(methods, m)
    end
    with_trace = 0
    with_reads = 0
    no_trace_no_edges = 0
    no_trace = Core.CodeInstance[]
    for m in methods
        for mi in Base.specializations(m)
            isdefined(mi, :cache) || continue
            ci = mi.cache
            while true
                if ci.owner === nothing
                    trace = get_trace(ci)
                    if trace !== nothing
                        with_trace += 1
                        isempty(trace.copies) && isempty(trace.values) || (with_reads += 1)
                    elseif !isdefined(ci, :edges) || isempty(ci.edges)
                        no_trace_no_edges += 1
                    else
                        push!(no_trace, ci)
                    end
                end
                isdefined(ci, :next) || break
                ci = ci.next
            end
        end
    end
    println("code instances with a trace: ", with_trace, ", of them with a read: ", with_reads)
    println("code instances with no trace and no edges: ", no_trace_no_edges)
    println("code instances with no trace and with edges: ", length(no_trace))
    for ci in first(no_trace, 10)
        println("  ", show_callee(ci.def isa Core.MethodInstance ? ci.def : Base.get_ci_mi(ci)))
    end
    return nothing
end

passed = check_price()
MODE == "image" && count_traces()
exit(passed ? 0 : 1)
