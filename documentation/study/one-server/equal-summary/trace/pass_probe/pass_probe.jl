# The probe of the passes of LLVM (N4 of the audit): does `GlobalOptPass` change the calling
# convention or the type of the function of a code instance?
#
# The probe compiles the package `PassProbe` in three ways: in the JIT, and into a package file at
# the levels of optimization 1 and 2. In each way, LLVM prints the module before and after each run
# of `GlobalOptPass`. The probe compares the head of each function definition before and after the
# run: the calling convention, the return type, and the types of the parameters with their
# attributes. The linkage, `unnamed_addr` and the names of the parameters are not part of the head.
# The probe also counts the modules that hold a table of the addresses of the functions before the
# run: `jl_fvars` of an image, or `jl_fvar_ptrs_<n>` of one partition of an image.
#
# Run it with the Julia of the branch `current-code`:
#     julia --startup-file=no pass_probe.jl <a new folder for the logs>

const PROBE = joinpath(@__DIR__, "PassProbe")
const PROBE_NAMES = ("get_scaled", "compute_sum", "get_first", "compute_first", "add_twice", "make_step")
const DROPPED_WORDS = Set(["define", "internal", "private", "external", "available_externally",
                           "linkonce", "linkonce_odr", "weak", "weak_odr", "dso_local",
                           "dso_preemptable", "hidden", "protected", "unnamed_addr",
                           "local_unnamed_addr"])
const MARK = r"^; \*\*\* IR Dump (Before|After) (\w+)"
const CONVENTION = r"\b(swiftcc|fastcc|coldcc|ccc|tailcc|swifttailcc|cc \d+)\b"

struct Definition
    name::String
    head::String
    line::String
end

struct Dump
    when::String
    definitions::Dict{String, Definition}
    has_function_table::Bool
    internal_entries::Int
end

# Run one way of the compile with the printing of LLVM on. The log holds the error stream.
function run_way!(folder::String, label::String, options::Vector{String}, code::String,
                  depot::Union{Nothing, String})
    log = joinpath(folder, "$label.log")
    environment = copy(ENV)
    environment["JULIA_LLVM_ARGS"] = "-print-before=globalopt -print-after=globalopt"
    environment["JULIA_IMAGE_THREADS"] = "1"
    # The JIT takes the object of a module that it compiled before from its cache in the depot,
    # and then runs no pass (`jitlayers.cpp:1171`, `objcache.h:22-27`).
    environment["JULIA_OBJCACHE"] = "0"
    environment["JULIA_PROJECT"] = PROBE
    depot === nothing || (environment["JULIA_DEPOT_PATH"] = depot * ":")
    command = `$(Base.julia_cmd()) --startup-file=no $options -e $code`
    run(pipeline(setenv(command, environment); stdout=joinpath(folder, "$label.out"), stderr=log))
    return log
end

# The index of the parenthesis that closes the one before `start`.
function find_closing(line::String, start::Int)
    depth = 1
    index = start
    while index <= lastindex(line)
        character = line[index]
        character == '(' && (depth += 1)
        if character == ')'
            depth -= 1
            depth == 0 && return index
        end
        index = nextind(line, index)
    end
    return nothing
end

function get_definition(line::String)
    found = match(r"@(\"[^\"]*\"|[-\w.$#]+)\(", line)
    found === nothing && return nothing
    start = found.offset + ncodeunits(found.match)
    closing = find_closing(line, start)
    closing === nothing && return nothing
    words = [word for word in split(line[1:prevind(line, found.offset)]) if !(word in DROPPED_WORDS)]
    parameters = replace(line[start:prevind(line, closing)], r" %[-\w.\"]+(?=,|$)" => "")
    head = string(join(words, " "), " (", parameters, ")")
    return Definition(String(found.captures[1]), head, line[1:closing])
end

function read_dumps(log::String)
    dumps = Dump[]
    when = ""
    definitions = Dict{String, Definition}()
    has_function_table = false
    internal_entries = 0
    for line in eachline(log)
        mark = match(MARK, line)
        if mark !== nothing
            isempty(when) || push!(dumps, Dump(when, definitions, has_function_table, internal_entries))
            when = mark.captures[2] == "GlobalOptPass" ? String(mark.captures[1]) : ""
            definitions = Dict{String, Definition}()
            has_function_table = false
            internal_entries = 0
        elseif !isempty(when)
            if startswith(line, "define ")
                definition = get_definition(line)
                definition === nothing || (definitions[definition.name] = definition)
                if definition !== nothing && get_kind(definition.name) != "other" &&
                   (startswith(line, "define internal ") || startswith(line, "define private "))
                    internal_entries += 1
                end
            elseif startswith(line, "@jl_fvars ") || startswith(line, "@jl_fvar_ptrs_")
                has_function_table = true
            end
        end
    end
    isempty(when) || push!(dumps, Dump(when, definitions, has_function_table, internal_entries))
    return dumps
end

function get_kind(name::AbstractString)
    bare = strip(name, '"')
    for prefix in ("julia_", "jfptr_", "japi1_", "japi3_", "tojlinvoke")
        startswith(bare, prefix) && return prefix
    end
    return "other"
end

get_convention(head::AbstractString) =
    (found = match(CONVENTION, head); found === nothing ? "c" : found.captures[1])

is_probe_name(name::AbstractString) = any(probe -> occursin(probe, name), PROBE_NAMES)

function compare_way(io::IO, label::String, log::String)
    dumps = read_dumps(log)
    pairs = Tuple{Dump, Dump}[]
    for index in 1:length(dumps)-1
        dumps[index].when == "Before" && dumps[index+1].when == "After" &&
            push!(pairs, (dumps[index], dumps[index+1]))
    end
    compared = 0
    changed = String[]
    deleted = String[]
    conventions = Dict{Tuple{String, String}, Int}()
    probe_lines = Dict{String, Tuple{String, String}}()
    for (before, after) in pairs
        for (name, old) in before.definitions
            new = get(after.definitions, name, nothing)
            if new === nothing
                push!(deleted, name)
                continue
            end
            compared += 1
            key = (get_kind(name), get_convention(old.head))
            conventions[key] = get(conventions, key, 0) + 1
            old.head == new.head || push!(changed, string(name, "\n    before: ", old.head, "\n    after:  ", new.head))
            is_probe_name(name) && !haskey(probe_lines, name) && (probe_lines[name] = (old.line, new.line))
        end
    end
    println(io, "## ", label)
    println(io, "runs of GlobalOptPass with a dump before and after: ", length(pairs))
    println(io, "of them, the module holds a table of function addresses before the run: ",
            count(pair -> pair[1].has_function_table, pairs))
    println(io, "of them, the module has an entry of a code instance with local linkage: ",
            count(pair -> pair[1].internal_entries > 0, pairs), ", and of these, with a table: ",
            count(pair -> pair[1].internal_entries > 0 && pair[1].has_function_table, pairs))
    println(io, "definitions compared: ", compared)
    println(io, "definitions whose head changed: ", length(changed))
    foreach(entry -> println(io, "  ", entry), changed)
    println(io, "definitions that the run deleted: ", length(deleted), " (of a code instance: ",
            count(name -> get_kind(name) != "other", deleted), ")")
    foreach(name -> println(io, "  ", name), sort(unique(deleted)))
    println(io, "definitions by kind of name and calling convention:")
    for ((kind, convention), number) in sort(collect(conventions))
        println(io, "  ", kind, " ", convention, ": ", number)
    end
    println(io, "the functions of the probe, the first run that has each one:")
    for name in sort(collect(keys(probe_lines)))
        old, new = probe_lines[name]
        println(io, "  before: ", old)
        println(io, "  after:  ", new)
    end
    passed = !isempty(pairs) && isempty(changed) &&
             count(name -> get_kind(name) != "other", deleted) == 0 &&
             all(pair -> pair[1].internal_entries == 0 || pair[1].has_function_table, pairs)
    println(io, passed ? "check: each function keeps its calling convention and its type, " *
                         "and each module with a local entry holds a table of addresses" :
                         "check: FAILED")
    println(io)
    return passed
end

function main(folder::String)
    mkpath(folder)
    ways = [
        ("jit", String[], "include(joinpath(\"$PROBE\", \"src\", \"PassProbe.jl\")); PassProbe.run_all()", nothing),
        ("image-O1", ["-O1"], "using PassProbe; PassProbe.run_all()", joinpath(folder, "depot-O1")),
        ("image-O2", ["-O2"], "using PassProbe; PassProbe.run_all()", joinpath(folder, "depot-O2")),
    ]
    report = IOBuffer()
    passed = true
    for (label, options, code, depot) in ways
        log = run_way!(folder, label, options, code, depot)
        passed &= compare_way(report, label, log)
    end
    println(report, passed ? "each way passes" : "a way fails")
    text = String(take!(report))
    write(joinpath(folder, "report.txt"), text)
    print(text)
end

main(ARGS[1])
