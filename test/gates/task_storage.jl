# The gate of the storage of the root task: the load of a package can leave
# values in the storage of the task that loads it (`task_local_storage`), and
# Julia saves the storage of the root task into a system image. A raw pointer in
# a saved value comes back as zero, so a value that a package keeps once for
# each task (`OncePerTask`) is a fault in the task that finds the saved one. A
# start of a program finds the storage of its task empty, so the image of a
# project keeps no storage of the process that wrote it.
#
#   julia --project=<CompilerServer.jl> test/gates/task_storage.jl <work dir>
#
# The chain: the first build, whose process loads the package; an edit that
# needs the whole image, whose process starts from the image of before. After
# each build the process must find a pointer in the value of its task and no
# note of the load in its storage. It needs Linux and the Julia of this package.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const server = dirname(dirname(@__DIR__))
const julia = Base.julia_cmd().exec[1]
const tree, store = joinpath(work, "tree"), joinpath(work, "store")
const project = joinpath(tree, "environment")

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
const ways = Dict("the first build" => "first", "a file of changes" => "changes", "nothing changed" => "nothing",
                  "the whole image, from the image of before" => "whole from the image",
                  "the whole image, from the sources" => "whole from the sources")
function way_of(report)
    found = match(Regex("Built [^\\n]*? in [^\\n]*?: (" * join(keys(ways), '|') * ")\\."), report)
    return found === nothing ? "no build" : ways[found[1]]
end

failures = String[]
rm(work; recursive = true, force = true)
mkpath(joinpath(tree, "StorageApp", "src"))
mkpath(project)
const uuid = "5d0c7a3e-8b1f-4e6d-a2c9-3f4b5a6c7d8e"
write(joinpath(tree, "StorageApp", "Project.toml"), "name = \"StorageApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")
write(joinpath(tree, "StorageApp", "src", "StorageApp.jl"), """
    module StorageApp
    const NOTES = String[]
    # A value with a raw pointer that the package keeps once for each task, as a
    # package keeps a buffer of a C library.
    mutable struct Buffer
        pointer::Ptr{Cvoid}
    end
    const BUFFER = Base.OncePerTask{Buffer}(() -> Buffer(Libc.malloc(8)))
    answer() = BUFFER().pointer == C_NULL ? "a zero pointer" : "a pointer"
    # The load of the package uses the value in the task that loads it, and it
    # leaves a note in the storage of that task.
    answer()
    task_local_storage(:storage_app_note, "a note of the load")
    include("notes.jl")
    precompile(answer, ())
    end
    """)
# The statement at the top level of an included file: an edit of it needs the whole image.
const notes = joinpath(tree, "StorageApp", "src", "notes.jl")
const note = Ref("")
note!(k) = (note[] = "note $k"; write(notes, "push!(NOTES, \"$(note[])\")\n"); nothing)
note!(0)
write(joinpath(project, "Project.toml"), "[deps]\nStorageApp = \"$uuid\"\n")
write(joinpath(project, "Manifest.toml"),
      "manifest_format = \"2.0\"\n\n[[deps.StorageApp]]\npath = \"../StorageApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")

# The program of a step, in the root task of a process of the image: the value of the task, the
# note of the load or its absence, and the last note of the package.
const program = """
    using StorageApp
    print(StorageApp.answer(), ", ", get(task_local_storage(), :storage_app_note, "no note of the load"), ", ", last(StorageApp.NOTES))
    """
function step(what, expected, edit)
    edit()
    seconds = @elapsed r = outcome(command(program))
    way = way_of(r.report)
    println("--- ", what, ": ", way, ", ", round(seconds; digits = 1), " s, exit code ", r.code, ", prints `", r.output, "`")
    way == expected || push!(failures, "$what: the way is $way, and it must be $expected:\n" * last(r.report, 600))
    r.code == 0 || push!(failures, "$what: the process ended with the exit code $(r.code):\n" * last(r.report, 600))
    wanted = "a pointer, no note of the load, " * note[]
    r.output == wanted || push!(failures, "$what: the process prints `$(r.output)`, and it must print `$wanted`")
    return nothing
end

step("the first build", "first", () -> nothing)
step("an edit that needs the whole image", "whole from the image", () -> note!(1))

if isempty(failures)
    println("=== TASK STORAGE GATE: a process of the image starts with an empty storage of its task")
else
    foreach(println, failures)
    println("=== TASK STORAGE GATE FAILED")
    exit(1)
end
