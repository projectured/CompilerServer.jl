# The work of the provider that the writer of a package file runs with parts, run
# once when this package compiles: its package file then holds the code of that
# work, also the code of the format of the records and the manifests, and
# the writer compiles none of it.

function apart_precompile_workload(store::String)
    world = Base.get_world_counter()
    apart_threads()
    mi = Base.method_instance(Tuple{typeof(apart_threads)})
    ci = mi === nothing ? nothing : apart_cached(mi, world)
    m = which(apart_threads, Tuple{})
    ref = apart_method_ref(m)
    edges = ci === nothing || !isdefined(ci, :edges) ? Any[] : Any[apart_key(e) for e in ci.edges]
    deep = ci isa Core.CodeInstance ? UInt64(apart_code_identity(ci, Set{String}(), world)) : UInt64(0)
    entry = ApartEntry((Tuple{typeof(apart_threads)}, ref, Int, Union{}, Int32(0), nothing, UInt32(0), edges,
                        Tuple{Tuple, Symbol, String}[((:CompilerServer,), :APART_INVOKE_CONST,
                                                      apart_binding_print(CompilerServer, :APART_INVOKE_CONST))],
                        Int32(APART_INVOKE_SPECSIG), "julia_apart_threads", "julia_apart_threads", deep))
    types = Dict{String, Vector{String}}()
    seen = IdDict{Core.TypeName, Nothing}()
    keys = Any[apart_keyof(:value, 1), apart_keyof(:mi, Tuple{typeof(apart_threads)}, ref)]
    apart_record_types!(types, seen, keys)
    apart_record_types!(types, seen, (entry.types, entry.sig, entry.rettype, entry.exctype, entry.const_key, entry.edges))
    name = string("japart_", string(apart_settings_hash(); base = 16))
    part = (name = name, object = UInt8[0x00], keys = keys, entries = Any[entry],
            calls = Tuple{String, Int32}[(name, Int32(APART_INVOKE_SPECSIG))],
            callees = Any[ApartCallee((name, Tuple{typeof(apart_threads)}, ref, Int))], types = types,
            identity = deep)
    _, version = apart_store_part!(store, part)
    apart_part_summary(store, part, version)
    for v in apart_versions(store, name)
        record = apart_read_record(store, name, v)
        record === nothing && continue
        if ci isa Core.CodeInstance
            apart_record_holds(store, name, v, record, ci, IdDict{Any, Tuple{Tuple, Symbol, Tuple}}(),
                               ApartGlobalPrints(), world, IdDict{Core.MethodInstance, Core.CodeInstance}(),
                               Dict{Symbol, Int}())
        end
        apart_touch(store, name, v)
    end
    counts = (held = 1, new = 0, linked = 1, emit_seconds = 0.0, reasons = Dict{Symbol, Int}(:edges => 1),
              round_trip_changes = 0)
    apart_write_manifest(store, "workload"; settings = apart_settings(), root = store, parts = [(name, version)],
                         counts)
    apart_read_manifest(store, "workload")
    apart_read_last(store, "workload")
    apart_read_last(store)
    apart_clean_store(store; grace = 0)
    return nothing
end

# A small function for the workload of the emission: a call, a struct, a
# constant and a closure.
struct ApartWorkloadBox
    x::Int
end
const APART_WORKLOAD_SCALE = 3
apart_workload_inner(b::ApartWorkloadBox) = b.x * APART_WORKLOAD_SCALE
apart_workload_function(n::Int) = sum(i -> apart_workload_inner(ApartWorkloadBox(i)), 1:n)

if ccall(:jl_generating_output, Cint, ()) == 1
    let store = mktempdir()
        try
            apart_precompile_workload(store)
            # The emission of new parts, as a writer does it for the functions
            # whose parts do not hold.
            compile_apart([Base.method_instance(Tuple{typeof(apart_workload_function), Int})];
                          file = joinpath(store, "emission"))
        finally
            rm(store; recursive = true, force = true)
            # The package file saves each global of this package: the workload
            # leaves nothing of its process in them.
            apart_forget_caches!()
            APART_SETTINGS_HASH[] = nothing
            APART_FOR_IMAGE[] = false
        end
    end
end
