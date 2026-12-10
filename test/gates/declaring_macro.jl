# The gate of a declaring macro call: an edit of a top-level call of a macro
# whose expansion holds only method definitions takes a file of changes, as an
# edit of a written method does. The apply expands the changed call inside the
# check of the written pages, and it evaluates the expansion that it stored
# (`rc_take_method_expansions!` in `src/child.jl`). An edit of a call whose
# expansion holds another form, or of a call of a macro that writes a value of
# the program when it expands, keeps the way of a statement: here the whole image.
#
#   julia --project=<CompilerServer.jl> test/gates/declaring_macro.jl <work dir>
#
# The chain: the first build; two edits of a call of the macro of methods (a new
# value, then new names), each a file of changes from the first image; an edit
# of a call of the macro with a call; an edit of a call of the macro that writes
# a table; one more edit of a call of the macro of methods, a file of changes
# from the last image. After each build the program of the image must print what
# a fresh load of its sources prints (R20). A whole image from the image of
# before applies the sources of now on top of the program of before, so the gate
# compares only the last entry of each of the two lists that the calls fill.
#
# A file of changes alone does not show the way of a call: the check of the
# written pages can accept the evaluation of a call of kind X too. So the line of
# the expansions in the log of the process of the changes must give the count of
# the calls that define methods only, and the reason of a whole image must name
# only the calls that keep X. After each build that writes an image, the list of
# the forms of kind other (`other-forms.txt`) must name only the call of the
# macro with a call, and the line of the build in `builds.txt` must count it. The
# call of the macro that writes a table is not in the list: the list does not
# check what a macro writes when it expands. It needs Linux and the Julia of this
# package.
using CompilerServer
const CS = CompilerServer
const work = abspath(ARGS[1])
const server = dirname(dirname(@__DIR__))
const julia = Base.julia_cmd().exec[1]
const tree, store = joinpath(work, "tree"), joinpath(work, "store")
const project = joinpath(tree, "environment")
const state = joinpath(store, "app.build")
const apply_log = joinpath(state, "changes", "apply.log")

function environment(load_path, depot)
    env = copy(ENV)
    env["JULIA_LOAD_PATH"] = load_path
    env["JULIA_DEPOT_PATH"] = join([joinpath(work, depot), DEPOT_PATH...], ':')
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
                        -- --startup-file=no -e $code`, environment("@:$server:@stdlib", "depot"))
# A plain Julia process that loads the sources of now and evaluates `code`.
fresh(code) = setenv(`$julia --startup-file=no --project=$project -e $code`, environment("@:@stdlib", "fresh-depot"))
const ways = Dict("the first build" => "first", "a file of changes" => "changes", "nothing changed" => "nothing",
                  "the whole image, from the image of before" => "whole from the image",
                  "the whole image, from the sources" => "whole from the sources")
function way_of(report)
    found = match(Regex("Built [^\\n]*? in [^\\n]*?: (" * join(keys(ways), '|') * ")\\."), report)
    return found === nothing ? "no build" : ways[found[1]]
end

failures = String[]
rm(work; recursive = true, force = true)
mkpath(joinpath(tree, "MacroApp", "src"))
mkpath(project)
const uuid = "7b2e4f1a-3c5d-4e8f-9a1b-2c3d4e5f6a7b"
write(joinpath(tree, "MacroApp", "Project.toml"), "name = \"MacroApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")
write(joinpath(tree, "MacroApp", "src", "MacroApp.jl"), """
    module MacroApp
    const CALLS = Symbol[]
    const TABLE = Symbol[]
    # The expansion holds method definitions only.
    macro methods_only(name, value)
        twice = Symbol(name, :_twice)
        return quote
            \$(esc(name))() = \$(esc(value))
            function \$(esc(twice))()
                return 2 * \$(esc(name))()
            end
            nothing
        end
    end
    # The expansion holds a method definition and a call.
    macro with_call(name, value)
        return quote
            \$(esc(name))() = \$(esc(value))
            push!(CALLS, \$(QuoteNode(name)))
        end
    end
    # The expansion holds a method definition only, and the macro writes the table when it expands.
    macro writes_table(name, value)
        push!(TABLE, name)
        return :(\$(esc(name))() = \$(esc(value)))
    end
    include("calls.jl")
    end
    """)
# The calls at the top level of an included file, which the edits change.
const calls_file = joinpath(tree, "MacroApp", "src", "calls.jl")
const calls = Dict("methods" => "alpha 1", "call" => "epsilon 1", "table" => "zeta 1")
function write_calls()
    write(calls_file, """
        @methods_only $(calls["methods"])
        @methods_only delta 7
        @with_call $(calls["call"])
        @writes_table $(calls["table"])
        """)
    return nothing
end
write_calls()
write(joinpath(project, "Project.toml"), "[deps]\nMacroApp = \"$uuid\"\n")
write(joinpath(project, "Manifest.toml"),
      "manifest_format = \"2.0\"\n\n[[deps.MacroApp]]\npath = \"../MacroApp\"\nuuid = \"$uuid\"\nversion = \"0.1.0\"\n")

# The program of a step: the answer of each function that a call can define, or `none` when the
# name has no method, and the last entry of each list.
const program = """
    using MacroApp
    answer(name) = isdefined(MacroApp, name) && !isempty(methods(getfield(MacroApp, name))) ?
                   string(getfield(MacroApp, name)()) : "none"
    names = (:alpha, :alpha_twice, :beta, :beta_twice, :delta, :delta_twice, :epsilon, :zeta)
    print(join((string(name, "=", answer(name)) for name in names), " "), "; ",
          last(MacroApp.CALLS), " ", last(MacroApp.TABLE))
    """
# The line of the expansions in the log of the process of the changes of the last build.
function expansions_line()
    isfile(apply_log) || return "no log of the process of the changes"
    found = filter(line -> startswith(line, "rc: expansions: "), readlines(apply_log))
    return isempty(found) ? "no line of the expansions" : only(found)
end
# A field of the line of the last build in `builds.txt`.
function last_field(name)
    fields = split(last(readlines(joinpath(state, "builds.txt"))), '\t')
    found = findfirst(field -> startswith(field, name * "="), fields)
    return found === nothing ? "" : chopprefix(fields[found], name * "=")
end
# The list of the forms of kind other of the image, each file by its name.
function other_forms()
    file = joinpath(state, "base", "other-forms.txt")
    isfile(file) || return ["no list"]
    return [join((id, basename(place), head), '\t') for (id, place, head) in split.(readlines(file), '\t')]
end
const listed = ["X\tcalls.jl:3\t@with_call"]
function step(what, expected, edit; expansions = nothing, names = String[], keeps = String[], forms = nothing)
    edit()
    write_calls()
    rm(apply_log; force = true)
    seconds = @elapsed r = outcome(command(program))
    way = way_of(r.report)
    println("--- ", what, ": ", way, ", ", round(seconds; digits = 1), " s, exit code ", r.code, ", prints `", r.output, "`")
    way == expected || push!(failures, "$what: the way is $way, and it must be $expected:\n" * last(r.report, 600))
    r.code == 0 || push!(failures, "$what: the process ended with the exit code $(r.code):\n" * last(r.report, 600))
    f = outcome(fresh(program))
    f.code == 0 || push!(failures, "$what: the fresh load ended with the exit code $(f.code):\n" * last(f.report, 600))
    r.output == f.output || push!(failures, "$what: the process prints `$(r.output)`, and a fresh load prints `$(f.output)`")
    if expansions !== nothing
        line = expansions_line()
        println("    ", line)
        startswith(line, expansions) || push!(failures, "$what: the line of the expansions is `$line`, and it must start with `$expansions`")
    end
    reason = last_field("reason")
    if forms !== nothing
        found = other_forms()
        found == forms || push!(failures, "$what: the list of the forms of kind other is $found, and it must be $forms")
        count = last_field("other_forms")
        count == string(length(forms)) || push!(failures, "$what: the line of the build counts `$count` forms of kind other, and it must count $(length(forms))")
    end
    for part in names
        occursin(part, reason) || push!(failures, "$what: the reason `$reason` does not name `$part`")
    end
    for part in keeps
        occursin(part, reason) && push!(failures, "$what: the reason `$reason` names `$part`")
    end
    return nothing
end

const methods_only = "rc: expansions: 1 macro calls of the kind other, 1 of them define methods only"
step("the first build", "first", () -> nothing; forms = listed)
step("an edit of a call of the macro of methods", "changes", () -> calls["methods"] = "alpha 2"; expansions = methods_only)
step("an edit of that call to new names", "changes", () -> calls["methods"] = "beta 3"; expansions = methods_only)
# The file of changes holds the edits since the first image: the call of the macro of methods too.
step("an edit of a call of the macro with a call", "whole from the image", () -> calls["call"] = "epsilon 2";
     expansions = "rc: expansions: 2 macro calls of the kind other, 1 of them define methods only",
     names = ["X calls.jl:3 other", "MacroApp.CALLS"], keeps = ["calls.jl:1"], forms = listed)
step("an edit of a call of the macro that writes a table", "whole from the image", () -> calls["table"] = "zeta 2";
     expansions = "rc: expansions: 1 macro calls of the kind other, 0 of them define methods only; an evaluation wrote the word",
     names = ["X calls.jl:4 other", "MacroApp.TABLE"], forms = listed)
step("an edit of a call of the macro of methods after a whole image", "changes", () -> calls["methods"] = "beta 4";
     expansions = methods_only)

if isempty(failures)
    println("=== DECLARING MACRO GATE: an edit of a call whose expansion holds only methods takes a file of changes")
else
    foreach(println, failures)
    println("=== DECLARING MACRO GATE FAILED")
    exit(1)
end
