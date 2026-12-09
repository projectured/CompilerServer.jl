# The gate of a name that two code instances share: a function of a program
# gives a closure to `get!` of Base, and the image of the project holds the code
# of that call. A build of the whole image from the image of before compiles the
# call for the world of the compiler too, where the closure has no method, so
# that code throws a `MethodError`. Both code instances have one name. The part
# of the function of the program calls `get!` by that name.
#
#   julia --project=<CompilerServer.jl> test/gates/latest_code.jl <work dir>
#
# The chain: the first build; the part of the call leaves the pool of the store,
# so that the writer of the next build compiles the call itself; an edit that
# needs the whole image, after which the image holds code of the call for both
# worlds; one more such edit, from that image. After each build the process must
# print the answer of the function. It needs Linux, `nm`, and the Julia of this
# package.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const server = dirname(dirname(@__DIR__))
const julia = Base.julia_cmd().exec[1]
const tree, store = joinpath(work, "tree"), joinpath(work, "store")
const project = joinpath(tree, "environment")
const places = CS.executable_places(CS.project_places(store).app)

function environment(load_path)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = join([joinpath(work, "depot"), DEPOT_PATH...], ':')
    env["JULIA_PKG_PRECOMPILE_AUTO"] = "0"
    return env
end
# The output, the report and the exit code of a command.
function outcome(cmd::Cmd)
    out, err = IOBuffer(), IOBuffer()
    process = run(pipeline(ignorestatus(cmd); stdout = out, stderr = err))
    return (output = String(take!(out)), report = String(take!(err)), code = CS.executable_exit_code(process))
end
# The command line `run`, in a process of its own: a Julia process with the image of the project that evaluates `code`.
command(code) = setenv(`$julia --startup-file=no --project=$server -m CompilerServer run $store --project=$project
                        -- --startup-file=no -e $code`, environment("@:$server:@stdlib"))
# A Julia process with the image of the last build, with no build.
direct(code) = setenv(CS.project_command(project, store, ["--startup-file=no", "-e", code]), environment("@:@stdlib"))
const ways = Dict("the first build" => "first", "a file of changes" => "changes", "nothing changed" => "nothing",
                  "the whole image, from the image of before" => "whole from the image",
                  "the whole image, from the sources" => "whole from the sources")
function way_of(report)
    found = match(Regex("Built [^\\n]*? in [^\\n]*?: (" * join(keys(ways), '|') * ")\\."), report)
    return found === nothing ? "no build" : ways[found[1]]
end

failures = String[]
rm(work; recursive = true, force = true)
mkpath(joinpath(tree, "LatestApp", "src"))
mkpath(project)
const uuid = "3b9f5d1c-6e2a-4c8b-9d7e-1f0a2b4c6d8e"
write(joinpath(tree, "LatestApp", "Project.toml"), "name = \"LatestApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")
write(joinpath(tree, "LatestApp", "src", "LatestApp.jl"), """
    module LatestApp
    const NOTES = String[]
    const CACHE = Dict{Any, Any}()
    mutable struct Line
        text::String
    end
    # A function of the program that gives a closure to a function of Base.
    function make_line(cache, line::Line, count::Int)
        get!(() -> uppercase(line.text), cache, (:line, count))
    end
    value() = make_line(CACHE, Line("a"), 1)
    include("notes.jl")
    precompile(value, ())
    end
    """)
# The statement at the top level of an included file: an edit of it needs the whole image.
const notes = joinpath(tree, "LatestApp", "src", "notes.jl")
const note = Ref("")
note!(k) = (note[] = "note $k"; write(notes, "push!(NOTES, \"$(note[])\")\n"); nothing)
note!(0)
write(joinpath(project, "Project.toml"), "[deps]\nLatestApp = \"$uuid\"\n")
write(joinpath(project, "Manifest.toml"),
      "manifest_format = \"2.0\"\n\n[[deps.LatestApp]]\npath = \"../LatestApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")

# The program of a step: the answer of the function, or the error of its call, and the last note.
const program = """
    using LatestApp
    answer = try LatestApp.value() catch e; string("throws ", typeof(e)) end
    print(answer, " ", last(LatestApp.NOTES))
    """
function step(what, expected, edit)
    edit()
    seconds = @elapsed r = outcome(command(program))
    way = way_of(r.report)
    println("--- ", what, ": ", way, ", ", round(seconds; digits = 1), " s, exit code ", r.code, ", prints `", r.output, "`")
    way == expected || push!(failures, "$what: the way is $way, and it must be $expected:\n" * last(r.report, 600))
    r.code == 0 || push!(failures, "$what: the process ended with the exit code $(r.code):\n" * last(r.report, 600))
    r.output == "A " * note[] || push!(failures, "$what: the process prints `$(r.output)`, and it must print `A $(note[])`")
    return nothing
end

# The code instances of the call in a process of the image: the worlds of each, and the symbol of
# its machine code in the image file, by `nm`.
const probe = """
    using LatestApp
    struct DlInfo
        fname::Cstring
        fbase::Ptr{Cvoid}
        sname::Cstring
        saddr::Ptr{Cvoid}
    end
    Base.visit(Core.methodtable) do method
        for instance in Base.specializations(method)
            occursin("typeof(get!), LatestApp", string(instance.specTypes)) && isdefined(instance, :cache) || continue
            code = instance.cache
            while true
                info = Ref(DlInfo(C_NULL, C_NULL, C_NULL, C_NULL))
                if code.specptr != C_NULL && ccall(:dladdr, Cint, (Ptr{Cvoid}, Ptr{DlInfo}), code.specptr, info) != 0
                    println(code.max_world == typemax(UInt) ? "latest" : "old", " ", UInt(code.specptr) - UInt(info[].fbase))
                end
                isdefined(code, :next) || break
                code = code.next
            end
        end
        return true
    end
    """
function call_symbols()
    symbols = Tuple{UInt, String}[]
    for line in readlines(`nm -n --defined-only $(places.image)`)
        fields = split(line)
        length(fields) == 3 && lowercase(fields[2]) == "t" && push!(symbols, (parse(UInt, fields[1]; base = 16), String(fields[3])))
    end
    found = Tuple{String, String}[]
    for line in split(outcome(direct(probe)).output, '\n'; keepempty = false)
        kind, offset = split(line)
        index = searchsortedlast(symbols, (parse(UInt, offset), ""); by = first)
        push!(found, (String(kind), symbols[index][2]))
    end
    return found
end

step("the first build", "first", () -> nothing)
let found = call_symbols()
    println("    the code of the call: ", found)
    part = unique!(String[symbol for (kind, symbol) in found if kind == "latest" && startswith(symbol, "japart_")])
    if length(part) == 1
        # The part leaves the pool: the next builds have no part for the call, so the writer compiles it.
        rm(joinpath(places.store, "pool", part[1]); recursive = true)
    else
        push!(failures, "the first build: the call must have one part for its code of the latest world, and it has $found")
    end
end
step("an edit that needs the whole image, with no part for the call", "whole from the image", () -> note!(1))
let found = call_symbols()
    println("    the code of the call: ", found)
    # The case of the gate: the image holds code of the call for both worlds, and no part holds either.
    Set(first.(found)) == Set(["latest", "old"]) && length(unique!(last.(found))) == 2 && !any(startswith("japart_"), last.(found)) ||
        push!(failures, "the build with no part for the call: the image must hold code of the call for the latest world and " *
                        "for an old world, each compiled by the writer, and it holds $found")
end
step("one more such edit, from an image with code of both worlds", "whole from the image", () -> note!(2))

if isempty(failures)
    println("=== LATEST CODE GATE: a call by a name reaches the code of the latest world")
else
    foreach(println, failures)
    println("=== LATEST CODE GATE FAILED")
    exit(1)
end
