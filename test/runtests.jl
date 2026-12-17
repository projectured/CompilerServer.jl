using CompilerServer
using CompilerServer.SourceDiff: changed_expressions
using Test

const CS = CompilerServer
const PACKAGES = joinpath(@__DIR__, "packages")

@testset "CompilerServer" begin
    @testset "the source diff" begin
        old = """
        module M
        f(x) = x + 1
        g(x) = 2x
        end
        """
        # An edit of `g`, and a line above it that moves every later line.
        new = """
        module M

        f(x) = x + 1
        g(x) = 3x
        end
        """
        diff = changed_expressions(old, new, "m.jl")
        @test length(diff.changed) == 1
        @test diff.changed[1][1] == [:M]
        @test isempty(diff.removed)
    end

    @testset "the load from copies, with marks" begin
        pushfirst!(LOAD_PATH, PACKAGES)
        try
            root = joinpath(PACKAGES, "MarkApp", "src", "MarkApp.jl")
            shapes = joinpath(PACKAGES, "MarkApp", "src", "shapes.jl")
            # The copy of `shapes.jl` differs from the file: the load must take the copy.
            dir = mktempdir()
            shapes_copy = joinpath(dir, "shapes.jl")
            write(shapes_copy, replace(read(shapes, String), "s.side^2" => "s.side * 10"))
            mods = CS.rc_load_tracked([root, shapes], [Symbol[], [:MarkApp]], [root, shapes_copy])
            app = only(mods)
            @test nameof(app) === :MarkApp
            @test Base.invokelatest(app.area, Base.invokelatest(app.Square, 2)) == 20
            area = only(methods(app.area))
            @test (CS.rc_toplevel_file(area), CS.rc_toplevel_line(area)) == (Symbol(shapes), 4)
            # A method that a macro defines has the place of the user of the macro.
            doubled = only(methods(app.doubled))
            @test (CS.rc_toplevel_file(doubled), CS.rc_toplevel_line(doubled)) == (Symbol(root), 6)
            # The methods of an `@eval` loop have the place of the loop.
            for f in (app.three, app.four)
                m = only(methods(f))
                @test (CS.rc_toplevel_file(m), CS.rc_toplevel_line(m)) == (Symbol(root), 7)
            end
        finally
            popfirst!(LOAD_PATH)
        end
    end

    @testset "a module under a docstring, with marks" begin
        pushfirst!(LOAD_PATH, PACKAGES)
        try
            root = joinpath(PACKAGES, "DocApp", "src", "DocApp.jl")
            part = joinpath(PACKAGES, "DocApp", "src", "part.jl")
            app = only(CS.rc_load_tracked([root, part], [Symbol[], [:DocApp]], [root, part]))
            m = only(methods(app.part))
            # The include in the body of the documented module is marked, so the
            # method has the place of its own file.
            @test (CS.rc_toplevel_file(m), CS.rc_toplevel_line(m)) == (Symbol(part), 1)
        finally
            popfirst!(LOAD_PATH)
        end
    end

    @testset "a tracked package that the active project does not name" begin
        # The project names `IndirectTop` alone, and `IndirectTop` uses the tracked
        # package `IndirectLow`. The name `IndirectLow` finds no package in the
        # project: the project file of the package names its identity.
        dir = mktempdir()
        low, top = "5a0c7d1e-3b2f-4e6a-8c9d-0f1e2d3c4b5a", "6b1d8e2f-4c3a-4f7b-9d0e-1a2f3e4d5c6b"
        low_root = joinpath(mkpath(joinpath(dir, "IndirectLow", "src")), "IndirectLow.jl")
        top_root = joinpath(mkpath(joinpath(dir, "IndirectTop", "src")), "IndirectTop.jl")
        write(joinpath(dir, "IndirectLow", "Project.toml"), "name = \"IndirectLow\"\nuuid = \"$low\"\nversion = \"0.1.0\"\n")
        write(low_root, "module IndirectLow\nbase() = 1\nend\n")
        write(joinpath(dir, "IndirectTop", "Project.toml"),
              "name = \"IndirectTop\"\nuuid = \"$top\"\nversion = \"0.1.0\"\n\n[deps]\nIndirectLow = \"$low\"\n")
        write(top_root, "module IndirectTop\nusing IndirectLow\nvalue() = IndirectLow.base() + 1\nend\n")
        project = mkpath(joinpath(dir, "env"))
        write(joinpath(project, "Project.toml"), "[deps]\nIndirectTop = \"$top\"\n")
        write(joinpath(project, "Manifest.toml"), """
            julia_version = "$VERSION"
            manifest_format = "2.0"

            [[deps.IndirectLow]]
            path = "../IndirectLow"
            uuid = "$low"
            version = "0.1.0"

            [[deps.IndirectTop]]
            deps = ["IndirectLow"]
            path = "../IndirectTop"
            uuid = "$top"
            version = "0.1.0"
            """)
        pushfirst!(LOAD_PATH, project)
        try
            @test Base.identify_package("IndirectLow") === nothing
            files, roots = [top_root, low_root], [Symbol[], Symbol[]]
            @test CS.rc_tracked_packages(files, roots) ==
                  [Base.PkgId(Base.UUID(low), "IndirectLow"), Base.PkgId(Base.UUID(top), "IndirectTop")]
            # The copy of the root file of `IndirectLow` differs from the file: the load takes the copy.
            low_copy = joinpath(dir, "IndirectLow.jl")
            write(low_copy, replace(read(low_root, String), "base() = 1" => "base() = 10"))
            mods = CS.rc_load_tracked(files, roots, [top_root, low_copy])
            @test nameof.(mods) == [:IndirectLow, :IndirectTop]
            @test Base.invokelatest(mods[2].value) == 11
            @test CS.changes_program_modules(files, ["", ""]) == Base.IdSet{Module}(mods)
            @test CS.chain_modules(["IndirectTop", "IndirectLow"]) == reverse(mods)
            @test_throws ErrorException CS.chain_modules(["IndirectNone"])
        finally
            popfirst!(LOAD_PATH)
        end
        # A project file with no UUID names no identity.
        bare = joinpath(mkpath(joinpath(dir, "IndirectBare", "src")), "IndirectBare.jl")
        write(joinpath(dir, "IndirectBare", "Project.toml"), "name = \"IndirectBare\"\n")
        write(bare, "module IndirectBare\nend\n")
        @test_throws ErrorException CS.rc_tracked_packages([bare], [Symbol[]])
    end

    @testset "the warm-up and the filter after the fact" begin
        CS.rc_warm()
        @test CS.RC_WARMED[]
    end

    @testset "the rule of the reach names a closure with many captured variables" begin
        # The type of a closure has a `where` level for each captured variable.
        mod = Core.eval(Main, :(module ReachClosure
            make(a, b, c, d, e, f, g, h, i, j, k, l, m, n) = () -> (a, b, c, d, e, f, g, h, i, j, k, l, m, n)
        end))
        closure = Base.invokelatest(mod.make, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14)
        @test length(Base.unwrap_unionall(typeof(closure).name.wrapper).parameters) == 14
        tracked = Base.IdSet{Module}()
        push!(tracked, Base.moduleroot(mod))
        gives = Symbol[]
        @test CS.rc_reach_method_gives!(gives, only(methods(closure)), tracked)
        @test length(gives) == 1
    end

    @testset "the calls that an expansion runs at its top level" begin
        expansion = Meta.parse("""
            begin
                struct A
                    x::Int
                end
                f(a::A) = g(a)
                const B = Vector{h(Int)}
                const C = Vector{Int}
                register(A)
                count = k(1)
                later = () -> k(2)
            end""")
        @test CS.rc_expansion_calls!(Any[], expansion) == Any[:(Vector{h(Int)}), :(register(A)), :(k(1))]
        @test !CS.rc_runs_call(:(Vector{Int}))
        @test !CS.rc_runs_call(:(x -> f(x)))
        @test CS.rc_runs_call(:(Vector{h(Int)}))
        @test CS.rc_runs_call(:(a.b[1]))
        @test !CS.rc_runs_call(:(Base.Int))
    end

    @testset "an apply, with a trial in a process of its own" begin
        # The package lives in a folder of its own: the edit writes its files.
        packages = mktempdir()
        cp(joinpath(PACKAGES, "ApplyApp"), joinpath(packages, "ApplyApp"))
        root = joinpath(packages, "ApplyApp", "src", "ApplyApp.jl")
        store = mktempdir()
        old_copy = joinpath(store, "ApplyApp.jl")
        cp(root, old_copy)
        # A changed function, and a changed macro, whose user is a candidate of the trial.
        write(root, replace(read(root, String), "r^2" => "r^3", "\$k * x" => "\$k * x + 1"))
        spec = joinpath(store, "spec.toml")
        q(x) = repr(x)
        write(spec, """
            old_files = [$(q(root))]
            old_roots = [""]
            old_copies = [$(q(old_copy))]
            files = [$(q(root))]
            roots = [""]
            old_reads = $(q(joinpath(store, "reads-old.txt")))
            reads_out = $(q(joinpath(store, "reads.txt")))
            refusal_out = $(q(joinpath(store, "refusal.txt")))
            """)
        pushfirst!(LOAD_PATH, packages)
        try
            CS.rc_apply_request(spec)
            app = Base.root_module(Base.identify_package("ApplyApp"))
            @test Base.invokelatest(app.area, 2) == 8
            @test Base.invokelatest(app.triple, 2) == 7
            @test !isfile(joinpath(store, "refusal.txt"))
        finally
            popfirst!(LOAD_PATH)
        end
    end
    @testset "an apply, with a trial in a fork" begin
        # The same apply in a process with one Julia thread, which can fork for
        # its checks. The parent also compiles new code after the forks: its
        # JIT memory must be its own.
        if Sys.islinux()
            packages = mktempdir()
            cp(joinpath(PACKAGES, "ApplyApp"), joinpath(packages, "ApplyApp"))
            root = joinpath(packages, "ApplyApp", "src", "ApplyApp.jl")
            store = mktempdir()
            old_copy = joinpath(store, "ApplyApp.jl")
            cp(root, old_copy)
            write(root, replace(read(root, String), "r^2" => "r^3", "\$k * x" => "\$k * x + 1"))
            spec = joinpath(store, "spec.toml")
            q(x) = repr(x)
            write(spec, """
                old_files = [$(q(root))]
                old_roots = [""]
                old_copies = [$(q(old_copy))]
                files = [$(q(root))]
                roots = [""]
                old_reads = $(q(joinpath(store, "reads-old.txt")))
                reads_out = $(q(joinpath(store, "reads.txt")))
                refusal_out = $(q(joinpath(store, "refusal.txt")))
                """)
            script = joinpath(store, "apply.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                pushfirst!(LOAD_PATH, $(q(packages)))
                can_fork = CS.rc_fork_handle() >= 0
                redirect_stdout(devnull) do
                    CS.rc_apply_request($(q(spec)))
                end
                app = Base.root_module(Base.identify_package("ApplyApp"))
                # New code in the parent after the forks.
                fresh = sum(Base.invokelatest(Core.eval(Main, :(x -> x * \$i + 1)), i) for i in 1:20)
                print(can_fork, " ", Base.invokelatest(app.area, 2), " ", Base.invokelatest(app.triple, 2), " ",
                      isfile($(q(joinpath(store, "refusal.txt")))), " ", fresh)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            cmd = setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script`, env)
            @test readchomp(cmd) == string("true 8 7 false ", sum(i * i + 1 for i in 1:20))
        end
    end
    @testset "an apply keeps the docstrings that a load of the edited sources gives" begin
        # The edit gives one docstring a new text, takes one docstring away,
        # changes the signature of a documented method, removes a documented
        # function, and moves each expression by one line. The stores of the
        # process that applies the edit then hold the docstrings of a process
        # that loads the edited sources: the binding, the signature, the text,
        # the file and the line of each one.
        if Sys.islinux()
            packages = mktempdir()
            cp(joinpath(PACKAGES, "DocEditApp"), joinpath(packages, "DocEditApp"))
            root = joinpath(packages, "DocEditApp", "src", "DocEditApp.jl")
            store = mktempdir()
            old_copy = joinpath(store, "DocEditApp.jl")
            cp(root, old_copy)
            text = read(root, String)
            edited = replace(text, "module DocEditApp\n" => "module DocEditApp\n# A line that moves each expression.\n",
                             "The text of before." => "The text of now.",
                             "\"A text that the edit removes.\"\n" => "",
                             "new_signature(x::Int)" => "new_signature(x::Float64)",
                             "\"A text of a function that the edit removes.\"\nremoved(x) = x + 4\n" => "",
                             "x + 6" => "x + 7")
            @test count("\n", edited) == count("\n", text) + 1 - 1 - 2
            write(root, edited)
            spec = joinpath(store, "spec.toml")
            q(x) = repr(x)
            write(spec, """
                old_files = [$(q(root))]
                old_roots = [""]
                old_copies = [$(q(old_copy))]
                files = [$(q(root))]
                roots = [""]
                old_reads = $(q(joinpath(store, "reads-old.txt")))
                reads_out = $(q(joinpath(store, "reads.txt")))
                refusal_out = $(q(joinpath(store, "refusal.txt")))
                """)
            listing = """
                function docstrings(mod)
                    lines = String[]
                    for (binding, multidoc) in Base.Docs.meta(mod), sig in multidoc.order
                        d = multidoc.docs[sig]
                        push!(lines, string(binding, " :: ", sig, " :: ", join(d.text), " :: ", basename(d.data[:path]), ":", d.data[:linenumber]))
                    end
                    return join(sort!(lines), "\\n")
                end
                """
            apply = joinpath(store, "apply.jl")
            write(apply, """
                using CompilerServer
                const CS = CompilerServer
                pushfirst!(LOAD_PATH, $(q(packages)))
                $listing
                redirect_stdout(devnull) do
                    CS.rc_apply_request($(q(spec)))
                end
                app = Base.root_module(Base.identify_package("DocEditApp"))
                print(isfile($(q(joinpath(store, "refusal.txt")))), "\\n", Base.invokelatest(docstrings, app))
                """)
            load = joinpath(store, "load.jl")
            write(load, """
                pushfirst!(LOAD_PATH, $(q(packages)))
                $listing
                using DocEditApp
                print(docstrings(DocEditApp))
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            julia = `$(Base.julia_cmd()) --startup-file=no --threads=1`
            loaded = readchomp(setenv(`$julia --compiled-modules=no $load`, env))
            applied = readchomp(pipeline(setenv(`$julia $apply`, env); stderr = devnull))
            @test count("\n", loaded) == 3 && occursin("The text of now.", loaded) && occursin("Tuple{Float64}", loaded)
            @test applied == "false\n" * loaded
        end
    end
    @testset "an apply evaluates a generated function again when its generator gives another body" begin
        # `g` and `h` are generated functions with a specialization each. An
        # edit of a function that the generator of `g` runs changes the body of
        # `g`: the apply evaluates `g` again, and not `h`. An edit of another
        # function changes no body: the apply evaluates none of them again.
        if Sys.islinux()
            packages = mktempdir()
            cp(joinpath(PACKAGES, "GenDepApp"), joinpath(packages, "GenDepApp"))
            root = joinpath(packages, "GenDepApp", "src", "GenDepApp.jl")
            store = mktempdir()
            q(x) = repr(x)
            script = joinpath(store, "apply.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                pushfirst!(LOAD_PATH, $(q(packages)))
                const root, store = $(q(root)), $(q(store))
                # Apply the text `text` of the root file, or the file as it is. Answer the
                # count of the generated functions that the apply evaluated again.
                function apply!(k, text)
                    old_copy = joinpath(store, "old-\$k.jl")
                    cp(root, old_copy; force = true)
                    text === nothing || write(root, text)
                    dir = mkpath(joinpath(store, "step-\$k"))
                    spec = joinpath(dir, "spec.toml")
                    write(spec, \"\"\"
                        old_files = [\$(repr(root))]
                        old_roots = [""]
                        old_copies = [\$(repr(old_copy))]
                        files = [\$(repr(root))]
                        roots = [""]
                        old_reads = \$(repr(joinpath(dir, "reads-old.txt")))
                        reads_out = \$(repr(joinpath(dir, "reads.txt")))
                        refusal_out = \$(repr(joinpath(dir, "refusal.txt")))
                        \"\"\")
                    redirect_stdout(devnull) do
                        CS.rc_apply_request(spec)
                    end
                    listing = joinpath(dir, "changes.txt")
                    return isfile(listing) ? count(startswith("A6"), readlines(listing)) : 0
                end
                apply!(0, nothing)
                app = Base.root_module(Base.identify_package("GenDepApp"))
                r0 = Base.invokelatest(app.use)
                n1 = apply!(1, replace(read(root, String), "helper() = 1" => "helper() = 2"))
                r1 = Base.invokelatest(app.use)
                n2 = apply!(2, replace(read(root, String), "other() = 1" => "other() = 2"))
                r2 = Base.invokelatest(app.use)
                print(r0, " ", n1, " ", r1, " ", n2, " ", r2)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            cmd = setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script`, env)
            @test readchomp(cmd) == "(2, 2, 1) 1 (3, 2, 1) 0 (3, 2, 2)"
        end
    end
    @testset "the settings of a store belong to the process" begin
        # The package file holds no hash of the settings of the process that
        # compiled the package: a part name of two processes with the same
        # settings is the same.
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], Sys.iswindows() ? ';' : ':')
        code = "using CompilerServer; print(CompilerServer.APART_SETTINGS_HASH[] === nothing, ' ', CompilerServer.apart_settings_hash())"
        answers = [split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no $flags -e $code`, env))) for flags in (``, `--pkgimages=no`)]
        @test answers[1][1] == "true" && answers[2][1] == "true"
        CS.apart_for_image!(false)
        @test answers[1][2] == answers[2][2] == string(hash(CS.apart_settings()))
        # The name of the processor does not come from a global that an image
        # build empties.
        @test CS.apart_settings().cpu == ccall(:jl_get_cpu_name, Ref{String}, ()) != ""
        # A part serves the kind of product whose writer made it: the kind is a
        # setting, so it is in each part name.
        package_kind = CS.apart_settings_hash()
        CS.apart_for_image!(true)
        @test CS.apart_settings().image && CS.apart_settings_hash() != package_kind
        CS.apart_for_image!(false)
        @test !CS.apart_settings().image && CS.apart_settings_hash() == package_kind
    end
    @testset "a part serves the method that dispatch finds" begin
        # A process that defines a method again holds both methods, with the same
        # place and the same types, and so with one part name.
        m = Module()
        Core.eval(m, :(f(x) = x + 1))
        @test Base.invokelatest(m.f, 1) == 2
        old = only(Base.specializations(only(Base.invokelatest(methods, m.f))))
        Core.eval(m, :(f(x) = x + 2))
        @test Base.invokelatest(m.f, 1) == 3
        new = only(Base.specializations(only(Base.invokelatest(methods, m.f))))
        world = Base.get_world_counter()
        @test old !== new
        @test CS.apart_dispatch_finds(new, world)
        @test !CS.apart_dispatch_finds(old, world)
    end
    @testset "the format of a store" begin
        # Each kind of value of a record reads back, with the same bytes each
        # time; the codec makes no specialization for each type value, as
        # Serialization does (a system image keeps each one); a type that no
        # path finds does not read back.
        values = Any[nothing, true, Int32(3), 5, UInt32(7), UInt64(9), 2.5, Float32(1.5), 'c', UInt8(0x19), "text",
                     :sym, (1, "a", :b), (a = 1, b = :x), CS.apart_keyof(:mi, Tuple{typeof(sin), Float64}, nothing),
                     Int, Vector{Int}, Vector, Union{Int, String}, Union{}, Type{Int}, Type, Core.Typeof(Int),
                     Tuple{Core.Typeof(Int64), UInt32}, Tuple{}, Tuple{Int, Vararg{Int}}, NTuple{3, Int}, Vararg,
                     typeof(sin), (Vector{T} where T<:Integer), (Pair{A, B} where {A, B<:A}), Val{3}, Val{:x},
                     sin, Core.Const(3), LineNumberNode(3, :file), :(f(x) + 1), GlobalRef(Base, :sin),
                     Any[1, "x", Int], Tuple{String, Int32}[("a", Int32(1))], Dict("k" => ["v"], "a" => String[]),
                     VersionNumber(1, 2, 3), KeyError(:k), Base, CS]
        for v in values
            bytes = CS.apart_encode(v)
            @test CS.apart_encode(v) == bytes
            back = CS.apart_decode(bytes)
            @test v isa Type ? back == v : isequal(back, v) || CS.apart_same(v, back)
        end
        @test CS.apart_decode(CS.apart_encode(r"a+b"i)).pattern == "a+b"
        # The wrapper of a type name reads back as that very object: an image
        # would save a copy as another object.
        @test CS.apart_decode(CS.apart_encode(Pair)) === Pair
        @test CS.apart_decode(CS.apart_encode((Array, Dict))) === (Array, Dict)
        # The body of a wrapper has the type variables of the wrapper, which are
        # the same objects in each process: it reads back as that very object,
        # and a type that holds it reads back equal.
        @test CS.apart_decode(CS.apart_encode(Type.body)) === Type.body
        @test CS.apart_decode(CS.apart_encode(Base.unwrap_unionall(Array))) === Base.unwrap_unionall(Array)
        with_body = Tuple{typeof(sin), Type{Type.body}, Base.unwrap_unionall(Pair)}
        @test CS.apart_same(with_body, CS.apart_decode(CS.apart_encode(with_body)))
        other_free = Tuple{typeof(sin), Core.apply_type(Vector, TypeVar(:Q))}
        @test !CS.apart_same(other_free, CS.apart_decode(CS.apart_encode(other_free)))
        # The null address is the same in each process; another address is not.
        @test CS.apart_decode(CS.apart_encode(C_NULL)) === C_NULL
        @test CS.apart_decode(CS.apart_encode((C_NULL, 1, Ptr{Int}(0)))) === (C_NULL, 1, Ptr{Int}(0))
        @test CS.apart_round_trip(Ptr{Cvoid}(8)) === nothing
        @test CS.apart_round_trip((1, Ptr{Cvoid}(8))) === nothing
        specializations() = sum(length(collect(Base.specializations(m))) for m in methods(CS.apart_encode!))
        CS.apart_encode((Type{Int8}, Core.Typeof(Int8)))
        before = specializations()
        for T in (Int16, UInt16, Float16, Char, String, Symbol, Vector{Int8}, Dict{Int, Int})
            CS.apart_decode(CS.apart_encode((Type{T}, Core.Typeof(T), Tuple{typeof(convert), Type{T}, Any})))
        end
        @test specializations() == before
        anonymous = Module(:Anonymous)
        Core.eval(anonymous, :(struct Q end))
        @test CS.apart_round_trip(getfield(anonymous, :Q)) === nothing
    end
    @testset "compile apart, and install in a new process" begin
        # One process compiles `ApartApp.run(::Int)` and the code that it calls
        # into one object. Other processes run the function: with no install,
        # with the install, and with the install where the code of the store
        # no longer fits.
        dir = mktempdir()
        store = joinpath(dir, "store")
        script = joinpath(dir, "apart.jl")
        # The package lives in a folder of its own: the cases below change its text.
        packages = mktempdir()
        cp(joinpath(PACKAGES, "ApartApp"), joinpath(packages, "ApartApp"))
        file = joinpath(packages, "ApartApp", "src", "ApartApp.jl")
        source = read(file, String)
        write(script, """
            using CompilerServer, ApartApp, Serialization
            const CS = CompilerServer
            mode, file = ARGS
            mi = Base.method_instance(Tuple{typeof(ApartApp.run), Int})
            if mode == "write"
                r = CS.compile_apart([mi]; file)
                print(r.parts > 1, " ", r.keyless)
                exit()
            end
            # A callee with another body after the load: the check of the edges
            # takes the old code of each caller out.
            mode == "edited" && @eval ApartApp scale(x; by = 2, plus = 1) = by * x + plus + 100
            # A store of another build of Julia.
            if mode == "tampered"
                tampered = file * ".tampered"
                cp(file, tampered; force = true)
                m = CS.apart_read_manifest(tampered, "apart")
                CS.apart_write_manifest(tampered, "apart"; settings = merge(m.settings, (commit = "another",)),
                                        root = m.root, parts = m.parts, counts = m.counts)
                file = tampered
            end
            r = mode == "fresh" ? nothing : Base.invokelatest(CS.install_apart, file)
            ci = CS.apart_cached(mi, Base.get_world_counter())
            has_code = ci !== nothing && getfield(ci, :invoke, :acquire) != C_NULL
            counts = r === nothing ? "" :
                join((r.blocked, r.changed_types, r.changed_globals, r.not_linked, join(r.refused, ",")), " ")
            print(repr(Base.invokelatest(ApartApp.run, 5)), "|", has_code, "|", counts)
            """)
        separator = Sys.iswindows() ? ';' : ':'
        function child(mode)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([packages, dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
            return split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --pkgimages=no $script $mode $store`, env)), "|")
        end
        @test child("write") == ["true 0"]
        fresh = child("fresh")
        @test fresh[2] == "false"
        # The code of the object, before the first call, with the same result.
        @test child("install") == [fresh[1], "true", "0 0 0 0 "]
        edited = child("edited")
        @test edited[2] == "false"
        @test occursin(", 116, ", edited[1])
        @test child("tampered")[2:3] == ["false", "0 0 0 0 commit"]
        # The process of the install loads other sources than the compile, at
        # the same place: the record of what the code read must take the old
        # code out.
        for (change, count) in (("const LIMIT = 3" => "const LIMIT = 7", 3),
                                ("a::T\n    b::T" => "b::T\n    a::T", 2),
                                (":(x * 2)" => ":(x * 3)", 0),
                                ("\"text/plain\"" => "\"text/html\"", 0),
                                ("const DEPTH = 100" => "const DEPTH = 300", 4))
            changed = replace(source, change)
            @test changed != source
            write(file, changed)
            try
                expected = child("fresh")
                @test expected[1] != fresh[1]
                got = child("install")
                @test got[1:2] == [expected[1], "false"]
                # The count that took the code out: 2 for a type, 3 for a global, 4 for
                # a part that calls a part that can not link.
                count == 0 || @test parse(Int, split(got[3])[count]) > 0
            finally
                write(file, source)
            end
        end
    end
    @testset "a package file with its code from parts" begin
        # A whole build of the package file of WriteApp compiles each function
        # as a part into a store, and the writer compiles none of them; a later
        # build takes the parts that still hold, and compiles only the others
        # as new parts. A fresh process loads each file and runs it.
        dir = mktempdir()
        store = joinpath(dir, "store")
        depot = mkpath(joinpath(dir, "depot"))
        packages = mktempdir()
        cp(joinpath(PACKAGES, "WriteApp"), joinpath(packages, "WriteApp"))
        file = joinpath(packages, "WriteApp", "src", "WriteApp.jl")
        source = read(file, String)
        script = joinpath(dir, "write.jl")
        write(script, """
            using CompilerServer, Serialization
            const CS = CompilerServer
            mode, store = ARGS
            if mode == "write"
                CS.compilecache_with_parts(Base.identify_package("WriteApp"), store)
                w = CS.apart_read_last(store)
                image = only(filter(endswith(".so"), readdir(joinpath(DEPOT_PATH[1], "compiled", "v\$(VERSION.major).\$(VERSION.minor)", "WriteApp"); join = true)))
                print(image, "|", w.held, "|", w.new)
            elseif mode == "frames"
                # The files of the frames of the code of `main`: as the line
                # tables of the image name them, and as a stack trace shows them.
                @eval using WriteApp
                mi = Base.method_instance(Tuple{typeof(WriteApp.main), Int})
                ci = CS.apart_cached(mi, Base.get_world_counter())
                p = convert(Ptr{Cvoid}, ci.specptr == C_NULL ? ci.invoke : ci.specptr)
                raw, shown = Set{String}(), Set{String}()
                for off in 1:4:1024
                    for f in ccall(:jl_lookup_code_address, Any, (Ptr{Cvoid}, Cint), p + off, false)
                        endswith(string(f[2]), "WriteApp.jl") && push!(raw, string(f[2]))
                    end
                    for fr in Base.StackTraces.lookup(p + off)
                        endswith(string(fr.file), "WriteApp.jl") && push!(shown, string(fr.file))
                    end
                end
                print(join(sort!(collect(raw)), ";"), "|", join(sort!(collect(shown)), ";"), "|",
                      isempty(raw) ? "" : Base.fixup_package_path(Symbol(first(raw))))
            else
                @eval using WriteApp
                mi = Base.method_instance(Tuple{typeof(WriteApp.main), Int})
                ci = CS.apart_cached(mi, Base.get_world_counter())
                print(repr(Base.invokelatest(WriteApp.main, 5)), "|", ci !== nothing && getfield(ci, :invoke, :acquire) != C_NULL)
            end
            """)
        separator = Sys.iswindows() ? ';' : ':'
        function child(mode; packages = packages, depot = depot)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([packages, dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
            env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
            return split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no $script $mode $store`, env)), "|")
        end
        # The names of the functions of WriteApp that the writer compiled itself.
        compiled(image) = filter(l -> occursin(r" julia_(main|norm1|scaled|counted|Point|leaf|poly)", l), readlines(`nm $image`))
        image, held, new = child("write")
        @test isempty(compiled(image))
        @test held == "0" && parse(Int, new) >= 3
        @test any(l -> occursin("japart_", l), readlines(`nm $image`))
        @test child("run") == ["(15, 15, 1, 2, \"WriteApp.Point{Int64}(5, -10)\", 0, [1, 4, 9, 16, 25], 99498)", "true"]
        # Another value of a constant: the parts that read it do not hold, and
        # the build compiles them again as parts; the others serve.
        rm(depot; recursive = true)
        mkpath(depot)
        write(file, replace(source, "const SCALE = 3" => "const SCALE = 5"))
        new2 = "0"
        try
            image, held, new2 = child("write")
            @test isempty(compiled(image))
            @test parse(Int, held) > 0 && parse(Int, new2) < parse(Int, new)
            @test startswith(child("run")[1], "(15, 25, 1, 2,")
        finally
            write(file, source)
        end
        # The old text again: each part of the first build serves, as the old
        # version of its name in the pool.
        rm(depot; recursive = true)
        mkpath(depot)
        image, held, new3 = child("write")
        @test isempty(compiled(image))
        @test new3 == "0"
        @test held == new
        # Another worktree of the same text, in another folder, with the same
        # store: each part serves, and the code is the same.
        other = mktempdir()
        cp(joinpath(packages, "WriteApp"), joinpath(other, "WriteApp"))
        other_depot = mkpath(joinpath(dir, "depot-other"))
        image, held, new4 = child("write"; packages = other, depot = other_depot)
        @test isempty(compiled(image))
        @test new4 == "0"
        @test held == new
        @test child("run"; packages = other, depot = other_depot) == child("run")
        # No object of a part names the folder of a worktree: the line tables
        # name each file of the package relative to it, and a stack trace in the
        # other worktree shows its own file.
        objects = [joinpath(r, f) for (r, _, fs) in walkdir(joinpath(store, "pool")) for f in fs if endswith(f, ".o")]
        @test !isempty(objects)
        @test !any(o -> occursin(packages, String(read(o))) || occursin(other, String(read(o))), objects)
        raw, shown, mapped = child("frames"; packages = other, depot = other_depot)
        @test !isempty(raw) && all(f -> occursin(r"^(\./)?@WriteApp/9c1d2a7e-5b3f-4e8a-a6d0-3f7b2c9e1a45/src/WriteApp\.jl$", f), split(raw, ";"))
        @test shown == joinpath(other, "WriteApp", "src", "WriteApp.jl")
        @test mapped == joinpath(other, "WriteApp", "src", "WriteApp.jl")
        # The cleanup: the manifests of the two worktrees name the parts of the
        # old text, so it removes only the parts of the other constant; and the
        # manifest of a worktree that is gone.
        cleaned = CS.apart_clean_store(store; grace = 0, now = time() + 1)
        @test cleaned.products == 0 && cleaned.removed == parse(Int, new2) && cleaned.kept == parse(Int, new)
        rm(other; recursive = true)
        cleaned = CS.apart_clean_store(store; grace = 0, now = time() + 1)
        @test cleaned.products == 1 && cleaned.removed == 0 && cleaned.kept == parse(Int, new)
        @test child("run")[2] == "true"
        # An edit of a function that a closure inlines: the code of the closure
        # changes while its source stays the same, so its part does not hold,
        # and `main`, which calls `poly` by its name, links to the new code.
        rm(depot; recursive = true)
        mkpath(depot)
        write(file, replace(source, "leaf(x::Int) = x * 9 + 1" => "leaf(x::Int) = x * 9 + 2"))
        try
            image, held, new5 = child("write")
            @test isempty(compiled(image))
            @test parse(Int, new5) > 0
            @test endswith(child("run")[1], ", 106079)")
        finally
            write(file, source)
        end
    end

    @testset "a package file with no machine code" begin
        # Julia writes no native code file for a package with no machine code,
        # and loads its package file alone. The writer with parts gives such a
        # file its build id from its content too: a new process loads the file
        # with no compile, and a second write of the same sources names the
        # same build id.
        dir = mktempdir()
        store = joinpath(dir, "store")
        depot = mkpath(joinpath(dir, "depot"))
        packages = joinpath(dir, "packages")
        mkpath(joinpath(packages, "NoCodeApp", "src"))
        write(joinpath(packages, "NoCodeApp", "Project.toml"), "name = \"NoCodeApp\"\nuuid = \"5d6f3c2a-8b1e-4f7a-9c0d-2e4a6b8c0d1f\"\n")
        write(joinpath(packages, "NoCodeApp", "src", "NoCodeApp.jl"), "module NoCodeApp\nconst LIMIT = 7\nend\n")
        script = joinpath(dir, "write.jl")
        write(script, """
            using CompilerServer
            pkg = Base.identify_package("NoCodeApp")
            if ARGS[1] == "write"
                ji, native = CompilerServer.compilecache_with_parts(pkg, ARGS[2])
                print(ji == native, "|", CompilerServer.read_package_file(ji).build_id_lo)
            else
                print(Base.isprecompiled(pkg), "|")
                @eval using NoCodeApp
                print(Base.invokelatest(getglobal, NoCodeApp, :LIMIT), "|", Base.module_build_id(NoCodeApp) % UInt64)
            end
            """)
        separator = Sys.iswindows() ? ';' : ':'
        function child(mode)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([packages, dirname(dirname(pathof(CompilerServer))), "@stdlib"], separator)
            env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], separator)
            return split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no $script $mode $store`, env)), "|")
        end
        alone, id = child("write")
        @test alone == "true"
        @test child("run") == ["true", "7", id]
        rm(depot; recursive = true)
        mkpath(depot)
        @test child("write") == [alone, id]
    end


    @testset "the global variables that a file of changes leaves out" begin
        @test CS.changes_hidden_name(Symbol("#1#val"))
        @test CS.changes_hidden_name(Symbol("#27#count"))
        @test !any(CS.changes_hidden_name, (:val, Symbol("#f"), Symbol("#f#12"), Symbol("##meta#12"), Symbol("#12#"), Symbol("#12")))
        # The write of a global names it with a quoted symbol.
        wanted = Set{Symbol}([Symbol("#1#store")])
        found = Set{Symbol}()
        CS.changes_names_in!(found, wanted, Expr(:call, GlobalRef(Core, :setglobal!), Main, QuoteNode(Symbol("#1#store")), 1))
        @test found == wanted
        # A module of this process: no image holds it, so the selection takes
        # all of it for the changes of a session. The lowering of Julia of
        # before (`JULIA_USE_FLISP_LOWERING`) makes a global with a hidden name
        # for a variable of an expansion at the top level and for the value of
        # a docstring. The module has such globals by their names, so the
        # selection has them with each lowering.
        mod = Module(:HiddenGlobals)
        Base.include_string(mod, raw"""
            var"#1#count" = 3
            read_count() = var"#1#count"
            var"#2#once" = 41
            const ONCE = var"#2#once" + 1
            var"#3#val" = "A value."
            plain = 1
            """)
        selection = CS.changes_select(Base.IdSet{Module}(Module[mod]))
        ends(entries, suffix) = count(entry -> entry[1] === mod && endswith(String(entry[2]), suffix), entries)
        # A function reads `count`, and a person can name `plain`.
        @test length(selection.left) == 2
        @test ends(selection.left, "#count") == 1 && (mod, :plain) in selection.left
        # No method names the two others.
        @test length(selection.hidden) == 2
        @test ends(selection.hidden, "#val") == 1 && ends(selection.hidden, "#once") == 1
        @test Base.invokelatest(getglobal, mod, :read_count)() == 3 && Base.invokelatest(getglobal, mod, :ONCE) == 42
        # The expansions and a docstring, with the lowering of this process:
        # the selection leaves out each global with a hidden name that no
        # method names, and the program has the values of the expansions.
        expanded = Module(:HiddenGlobalsExpanded)
        Base.include_string(expanded, raw"""
            macro read_later()
                quote
                    count = 3
                    $(esc(:read_count))() = count
                end
            end
            macro read_once()
                quote
                    once = 41
                    const $(esc(:ONCE)) = once + 1
                end
            end
            @read_later
            @read_once
            "A docstring."
            documented(x) = x + 1
            plain = 1
            """)
        selection = CS.changes_select(Base.IdSet{Module}(Module[expanded]))
        @test all(entry -> CS.changes_hidden_name(entry[2]), selection.hidden)
        @test Symbol[entry[2] for entry in selection.left if !CS.changes_hidden_name(entry[2])] == [:plain]
        named = CS.changes_named_by(selection.methods, Set{Symbol}(Symbol[entry[2] for entry in selection.left]))
        @test all(entry -> entry[2] === :plain || entry[2] in named, selection.left)
        @test Base.invokelatest(getglobal, expanded, :read_count)() == 3 && Base.invokelatest(getglobal, expanded, :ONCE) == 42
        # The docstring is a change of the session, with its binding and its signature.
        @test length(selection.docs) == 1
        owner, binding, sig, docstring = selection.docs[1]
        @test owner === expanded && binding == Base.Docs.Binding(expanded, :documented) && sig == Tuple{Any} &&
              join(docstring.text) == "A docstring."
        # The install into a module with no store, and in the place of a docstring.
        other = Module(:HiddenGlobalsOther)
        CS.changes_install_doc!(other, binding, sig, docstring)
        CS.changes_install_doc!(other, binding, sig, docstring)
        multidoc = Base.Docs.meta(other)[binding]
        @test multidoc.order == Type[Tuple{Any}] && multidoc.docs[sig] === docstring && other in Base.Docs.modules
        filter!(m -> m !== expanded && m !== other, Base.Docs.modules)
    end

    @testset "a look holds the methods that dispatch does not find" begin
        mod = Module(:LookGone)
        Core.eval(mod, :(stays(x) = x + 1))
        Core.eval(mod, :(leaves(x) = x + 2))
        Core.eval(mod, :(changes(x) = x + 3))
        left = only(methods(Base.invokelatest(getglobal, mod, :leaves)))
        old = only(methods(Base.invokelatest(getglobal, mod, :changes)))
        mods = Base.IdSet{Module}(Module[mod])
        @test isempty(CS.changes_look(mods).gone)
        Base.delete_method(left)
        Core.eval(mod, :(changes(x) = x + 4))
        # The method that is deleted, and the one with another method in its place.
        gone = CS.changes_look(mods).gone
        @test length(gone) == 2 && left in gone && old in gone
        @test isempty(CS.changes_look(Base.IdSet{Module}(Module[Module(:LookGoneOther)])).gone)
    end

    @testset "the manifest names the image of its writer" begin
        store = mktempdir()
        product = "app-test"
        parts = [("japart_a", "0000000000000001"), ("japart_b", "0000000000000002")]
        CS.apart_write_manifest(store, product; settings = CS.apart_settings(), root = nothing, parts = parts, counts = (;),
                                image = "image-1")
        @test CS.apart_read_manifest(store, product).image == "image-1"
        writer = CS.ImageWriter(store, product, nothing)
        try
            # The process of the image with that identity takes the versions of the manifest.
            resumed = CS.image_resume!(writer; identity = "image-1")
            @test resumed.of_image && resumed.parts == 2
            @test writer.session.image_versions == Dict(parts)
            # Another image, and a process with no identity, take none.
            @test !CS.image_resume!(writer; identity = "image-2").of_image && isempty(writer.session.image_versions)
            @test !CS.image_resume!(writer).of_image && isempty(writer.session.image_versions)
            # A manifest of a writer with no identity serves no image.
            CS.apart_write_manifest(store, product; settings = CS.apart_settings(), root = nothing, parts = parts, counts = (;))
            @test !CS.image_resume!(writer; identity = "").of_image && isempty(writer.session.image_versions)
        finally
            CS.APART_SYSTEM_IMAGE[] = nothing
            CS.apart_for_image!(false)
            CS.APART_SETTINGS_HASH[] = nothing
            CS.apart_forget_caches!()
        end
        made = IdDict{Core.MethodInstance, Core.CodeInstance}()
        # A code instance that this process compiled is no code instance of an image.
        fresh = Core.eval(Module(:ImagePartFresh), :(fresh_function(x) = x + 1))
        Base.invokelatest(fresh, 1)
        own = first(Base.specializations(only(methods(fresh)))).cache
        @test !CS.apart_object_of_image(own) && CS.apart_image_part(store, "japart_a", "0000000000000001", own, made) === nothing
        # A code instance of the image with no record in the store takes the check of the pool.
        of_image = nothing
        for mi in Base.specializations(which(+, (Int, Int)))
            isdefined(mi, :cache) && CS.apart_object_of_image(mi.cache) && (of_image = mi.cache; break)
        end
        @test of_image isa Core.CodeInstance
        @test CS.apart_image_part(store, "japart_a", "0000000000000001", of_image, made) === nothing
    end

    @testset "a copy of a process in the output mode is outside that mode" begin
        # The process sets an output option, as a process that writes an image
        # has one. Its copy answers what `jl_generating_output` gives there,
        # and whether an object that the process made has the id that it had:
        # the results of an image come from a copy outside the output mode, so
        # a copy that compares with them must be outside it too, and each table
        # by object id of the process must hold in the copy. With
        # deterministic object ids the id of an object depends on the mode, so
        # the copy of such a process stays in the output mode.
        if Sys.islinux()
            dir = mktempdir()
            script = joinpath(dir, "copy.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                mode() = ccall(:jl_generating_output, Cint, ())
                before = mode()
                CS.changes_set_option!(:outputo, $(repr(joinpath(dir, "unused.o.a"))))
                made = Ref(1)
                id = objectid(made)
                queued = Set{UInt}([id])
                answer = CS.rc_in_fork(io -> print(io, mode(), " ", objectid(made) in queued), $(repr(joinpath(dir, "copy.log"))),
                                       CS.rc_fork_handle())
                print(before, " ", mode(), " ", answer)
                flush(stdout)
                # The process has an output option: a normal exit would write an image.
                ccall(:_exit, Cvoid, (Cint,), 0)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            run_with(flags) = readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $flags $script`, env))
            @test run_with(`--deterministic-object-ids=no`) == "0 1 0 true"
            @test run_with(`--deterministic-object-ids=yes`) == "0 1 1 true"
        end
    end

    @testset "a copy of a process collects garbage when a replay asks for it" begin
        # A copy starts with the collector off. After `rc_collect_in_copy!` it
        # collects, when the process has no thread of the collector, and it
        # runs no finalizer: the object that the process dropped before the
        # copy has one, and the copy collects it. In a process with a thread
        # of the collector the copy collects nothing. The answer of the copy:
        # the count of its collections before the call, whether it collected
        # after the call, whether the object is gone, and the count of the
        # runs of the finalizer.
        if Sys.islinux()
            dir = mktempdir()
            script = joinpath(dir, "copy.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                const finalized = Ref(0)
                # The process must not collect the object before the copy.
                GC.enable(false)
                const held = Ref{Any}(Ref(1))
                finalizer(_ -> (finalized[] += 1), held[])
                const weak = WeakRef(held[])
                held[] = nothing
                allocate() = for _ in 1:400; Base.donotdelete(Vector{UInt8}(undef, 1 << 20)); end
                answer = CS.rc_in_fork($(repr(joinpath(dir, "copy.log"))), CS.rc_fork_handle()) do io
                    start = Base.gc_num().pause
                    allocate()
                    off = Base.gc_num().pause
                    CS.rc_collect_in_copy!()
                    allocate()
                    GC.gc()
                    print(io, off - start, " ", Base.gc_num().pause > off, " ", weak.value === nothing, " ", finalized[])
                end
                print(answer)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            run_with(flags) = readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $flags $script`, env))
            @test run_with(`--gcthreads=1,0`) == "0 true true 0"
            @test run_with(`--gcthreads=2,1`) == "0 false false 0"
        end
    end

    @testset "a fork ends with its parent" begin
        # The copy of a process writes its number and then waits. A signal ends
        # the process while it waits for the copy: the system must end the copy
        # too, which else holds a copy of the memory of the process for work
        # that no process reads.
        if Sys.islinux()
            dir = mktempdir()
            script = joinpath(dir, "parent.jl")
            number = joinpath(dir, "copy.pid")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                CS.rc_in_fork($(repr(joinpath(dir, "copy.log"))), CS.rc_fork_handle()) do io
                    write($(repr(number * ".part")), string(ccall(:getpid, Cint, ())))
                    mv($(repr(number * ".part")), $(repr(number)))
                    ccall(:pause, Cint, ())
                end
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            # A process that ended and that no process waited for yet still has its entry, in the state Z.
            function runs(pid)
                stat = "/proc/$pid/stat"
                isfile(stat) || return false
                text = try read(stat, String) catch; return false end
                return !startswith(last(split(text, ") ")), "Z")
            end
            wait_for(condition) = any(_ -> condition() || (sleep(0.1); false), 1:600)
            parent = run(ignorestatus(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script`, env)); wait = false)
            @test wait_for(() -> isfile(number))
            copy_pid = isfile(number) ? parse(Int, read(number, String)) : 0
            @test copy_pid != 0 && runs(copy_pid)
            kill(parent, Base.SIGKILL)
            wait(parent)
            ended = copy_pid != 0 && wait_for(() -> !runs(copy_pid))
            @test ended
            # A copy that did not end waits with no end: the test ends it.
            copy_pid != 0 && !ended && ccall(:kill, Cint, (Cint, Cint), copy_pid, 9)
        end
    end

    @testset "the places and the inputs of the builds of an executable" begin
        dir = mktempdir()
        places = CS.executable_places(joinpath(dir, "app"))
        @test places.state == joinpath(dir, "app.build") && places.store == joinpath(dir, "app.build", "store")
        @test places.image == joinpath(dir, "app", "lib", "julia", "sys.so") && dirname(places.link) == places.base
        # The packages of a manifest that are no path packages come from their package files.
        package = mkpath(joinpath(dir, "App"))
        write(joinpath(package, "Project.toml"), "name = \"App\"\nuuid = \"0f3c5a6e-2b1d-4c7a-9e8f-1a2b3c4d5e6f\"\n")
        write(joinpath(package, "Manifest.toml"), """
            julia_version = "1.14.0"
            manifest_format = "2.0"

            [[deps.Lower]]
            path = "../Lower"
            uuid = "1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d"
            version = "0.1.0"

            [[deps.Other]]
            git-tree-sha1 = "0000000000000000000000000000000000000000"
            uuid = "2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e"
            version = "1.2.3"
            """)
        @test CS.executable_untracked_packages(package) == [("Other", "2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e")]
        # An extension of such a package comes from its package file too, when each package that
        # triggers it is in the manifest and is no path package.
        extended = mkpath(joinpath(dir, "Extended"))
        write(joinpath(extended, "Project.toml"), "name = \"Extended\"\nuuid = \"4d5e6f7a-8b9c-4d0e-9f1a-3b4c5d6e7f8a\"\n")
        write(joinpath(extended, "Manifest.toml"), """
            julia_version = "1.14.0"
            manifest_format = "2.0"

            [[deps.Lower]]
            path = "../Lower"
            uuid = "1a2b3c4d-5e6f-4a7b-8c9d-0e1f2a3b4c5d"
            version = "0.1.0"

            [[deps.Other]]
            git-tree-sha1 = "0000000000000000000000000000000000000000"
            uuid = "2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e"
            version = "1.2.3"
            weakdeps = ["Absent", "Lower", "Trigger"]

                [deps.Other.extensions]
                AbsentExt = "Absent"
                LowerExt = ["Lower", "Trigger"]
                TriggerExt = "Trigger"

            [[deps.Trigger]]
            git-tree-sha1 = "1111111111111111111111111111111111111111"
            uuid = "3c4d5e6f-7a8b-4c9d-8e0f-2a3b4c5d6e7f"
            version = "0.3.0"
            """)
        other = Base.UUID("2b3c4d5e-6f7a-4b8c-9d0e-1f2a3b4c5d6e")
        @test CS.executable_untracked_packages(extended) ==
              [("Other", string(other)), ("Trigger", "3c4d5e6f-7a8b-4c9d-8e0f-2a3b4c5d6e7f"),
               ("TriggerExt", string(Base.uuid5(other, "TriggerExt")))]
        # A changed manifest, workload or option is a changed input.
        workload = joinpath(dir, "workload.jl")
        write(workload, "1 + 1\n")
        inputs = CS.executable_inputs(package, workload, String[], "options")
        @test inputs == CS.executable_inputs(package, workload, String[], "options")
        differ(other) = sort!(String[key for key in keys(inputs) if inputs[key] != get(other, key, "")])
        @test differ(CS.executable_inputs(package, workload, String[], "other options")) == ["the options of the build"]
        write(workload, "1 + 2\n")
        @test differ(CS.executable_inputs(package, workload, String[], "options")) == [string("the workload ", workload)]
        write(joinpath(package, "Manifest.toml"), "julia_version = \"1.14.0\"\nmanifest_format = \"2.0\"\n")
        @test "the manifest of the application" in differ(CS.executable_inputs(package, workload, String[], "options"))
        # A package reads its preferences when the first image loads it, so a
        # preferences file that comes, changes or leaves is a changed input.
        preferences = "the preferences file LocalPreferences.toml"
        @test inputs[preferences] == "absent"
        inputs = CS.executable_inputs(package, workload, String[], "options")
        write(joinpath(package, "LocalPreferences.toml"), "[Lower]\nlevel = 1\n")
        @test differ(CS.executable_inputs(package, workload, String[], "options")) == [preferences]
        inputs = CS.executable_inputs(package, workload, String[], "options")
        write(joinpath(package, "LocalPreferences.toml"), "[Lower]\nlevel = 2\n")
        @test differ(CS.executable_inputs(package, workload, String[], "options")) == [preferences]
        @test CS.executable_threads() >= 1
    end

    @testset "the results of the image" begin
        # An object of the system image has its place in the image as its
        # number, and an object that the process made has a number of the process.
        @test CS.rc_image_place(Core) == 1 && isodd(CS.rc_image_place(Base)) && isodd(CS.rc_image_place(Int.name))
        made = Module(:Made)
        @test CS.rc_image_place(made) == 0 && iseven(CS.rc_identity(made)) && CS.rc_identity(made) == CS.rc_identity(made)
        @test CS.rc_identity(Base) == CS.rc_image_place(Base)
        # Two processes that see the objects in another order give one print.
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
        julia = `$(Base.julia_cmd()) --startup-file=no --threads=1`
        code(seen_first) = """
            using CompilerServer
            const CS = CompilerServer
            $seen_first
            value = (Base, Core, Vector{Int}, Base.Order.Forward, :(Base.sin(1) + \$(Dict{Symbol, Int})), first(methods(sin)))
            print(CS.rc_print(CS.RcPrinter(), value), " ", CS.rc_code_print(CS.RcPrinter(), :(f(\$(GlobalRef(Base, :sin)), \$(Vector{Int})))))
            """
        prints = [readchomp(setenv(`$julia -e $(code(seen_first))`, env))
                  for seen_first in ("CS.rc_identity(Core.Compiler); CS.rc_identity(Int.name)", "CS.rc_identity(Base.Iterators)")]
        @test prints[1] == prints[2] && length(split(prints[1])) == 2
        # The key of a form holds its file, its module, and its expression with
        # the lines counted from its first line.
        dir = mktempdir()
        path = joinpath(dir, "forms.jl")
        roots = [Symbol[:Base]]
        function keys_of(text)
            write(path, text)
            items = CS.rc_ledger([path], [path])
            candidates = CS.rc_candidates(items, CS.rc_load_order([path], roots, items, false))
            form_keys = CS.rc_form_keys(candidates, roots)
            return Dict(String(candidate.item.name) => get(form_keys, candidate.index, nothing) for candidate in candidates)
        end
        text = "macro m(e) :(\$e + 1) end\nh() = @m 1\nstruct P; x::Int; end\nconst C = P(1)\n"
        first_keys = keys_of(text)
        @test sort!(collect(keys(first_keys))) == ["C", "h"] && all(key -> key isa UInt, values(first_keys))
        # Lines above a form move it, and its key stays.
        @test keys_of("\n\n" * text) == first_keys
        # A new line inside a form gives it another key, and so does another text.
        inside = keys_of(replace(text, "h() = @m 1" => "h() =\n    @m 1"))
        @test inside["h"] != first_keys["h"] && inside["C"] == first_keys["C"]
        @test keys_of(replace(text, "@m 1" => "@m 2"))["h"] != first_keys["h"]
        # Two forms of one text in one file have no key.
        twice = keys_of(text * "h() = @m 1\n")
        @test twice["h"] === nothing && twice["C"] == first_keys["C"]
        # The file of the results belongs to one image.
        write(joinpath(dir, CS.CHANGES_RESULTS), string("results ", CS.CHANGES_IMAGE[], "\nff 1 2\n"))
        @test CS.changes_read_results(dir) == Dict(UInt(255) => (UInt(1), UInt(2)))
        write(joinpath(dir, CS.CHANGES_RESULTS), "results the-id-of-another-image\nff 1 2\n")
        @test CS.changes_read_results(dir) === nothing
        @test CS.changes_read_results(mktempdir()) === nothing
    end
    @testset "a trial takes the results of the program of before the edit" begin
        # A process computes the results of each candidate one time
        # (`rc_image_results`), and the trial of an edit takes them in place
        # of its first half. The edit changes a function that no candidate
        # runs and a function that the expansion of one candidate runs.
        if Sys.islinux()
            packages = mktempdir()
            root = joinpath(mkpath(joinpath(packages, "StoredApp", "src")), "StoredApp.jl")
            write(joinpath(packages, "StoredApp", "Project.toml"), "name = \"StoredApp\"\nuuid = \"7d9c1e7a-55b0-4c0c-9d1b-3f0a6b2c4e11\"\n")
            write(root, """
                module StoredApp
                other(x) = x + 1
                macro scaled(name, k)
                    esc(:(\$name(x) = \$k * x))
                end
                factor() = 3
                macro grown(name)
                    esc(:(\$name(x) = \$(factor()) * x))
                end
                @scaled triple 3
                @grown grow
                limit() = 10
                const LIMIT = limit() + 1
                end
                """)
            store = mktempdir()
            old_copy = joinpath(store, "StoredApp.jl")
            cp(root, old_copy)
            write(root, replace(read(root, String), "other(x) = x + 1" => "other(x) = x + 2", "factor() = 3" => "factor() = 4"))
            spec = joinpath(store, "spec.toml")
            q(x) = repr(x)
            write(spec, """
                old_files = [$(q(root))]
                old_roots = [""]
                old_copies = [$(q(old_copy))]
                files = [$(q(root))]
                roots = [""]
                old_reads = $(q(joinpath(store, "reads-old.txt")))
                reads_out = $(q(joinpath(store, "reads.txt")))
                refusal_out = $(q(joinpath(store, "refusal.txt")))
                check_reach = true
                """)
            script = joinpath(store, "apply.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                pushfirst!(LOAD_PATH, $(q(packages)))
                files, roots, copies = [$(q(root))], CS.rc_root_paths([""]), [$(q(old_copy))]
                CS.rc_load_tracked(files, roots, copies)
                found = CS.rc_image_results(files, roots, copies, $(q(joinpath(store, "results.log"))))
                stored = found.results
                # A result that is not that of the program: the check finds it.
                "wrong" in ARGS && (key = first(sort!(collect(keys(stored)))); stored[key] = (stored[key][1], stored[key][2] + 1))
                CS.RC_STORED[] = "none" in ARGS ? nothing : stored
                CS.RC_STORED_CHECK[] = "check" in ARGS
                log = $(q(joinpath(store, "apply.log")))
                open(io -> redirect_stdout(() -> CS.rc_apply_request($(q(spec))), io), log, "w")
                text = read(log, String)
                app = Base.root_module(Base.identify_package("StoredApp"))
                call(name, x) = Base.invokelatest(getglobal(app, name), x)
                print(found.candidates, " ", length(found.results), " ", match(r"; (\\d+) results of the image", text)[1], " ",
                      count("STORED MISS", text), " ", match(r", (\\d+) differ;", text)[1], " ", call(:other, 1), " ", call(:triple, 2), " ",
                      call(:grow, 2), " ", Base.invokelatest(getglobal, app, :LIMIT), " ", isfile($(q(joinpath(store, "refusal.txt")))))
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            run_apply(arguments...) = begin
                write(root, replace(read(old_copy, String), "other(x) = x + 1" => "other(x) = x + 2", "factor() = 3" => "factor() = 4"))
                # The last line: the warm-up of the package prints before it.
                String(last(split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script $(collect(arguments))`, env)), '\n')))
            end
            # Three candidates, each with a result; the trial takes the three
            # results, one candidate differs, and the program is that of the edit.
            @test run_apply() == "3 3 3 0 1 3 6 8 11 false"
            # With the check, each result is computed too, and none differs.
            @test run_apply("check") == "3 3 3 0 1 3 6 8 11 false"
            # With no results, the trial computes its first half.
            @test run_apply("none") == "3 3 0 0 1 3 6 8 11 false"
            # The check reports a result that is not that of the program.
            @test run_apply("check", "wrong") == "3 3 3 1 1 3 6 8 11 false"
        end
    end
    @testset "the exit code of a process that a signal ended" begin
        # Julia gives such a process the exit code 0: the command must not take
        # it for a process that wrote its file.
        if Sys.isunix()
            @test CS.executable_exit_code(run(ignorestatus(`sh -c "exit 3"`))) == 3
            @test CS.executable_exit_code(run(ignorestatus(`sh -c "kill -TERM \$\$"`))) == 128 + 15
            log = tempname()
            @test CS.executable_run(`sh -c "kill -KILL \$\$"`, log) == 128 + 9
        end
        # The status that `waitpid` gives for a fork: an exit code in the second
        # byte, or the number of a signal in the first one.
        @test CS.image_exit_code(0) == 0
        @test CS.image_exit_code(3 << 8) == 3
        @test CS.image_exit_code(9) == 128 + 9
        @test CS.image_exit_code(11 | 0x80) == 128 + 11
    end
    @testset "the progress of a build" begin
        # A report line of a child process, and a line of another kind.
        @test CS.progress_parse("PR load\t3\t124\tAlpha") == (stage = "load", done = 3, total = 124, name = "Alpha")
        @test CS.progress_parse("PR save\t0\t0\t") == (stage = "save", done = 0, total = 0, name = "")
        @test CS.progress_parse("EL load\t27.01") === nothing
        @test CS.progress_parse("PR load\tmany\t124\tAlpha") === nothing
        @test CS.progress_time_text(6.67) == "6.7 s"
        @test CS.progress_time_text(27.01) == "27 s"
        @test CS.progress_time_text(310.2) == "5 min 10 s"
        @test CS.progress_time_text(59.9; clock = true) == "59 s"
        @test CS.progress_count_text(21000) == "21,000"
        # An output that is no terminal: a line of a stage after one second,
        # one line each 30 seconds after it, and a line at its end. A stage of
        # no time leaves no line. The details file gets each line that stays.
        out, details = IOBuffer(), IOBuffer()
        progress = CS.BuildProgress(out; last = Dict("load" => 27.01))
        progress.details = details
        CS.progress_stage!(progress, "load", 100.0)
        CS.progress_take!(progress, (stage = "load", done = 56, total = 124, name = "Alpha"), 100.5)
        CS.progress_tick!(progress, 100.6)
        CS.progress_tick!(progress, 102.0)
        CS.progress_tick!(progress, 131.0)
        CS.progress_tick!(progress, 133.0)
        CS.progress_message!(progress, "a warning", 134.0)
        CS.progress_stage!(progress, "save", 140.0)
        CS.progress_stage!(progress, "link", 140.01)
        CS.progress_stage!(progress, "", 145.51)
        @test split(String(take!(out)), '\n'; keepempty = false) ==
              ["  Load the sources           56 of 124 packages, 2 s (the last time: 27 s): Alpha",
               "  Load the sources           56 of 124 packages, 33 s (the last time: 27 s): Alpha",
               "a warning",
               "  Load the sources                  40 s",
               "  Link the image                   5.5 s"]
        @test split(String(take!(details)), '\n'; keepempty = false) ==
              ["a warning", "  Load the sources                  40 s", "  Link the image                   5.5 s"]
        # A terminal: the line of the stage changes in place, a message goes
        # above it, and the end of the stage leaves one line.
        out = IOBuffer()
        progress = CS.BuildProgress(out; terminal = true)
        CS.progress_stage!(progress, "prepare", 100.0)
        CS.progress_take!(progress, (stage = "prepare", done = 6400, total = 21000, name = ""), 101.0)
        CS.progress_tick!(progress, 102.0)
        CS.progress_tick!(progress, 102.1)
        CS.progress_message!(progress, "a warning", 102.2)
        CS.progress_stage!(progress, "link", 103.0)
        CS.progress_stage!(progress, "", 103.01)
        @test String(take!(out)) ==
              "\r  Compile the program        0 s\e[K" *
              "\r  Compile the program        6,400 of 21,000 functions, 2 s\e[K" *
              "\ra warning\e[K\n" *
              "\r  Compile the program        6,400 of 21,000 functions, 2 s\e[K" *
              "\r  Compile the program              3.0 s\e[K\n" *
              "\r  Link the image             0 s\e[K" *
              "\r\e[K"
        # The log of a child process: the build takes each whole line, and a
        # process that ended gave each report.
        log = tempname()
        progress = CS.BuildProgress(IOBuffer())
        write(log, "PR load\t1\t2\tAlpha\nPR load\t2")
        progress.log = log
        CS.progress_read_log!(progress, 1.0)
        @test (progress.stage, progress.done, progress.name) == ("load", 1, "Alpha")
        open(io -> write(io, "\t2\tBeta\nrc: a line of another kind\n"), log, "a")
        CS.progress_read_log!(progress, 2.0)
        @test (progress.stage, progress.done, progress.name) == ("load", 2, "Beta")
        if Sys.isunix()
            progress = CS.BuildProgress(IOBuffer())
            @test CS.executable_run(`sh -c "printf 'PR save\\t0\\t0\\t\\n'"`, log, progress) == 0
            @test progress.stage == "save" && isempty(progress.log)
        end
        # The times of the last build of a way, from the record of the builds.
        state = mktempdir()
        CS._reactive_record!(state, "first", "seconds" => 738.3, "reason" => "no first build", "load" => 27.01)
        CS._reactive_record!(state, "changes", "seconds" => 6.8, "changes_process" => 6.67)
        CS._reactive_record!(state, "first", "seconds" => 700.0, "load" => 25.5)
        @test CS.progress_last_times(state, "first") == Dict("seconds" => 700.0, "load" => 25.5)
        @test CS.progress_last_times(state, "changes") == Dict("seconds" => 6.8, "changes_process" => 6.67)
        @test isempty(CS.progress_last_times(state, "whole"))
    end
    @testset "a process that writes no image says why" begin
        # The command names the last reason that the process said, and with no
        # reason its exit code.
        dir = mktempdir()
        log = joinpath(dir, "process.log")
        @test CS.executable_writer_failure(log, 137) == "exit code 137, see $log"
        write(log, "EL load\t1.0\nsome text\n")
        @test CS.executable_writer_failure(log, 1) == "exit code 1, see $log"
        write(log, "EL load\t1.0\nEN an earlier reason\nEN the image writer wrote no archive\n")
        @test CS.executable_writer_failure(log, 1) == "the image writer wrote no archive"
    end
    @testset "a statement names a package that the main module does not name" begin
        # The main module of this process has no name `TOML`, and the package is
        # loaded: a statement that names it compiles.
        @test !isdefined(Main, :TOML)
        @test CS.executable_statements_module().TOML === CS.TOML
        dir = mktempdir()
        statements = joinpath(dir, "statements.jl")
        write(statements, """
            precompile(Tuple{typeof(TOML.parse), String})
            precompile(Tuple{typeof(TOML.no_such_function), String})

            # A line with no expression is no statement.
            precompile(Tuple{typeof(Base.sum), Vector{Int}})
            precompile(Tuple{typeof(Base.sum), NoSuchType})
            a line that does not parse (
            """)
        @test CS.executable_cover("", [statements]) == (statements = 5, failed = 3)
        # The workload runs, in a module of its own.
        workload, mark = joinpath(dir, "workload.jl"), joinpath(dir, "ran")
        write(workload, "touch($(repr(mark)))\n")
        @test CS.executable_cover(workload, String[]) == (statements = 0, failed = 0)
        @test isfile(mark)
        # The command reports the statements that compiled no code.
        log = joinpath(dir, "loaded.log")
        write(log, "EL workload\t1.0\nES 5\t3\n")
        @test sprint(CS.executable_report_statements, log) ==
              "CompilerServer: 3 of the 5 statements of the statements files compiled no code\n"
        write(log, "EL workload\t1.0\nES 5\t0\n")
        @test isempty(sprint(CS.executable_report_statements, log))
    end
    @testset "the record of what a form used" begin
        # The text of a record reads back as it was written.
        record = CS.rc_read_record(["entry 1 I -1f", "entry 2 N 2b some name", "form a 1 2", "form b",
                                    "form c open docs Tuple{typeof(Base.Docs.doc), Any}", "done 3 1 2"])
        @test record.entries == [('I', -31, Symbol("")), ('N', 43, Symbol("some name"))]
        @test record.forms == Dict(UInt(10) => Int32[1, 2], UInt(11) => Int32[])
        @test record.open == Dict(UInt(12) => :docs)
        # A record with no replay of the shown names holds no statement names.
        @test record.shown === nothing
        # An object of the image is found again from its place.
        @test CS.rc_image_object(CS.rc_image_place(Base)) === Base
        @test CS.rc_image_object(CS.rc_image_place(which(sin, (Float64,)))) === which(sin, (Float64,))
        # The record of the uses of a form, and what an edit touches of it.
        # Base is a program of the image of the process: each form runs
        # functions of it, and each edit changes it. The lowering of Julia is
        # code of the image that each form runs, so the edits change functions
        # that it does not call. With a Julia that has no record of uses, the
        # script answers "no record".
        if Sys.islinux()
            script = joinpath(mktempdir(), "record.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                CS.rc_has_use_record() || (print("no record"); exit())
                record_probe_old(x) = x
                const forms = [
                    :(factorial(5)),                         # 1 code of the image that calls `factorial_lookup` with no dispatch
                    :(abs(-1)),                              # 2 nothing that an edit below changes
                    :(isdefined(Main, :record_probe_name)),  # 3 a name that the module does not bind
                    :(length(names(Main)) >= 0),             # 4 the names of a module
                    :(hasmethod(cbrt, Tuple{String})),       # 5 the methods of a function
                    :(cbrt(8.0)),                            # 6 a dynamic call
                    :(map(x -> x + 1, (1, 2))),              # 7 a function of the form itself
                    :(record_probe_old(1)),                  # 8 a method that the image does not hold
                    :([abs(x) for x in (1, 2)]),             # 9 type inference gives the element type
                    :(Base.infer_return_type(abs, (Int,))),  # 10 runs type inference itself, so no question of it is known
                ]
                evaluate_form(recorder, index) = CS.rc_recorded_uses(() -> Core.eval(Main, forms[index]), recorder, index)
                # The record of the forms, the sparing of a trial from it, and
                # three edits. All of it runs in this function: a global of the
                # script is a new name of the module of the forms.
                function run_edits(recorder)
                    io = IOBuffer()
                    CS.rc_record_report!(io, recorder, Dict(index => UInt(index) for index in eachindex(forms)))
                    lines = String[String(SubString(line, 5)) for line in split(String(take!(io)), '\\n'; keepempty = false)]
                    # What opened a form, for a reader of a failed test.
                    foreach(line -> occursin(" open ", line) && println(stderr, line), lines)
                    record = CS.rc_read_record(lines)
                    sparing = CS.rc_sparing(record, Dict(Int(key) => uses for (key, uses) in record.forms))
                    spared() = join(sort!(Int[index for index in eachindex(forms) if CS.rc_is_spared!(sparing, index)]), ',')
                    opened = join(sort!(String[string(Int(key), ":", why) for (key, why) in record.open]), ',')
                    before = spared()
                    # The code of the image that form 1 runs.
                    uses = record.forms[UInt(1)]
                    instance = findfirst(id -> record.entries[id][1] == 'I' && sparing.objects[id].def.name === :factorial, uses)
                    static = instance !== nothing &&
                             CS.rc_image_place(CS.rc_running_code(sparing.objects[uses[instance]], sparing.world)) != 0
                    # A new method that takes the call of form 6: a method of
                    # the function whose methods form 5 reads.
                    Core.eval(Base.Math, :(cbrt(x::Float64) = x^(1 / 3)))
                    CS.rc_touch_methods!(sparing, Method[which(cbrt, (Float64,))])
                    CS.rc_touch_changed!(sparing)
                    after_method = spared()
                    # A new name of the module of forms 3 and 4.
                    Core.eval(Main, :(record_probe_name() = 1))
                    CS.rc_touch_changed!(sparing)
                    after_name = spared()
                    # The method that the code of form 1 calls with no
                    # dispatch, with code of the same values: only the mark
                    # of Julia tells.
                    Core.eval(Base, :(function factorial_lookup(n::Union{Checked.SignedInt, Checked.UnsignedInt},
                                                                table::Union{NTuple{20, Int64}, NTuple{34, UInt128}}, lim::Int)
                        idx = Int(n)
                        idx < 0 && throw(DomainError(n, "`n` must not be negative."))
                        idx > lim && throw(OverflowError(string(n, " is too large to look up in the table")))
                        idx == 0 && return one(n)
                        return oftype(n, getfield(table, idx))
                    end))
                    CS.rc_touch_changed!(sparing)
                    shared = count(entry -> entry[1] == 'U', record.entries)
                    print("open ", opened, " | ", before, " | ", after_method, " | ", after_name, " | static ", static, " | ", spared(),
                          " | shared ", shared)
                end
                # The functions of this script have machine code before the
                # record starts; a copy of a process runs other new code in the
                # interpreter, and so does this process from here on.
                evaluate_form(CS.RcRecorder(), 2)
                CS.changes_set_option!(:compile_enabled, 3)
                const recorder = CS.RcRecorder()
                foreach(index -> evaluate_form(recorder, index), eachindex(forms))
                run_edits(recorder)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            answer = String(last(split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script`, env)), '\n')))
            @test answer in ("no record", "open 8:noplace | 1,2,3,4,5,6,7,9,10 | 1,2,3,4,7,9 | 1,2,7,9 | static true | 2,7,9 | shared 1")
            CS.rc_has_use_record() && @test answer != "no record"
        end
    end
    @testset "a kept method keeps a line table with the same content" begin
        mod = Module(:KeptLines)
        file = Symbol(joinpath(tempdir(), "kept-lines.jl"))
        loop(gap, three) = Meta.parse(string("for (name, k) in ((:two, 2), (:three, ", three, "))", gap,
                                             "\n    @eval \$name(x) = \$k * x\nend"))
        CS.rc_marked_eval(mod, file, 7, loop("", 3))
        two = only(methods(Base.invokelatest(getfield, mod, :two)))
        table = two.debuginfo
        function again(gap, three)
            CS.rc_install_filter(CS.rc_method_filter)
            try
                CS.rc_marked_eval(mod, file, 7, loop(gap, three))
            finally
                CS.rc_install_filter(nothing)
            end
            return CS.rc_take_kept!()
        end
        # The same lines: the filter keeps the method, and it stores no line
        # table in it.
        @test again("", 30) == [two]
        @test two.debuginfo === table
        @test CS.rc_same_debuginfo(table, table)
        # One line further: the kept method takes the line table of the
        # definition of now.
        @test again("\n", 31) == [two]
        @test two.debuginfo !== table
        @test !CS.rc_same_debuginfo(two.debuginfo, table)
    end
    @testset "the replay of the shown names" begin
        # The text of a shown name reads back as it was written: the name is
        # the rest of the line, and `-` is the module `Main`.
        for shown in [([:App, :Inner], :name, :export), (Symbol[], Symbol("a name"), :public), ([:App], :+, :export)]
            @test CS.rc_read_shown(CS.rc_shown_text(shown)) == shown
        end
        @test CS.rc_shown_text(([:App, :Inner], :name, :public)) == "p App.Inner name"
        # The record holds the statement names only after a replay that
        # settled them.
        lines = ["entry 1 I -1f", "form a 1", "done 1 0", "shown e App.Hub name", "shown p App other name"]
        @test CS.rc_read_record(lines).shown === nothing
        @test CS.rc_read_record(vcat(lines, "replay open a statement throws")).shown === nothing
        @test CS.rc_read_record(vcat(lines, "replay done 2 3 2 0.1")).shown ==
              [([:App, :Hub], :name, :export), ([:App], Symbol("other name"), :public)]
        # The settled removals of an edit: a name of an export line that a
        # statement shows too is no removal, and a statement name that leaves
        # is one.
        removals = [CS.RcNameRemoval("C3", :exported, [:App], :stays, nothing, "a line"),
                    CS.RcNameRemoval("C3", :exported, [:App, :Inner], :leaves, nothing, "a line"),
                    CS.RcNameRemoval("C3", :bound, [:App], :stays, nothing, "a line")]
        CS.rc_settle_removals!(removals, [([:App], :stays, :export)], [([:App, :Hub], :leaves, :export)])
        @test [(removal.how, removal.path, removal.name) for removal in removals] ==
              [(:exported, [:App, :Inner], :leaves), (:bound, [:App], :stays), (:exported, [:App, :Hub], :leaves)]
        # A program whose modules show each other the names: the loop of `Hub`
        # exports the names of `Inner`, of `Extra` and of the root module, and
        # the loop of the root module exports the names of `Hub`. The root
        # module also has an export line for one of those names, and the
        # expansion of a macro exports one more. With a Julia that has no
        # record of uses, the script answers "no record".
        if Sys.islinux()
            packages = mktempdir()
            root = joinpath(mkpath(joinpath(packages, "ShownApp", "src")), "ShownApp.jl")
            write(joinpath(packages, "ShownApp", "Project.toml"), "name = \"ShownApp\"\nuuid = \"2b0f7a54-8d7e-4f0e-9a53-6c1d2e3f4a55\"\n")
            source = """
                module ShownApp
                module Inner
                export first_name, second_name
                public third_name
                first_name() = 1
                second_name() = 2
                third_name() = 3
                macro shows(name)
                    esc(:(export \$name))
                end
                @shows kept_name
                kept_name() = 4
                end
                module Extra
                import ..Inner: second_name
                end
                module Hub
                using ..Inner
                import ..Extra, ..ShownApp
                for mod in (Inner, Extra, ShownApp), name in names(mod)
                    name in (:Inner, :Extra, :ShownApp) || @eval export \$name
                end
                end
                using .Hub
                export first_name
                for name in names(Hub)
                    name === :Hub || @eval export \$name
                end
                end
                """
            write(root, source)
            store = mktempdir()
            old_copy = joinpath(store, "ShownApp.jl")
            cp(root, old_copy)
            spec = joinpath(store, "spec.toml")
            q(x) = repr(x)
            write(spec, """
                old_files = [$(q(root))]
                old_roots = [""]
                old_copies = [$(q(old_copy))]
                files = [$(q(root))]
                roots = [""]
                old_reads = $(q(joinpath(store, "reads-old.txt")))
                reads_out = $(q(joinpath(store, "reads.txt")))
                refusal_out = $(q(joinpath(store, "refusal.txt")))
                check_reach = true
                """)
            script = joinpath(store, "apply.jl")
            write(script, """
                using CompilerServer
                const CS = CompilerServer
                CS.rc_has_use_record() || (print("no record"); exit())
                pushfirst!(LOAD_PATH, $(q(packages)))
                files, roots, copies = [$(q(root))], CS.rc_root_paths([""]), [$(q(old_copy))]
                CS.rc_load_tracked(files, roots, copies)
                found = CS.rc_image_results(files, roots, copies, $(q(joinpath(store, "results.log"))))
                record = CS.rc_read_record(found.record)
                statement_names = record.shown === nothing ? "open" : join(sort!(map(CS.rc_shown_text, record.shown)), ", ")
                done = only(filter(line -> startswith(line, "replay "), found.record))
                CS.RC_STORED[] = found.results
                CS.RC_RECORD[] = "none" in ARGS ? nothing : record
                log = $(q(joinpath(store, "apply.log")))
                refusal = $(q(joinpath(store, "refusal.txt")))
                rm(refusal; force = true)
                refused = try
                    open(io -> redirect_stdout(() -> CS.rc_apply_request($(q(spec))), io), log, "w")
                    ""
                catch e
                    e isa CS.RcRefusal || rethrow()
                    first(split(read(refusal, String), '\\n'))
                end
                text = read(log, String)
                app = Base.root_module(Base.identify_package("ShownApp"))
                shows(mod, name) = Base.invokelatest(CS.changes_shows, mod, name)
                state(name) = join([shows(mod, name) for mod in (app.Inner, app.Extra, app.Hub, app)], ' ')
                println(statement_names)
                println(join(split(done, ' ')[1:5], ' '))
                println(join(sort!(String[String(SubString(line, 26)) for line in split(text, '\\n')
                                          if startswith(line, "rc: replay: shown names: ") && !occursin("replay", SubString(line, 26))]), "; "))
                println(count("the program shows the same names after the replay", text), " ", count(" (defines other methods or names)", text))
                println(state(:first_name), " | ", state(:second_name), " | ", state(:third_name), " | ", state(:kept_name))
                print("refused: ", refused)
                """)
            env = copy(ENV)
            env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
            # The program of `from` is the one of the image, and `edit` is its edit.
            run_apply(edit, arguments...; from = source) = begin
                write(old_copy, from)
                write(root, replace(from, edit...))
                split(readchomp(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script $(collect(arguments))`, env)), '\n')
            end
            # The last six lines: the warm-up of the package prints before them.
            answer(lines) = length(lines) >= 6 ? lines[(end - 5):end] : lines
            leaves = ["export first_name, second_name" => "export first_name", "public third_name\n" => "",
                      "using .Hub\nexport first_name\n" => "using .Hub\n"]
            lines = answer(run_apply(leaves))
            if lines != ["no record"]
                # The record: the names that the two loops show, and not the
                # names of the export lines, the name of the macro, or the
                # names that the loops show from the name of the macro.
                @test lines[1] == "e ShownApp second_name, e ShownApp third_name, e ShownApp.Hub first_name, " *
                                  "e ShownApp.Hub second_name, e ShownApp.Hub third_name"
                # Two statements; eight shown names that no export line gives,
                # of which five are statement names.
                @test lines[2] == "replay done 2 8 5"
                # The edit takes two names out of the lines of `Inner`, and
                # the export line of the root module. The four statement names
                # of the two names leave, and the name of the root module
                # stays: its loop shows it too.
                @test lines[3] == "e ShownApp first_name stays, a statement shows it; " *
                                  "e ShownApp second_name leaves, no statement shows it; " *
                                  "e ShownApp third_name leaves, no statement shows it; " *
                                  "e ShownApp.Hub second_name leaves, no statement shows it; " *
                                  "e ShownApp.Hub third_name leaves, no statement shows it"
                # The replay at the end of the trial settles the shown names.
                # Each of the two loops shows only names that the program
                # shows already, so the apply evaluates none of them.
                @test lines[4] == "1 0"
                # The program after the apply, in `Inner`, `Extra`, `Hub` and
                # the root module: as a load of the edited sources gives it.
                @test lines[5] == "export none export export | none none none none | none none none none | export none export export"
                @test lines[6] == "refused: "
                # With no record, the trial has no replay: the apply refuses
                # the edit, and the program stays as it was.
                lines = answer(run_apply(leaves, "none"))
                @test lines[5] == "export none export export | export none export export | public none export export | export none export export"
                @test startswith(lines[6], "refused: C3 ")
                @test occursin("a name leaves an export line, and this statement lists the names of a module", lines[6])
                @test endswith(lines[6], "the replay of the shown names did not run: the image has no record")
                # A name leaves the export line of `Inner`, and a new export
                # line of `Extra` shows it: the first replay takes the two
                # statement names out, and then each loop of the trial shows
                # its name again. The apply evaluates the two loops again.
                moved = ["export first_name, second_name" => "export first_name",
                         "import ..Inner: second_name\n" => "import ..Inner: second_name\nexport second_name\n"]
                lines = answer(run_apply(moved))
                @test lines[3] == "e ShownApp second_name leaves, no statement shows it; " *
                                  "e ShownApp.Hub second_name leaves, no statement shows it"
                @test lines[4] == "1 2"
                @test lines[5] == "export none export export | none export export export | public none export export | export none export export"
                @test lines[6] == "refused: "
                # A program with a statement that shows other names when it
                # runs again: a loop of `Extra` lists the names of the root
                # module, which shows no name when `Extra` loads. The record
                # of its image holds no statement names, so the trial has no
                # replay, and the apply refuses the edit.
                reads_later = replace(source, "import ..Inner: second_name\n" =>
                    "import ..Inner: second_name\nimport ..ShownApp\nfor name in names(ShownApp)\n    name === :ShownApp || @eval export \$name\nend\n")
                lines = answer(run_apply(leaves; from = reads_later))
                @test lines[1] == "open"
                @test lines[2] == "replay open a statement shows"
                @test startswith(lines[6], "refused: C3 ")
                @test endswith(lines[6], "the replay of the shown names did not run: the record of the image holds no statement names")
                # A program where the expansion of a macro shows, in `Extra`,
                # a name that leaves the export line of `Inner`. No export
                # line and no statement gives that name in `Extra`, so the
                # trial has no replay, and the apply refuses the edit.
                kept_twice = replace(source, "import ..Inner: second_name\n" => "import ..Inner: second_name, @shows\n@shows second_name\n")
                lines = answer(run_apply(leaves; from = kept_twice))
                @test lines[2] == "replay done 2 9 5"
                @test startswith(lines[6], "refused: C3 ")
                @test endswith(lines[6], "the replay of the shown names did not run: the module ShownApp.Extra shows the name second_name, " *
                                         "and no export line and no statement of the image gives it")
            end
        end
    end
    @testset "a file of changes" begin
        # A process that has ChangesApp from its package file changes it, and
        # writes the changes as a package file (`changes_write!`). A new process
        # with the same package file loads them (`changes_load`): each code
        # instance of the file is valid, the calls give the results of the
        # edit, a specialization that the file does not have compiles, and a
        # moved method has its new line.
        dir = mktempdir()
        depot = mkpath(joinpath(dir, "depot"))
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join([PACKAGES, dirname(@__DIR__), "@stdlib"], ':')
        env["JULIA_DEPOT_PATH"] = join([depot, DEPOT_PATH...], ':')
        writer = joinpath(dir, "write.jl")
        write(writer, """
            using CompilerServer, ChangesApp
            const CS = CompilerServer
            # The expression `ex`, for an evaluation in the module `name` of the
            # package. The apply tells the session each `using` and `import`
            # line that it evaluates, and so does this evaluation.
            at(name::Symbol, ex) = ex isa Expr && ex.head in (:using, :import) ?
                :(Core.eval(\$name, \$(QuoteNode(ex))); \$CS.changes_record_imports!(\$name, \$(QuoteNode(ex)))) :
                :(Core.eval(\$name, \$(QuoteNode(ex))))
            const edits = Dict(
                "body" => [:(f(x) = x + 10)],
                "closure" => [:(f(x) = sum(y -> y + x, (10, 0)))],
                "closure at the top level" => [:(const TOP = map(y -> y + 10, (1, 2))), :(f(x) = x + TOP[1])],
                "new function" => [:(k(x) = x + 10), :(f(x) = k(x))],
                "constant" => [:(const LIMIT = 10), :(f(x) = x + LIMIT)],
                "struct" => [:(struct S; a::Float64; end), :(s(x::S) = x.a + 1)],
                "deleted method" => [:(Base.delete_method(which(d, (Int,))))],
                "moved method" => [:(\$CS.rc_move_place!(which(f, (Any,)), :line, 99))],
                "docstring" => [Meta.parse("\\"The text of the edit.\\"\\nf(x) = x + 10")],
                "used module" => [at(:Apart, :(using ..Names)), at(:Apart, :(read_later(x) = shown(x) + LIMIT))],
                "export" => [at(:Names, Expr(:export, :later)), at(:Reader, :(read_shown(x) = later(x)))],
                "public name" => [at(:Names, Expr(:public, :hidden))],
                "export that leaves" => [:(\$CS.rc_remove_name!(\$CS.RcNameRemoval("C3", :exported, [:ChangesApp, :Names], :shown, nothing, ""))),
                                         at(:Reader, :(read_shown(x) = Names.shown(x) + 1))],
                "import that leaves" => [:(\$CS.rc_remove_name!(\$CS.RcNameRemoval("C3", :imported, [:ChangesApp, :Reader], :hidden, nothing, ""))),
                                         at(:Reader, :(hidden(x) = x + 1000)), at(:Reader, :(read_hidden(x) = hidden(x)))],
                "import with another name" => [at(:Apart, :(using ..Names: hidden as renamed)), at(:Apart, :(read_later(x) = renamed(x)))],
                "exported constant" => [at(:Names, :(const LIMIT = 6))],
                "using of a name, new reader" => [at(:Apart, :(using ..Names: hidden)), at(:Apart, :(fresh(x) = hidden(x)))],
                "used module, new reader" => [at(:Apart, :(using ..Names)), at(:Apart, :(fresh(x) = shown(x)))],
                "import of a name, new reader" => [at(:Apart, :(import ..Names: hidden)), at(:Apart, :(fresh(x) = hidden(x)))])
            function main(out, kind)
                CS.changes_begin!(out)
                look = CS.changes_look(CS.changes_modules(Module[ChangesApp]))
                for ex in edits[kind]
                    Core.eval(ChangesApp, ex)
                end
                Base.invokelatest(CS.changes_compile_again!)
                selection = Base.invokelatest(CS.changes_select, Base.invokelatest(CS.changes_modules, Module[ChangesApp]), Any[], look)
                isempty(selection.left) || error("a name that the file does not carry")
                CS.changes_write!(out, selection) || error("no change")
                exit(0)
            end
            main(ARGS...)
            """)
        loader = joinpath(dir, "load.jl")
        write(loader, """
            using CompilerServer, ChangesApp
            r = CompilerServer.changes_load(ARGS[1])
            call(f, args...) = Base.invokelatest(f, args...)
            store = Base.Docs.meta(ChangesApp; autoinit = false)
            texts = store === nothing ? "-" : join((join(d.text) for m in values(store) for d in values(m.docs)), "|")
            print(call(ChangesApp.h, [1, 2, 3]), " ", call(ChangesApp.s_of_one), " ", call(ChangesApp.f, 1.5), " ",
                  call(ChangesApp.d_of_one), " ", which(ChangesApp.f, (Any,)).line == 99, " ", r.code > 0 || r.valid == 0, " ", r.code == r.valid,
                  " ", texts)
            """)
        julia = `$(Base.julia_cmd()) --startup-file=no --threads=1`
        # The package has no docstring: the last case gives it one. The doc
        # macro of Julia makes a hidden global there, which the file leaves
        # out, and the file carries the docstring.
        for (kind, answer) in ("body" => "72 2 11.5 2 false true true -", "closure" => "84 2 13.0 2 false true true -",
                               "new function" => "72 2 11.5 2 false true true -", "constant" => "72 2 11.5 2 false true true -",
                               "struct" => "18 2.0 2.5 2 false true true -", "deleted method" => "18 2 2.5 1 false true true -",
                               "moved method" => "18 2 2.5 2 true true true -",
                               "docstring" => "72 2 11.5 2 false true true The text of the edit.")
            out = mkpath(joinpath(dir, replace(kind, ' ' => '-')))
            run(setenv(`$julia $writer $out $kind`, env))
            CS.changes_link(out)
            @test readchomp(setenv(`$julia $loader $out`, env)) == answer
        end
        # The names of a module: a used module that comes, an export and a
        # public name that come, an export and an import that leave, an
        # import with another name, and a new value of an exported constant
        # that another module reads through its used module. The last three
        # cases give a name to a new function that the file holds no code
        # for: the program compiles it at its first call, so the name must
        # have its meaning in the program, and not only in code of the file.
        # The answer has the calls of the readers, how `Names` shows three
        # names, whether `Apart` uses `Names`, whether each code instance of
        # the file is valid, and the call of the new function.
        names_loader = joinpath(dir, "load_names.jl")
        write(names_loader, """
            using CompilerServer, ChangesApp
            r = CompilerServer.changes_load(ARGS[1])
            call(f, args...) = Base.invokelatest(f, args...)
            N, R, A = ChangesApp.Names, ChangesApp.Reader, ChangesApp.Apart
            shows(m, n) = Base.invokelatest(CompilerServer.changes_shows, m, n)
            print(call(R.read_shown, 1), " ", call(R.read_hidden, 1), " ", call(R.read_limit), " ", call(A.read_later, 1), " ",
                  shows(N, :shown), " ", shows(N, :hidden), " ", shows(N, :later), " ",
                  any(m -> m === N, ccall(:jl_module_usings, Any, (Any,), A)), " ", r.code == r.valid, " ",
                  Base.invokelatest(isdefined, A, :fresh) ? call(A.fresh, 1) : "-")
            """)
        for (kind, answer) in ("used module" => "101 201 5 106 export none none true true -",
                               "export" => "301 201 5 1 export none export false true -",
                               "public name" => "101 201 5 1 export public none false true -",
                               "export that leaves" => "102 201 5 1 none none none false true -",
                               "import that leaves" => "101 1001 5 1 export none none false true -",
                               "import with another name" => "101 201 5 201 export none none false true -",
                               "exported constant" => "101 201 6 1 export none none false true -",
                               "using of a name, new reader" => "101 201 5 1 export none none false true 201",
                               "used module, new reader" => "101 201 5 1 export none none true true 101",
                               "import of a name, new reader" => "101 201 5 1 export none none false true 201")
            out = mkpath(joinpath(dir, replace(kind, ' ' => '-')))
            run(setenv(`$julia $writer $out $kind`, env))
            CS.changes_link(out)
            @test readchomp(setenv(`$julia $names_loader $out`, env)) == answer
        end
        # The counter of the generated names of a module: a closure at the top
        # level takes a number from its module, so the file carries the
        # counter, and the program moves its counter forward. An edit with no
        # such name leaves the counter.
        out = mkpath(joinpath(dir, "closure-at-the-top-level"))
        run(setenv(`$julia $writer $out "closure at the top level"`, env))
        CS.changes_link(out)
        @test readchomp(setenv(`$julia $loader $out`, env)) == "78 2 12.5 2 false true true -"
        counter_loader = joinpath(dir, "load_counter.jl")
        write(counter_loader, """
            using CompilerServer, ChangesApp
            before = CompilerServer.pages_module_counter(ChangesApp)
            CompilerServer.changes_load(ARGS[1])
            print(before === nothing ? "no layout" : cmp(CompilerServer.pages_module_counter(ChangesApp), before))
            """)
        @test readchomp(setenv(`$julia $counter_loader $out`, env)) == "1"
        @test readchomp(setenv(`$julia $counter_loader $(joinpath(dir, "body"))`, env)) == "0"
        # The closures of a function that a file carries keep their names: the
        # next method of that function gives its closures other names, and the
        # code of the method of the file stays valid.
        closure_loader = joinpath(dir, "load_closure.jl")
        write(closure_loader, """
            using CompilerServer, ChangesApp
            CompilerServer.changes_load(ARGS[1])
            closures() = Dict(name => getglobal(ChangesApp, name) for name in names(ChangesApp; all = true)
                              if startswith(String(name), "#f##"))
            before = Base.invokelatest(closures)
            first_result = Base.invokelatest(ChangesApp.f, 1)
            Core.eval(ChangesApp, :(f(x::String) = sum(y -> y * length(x), (10, 1))))
            after = Base.invokelatest(closures)
            print(length(before), " ", length(after), " ", all(name -> after[name] === before[name], keys(before)), " ",
                  first_result, " ", Base.invokelatest(ChangesApp.f, 1), " ", Base.invokelatest(ChangesApp.f, "ab"))
            """)
        @test readchomp(setenv(`$julia $closure_loader $(joinpath(dir, "closure"))`, env)) == "1 2 true 12 12 22"
        # A file names the first image that it belongs to (here: none). The
        # program refuses a file of another image before it restores it.
        out = joinpath(dir, "body")
        @test read(joinpath(out, CS.CHANGES_ID), String) == ""
        write(joinpath(out, CS.CHANGES_ID), "another image")
        @test !success(pipeline(setenv(`$julia $loader $out`, env); stdout = devnull, stderr = devnull))
    end

    @testset "the owner map of an image" begin
        range = CS.pages_image_range()
        @test range !== nothing
        inside(x) = range[1] <= CS.pages_address(x) < range[2]
        @test inside(Core) && inside(Base) && inside(Base.Order)
        @test !inside(Ref(1))
        @test CS.pages_image_range(Ref(1)) === nothing
        # The counter of the generated names of a module moves forward only.
        @test CS.pages_counter_offset() == CS.PAGES_MODULE_COUNTER
        probe = Module(:PagesCounter, false, false)
        before = CS.pages_module_counter(probe)
        ccall(:jl_module_next_counter, UInt32, (Any,), probe)
        @test CS.pages_module_counter(probe) == before + 1
        CS.pages_advance_counter!(probe, before + UInt32(10))
        @test CS.pages_module_counter(probe) == before + 10
        CS.pages_advance_counter!(probe, before)
        @test CS.pages_module_counter(probe) == before + 10
        # Eight methods for eight types of one type name: the type map gets a
        # table in a table for them.
        splits = Module(:PagesSplits)
        for T in (Int8, Int16, Int32, Int64, UInt8, UInt16, UInt32, UInt64)
            Core.eval(splits, :(split(::Type{Vector{$T}}) = $(sizeof(T))))
        end
        # The classes, with one module of the image as the program. The runtime
        # copies the table of its global roots to a new place when the table is
        # full, so the map is that of a walk in which the table stayed.
        owner_map() = CS.pages_owner_map(Base.IdSet{Module}(Module[Base.Order]))
        roots = CS.pages_global_roots()
        map = owner_map()
        while CS.pages_global_roots() !== roots
            roots = CS.pages_global_roots()
            map = owner_map()
        end
        @test isempty(map.problems)
        class(x, word) = CS.pages_class(map, UInt(Int(CS.pages_address(x)) + 8 * word))
        word_of(T, field) = Int(fieldoffset(T, findfirst(==(field), fieldnames(T)))) ÷ 8
        # A method: its caches and its place are accepted, its name and its signature are not.
        method = which(Base.Order.lt, (Base.Order.ForwardOrdering, Any, Any))
        @test inside(method)
        @test class(method, -1) == CS.PAGES_HEADER
        @test class(method, word_of(Method, :specializations)) == CS.PAGES_ACCEPTED
        @test class(method, word_of(Method, :roots)) == CS.PAGES_ACCEPTED
        @test class(method, word_of(Method, :name)) == CS.PAGES_NONE
        @test class(method, word_of(Method, :sig)) == CS.PAGES_NONE
        @test class(method, word_of(Method, :did_scan_source)) == CS.PAGES_SCANNED
        @test CS.pages_accepted_bits(CS.PAGES_SCANNED) == UInt(0xff) << (8 * (fieldoffset(Method, findfirst(==(:did_scan_source), fieldnames(Method))) % 8))
        # A module of the program: its tables and its counter. Another module: its edge lists only.
        @test class(Base.Order, -1) == CS.PAGES_HEADER
        @test class(Base.Order, CS.PAGES_MODULE_TABLES[1]) == CS.PAGES_ACCEPTED
        @test class(Base.Order, CS.PAGES_MODULE_COUNTER ÷ 8) == CS.PAGES_COUNTER
        @test class(Base.Order, 0) == CS.PAGES_NONE
        # Its used modules: the count, the place and the module of each are
        # accepted, and the flags of each are not. The word of its marks: only
        # the byte of the mark for an export after the load.
        usings = first(CS.PAGES_MODULE_USINGS)
        @test class(Base.Order, usings) == CS.PAGES_ACCEPTED
        @test class(Base.Order, usings + 3) == CS.PAGES_ACCEPTED
        @test all(k -> class(Base.Order, usings + 3 + 4 * k + 3) == CS.PAGES_NONE, 0:6)
        @test class(Base.Order, CS.PAGES_MODULE_MARK ÷ 8) == CS.PAGES_MARK
        @test CS.pages_accepted_bits(CS.PAGES_MARK) == UInt(0xff00)
        @test class(Base.Unicode, CS.PAGES_MODULE_MARK ÷ 8) == CS.PAGES_NONE
        # A type name: its caches, the low half of the word with the most
        # arguments, and the byte of the count of its entries. The limits of
        # the inference are bytes that the class does not accept.
        typename = Base.Order.ForwardOrdering.name
        @test inside(typename)
        @test class(typename, word_of(Core.TypeName, :cache)) == CS.PAGES_ACCEPTED
        @test class(typename, word_of(Core.TypeName, :wrapper)) == CS.PAGES_NONE
        @test class(typename, word_of(Core.TypeName, :max_args)) == CS.PAGES_COUNTER
        @test class(typename, word_of(Core.TypeName, :max_methods)) == CS.PAGES_MARK
        @test all(field -> CS.pages_accepted_bits(CS.PAGES_MARK) &
                           (UInt(0xff) << (8 * (fieldoffset(Core.TypeName, findfirst(==(field), fieldnames(Core.TypeName))) % 8))) == 0,
                  (:max_methods, :constprop_heuristic, :concrete_only))
        # Each table of the type map has a class, also a table in a table. The
        # walk of this test follows `jl_typemap_memory_visitor` of the runtime.
        tables, nested = Any[], Ref(0)
        function visit_table(table, depth)
            table isa Memory{Any} || return nothing
            push!(tables, table)
            depth > 0 && (nested[] += 1)
            for i in 3:2:length(table)
                isassigned(table, i) || continue
                item = table[i]
                item isa Memory{Any} ? visit_table(item, depth + 1) : visit_map(item)
            end
        end
        function visit_map(x)
            while x isa Core.TypeMapEntry
                x = x.next
            end
            x isa Core.TypeMapLevel || return nothing
            for name in (:arg1, :targ, :name1, :tname)
                isdefined(x, name) && visit_table(getfield(x, name), 0)
            end
            isdefined(x, :list) && visit_map(x.list)
            isdefined(x, :any) && visit_map(x.any)
        end
        visit_map(Core.methodtable.defs)
        @test nested[] > 0
        reached(table) = inside(table) ? CS.pages_class(map, CS.pages_address(table) - 8) == CS.PAGES_HEADER :
                                         CS.pages_address(table) in map.outside
        @test all(reached, tables)
        @test all(table -> isempty(table) || !(range[1] <= UInt(getfield(table, :ptr)) < range[2]) ||
                           CS.pages_class(map, UInt(getfield(table, :ptr))) == CS.PAGES_ACCEPTED, tables)
        # The table of the global roots of the runtime: the walk reaches its
        # list and its key set, and their data in the image is accepted. A
        # Julia that does not export the two variables gives no table.
        exported = Base.Libc.Libdl.dlsym(unsafe_load(cglobal(:jl_libjulia_internal_handle, Ptr{Cvoid})), :jl_global_roots_list;
                                         throw_error = false) !== nothing
        @test (roots !== nothing) == exported
        if roots !== nothing
            @test roots.list isa Memory{Any} && !isempty(roots.list)
            @test roots.keys isa Union{Memory{UInt8}, Memory{UInt16}, Memory{UInt32}}
            @test reached(roots.list) && reached(roots.keys)
            for table in roots
                first_word, last_word = UInt(getfield(table, :ptr)), UInt(getfield(table, :ptr)) + UInt(sizeof(table)) - 8
                range[1] <= first_word < range[2] || continue
                @test CS.pages_class(map, first_word) == CS.PAGES_ACCEPTED
                @test CS.pages_class(map, last_word & ~UInt(7)) == CS.PAGES_ACCEPTED
            end
        end
        # The flags of the used modules of a module, by its list.
        flagged = Module(:PagesFlags, false, false)
        @test CS.pages_using_flags(flagged) == UInt[]
        ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), flagged, Base.Order, 0)
        ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), flagged, Base.Unicode, 1)
        @test CS.pages_using_flags(flagged) == UInt[0, 1]
        @test class(Base.Unicode, CS.PAGES_MODULE_TABLES[1]) == CS.PAGES_NONE
        @test class(Base.Unicode, CS.PAGES_MODULE_EDGES[1]) == CS.PAGES_ACCEPTED
        @test class(Base.Unicode, CS.PAGES_MODULE_COUNTER ÷ 8) == CS.PAGES_NONE
        # A name of the program: all but its value. A name of another module: its edge list.
        own = convert(Core.Binding, GlobalRef(Base.Order, :Forward))
        other = convert(Core.Binding, GlobalRef(Base, :ARGS))
        @test inside(own) && inside(other)
        @test class(own, word_of(Core.Binding, :value)) == CS.PAGES_NONE
        @test class(own, word_of(Core.Binding, :partitions)) == CS.PAGES_ACCEPTED
        @test class(other, word_of(Core.Binding, :backedges)) == CS.PAGES_ACCEPTED
        @test class(other, word_of(Core.Binding, :partitions)) == CS.PAGES_NONE
        @test class(other, word_of(Core.Binding, :value)) == CS.PAGES_NONE
        # The data of a global is in no class.
        @test inside(Base.ARGS)
        @test all(word -> class(Base.ARGS, word) == CS.PAGES_NONE, -1:2)
        # The file of the map: its first line, and the class of a word from the file.
        dir = mktempdir()
        written = CS.pages_write_owner_map(dir, Base.IdSet{Module}(Module[Base.Order]), "an-image")
        @test written.written && written.words > 1000 && isempty(written.problems)
        open(joinpath(dir, CS.PAGES_MAP)) do io
            header = CS.pages_read_header(io)
            @test header.identity == "an-image"
            @test header.words == (range[2] - range[1]) ÷ 8
            for (object, word) in ((method, word_of(Method, :specializations)), (method, word_of(Method, :sig)),
                                   (Base.Order, CS.PAGES_MODULE_COUNTER ÷ 8), (Base.Order, -1))
                index = (UInt(Int(CS.pages_address(object)) + 8 * word) - range[1]) >> 3
                seek(io, header.classes_at + Int(index >> 1))
                @test (read(io, UInt8) >> (4 * (index & 1))) & 0x0f == class(object, word)
            end
        end
        write(joinpath(dir, "other.map"), "another form\n")
        @test open(CS.pages_read_header, joinpath(dir, "other.map")) === nothing
    end

    @testset "the check of the written pages" begin
        # The check finds each word of the image that an evaluation wrote, by a
        # copy of the process and the soft-dirty bits of Linux. This process
        # plays the process of the changes, with `Base.Order` as the program.
        if Sys.islinux() && CS.rc_fork_handle() >= 0 && CS.pages_has_bits()
            dir = mktempdir()
            image, range = CS.CHANGES_IMAGE[], CS.pages_image_range()
            CS.CHANGES_IMAGE[] = "pages-test"
            try
                CS.pages_write_owner_map(dir, Base.IdSet{Module}(Module[Base.Order]), "pages-test")
                # The check of the evaluation `f`, for a queue with the ids `ids`.
                function checked(f, ids = ["X"])
                    CS.PAGES_VERDICT[] = nothing
                    changes = [(id = id,) for id in ids]
                    check = CS.pages_begin!(changes, something(findfirst(in(CS.PAGES_CHECKED_IDS), ids), 1))
                    check === nothing && return CS.PAGES_VERDICT[]
                    try
                        f()
                        return CS.pages_finish!(check)
                    finally
                        CS.pages_close!(check)
                    end
                end
                # Whether the check refused a word of the `words` words of the object `x`.
                refused_in(verdict, x, words) =
                    any(word -> CS.pages_address(x) - 8 <= range[1] + word.offset < CS.pages_address(x) + 8 * words, verdict.refused)
                # A process that is not armed, a queue that a file carries, and
                # a queue with a change that the check does not cover: no check.
                @test checked(() -> nothing) === nothing
                CS.PAGES_ARMED[] = joinpath(dir, CS.PAGES_MAP)
                @test checked(() -> nothing, ["B1", "C3"]) === nothing
                @test checked(() -> nothing, ["X", "S1"]) === nothing
                # A store into the data of a global of the image is not accepted, and the reason names an owner.
                pushed = checked(() -> push!(Base.ARGS, "pages-test"))
                pop!(Base.ARGS)
                @test !pushed.accepted && pushed.pages > 0 && pushed.words > 0
                @test refused_in(pushed, Base.ARGS, 3)
                @test occursin("an evaluation wrote the word", pushed.reason)
                @test "the vector at the global Base.ARGS" in CS.pages_owner_texts(UInt[CS.pages_address(Base.ARGS) + 16])
                # A value that the evaluation sets and sets back does not count.
                back = checked(() -> (push!(Base.ARGS, "pages-test"); pop!(Base.ARGS)))
                @test !refused_in(back, Base.ARGS, 3)
                # The collector alone changes no word. An object of the image that
                # holds a pointer to a new object waits in the remembered set of
                # the collector, and a collection changes the bits of its header.
                # The check collects before its copy, so the object does not wait.
                parser = Base.TOML_CACHE.p
                @test range[1] <= CS.pages_address(parser) < range[2]
                filepath = parser.filepath
                parser.filepath = string("pages-test-", rand(UInt32))
                collected = checked(() -> GC.gc(true))
                parser.filepath = filepath
                @test !refused_in(collected, parser, 1)
                # A new name, a new method with a closure and a new export in the
                # program: the tables of its module are accepted.
                grown = checked(["D2", "C3"]) do
                    Core.eval(Base.Order, :(pages_test_function(x) = map(y -> y + 1, x)))
                    Core.eval(Base.Order, :(export pages_test_function))
                end
                @test grown.words > 0
                @test !refused_in(grown, Base.Order, CS.PAGES_MODULE_BYTES ÷ 8)
                @test Base.invokelatest(Base.isexported, Base.Order, :pages_test_function)
                # A new method with a string in its body, beside a statement
                # that runs again: the definition adds the string to the table
                # of the global roots of the runtime, and the check accepts the
                # words of the table.
                roots = CS.pages_global_roots()
                if roots !== nothing
                    in_data(verdict, table) = any(word -> UInt(getfield(table, :ptr)) <= range[1] + word.offset <
                                                          UInt(getfield(table, :ptr)) + UInt(sizeof(table)), verdict.refused)
                    is_held(text) = ccall(:jl_as_global_root, Ptr{Cvoid}, (Any, Cint), text, 0) != C_NULL
                    text = string("pages-test-", rand(UInt64))
                    @test !is_held(text)
                    rooted = checked(["D2", "A2"]) do
                        Core.eval(Base.Order, :(pages_test_text() = sizeof($text)))
                    end
                    @test is_held(text)
                    @test rooted.words > 0
                    @test !in_data(rooted, roots.list) && !in_data(rooted, roots.keys)
                end
                # A new name in a module that is not of the program is not accepted.
                foreign = checked(() -> Core.eval(Base.Unicode, :(pages_test_function(x) = x)))
                @test !foreign.accepted
                # A method of a module that is not of the program is in no file
                # of changes: the select names it.
                look = CS.changes_look(Module[Base.Order])
                Core.eval(Base.Unicode, :(pages_test_function(x::Int, y::Int) = x + y))
                selection = CS.changes_select(Module[Base.Order], Any[], look)
                @test any(m -> m.module === Base.Unicode && m.name === :pages_test_function, selection.foreign)
                @test !any(m -> m.module === Base.Order, selection.foreign)
                # What an evaluation leaves to run is in the check: a task that stores later.
                late = checked(() -> @async (sleep(0.2); push!(Base.ARGS, "pages-test-late")))
                @test !isempty(Base.ARGS) && last(Base.ARGS) == "pages-test-late"
                !isempty(Base.ARGS) && last(Base.ARGS) == "pages-test-late" && pop!(Base.ARGS)
                @test !late.accepted && refused_in(late, Base.ARGS, 3)
                # A limit of the inference on a type name is in no file of changes.
                # The store is a statement at the top level, as the macro
                # `Base.Experimental.@max_methods` makes it.
                typename = typeof(Base.Order.lt).name
                limit = typename.max_methods
                limited = checked(() -> Core.eval(Main, :($typename.max_methods = $(limit + 0x01))))
                @test typename.max_methods == limit + 0x01
                Core.eval(Main, :($typename.max_methods = $limit))
                @test !limited.accepted && refused_in(limited, typename, sizeof(Core.TypeName) ÷ 8)
                # A used module of the program: a plain one is accepted, and the
                # look finds no flag. One that gives its names on is not
                # accepted, and the look names it.
                plain, onward = Module(:PagesPlain, false, false), Module(:PagesOnward, false, false)
                look = CS.changes_look(Module[Base.Order])
                used = checked(() -> ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), Base.Order, plain, 0))
                @test !refused_in(used, Base.Order, CS.PAGES_MODULE_BYTES ÷ 8)
                @test isempty(CS.changes_new_flags(Module[Base.Order], look))
                given = checked(() -> ccall(:jl_module_using, Cvoid, (Any, Any, Csize_t), Base.Order, onward, 1))
                @test !given.accepted && refused_in(given, Base.Order, CS.PAGES_MODULE_BYTES ÷ 8)
                @test CS.changes_new_flags(Module[Base.Order], look) == Any[(Base.Order, onward)]
                # A map file that is not whole starts no check.
                part = mktempdir()
                write(joinpath(part, CS.PAGES_MAP), read(joinpath(dir, CS.PAGES_MAP))[1:4096])
                CS.PAGES_ARMED[] = joinpath(part, CS.PAGES_MAP)
                @test checked(() -> nothing).reason == "the owner map is not whole"
                CS.PAGES_ARMED[] = joinpath(dir, CS.PAGES_MAP)
                # The map of another image starts no check.
                CS.CHANGES_IMAGE[] = "another image"
                stale = checked(() -> nothing)
                @test !stale.accepted && stale.reason == "the owner map is not that of the image of this process"
                # No map in the base folder.
                CS.PAGES_ARMED[] = joinpath(dir, "none", CS.PAGES_MAP)
                @test checked(() -> nothing).reason == "the base folder has no owner map"
            finally
                CS.PAGES_ARMED[] = nothing
                CS.PAGES_VERDICT[] = nothing
                CS.CHANGES_IMAGE[] = image
            end
        end
    end

    @testset "a macro call whose expansion defines methods only" begin
        # The id of an expansion: methods only give the id of a method change.
        methods = quote
            function cs_expansion_f(x)
                x
            end
            cs_expansion_g(x) = x + 1
            nothing
        end
        @test CS.rc_expansion_id(methods, false) == "A1"
        @test CS.rc_expansion_id(methods, true) == "A2"
        @test CS.rc_expansion_id(Expr(:toplevel, methods), true) == "A2"
        # The hygiene of a real expansion makes the last `nothing` a global reference.
        @test CS.rc_expansion_id(Expr(:block, methods.args[1:end-1]..., GlobalRef(Main, :nothing)), false) == "A1"
        # The head of a form in the list of the forms of kind other.
        @test CS.rc_form_head(:(@cs_expansion_methods a b)) == "@cs_expansion_methods"
        @test CS.rc_form_head(:(Base.@kwdef struct CsS end)) == "Base.@kwdef"
        @test CS.rc_form_head(Expr(:macrocall, GlobalRef(Core, Symbol("@doc")), nothing, "a text", :cs_name)) == "Core.@doc"
        @test CS.rc_form_head(:(push!(cs_list, 1))) == "push!"
        @test CS.rc_form_head(:(for name in names; end)) == "for"
        @test CS.rc_form_head(:cs_name) == "Symbol"
        # A generated function and a method of a callable object are followed as written ones.
        @test CS.rc_expansion_id(macroexpand(Main, :(@generated cs_expansion_h(x) = :x)), true) == "A6"
        @test CS.rc_expansion_id(:((x::CsExpansionT)(y) = y), false) == "A6"
        # Each other form keeps the way of a statement.
        @test CS.rc_expansion_id(quote cs_expansion_f(x) = x; push!(cs_expansion_table, 1) end, true) === nothing
        @test CS.rc_expansion_id(quote struct CsExpansionS end; cs_expansion_f(::CsExpansionS) = 1 end, true) === nothing
        @test CS.rc_expansion_id(quote const cs_expansion_c = 1; cs_expansion_f(x) = x end, true) === nothing
        @test CS.rc_expansion_id(quote end, true) === nothing
        @test CS.rc_expansion_id(:(cs_expansion_f(1)), true) === nothing
        # The expansions run inside a check of the written pages. This process
        # plays the process of the changes, with `Base.Order` as the program.
        Core.eval(Main, :(macro cs_expansion_methods(name) esc(:(function $name(x) x end)) end))
        Core.eval(Main, :(macro cs_expansion_writes(name)
                              push!(Base.ARGS, "cs-expansion")
                              esc(:(function $name(x) x end))
                          end))
        calls = Tuple{Module, Any}[(Main, :(@cs_expansion_methods cs_expansion_a))]
        unarmed = CS.rc_expand_in_check(calls)
        @test unarmed.expansions == [nothing]
        @test unarmed.reason == "the process has no check of the written pages"
        if Sys.islinux() && CS.rc_fork_handle() >= 0 && CS.pages_has_bits()
            dir = mktempdir()
            image = CS.CHANGES_IMAGE[]
            CS.CHANGES_IMAGE[] = "expansion-test"
            try
                CS.pages_write_owner_map(dir, Base.IdSet{Module}(Module[Base.Order]), "expansion-test")
                CS.PAGES_ARMED[] = joinpath(dir, CS.PAGES_MAP)
                found = CS.rc_expand_in_check(calls)
                @test found.reason == ""
                @test CS.rc_expansion_id(only(found.expansions), false) == "A1"
                @test CS.PAGES_VERDICT[] === nothing
                # A macro that writes a value of the image when it expands: no call takes its expansion.
                count = length(Base.ARGS)
                written = CS.rc_expand_in_check(Tuple{Module, Any}[calls[1], (Main, :(@cs_expansion_writes cs_expansion_b))])
                @test length(Base.ARGS) == count + 1
                length(Base.ARGS) == count + 1 && pop!(Base.ARGS)
                @test written.expansions == [nothing, nothing]
                @test occursin("an evaluation wrote the word", written.reason)
                # A call that does not expand gives `nothing`, and the others their expansion.
                failing = CS.rc_expand_in_check(Tuple{Module, Any}[(Main, :(@cs_expansion_none x)), calls[1]])
                @test failing.expansions[1] === nothing && failing.expansions[2] isa Expr
            finally
                CS.PAGES_ARMED[] = nothing
                CS.PAGES_VERDICT[] = nothing
                CS.CHANGES_IMAGE[] = image
            end
        end
    end

    @testset "the files of changes of an image, by its identity" begin
        dir = mktempdir()
        image = joinpath(dir, "sys.so")
        # A file of changes that names the image `identity`, with `text` in its files.
        function made(identity, text)
            out = mktempdir()
            write(joinpath(out, CS.CHANGES_ID), identity)
            write(joinpath(out, CS.CHANGES_HEADER), text)
            write(joinpath(out, CS.CHANGES_LIBRARY), text)
            return out
        end
        header(folder) = read(joinpath(folder, CS.CHANGES_HEADER), String)
        @test CS.changes_current(image, "a") === nothing
        first_folder = CS.changes_put(made("a", "one"), image)
        @test CS.changes_current(image, "a") == first_folder
        @test header(first_folder) == "one"
        # An image with another identity at the same path has no file.
        @test CS.changes_current(image, "b") === nothing
        second_folder = CS.changes_put(made("a", "two"), image)
        @test header(CS.changes_current(image, "a")) == "two"
        # The folder of the file before stays, for a program that reads it at that time.
        @test isdir(first_folder)
        CS.changes_put(made("a", "three"), image)
        @test !isdir(first_folder) && isdir(second_folder)
        @test header(CS.changes_current(image, "a")) == "three"
        # The first file of a newer image removes the files of the image before.
        CS.changes_put(made("b", "four"), image)
        @test header(CS.changes_current(image, "b")) == "four"
        @test CS.changes_current(image, "a") === nothing
        @test sort!(readdir(CS.changes_folder(image))) == ["b", "b.1"]
        CS.changes_drop!(image, "b")
        @test CS.changes_current(image, "b") === nothing
        # An image of no build has no identity.
        CS.changes_put(made("", "five"), image)
        @test header(CS.changes_current(image, "")) == "five"
        @test CS.changes_base_identity(dir) == ""
        write(joinpath(dir, "base.toml"), "image = \"a1b2\"\n")
        @test CS.changes_base_identity(dir) == "a1b2"

        # A program that looks for the file while builds put new ones finds a file each time.
        ready, stop = joinpath(dir, "ready"), joinpath(dir, "stop")
        reader = """
            using CompilerServer
            looks = misses = 0
            touch(ARGS[2])
            while !isfile(ARGS[3])
                global looks += 1
                CompilerServer.changes_current(ARGS[1], "a") === nothing && (global misses += 1)
            end
            print(looks > 0, " ", misses)
            """
        CS.changes_put(made("a", "start"), image)
        process = open(`$(Base.julia_cmd()) --startup-file=no --project=$(dirname(@__DIR__)) -e $reader $image $ready $stop`)
        @test timedwait(() -> isfile(ready), 300.0) === :ok
        for n in 1:200
            CS.changes_put(made("a", string(n)), image)
            sleep(0.002)
        end
        touch(stop)
        @test read(process, String) == "true 0"
    end

    @testset "the application of a project" begin
        dir = mktempdir()
        project = mkpath(joinpath(dir, "env"))
        low, top, registered = "11111111-1111-1111-1111-111111111111", "22222222-2222-2222-2222-222222222222",
                               "33333333-3333-3333-3333-333333333333"
        write(joinpath(project, "Project.toml"), "[deps]\nLow = \"$low\"\nTop = \"$top\"\n")
        manifest = """
            julia_version = "1.14.0"
            manifest_format = "2.0"

            [[deps.Low]]
            path = "../Low"
            uuid = "$low"
            version = "0.1.0"

            [[deps.Registered]]
            git-tree-sha1 = "0000000000000000000000000000000000000000"
            uuid = "$registered"
            version = "1.0.0"

            [[deps.Top]]
            deps = ["Low", "Registered"]
            path = "../Top"
            uuid = "$top"
            version = "0.1.0"
            """
        write(joinpath(project, "Manifest.toml"), manifest)
        store = joinpath(dir, "store")
        package = CS.project_application!(project, store)
        @test package == joinpath(store, CS.PROJECT_APPLICATION)
        made = CS.TOML.parsefile(joinpath(package, "Project.toml"))
        @test made["name"] == CS.PROJECT_APPLICATION
        @test made["deps"] == Dict("Low" => low, "Top" => top)
        locked = CS.TOML.parsefile(joinpath(package, "Manifest.toml"))
        @test only(locked["deps"]["Low"])["path"] == joinpath(dir, "Low")
        @test only(locked["deps"]["Top"])["deps"] == ["Low", "Registered"]
        @test !haskey(only(locked["deps"]["Registered"]), "path")
        source = read(joinpath(package, "src", CS.PROJECT_APPLICATION * ".jl"), String)
        @test occursin("module $(CS.PROJECT_APPLICATION)\nimport Low\nimport Top\njulia_main()::Cint = 0\nend\n", source)
        # The builds track the path packages, and each other package comes from its package file.
        @test CS.executable_untracked_packages(package) == [("Registered", registered)]
        # A second call for the same project writes no file again: no input of a build changes.
        times = [mtime(joinpath(package, file)) for file in ("Project.toml", "Manifest.toml")]
        sleep(0.05)
        CS.project_application!(project, store)
        @test times == [mtime(joinpath(package, file)) for file in ("Project.toml", "Manifest.toml")]
        # The project file of a package: the application loads the package too.
        own = "44444444-4444-4444-4444-444444444444"
        write(joinpath(project, "Project.toml"), "name = \"Own\"\nuuid = \"$own\"\nversion = \"0.2.0\"\n\n[deps]\nLow = \"$low\"\n")
        other = joinpath(dir, "other-store")
        package = CS.project_application!(project, other)
        @test CS.TOML.parsefile(joinpath(package, "Project.toml"))["deps"] == Dict("Low" => low, "Own" => own)
        entry = only(CS.TOML.parsefile(joinpath(package, "Manifest.toml"))["deps"]["Own"])
        @test entry["path"] == project && entry["deps"] == Dict("Low" => low) && entry["version"] == "0.2.0"
        # Two projects have two applications with two UUIDs.
        @test CS.TOML.parsefile(joinpath(package, "Project.toml"))["uuid"] == made["uuid"]
        elsewhere = mkpath(joinpath(dir, "env2"))
        cp(joinpath(project, "Project.toml"), joinpath(elsewhere, "Project.toml"))
        @test_throws ErrorException CS.project_application!(elsewhere, other)
        write(joinpath(elsewhere, "Manifest.toml"), replace(manifest, "../" => "../env/../"))
        @test CS.TOML.parsefile(joinpath(CS.project_application!(elsewhere, joinpath(dir, "third")), "Project.toml"))["uuid"] != made["uuid"]
        # A manifest of the old format is refused.
        write(joinpath(elsewhere, "Manifest.toml"), "[[Low]]\nuuid = \"$low\"\n")
        @test_throws ErrorException CS.project_application!(elsewhere, other)
    end

    @testset "one build at a time for a store, and the command line of run" begin
        dir = mktempdir()
        lock = joinpath(dir, "store", "build.lock")
        # A second process asks for the lock with no wait: the answer of `flock`.
        asks = "io = open(ARGS[1], \"a\"); print(ccall(:flock, Cint, (RawFD, Cint), fd(io), 6))"
        ask() = read(`$(Base.julia_cmd()) --startup-file=no -e $asks $lock`, String)
        @test CS.project_locked(() -> ask(), lock) == "-1"
        @test ask() == "0"
        @test CS.project_places(joinpath(dir, "store")).lock == lock

        store, options, arguments = CS.parse_cli_run(["store", "--project=env", "--statements=a.jl", "--statements=b.jl",
                                                      "--no-build", "--", "-e", "1", "--project=other"])
        @test store == abspath("store") && options["project"] == abspath("env")
        @test options["statements"] == [abspath("a.jl"), abspath("b.jl")] && options["workload"] === nothing
        @test !options["build"] && arguments == ["-e", "1", "--project=other"]
        @test CS.parse_cli_run(["store", "--project=env", "--workload=w.jl"])[2]["build"]
        @test_throws CS.CliError CS.parse_cli_run(String[])
        @test_throws CS.CliError CS.parse_cli_run(["store"])
        @test_throws CS.CliError CS.parse_cli_run(["store", "--project=env", "--other"])
        @test_throws ErrorException CS.project_command("env", joinpath(dir, "store"))
    end

    @testset "a file of changes does not wait for a task of the start of a package" begin
        # The `__init__` function of a package of the image can start a task that waits for all the
        # time of the process, as Revise does for the manifest of the active project. Julia waits for
        # each handle with a reference before it writes a file. The process here starts such a task,
        # sets the options of a write, and exits: it must end, with and without a later handle that
        # closes by itself. Without the release of the handles of the start it never ends.
        dir = mktempdir()
        script = joinpath(dir, "exit.jl")
        write(script, """
            using CompilerServer
            const CS = CompilerServer
            schedule(Task(() -> wait(Timer(86400))))
            ARGS[1] == "release" && CS.changes_release_start_handles!()
            ARGS[2] == "later" && schedule(Task(() -> sleep(0.5)))
            CS.changes_set_option!(:incremental, 1)
            CS.changes_set_option!(:outputji, $(repr(joinpath(dir, "unused.ji"))))
            exit(0)
            """)
        env = copy(ENV)
        env["JULIA_LOAD_PATH"] = join([dirname(dirname(pathof(CompilerServer))), "@stdlib"], ':')
        # Whether the process ends in `seconds`; a process that does not is ended here.
        function ends(arguments, seconds)
            process = run(pipeline(ignorestatus(setenv(`$(Base.julia_cmd()) --startup-file=no --threads=1 $script $arguments`, env));
                                   stdout = devnull, stderr = devnull); wait = false)
            ended = timedwait(() -> process_exited(process), seconds) === :ok
            ended || kill(process, Base.SIGKILL)
            wait(process)
            return ended && process.exitcode == 0
        end
        @test ends(["release", "alone"], 300.0)
        @test ends(["release", "later"], 300.0)
        # The fault that the release corrects: the same process waits for the task of the start.
        @test !ends(["keep", "alone"], 20.0)
    end

    @testset "the hash of a number in the source of a method" begin
        # The `hash` of a number type of a package is a method of the package, which can call a
        # library that a process of a build did not load. The hash of a source calls no such method.
        holder = Module(:ForeignNumbers)
        Core.eval(holder, quote
            primitive type Decimal <: AbstractFloat 32 end
            struct Fraction <: Real
                above::Int
                below::Int
            end
            Base.hash(::Decimal, ::UInt) = error("the library is not loaded")
            Base.hash(::Fraction, ::UInt) = error("the library is not loaded")
            Base.isequal(::Decimal, ::Decimal) = error("the library is not loaded")
            Base.:(==)(::Decimal, ::Decimal) = error("the library is not loaded")
            make_decimal(bits::UInt32) = Core.Intrinsics.bitcast(Decimal, bits)
        end)
        decimal(bits) = Base.invokelatest(Base.invokelatest(getglobal, holder, :make_decimal), bits)
        fraction(above, below) = Base.invokelatest(Base.invokelatest(getglobal, holder, :Fraction), above, below)
        h = UInt(7)
        @test CS.apart_hash_node(decimal(0x00000001), h) == CS.apart_hash_node(decimal(0x00000001), h)
        @test CS.apart_hash_node(decimal(0x00000001), h) != CS.apart_hash_node(decimal(0x00000002), h)
        @test CS.apart_hash_node(fraction(1, 2), h) == CS.apart_hash_node(fraction(1, 2), h)
        @test CS.apart_hash_node(fraction(1, 2), h) != CS.apart_hash_node(fraction(1, 3), h)
        # A number of Base enters by its `hash`, with its type.
        @test CS.apart_hash_node(1.5, h) == hash(1.5, hash(CS.apart_type_string(Float64), h))
        @test CS.apart_hash_node(1, h) != CS.apart_hash_node(1.0, h)
        @test CS.apart_hash_node(1 // 2, h) != CS.apart_hash_node(1 // 3, h)
        @test CS.apart_hash_node(big(2)^70, h) != CS.apart_hash_node(big(2)^71, h)
        # The source of a method that holds such a number has a hash, and the number is a part of it.
        Core.eval(holder, :(first_constant() = $(decimal(0x00000003))))
        Core.eval(holder, :(second_constant() = $(decimal(0x00000004))))
        source_hash(name) = CS.apart_source_hash(only(methods(Base.invokelatest(getglobal, holder, name))))
        @test source_hash(:first_constant) isa UInt
        @test source_hash(:first_constant) != source_hash(:second_constant)
        # The comparison of two parts of a record calls no such method either: such a value
        # compares by its bits, alone, in a struct, in a tuple and in an array.
        @test CS.apart_same(decimal(0x00000001), decimal(0x00000001))
        @test !CS.apart_same(decimal(0x00000001), decimal(0x00000002))
        @test CS.apart_same((1, decimal(0x00000001)), (1, decimal(0x00000001)))
        @test !CS.apart_same((1, decimal(0x00000001)), (1, decimal(0x00000002)))
        @test CS.apart_same(Any[decimal(0x00000001), :a], Any[decimal(0x00000001), :a])
        @test !CS.apart_same(Any[decimal(0x00000001), :a], Any[decimal(0x00000002), :a])
        @test !CS.apart_same(Any[1, 2], Any[1, 2, 3])
        @test CS.apart_same(1.5, 1.5) && !CS.apart_same(1, 1.0) && CS.apart_same("a", "a") && CS.apart_same(big(3), big(3))
    end
end

include("holder.jl")
