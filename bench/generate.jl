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
# `i` the number of the unit, `below` the package below or `nothing`.
function gen_unit(kind::Symbol, p::String, i::Int, below, rng)
    k = rand(rng, 2:9)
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

const GEN_KINDS = (:types, :generic, :closures, :keywords, :generated, :macros, :constants, :extend)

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
        "$p.lookup$i(:b)", "$p.seen$i(2)",
    ]
    below === nothing || append!(calls, ["$p.usebelow$i(3)", "$below.pick$i($p.Thing$i(5))"])
    return calls
end

# Write the project into `folder` (which must not exist), and answer the names of
# the packages and the path of the workload.
function generate(folder::String; seed::Integer = 1, size::Symbol = :small)
    units = getfield(GEN_SIZES, size)
    ispath(folder) && error("$folder exists")
    rng = MersenneTwister(seed)
    uuids = Dict(p => gen_uuid(seed, p) for p in GEN_PACKAGES)
    for (n, p) in enumerate(GEN_PACKAGES)
        below = n == 1 ? nothing : GEN_PACKAGES[n-1]
        dir = mkpath(joinpath(folder, p, "src"))
        deps = GEN_PACKAGES[1:n-1]
        write(joinpath(folder, p, "Project.toml"),
              "name = \"$p\"\nuuid = \"$(uuids[p])\"\nversion = \"0.1.0\"\n" *
              (isempty(deps) ? "" : "\n[deps]\n" * join(("$d = \"$(uuids[d])\"" for d in deps), "\n") * "\n"))
        files = String[]
        for (f, kinds) in enumerate(((:types, :generic), (:closures, :keywords, :generated), (:macros, :constants, :extend)))
            name = "part$f.jl"
            push!(files, name)
            open(joinpath(dir, name), "w") do io
                println(io, "# Generated: package $p, file $f, seed $seed, size $size.\n")
                for i in 1:units, kind in kinds
                    # A unit of the constants kind needs the counter of the types kind.
                    print(io, gen_unit(kind, p, i, below, rng), "\n")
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
                println(io, """

                    # The C entry of the application.
                    Base.@ccallable function genapp_main()::Cint
                        return Cint(length(GenApp.report()))
                    end""")
            end
            println(io, "\n# The checksum of the calls of the workload of each unit, and of all units.")
            for i in 1:units
                println(io, "report$i() = hash(($(join(gen_calls(p, i, below), ", ")),))")
            end
            println(io, """
                const REPORTS = ($(join(("report$i" for i in 1:units), ", ")),)
                report() = string(foldl((h, f) -> hash(f(), h), REPORTS; init = UInt(0)))

                # The precompile workload: the writer of the package file compiles what it calls.
                if ccall(:jl_generating_output, Cint, ()) == 1
                    report()
                end

                end""")
        end
    end
    workload = joinpath(folder, "workload.jl")
    write(workload, """
        # The workload of the generated project: one line of checksums.
        using GenLow, GenMid, GenApp
        println(GenLow.report(), " ", GenMid.report(), " ", GenApp.report())
        """)
    return (packages = GEN_PACKAGES, workload = workload, units = units)
end

if abspath(PROGRAM_FILE) == @__FILE__
    folder = ARGS[1]
    seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 1
    size = length(ARGS) >= 3 ? Symbol(ARGS[3]) : :small
    r = generate(folder; seed, size)
    println("generated ", join(r.packages, ", "), " with ", r.units, " units in each file group, in ", folder)
end
