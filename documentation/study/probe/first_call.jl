# The probe of machine code from the store at the first call of a function.
#
# The claim: a process that has the definitions of a project and no machine code
# for them runs its workload with the parts of a store, and compiles nothing.
# The probe runs the workload of the generated test project (`bench/generate.jl`)
# in four kinds of process, each one new, and compares the output, the count of
# the functions that the process compiles, the time and the memory:
#
#   stock    the package files hold the code of the precompile workload
#   jit      the package files hold no code of the workload: the process compiles
#   batch    as `jit`, and the process installs each part of the store first
#   demand   as `jit`, and the process installs a part when the runtime asks for
#            the code of its function
#
# The packages of `stock` are the generated ones. The packages of the other
# kinds are a copy with no workload block and no C entry: the writer of a
# package file infers the top-level block of the workload as a whole, also when
# `GEN_WORKLOAD=no` makes its condition false, and it compiles what a C entry
# calls. So only a copy with neither gives a package file with no code.
#
# The question of `demand` needs no change of Julia. The runtime calls the
# function of `jl_typeinf_func` when a method instance has no code, and it takes
# a code instance with code as the answer (`jl_compile_method_very_internal`).
# `jl_set_typeinf_func` sets that function.
#
#   julia --startup-file=no --threads=1 --project=<CompilerServer.jl> documentation/study/probe/first_call.jl <work dir> [small|medium] [runs]

const SERVER = normpath(joinpath(@__DIR__, "..", "..", ".."))
const FILE = @__FILE__

# The workload: the three reports and a run of the application on a buffer. It
# is a top-level form, which the interpreter runs, so that no function of this
# file is a part of the measure.
const WORKLOAD = :(let io = IOBuffer()
                       a = GenLow.report()
                       b = GenMid.report()
                       c = GenApp.report()
                       GenApp.run_to(io, 2)
                       (string(a, " ", b, " ", c), String(take!(io)))
                   end)

# A small package for a store of its own. An install of that store compiles the
# code of the install before the measure, as a first use does. Its function is
# in a package, because the check of an install takes only code whose globals
# exist since the world of the system image, as the globals of a package file do.
const WARM_PACKAGE = """
module ProbeWarm
struct WarmBox
    x::Int
end
const WEIGHTS = [3, 5]
warm_inner(b::WarmBox) = b.x * WEIGHTS[1]
warm_function(n::Int) = sum(i -> warm_inner(WarmBox(i)), 1:n)
end
"""
const WARM_PROJECT = """
name = "ProbeWarm"
uuid = "5d2f8c1e-7a43-4b0e-9c55-3e1f6a2b7d90"
version = "0.1.0"
"""
warm_mi() = Base.method_instance(Tuple{typeof(getglobal(getglobal(Main, :ProbeWarm), :warm_function)), Int})

# The memory of this process in kB: the resident size, the part of it that no
# other process shares, and the part of that which this process wrote.
function memory()
    rss = 0
    private = 0
    dirty = 0
    for l in eachline("/proc/self/smaps_rollup")
        startswith(l, "Rss:") && (rss = parse(Int, split(l)[2]))
        (startswith(l, "Private_Clean:") || startswith(l, "Private_Dirty:")) && (private += parse(Int, split(l)[2]))
        startswith(l, "Private_Dirty:") && (dirty = parse(Int, split(l)[2]))
    end
    return (rss = rss, private = private, dirty = dirty)
end

# ── The store by demand ──────────────────────────────────────────────────────

mutable struct Demand
    file::String
    versions::Vector{Tuple{String, String}}
    parts::Vector{Any}
    by_types::IdDict{Any, Vector{Int}}     # the types of a method instance to its parts
    by_name::Dict{String, Int}
    done::BitVector                        # a part that an install took
    busy::Bool
    questions::Int
    hits::Int
    misses::Int
    nested::Int
    other::Int
    installs::Int
    linked::Int
    hook_ns::UInt64
    max_ns::UInt64
    install_compile::Float64
    missed::Vector{Any}
end

function open_store(CS, file::String, product::String = "apart")
    manifest = CS.apart_read_manifest(file, product)
    manifest === nothing && error("no store at $file")
    versions = Tuple{String, String}[(n, v) for (n, v) in manifest.parts if isfile(CS.apart_object_file(file, n, v))]
    parts = Any[CS.apart_read_record(file, n, v) for (n, v) in versions]
    keepat!(versions, Bool[p !== nothing for p in parts])
    filter!(!isnothing, parts)
    by_types = IdDict{Any, Vector{Int}}()
    by_name = Dict{String, Int}()
    for (k, part) in enumerate(parts)
        by_name[part.name] = k
        isempty(part.entries) && continue
        e = part.entries[1]
        e.sig === nothing && continue
        push!(get!(() -> Int[], by_types, e.types), k)
    end
    return Demand(file, versions, parts, by_types, by_name, falses(length(parts)), false,
                  0, 0, 0, 0, 0, 0, 0, UInt64(0), UInt64(0), 0.0, Any[])
end

const DEMAND = Ref{Demand}()
const SERVER_MODULE = Ref{Module}()
const STOCK = Base.Compiler.typeinf_ext_toplevel

# The code instance with code that the store gives for `mi`, or `nothing`. The
# install takes the part of `mi` and each part that it calls and that this
# process did not install before, because a call between parts is a direct call.
function answer(S::Demand, mi::Core.MethodInstance)
    CS = SERVER_MODULE[]
    ks = get(S.by_types, mi.specTypes, nothing)
    ks === nothing && (push!(S.missed, (mi, "the store has no part with these types")); return nothing)
    k = 0
    for j in ks
        e = S.parts[j].entries[1]
        if CS.apart_value(CS.apart_keyof(:mi, e.types, e.sig)) === mi
            k = j
            break
        end
    end
    k == 0 && (push!(S.missed, (mi, "no part of these types is of this method instance")); return nothing)
    was_done = S.done[k]
    if !S.done[k]
        set = Int[k]
        seen = Set{Int}(k)
        i = 1
        while i <= length(set)
            for (name, _) in S.parts[set[i]].calls
                j = get(S.by_name, name, 0)
                (j == 0 || S.done[j] || j in seen) && continue
                push!(seen, j)
                push!(set, j)
            end
            i += 1
        end
        r = CS.apart_install_parts(S.file, S.versions[set], S.parts[set])
        S.done[set] .= true
        S.installs += 1
        S.linked += r.linked
        S.install_compile += r.compile_seconds
    end
    ci = CS.apart_cached(mi, Base.get_world_counter())
    ci isa Core.CodeInstance && getfield(ci, :invoke, :acquire) != C_NULL && return ci
    push!(S.missed, (mi, string("the part ", was_done ? "was installed before" : "is installed now", " and ",
                                ci isa Core.CodeInstance ? "its code instance has no code" : "no code instance holds for this world")))
    return nothing
end

# The function that the runtime calls when a method instance has no code.
function first_call(mi::Core.MethodInstance, world::UInt, source_mode::UInt8, trim_mode::UInt8)
    S = DEMAND[]
    if S.busy
        # The code of the answer itself asks: the compiler of this process answers.
        S.nested += 1
        return STOCK(mi, world, source_mode, trim_mode)
    end
    if source_mode != 0x01
        S.other += 1
        return STOCK(mi, world, source_mode, trim_mode)
    end
    S.busy = true
    t = time_ns()
    ci = nothing
    try
        S.questions += 1
        # The method instance of the question first: a call with a known callee
        # asks with the exact types. Then the method instance that a call by
        # dynamic dispatch compiles, which can have wider types.
        n = length(S.missed)
        ci = answer(S, mi)
        if ci === nothing
            mi2 = ccall(:jl_normalize_to_compilable_mi, Any, (Any,), mi)::Core.MethodInstance
            mi2 === mi || (ci = answer(S, mi2))
        end
        ci === nothing || resize!(S.missed, n)
    finally
        d = time_ns() - t
        S.hook_ns += d
        d > S.max_ns && (S.max_ns = d)
        S.busy = false
    end
    if ci === nothing
        S.misses += 1
        return STOCK(mi, world, source_mode, trim_mode)
    end
    S.hits += 1
    return ci
end

set_hook(f) = ccall(:jl_set_typeinf_func, Cvoid, (Any,), f)

# ── A child process ──────────────────────────────────────────────────────────

# The signatures of the lines of a recording of `@trace_compile`.
function recorded_signatures(CS, file::String)
    scope = CS.oracle_scope()
    sigs = Any[]
    for line in eachline(file)
        i = findfirst("precompile(", line)
        i === nothing && continue
        j = findlast(')', line)
        text = line[last(i) + 1:prevind(line, j)]
        startswith(text, "Tuple{") || continue
        sig = try
            Core.eval(scope, Meta.parse(text))
        catch
            nothing
        end
        sig isa Type && push!(sigs, sig)
    end
    return unique(sigs)
end

function method_instances(sigs)
    mis = Core.MethodInstance[]
    for sig in sigs
        # `Base.method_instance` of stock Julia ends the process for a signature
        # that is a `UnionAll`, and makes later calls run a wrong method for an
        # argument type that is a `Union`.
        sig isa DataType && !any(p -> p isa Union, sig.parameters) || continue
        mi = try
            Base.method_instance(sig)
        catch
            nothing
        end
        mi isa Core.MethodInstance && push!(mis, mi)
    end
    return unique(mis)
end

function child(mode::String, work::String)
    store = joinpath(work, "store")
    warm = joinpath(work, "warm")
    m0 = memory()
    # Each kind loads the package of the server, so that each kind starts from
    # the same loaded code.
    @eval using CompilerServer
    CS = Base.invokelatest(getglobal, Main, :CompilerServer)
    SERVER_MODULE[] = CS
    @eval using ProbeWarm
    t_load = @elapsed @eval using GenLow, GenMid, GenApp
    m_loaded = memory()
    mode == "load" && return println("LOADED in ", round(t_load; digits = 2), " s")
    if mode == "compile"
        sigs = Base.invokelatest(recorded_signatures, CS, joinpath(work, "record.stderr"))
        mis = Base.invokelatest(method_instances, sigs)
        t = @elapsed r = Base.invokelatest(CS.compile_apart, mis; file = store)
        Base.invokelatest(CS.compile_apart, [Base.invokelatest(warm_mi)]; file = warm)
        bytes = sum(filesize(joinpath(d, f)) for (d, _, fs) in walkdir(joinpath(store, "pool")) for f in fs if endswith(f, ".o"); init = 0)
        println("COMPILE signatures=", length(sigs), " method_instances=", length(mis), " parts=", r.parts,
                " in_system_image=", r.in_system_image, " calls=", r.calls, " keyless=", r.keyless, " blocked=", r.blocked,
                " object_bytes=", bytes, " infer_s=", round(r.infer_seconds; digits = 2),
                " emit_s=", round(r.emit_seconds; digits = 2), " all_s=", round(t; digits = 2))
        return
    end
    t_prepare = 0.0
    extra = ""
    if mode == "batch"
        Base.invokelatest(CS.install_apart, warm)
        t_prepare = @elapsed r = Base.invokelatest(CS.install_apart, store)
        extra = string(" parts=", r.parts, " linked=", r.linked, " installed=", r.installed, " had_code=", r.had_code,
                       " not_linked=", r.not_linked, " blocked=", r.blocked, " changed_types=", r.changed_types,
                       " changed_globals=", r.changed_globals, " invalid=", length(r.invalid),
                       " read_s=", round(r.read_seconds; digits = 3), " make_s=", round(r.make_seconds; digits = 3),
                       " check_s=", round(r.check_seconds; digits = 3), " resolve_s=", round(r.resolve_seconds; digits = 3),
                       " link_s=", round(r.link_seconds; digits = 3), " install_s=", round(r.install_seconds; digits = 3),
                       " install_compile_s=", round(r.compile_seconds; digits = 3))
    elseif mode == "demand"
        # The code of the answer compiles here, with the small store and with a
        # function that the store does not hold.
        DEMAND[] = Base.invokelatest(open_store, CS, warm)
        world = Base.get_world_counter()
        Base.invokelatest(first_call, Base.invokelatest(warm_mi), world, 0x01, 0x00)
        Base.invokelatest(first_call, Base.method_instance(Tuple{typeof(memory)}), world, 0x01, 0x00)
        Base.invokelatest(first_call, Base.method_instance(Tuple{typeof(memory)}), world, 0x0f, 0x00)
        t_prepare = @elapsed DEMAND[] = Base.invokelatest(open_store, CS, store)
        Base.invokelatest(set_hook, first_call)
    end
    m1 = memory()
    Base.cumulative_compile_timing(true)
    c0 = Base.cumulative_compile_time_ns()[1]
    t0 = time_ns()
    out = Base.@trace_compile Core.eval(Main, WORKLOAD)
    t_work = (time_ns() - t0) / 1e9
    c1 = Base.cumulative_compile_time_ns()[1]
    mode == "demand" && Base.invokelatest(set_hook, STOCK)
    m2 = memory()
    # The memory that stays: after a full collection of the garbage of the
    # compiler and of the install.
    GC.gc(); GC.gc()
    m3 = memory()
    if mode == "demand"
        S = DEMAND[]
        extra = string(" parts=", length(S.parts), " questions=", S.questions, " hits=", S.hits, " misses=", S.misses,
                       " nested=", S.nested, " other=", S.other, " installs=", S.installs, " linked=", S.linked,
                       " taken=", count(S.done), " hook_s=", round(S.hook_ns / 1e9; digits = 3),
                       " hook_max_ms=", round(S.max_ns / 1e6; digits = 2),
                       " install_compile_s=", round(S.install_compile; digits = 3))
        for (mi, why) in S.missed[1:min(end, 12)]
            println("MISSED ", mi, ": ", why)
        end
    end
    println("RESULT mode=", mode, " load_s=", round(t_load; digits = 3), " prepare_s=", round(t_prepare; digits = 3),
            " work_s=", round(t_work; digits = 3), " compile_s=", round((c1 - c0) / 1e9; digits = 3),
            " rss_start_kb=", m0.rss, " rss_loaded_kb=", m_loaded.rss, " rss_ready_kb=", m1.rss, " rss_end_kb=", m2.rss,
            " private_loaded_kb=", m_loaded.private, " private_ready_kb=", m1.private, " private_end_kb=", m2.private,
            " dirty_loaded_kb=", m_loaded.dirty, " dirty_ready_kb=", m1.dirty, " dirty_end_kb=", m2.dirty, " dirty_kept_kb=", m3.dirty, extra)
    println("OUT ", out[1])
    for l in split(out[2], '\n')
        (startswith(l, "output ") || startswith(l, "trace ")) && println("OUT ", l)
    end
end

if length(ARGS) >= 2 && ARGS[1] in ("load", "record", "compile", "stock", "jit", "batch", "demand")
    child(ARGS[1], ARGS[2])
    exit(0)
end

# ── The parent ───────────────────────────────────────────────────────────────

include(joinpath(SERVER, "bench", "generate.jl"))

work = abspath(ARGS[1])
size = length(ARGS) >= 2 ? Symbol(ARGS[2]) : :small
runs = length(ARGS) >= 3 ? parse(Int, ARGS[3]) : 3
rm(work; recursive = true, force = true)
mkpath(work)
tree = joinpath(work, "tree")
generate(tree; seed = 1, size)
mkpath(joinpath(tree, "ProbeWarm", "src"))
write(joinpath(tree, "ProbeWarm", "Project.toml"), WARM_PROJECT)
write(joinpath(tree, "ProbeWarm", "src", "ProbeWarm.jl"), WARM_PACKAGE)
bare_tree = joinpath(work, "tree-bare")
cp(tree, bare_tree)
for p in ("GenLow", "GenMid", "GenApp")
    file = joinpath(bare_tree, p, "src", p * ".jl")
    text = read(file, String)
    i = findfirst("# The precompile workload:", text)
    i === nothing && error("no workload block in $file")
    write(file, replace(text[1:prevind(text, first(i))], "Base.@ccallable function" => "function") * "\nend\n")
end

function start(mode, kind, tag)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = join([kind == "stock" ? tree : bare_tree, SERVER, "@stdlib"], ':')
    env["JULIA_DEPOT_PATH"] = string(joinpath(work, "depot-" * kind), ':', get(ENV, "JULIA_DEPOT_PATH", ""))
    env["GEN_WORKLOAD"] = "yes"
    err = joinpath(work, tag * ".stderr")
    cmd = `$(Base.julia_cmd()) --startup-file=no --threads=1 --project=$SERVER $FILE $mode $work`
    out = read(pipeline(ignorestatus(setenv(cmd, env)); stderr = err), String)
    write(joinpath(work, tag * ".stdout"), out)
    compiled = String[l[first(findfirst("precompile(", l)):end] for l in eachline(err) if occursin("precompile(", l)]
    if !occursin(r"^(RESULT|LOADED|COMPILE) "m, out)
        println("NO RESULT from ", tag, "; the end of its error output:")
        foreach(l -> println("  ", first(l, 400)), last(readlines(err), 25))
    end
    return (out = out, err = err, compiled = compiled)
end

for kind in ("stock", "bare")
    r = start("load", kind, "load-" * kind)
    print(kind, ": ", r.out)
end
r = start("record", "bare", "record")
recorded = Set(r.compiled)
println("RECORD compiled=", length(r.compiled))
reference = filter(startswith("OUT "), split(r.out, '\n'))
r = start("compile", "bare", "compile")
print(r.out)
for l in Iterators.take(Iterators.filter(l -> !isempty(l), eachline(r.err)), 8)
    println("  compile stderr: ", l)
end

same = true
same_trace = true
is_trace(l) = startswith(l, "OUT trace ")
for n in 1:runs, (mode, kind) in (("stock", "stock"), ("jit", "bare"), ("batch", "bare"), ("demand", "bare"))
    one = start(mode, kind, string(mode, "-", n))
    for l in split(one.out, '\n')
        (startswith(l, "RESULT ") || startswith(l, "MISSED ")) &&
            println(l, startswith(l, "RESULT ") ? " compiled=$(length(one.compiled)) compiled_of_workload=$(count(in(recorded), one.compiled))" : "")
    end
    out = filter(startswith("OUT "), split(one.out, '\n'))
    if filter(!is_trace, out) != filter(!is_trace, reference)
        global same = false
        println("OUTPUT DIFFERS in ", mode, " ", n)
        for (a, b) in zip(reference, out)
            a == b || println("  expected ", first(a, 300), "\n  got      ", first(b, 300))
        end
        length(out) == length(reference) || println("  lines: expected ", length(reference), ", got ", length(out))
    end
    if filter(is_trace, out) != filter(is_trace, reference)
        global same_trace = false
        n == 1 && println("STACK TRACE DIFFERS in ", mode, "\n  expected ", first(get(filter(is_trace, reference), 1, ""), 400),
                          "\n  got      ", first(get(filter(is_trace, out), 1, ""), 400))
    end
    other = [l for l in eachline(one.err) if !isempty(l) && !occursin("precompile(", l)]
    for l in first(other, 6)
        println("  ", mode, " stderr: ", first(l, 300))
    end
    n == 1 && !isempty(one.compiled) && mode != "jit" && for l in Iterators.take(Iterators.filter(l -> occursin("precompile(", l), eachline(one.err)), 12)
        println("  ", mode, " compiled: ", first(l, 300))
    end
end
println(same ? "EACH CHECKSUM IS THE SAME" : "A CHECKSUM DIFFERS")
println(same_trace ? "EACH STACK TRACE IS THE SAME" : "A STACK TRACE DIFFERS")
