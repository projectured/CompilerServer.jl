# The generated test project of the measurements (Step 12 of the plan): three
# packages in a chain, `GenLow` below `GenMid` below `GenApp`, from a seed and a
# size. The same seed and size give the same files.
#
# Each package is made of units: a unit is a small group of definitions of one
# kind, with names that carry the number of the unit. The kinds are the code that
# matters for parts: parametric types, generic functions with many
# specializations, closures, keyword arguments, generated functions, macros,
# constants (a `Dict`, and an `IdDict` keyed by objects), docstrings, methods
# that extend a function of the package below, a C-callable entry, and a
# precompile workload. The workload of the project calls each unit and prints
# one line of checksums, with no timings.
#
#   julia bench/generate.jl <folder> [seed] [small|medium]

using Random

const GEN_SIZES = (small = 8, medium = 36)    # units in each file group of a package
const GEN_PACKAGES = ("GenLow", "GenMid", "GenApp")

# A deterministic UUID for a package of a seed.
function gen_uuid(seed::Integer, name::String)
    h = hash((seed, name, :gen_uuid))
    h2 = hash((h, :second))
    hex = string(h; base = 16, pad = 16) * string(h2; base = 16, pad = 16)
    return string(hex[1:8], "-", hex[9:12], "-4", hex[14:16], "-8", hex[18:20], "-", hex[21:32])
end

# The units of one kind, as source text. `p` is the short name of the package,
# `i` the number of the unit, `below` the package below or `nothing`. The
# constant `k` of the unit goes into `ks`, by the package, the unit and the kind:
# the tests know the expected values from it.
function gen_unit(kind::Symbol, p::String, i::Int, below, rng, ks::Dict)
    k = rand(rng, 2:9)
    ks[(p, i, kind)] = k
    if kind === :types
        return """
            \"\"\"
                Box$i{T}

            A box of unit $i of $p.
            \"\"\"
            struct Box$i{T}
                x::T
                tag::Int
            end
            Box$i(x) = Box$i(x, $k)
            boxsum$i(b::Box$i) = b.x + b.tag
            combine$i(a::Box$i, b::Box$i) = Box$i(a.x + b.x, a.tag * b.tag)
            mutable struct Counter$i
                n::Int
            end
            bump$(i)!(c::Counter$i) = (c.n += $k; c)
            """
    elseif kind === :generic
        return """
            leaf$i(x) = x * $k + 1
            # A small function that many callers inline.
            inl$i(x) = x + $k
            twice$i(x) = inl$i(inl$i(x))
            poly$i(x) = sum(j -> leaf$i(x)^j, 1:3)
            pick$i(x::Integer) = leaf$i(x)
            pick$i(x::AbstractFloat) = leaf$i(x) / 2
            pick$i(x) = twice$i(x)
            """
    elseif kind === :deep
        return """
            # A chain of small functions that the top of the chain inlines.
            deepA$i(x) = x + $k
            deepB$i(x) = deepA$i(x) * 2
            deepC$i(x) = deepB$i(x) + deepA$i(x)
            deepD$i(x) = deepC$i(x) - 1
            @noinline deeptop$i(x) = deepD$i(x) * 3
            """
    elseif kind === :closures
        return """
            adder$i(n) = x -> x + n + $k
            mapsum$i(v) = sum(map(y -> y * y + $k, v))
            compose$i(f, g) = x -> f(g(x))
            apply$i(v) = foldl((a, b) -> a + b * $k, v; init = 0)
            """
    elseif kind === :keywords
        return """
            kw$i(x; scale = $k, shift = 0) = scale * x + shift
            kwall$i(xs...; offset = $k) = sum(xs) + offset
            """
    elseif kind === :generated
        return """
            @generated function gen$i(x::NTuple{N, T}) where {N, T}
                terms = [:(x[\$j] * \$j) for j in 1:N]
                return :(+(\$(terms...)) + $k)
            end
            """
    elseif kind === :macros
        return """
            macro times$i(ex)
                return :(\$(esc(ex)) * $k)
            end
            usemacro$i(x) = @times$i(x + 1)
            """
    elseif kind === :constants
        return """
            const TABLE$i = Dict(:a => $k, :b => $(k + 1), :c => $(k + 2))
            const KEYS$i = [Counter$i(j) for j in 1:3]
            # An `IdDict` keyed by mutable objects: its layout follows their ids.
            const SEEN$i = IdDict{Any, Int}(KEYS$i[j] => j for j in 1:3)
            lookup$i(s::Symbol) = get(TABLE$i, s, 0)
            seen$i(j) = SEEN$i[KEYS$i[j]]
            """
    elseif kind === :extend && below !== nothing
        # A method of a function of the package below, for a type of this package.
        return """
            struct Thing$i
                v::Int
            end
            $below.boxsum$i(t::Thing$i) = t.v * $k
            $below.pick$i(t::Thing$i) = $below.leaf$i(t.v)
            usebelow$i(x) = $below.twice$i(x) + $below.boxsum$i(Thing$i(x))
            """
    end
    return ""
end

const GEN_KINDS = (:types, :generic, :deep, :closures, :keywords, :generated, :macros, :constants, :extend)

# The calls of the workload for unit `i` of package `p` (a qualified name).
function gen_calls(p::String, i::Int, below)
    calls = String[
        "$p.boxsum$i($p.Box$i(3))", "$p.boxsum$i($p.combine$i($p.Box$i(1.5), $p.Box$i(2.5)))",
        "$p.bump$(i)!($p.Counter$i(1)).n",
        "$p.pick$i(3)", "$p.pick$i(2.0)", "$p.pick$i(1//2)", "$p.poly$i(2)", "$p.poly$i(0.5)",
        "$p.adder$i(2)(3)", "$p.mapsum$i([1, 2, 3])", "$p.mapsum$i([1.0, 2.0])",
        "$p.compose$i($p.leaf$i, $p.inl$i)(4)", "$p.apply$i([1, 2, 3])",
        "$p.kw$i(2)", "$p.kw$i(2.0; scale = 3)", "$p.kwall$i(1, 2, 3)", "$p.kwall$i(1.0, 2.0; offset = 1)",
        "$p.gen$i((1, 2, 3))", "$p.gen$i((1.0, 2.0))", "$p.usemacro$i(4)", "$p.usemacro$i(0.5)",
        "$p.lookup$i(:b)", "$p.seen$i(2)", "$p.deeptop$i(2)",
    ]
    below === nothing || append!(calls, ["$p.usebelow$i(3)", "$below.pick$i($p.Thing$i(5))"])
    return calls
end

# The calls of the session of use for unit `i` of package `p`: argument types
# that the workload does not use, so that they show what the workload covers.
gen_session_calls(p::String, i::Int) = String[
    "$p.pick$i(Int32(3))", "$p.poly$i(Float32(0.5))", "$p.mapsum$i(Int16[1, 2])", "$p.kw$i(3; shift = 1)",
    "$p.gen$i((1, 2))", "$p.adder$i(Int8(1))(2)", "$p.boxsum$i($p.Box$i(Int32(2)))", "$p.deeptop$i(Int32(2))",
    "$p.usemacro$i(Int16(3))",
]

# The tests of unit `i` of package `p`, with the values that the constants of the
# unit in `ks` give.
function gen_tests(p::String, i::Int, below, ks::Dict)
    k(kind, q = p) = ks[(q, i, kind)]
    kt, kg, kc, kk = k(:types), k(:generic), k(:closures), k(:keywords)
    kgen, km, kconst, kd = k(:generated), k(:macros), k(:constants), k(:deep)
    checks = String[
        "$p.boxsum$i($p.Box$i(3)) == $(3 + kt)",
        "$p.boxsum$i($p.combine$i($p.Box$i(1.5), $p.Box$i(2.5))) == $(4.0 + kt^2)",
        "$p.bump$(i)!($p.Counter$i(1)).n == $(1 + kt)",
        "$p.leaf$i(3) == $(3kg + 1)", "$p.inl$i(3) == $(3 + kg)", "$p.twice$i(3) == $(3 + 2kg)",
        "$p.poly$i(2) == $(sum((2kg + 1)^j for j in 1:3))", "$p.pick$i(3) == $(3kg + 1)",
        "$p.pick$i(2.0) == $((2kg + 1) / 2)", "$p.pick$i(1//2) == $(1//2 + 2kg)",
        "$p.adder$i(2)(3) == $(5 + kc)", "$p.mapsum$i([1, 2, 3]) == $(14 + 3kc)",
        "$p.mapsum$i([1.0, 2.0]) == $(5.0 + 2kc)", "$p.apply$i([1, 2, 3]) == $(6kc)",
        "$p.kw$i(2) == $(2kk)", "$p.kw$i(2.0; scale = 3) == 6.0", "$p.kwall$i(1, 2, 3) == $(6 + kk)",
        "$p.kwall$i(1.0, 2.0; offset = 1) == 4.0",
        "$p.gen$i((1, 2, 3)) == $(14 + kgen)", "$p.gen$i((1.0, 2.0)) == $(5.0 + kgen)",
        "$p.usemacro$i(4) == $(5km)", "$p.usemacro$i(0.5) == $(1.5km)",
        "$p.lookup$i(:b) == $(kconst + 1)", "$p.seen$i(2) == 2",
        "$p.deeptop$i(2) == $(3 * (3 * (2 + kd) - 1))",
    ]
    if below !== nothing
        ke, kb = k(:extend), k(:generic, below)
        push!(checks, "$p.usebelow$i(3) == $((3 + 2kb) + 3ke)", "$below.pick$i($p.Thing$i(5)) == $(5kb + 1)")
    end
    return string("# Generated: the tests of unit $i of $p.\n",
                  "using Test, $p", below === nothing ? "" : ", $below", "\n\n",
                  "@testset \"$p unit $i\" begin\n", join(("    @test " * c for c in checks), "\n"), "\nend\n")
end

# The manifest of a package of the project: its dependencies by their paths.
function gen_manifest(deps, uuids)
    text = "# Generated: the dependencies of the package by their paths.\n\nmanifest_format = \"2.0\"\n"
    for (n, d) in enumerate(deps)
        text *= "\n[[deps.$d]]\npath = \"../$d\"\nuuid = \"$(uuids[d])\"\nversion = \"0.1.0\"\n"
        n > 1 && (text *= "deps = [$(join(("\"$x\"" for x in deps[1:n-1]), ", "))]\n")
    end
    return text
end

# Write the project into `folder` (which must not exist), and answer the names of
# the packages and the path of the workload.
function generate(folder::String; seed::Integer = 1, size::Symbol = :small)
    units = getfield(GEN_SIZES, size)
    ispath(folder) && error("$folder exists")
    rng = MersenneTwister(seed)
    ks = Dict{Tuple{String, Int, Symbol}, Int}()
    uuids = Dict(p => gen_uuid(seed, p) for p in GEN_PACKAGES)
    for (n, p) in enumerate(GEN_PACKAGES)
        below = n == 1 ? nothing : GEN_PACKAGES[n-1]
        dir = mkpath(joinpath(folder, p, "src"))
        deps = GEN_PACKAGES[1:n-1]
        write(joinpath(folder, p, "Project.toml"),
              "name = \"$p\"\nuuid = \"$(uuids[p])\"\nversion = \"0.1.0\"\n" *
              (isempty(deps) ? "" : "\n[deps]\n" * join(("$d = \"$(uuids[d])\"" for d in deps), "\n") * "\n"))
        isempty(deps) || write(joinpath(folder, p, "Manifest.toml"), gen_manifest(deps, uuids))
        files = String[]
        for (f, kinds) in enumerate(((:types, :generic, :deep), (:closures, :keywords, :generated), (:macros, :constants, :extend)))
            name = "part$f.jl"
            push!(files, name)
            open(joinpath(dir, name), "w") do io
                println(io, "# Generated: package $p, file $f, seed $seed, size $size.\n")
                for i in 1:units, kind in kinds
                    # A unit of the constants kind needs the counter of the types kind.
                    print(io, gen_unit(kind, p, i, below, rng, ks), "\n")
                end
            end
        end
        open(joinpath(dir, "$p.jl"), "w") do io
            println(io, "# Generated: package $p, seed $seed, size $size.")
            println(io, "module $p\n")
            for d in deps
                println(io, "import $d")
            end
            isempty(deps) || println(io)
            for f in files
                println(io, "include(\"$f\")")
            end
            if p == "GenApp"
                session_calls = [c for q in GEN_PACKAGES for i in 1:units for c in gen_session_calls(q, i)]
                painters = [f for i in 1:units for f in ("GenLow.leaf$i", "GenMid.twice$i", "GenApp.deeptop$i")]
                println(io, """

                    # The C entry of the application.
                    Base.@ccallable function genapp_main()::Cint
                        return Cint(length(GenApp.report()))
                    end

                    # The session of use: the calls of the workload, and calls with
                    # argument types that the workload does not use.
                    session() = hash(($(join(session_calls, ", ")),), hash(report()))

                    # The painters of a frame: a function of each unit, called with
                    # dynamic dispatch, as the parts of a picture are.
                    const PAINTERS = Any[$(join(painters, ", "))]

                    function frame!(pixels::Matrix{UInt32}, t::Int)
                        n = length(PAINTERS)
                        for j in axes(pixels, 2), i in axes(pixels, 1)
                            f = PAINTERS[mod1(i + j + t, n)]
                            pixels[i, j] = UInt32(f(i + t) & 0xffffff)
                        end
                        return pixels
                    end

                    # The time of each frame in milliseconds, and a checksum of the picture.
                    function frames(n::Int; width::Int = 320, height::Int = 200)
                        pixels = zeros(UInt32, width, height)
                        times = Float64[]
                        for t in 1:n
                            t0 = time_ns()
                            frame!(pixels, t)
                            push!(times, (time_ns() - t0) / 1e6)
                        end
                        return times, hash(pixels)
                    end

                    # The peak resident size of this process: `VmHWM` on Linux, which
                    # starts again when the program starts. `Sys.maxrss()` holds the
                    # peak of the parent process when that is larger.
                    function peak_bytes()
                        if Sys.islinux()
                            for l in eachline("/proc/self/status")
                                startswith(l, "VmHWM:") && return parse(Int, split(l)[2]) * 1024
                            end
                        end
                        return Int(Sys.maxrss())
                    end

                    # A stack trace of an error in compiled code: the frames from the
                    # error to this function, each with its name, the base name of its
                    # file, its line, and a mark when the frame is inlined. A build
                    # must keep them: Julia finds the inlined frames through the code
                    # instance of the address of a frame.
                    @noinline trace_thrower(text::String) = parse(Int, text)
                    function trace()
                        try
                            trace_thrower(string("x", length(PAINTERS)))
                        catch
                            frames = stacktrace(catch_backtrace())
                            last = something(findfirst(f -> f.func === :trace, frames), length(frames))
                            return join([string(f.func, "@", basename(string(f.file)), ":", f.line, f.inlined ? "i" : "")
                                         for f in frames[1:last]], ">")
                        end
                        return "none"
                    end

                    # A run of the application with `n` frames, on the stream `io`: a
                    # line when it is ready, then the output (checksums only), a stack
                    # trace and the measures of the frames.
                    function run_to(io::IO, n::Int)
                        println(io, "ready")
                        flush(io)
                        s = session()
                        times, picture = frames(n)
                        sorted = sort(times)
                        println(io, "output ", GenLow.report(), " ", GenMid.report(), " ", report(), " ", s, " ", picture)
                        println(io, "trace ", trace())
                        println(io, "frames first ", times[1], " p50 ", sorted[cld(n, 2)], " p99 ", sorted[end], " maxrss ", peak_bytes())
                        return Cint(0)
                    end

                    # The entry of the executable.
                    julia_main()::Cint = run_to(stdout, 60)""")
            end
            println(io, "\n# The checksum of the calls of the workload of each unit, and of all units.")
            for i in 1:units
                println(io, "report$i() = hash(($(join(gen_calls(p, i, below), ", ")),))")
            end
            println(io, """
                const REPORTS = ($(join(("report$i" for i in 1:units), ", ")),)
                report() = string(foldl((h, f) -> hash(f(), h), REPORTS; init = UInt(0)))

                # The precompile workload: the writer of the package file compiles what it calls.
                # `GEN_WORKLOAD=no` skips it, for a measure of the source alone.
                if ccall(:jl_generating_output, Cint, ()) == 1 && get(ENV, "GEN_WORKLOAD", "yes") == "yes"
                    report()
                    # The recorded list of this package: the calls of a recording of the
                    # session of the application (`--trace-compile`) to a method of this
                    # package. The frames call these functions with dynamic dispatch, and
                    # the code of the workload inlines them.
                    for f in ($(join((string(Dict("GenLow" => "leaf", "GenMid" => "twice", "GenApp" => "deeptop")[p], i) for i in 1:units), ", ")),)
                        precompile(f, (Int,))
                    end$(p == "GenApp" ? """

                    # The session of use is the recording of the application: the writer
                    # runs it once, and compiles the run for each kind of stream that the
                    # standard output of a process can be. So a run of the application
                    # compiles nothing.
                    run_to(IOBuffer(), 2)
                    for T in (Base.TTY, Base.PipeEndpoint, IOStream)
                        precompile(run_to, (T, Int))
                    end
                    # The recorded list: the calls that a recording of the session
                    # (`--trace-compile`) has and that the run above does not keep. A
                    # package file keeps the code of a callee of a dynamic call only
                    # when a statement names it.
                    precompile(julia_main, ())
                    precompile(&, (Int, UInt32))
                    for T in (Base.TTY, Base.PipeEndpoint, IOStream), X in (UInt64, Float64, Int)
                        precompile(print, (T, X))
                    end
                    precompile(repr, (Char,))
                    precompile(setproperty!, (Module, Symbol, String))""" : "")
                end

                end""")
        end
    end
    # The tests: one file for each unit, after all packages, when each constant is known.
    for (n, p) in enumerate(GEN_PACKAGES)
        below = n == 1 ? nothing : GEN_PACKAGES[n-1]
        dir = mkpath(joinpath(folder, p, "test"))
        write(joinpath(dir, "runtests.jl"), """
            # Generated: the tests of $p; each file holds the tests of one unit.
            for f in sort(filter(f -> startswith(f, "unit") && endswith(f, ".jl"), readdir(@__DIR__)))
                include(joinpath(@__DIR__, f))
            end
            """)
        for i in 1:units
            write(joinpath(dir, "unit$i.jl"), gen_tests(p, i, below, ks))
        end
    end
    workload = joinpath(folder, "workload.jl")
    write(workload, """
        # The workload of the generated project: one line of checksums, and a run of
        # the application on a file, for the recording of the executable.
        using GenLow, GenMid, GenApp
        println(GenLow.report(), " ", GenMid.report(), " ", GenApp.report())
        mktemp() do path, io
            GenApp.run_to(io, 2)
        end
        """)
    # The recorded list of the executable: the calls of a recording of the session
    # that no run of the workload compiles. The standard output of a process is a
    # terminal, a pipe or a file, and the output of a number is a dynamic call for
    # each of them; the start code of the executable sets a global of a module.
    write(joinpath(folder, "statements.jl"), join(vcat(
        ["precompile(Tuple{typeof(Base.setproperty!), Module, Symbol, String})"],
        [string("precompile(Tuple{typeof(Base.print), ", T, ", ", X, "})") for T in ("Base.TTY", "Base.PipeEndpoint", "Base.IOStream")
                                                         for X in ("UInt64", "Float64", "Int64")]), "\n") * "\n")
    return (packages = GEN_PACKAGES, workload = workload, units = units)
end

if abspath(PROGRAM_FILE) == @__FILE__
    folder = ARGS[1]
    seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 1
    size = length(ARGS) >= 3 ? Symbol(ARGS[3]) : :small
    r = generate(folder; seed, size)
    println("generated ", join(r.packages, ", "), " with ", r.units, " units in each file group, in ", folder)
end
