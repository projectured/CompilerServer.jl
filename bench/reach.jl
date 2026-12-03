# How far an edit of a function reaches in a loaded process: the code of the callers
# that Julia ends when the function gets a new body. One process loads a project and
# runs a workload. Then the script reads, for each place that defines methods, the code
# that an evaluation of the same text ends. It reads this from the lists of callers
# that Julia keeps, by the rule of the runtime (`_invalidate_backedges` in `src/gf.c`),
# so the read changes nothing and covers each place. With `--check`, the script then
# evaluates the text of some places again and compares its list with the list of Julia.
#
#   julia --threads=1 bench/reach.jl [--union NAME,NAME]... [--check COUNT] \
#       PACKAGES_FOLDER OUT_FOLDER SETUP_FILE [ARGUMENT...]
#
# PACKAGES_FOLDER holds one folder with a Project.toml for each package of the project.
# SETUP_FILE is a Julia file that loads the packages and runs the workload; it runs in
# `Main` and reads its arguments from `REACH_ARGUMENTS`. `--union` gives the reach of
# the places of some function names together, as one edit. `--check COUNT` evaluates
# COUNT places again, and each `--union` group, after all counts are written.
#
# The words of the output:
#   a place      the methods of one module that one line of one file defines
#   code         a code instance of the native compiler that is valid in the last world
#   of the project
#                code that no image holds, or that the image of a package of the
#                project holds: the code that a build of the project makes
#   entry        code with an entry point: machine code, or a constant result
#   own          the code of the methods of the place
#   callers      the method instances above the place whose code ends
#   layer        the length of the longest chain of packages that ends at the package

module Reach

include(joinpath(@__DIR__, "shape.jl"))

# ── The code of the process ─────────────────────────────────────────────────

read_field(@nospecialize(object), name::Symbol) =
    Base.isfieldatomic(typeof(object), name) ? getfield(object, name, :acquire) : getfield(object, name)
has_field(@nospecialize(object), name::Symbol) =
    Base.isfieldatomic(typeof(object), name) ? isdefined(object, name, :acquire) : isdefined(object, name)

is_valid(code::Core.CodeInstance) = read_field(code, :max_world) == typemax(UInt)
has_entry(code::Core.CodeInstance) = read_field(code, :invoke) != C_NULL
is_from_image(@nospecialize(object)) = ccall(:jl_object_in_image, Cint, (Any,), object) != 0
get_instance(code::Core.CodeInstance) = Base.get_ci_mi(code)

# The root modules of the packages of the project that the process loaded.
const PROJECT_ROOTS = IdDict{Module, String}()

function is_project_code(code::Core.CodeInstance)
    is_from_image(code) || return true
    top = ccall(:jl_object_top_module, Any, (Any,), code)
    top isa Module && haskey(PROJECT_ROOTS, top)
end

# Each code instance that `instance` holds, of each owner.
function collect_codes(instance::Core.MethodInstance)
    codes = Core.CodeInstance[]
    has_field(instance, :cache) || return codes
    code = read_field(instance, :cache)
    while true
        push!(codes, code)
        has_field(code, :next) || return codes
        code = read_field(code, :next)
    end
end

# The code instances that name `instance` as a callee.
function collect_callers(instance::Core.MethodInstance)
    callers = Core.CodeInstance[]
    isdefined(instance, :backedges) || return callers
    edges = instance.backedges
    edges isa Vector{Any} || return callers
    for index in eachindex(edges)
        isassigned(edges, index) || continue
        item = edges[index]
        item isa Core.CodeInstance && push!(callers, item)
    end
    callers
end

# Whether the code `caller` names `instance` or its code `code` as a callee.
function names_callee(caller::Core.CodeInstance, instance::Core.MethodInstance, code::Core.CodeInstance)
    edges = read_field(caller, :edges)
    for index in 1:length(edges)
        isassigned(edges, index) || continue
        edge = edges[index]
        (edge === instance || edge === code) && return true
    end
    false
end

# The code that ends when each method of `methods` gets a new body, with the length of
# the shortest chain of calls from a method to it. Julia ends each valid code that
# names an instance of a replaced method as a callee, and then each valid code that
# names a code that it ended.
function collect_ended(methods::Vector{Method})
    ended = IdDict{Core.CodeInstance, Int}()
    queue = Tuple{Core.MethodInstance, Union{Nothing, Core.CodeInstance}, Int}[]
    for method in methods, instance in Base.specializations(method)
        push!(queue, (instance, nothing, 1))
    end
    position = 0
    while position < length(queue)
        position += 1
        instance, code, depth = queue[position]
        for caller in collect_callers(instance)
            is_valid(caller) || continue
            haskey(ended, caller) && continue
            code === nothing || names_callee(caller, instance, code) || continue
            owner = get_instance(caller)
            owner.def isa Method || continue
            ended[caller] = depth
            push!(queue, (owner, caller, depth + 1))
        end
    end
    ended
end

struct Totals
    code::Int
    entries::Int
    project::Int
    project_entries::Int
end

# The counts of the valid code of the native compiler in the process.
function count_code()
    code = entries = project = project_entries = 0
    Base.visit(Core.methodtable) do method
        for instance in Base.specializations(method), item in collect_codes(instance)
            item.owner === nothing && is_valid(item) || continue
            code += 1
            entry = has_entry(item)
            entries += entry
            is_project_code(item) || continue
            project += 1
            project_entries += entry
        end
    end
    Totals(code, entries, project, project_entries)
end

# ── The places ──────────────────────────────────────────────────────────────

# The methods of one module that one line of one file defines. An evaluation of the text
# of the place replaces each method of `replaced`. A method with a name that Julia
# generates, such as the body of a function with keyword arguments, is in `methods`
# only: the evaluation gives it a new name, and its code of before has no caller left.
struct Place
    package::String
    layer::Int
    mod::Module
    file::String
    line::Int
    methods::Vector{Method}
    replaced::Vector{Method}
end

is_generated_name(method::Method) = startswith(String(method.name), "#")

get_place_name(place::Place) =
    String(isempty(place.replaced) ? first(place.methods).name : first(place.replaced).name)

# Note the root modules of the packages of `graph` that the process loaded.
function note_project_roots!(graph)
    for (key, mod) in Base.loaded_modules
        haskey(graph.depth, key.name) && (PROJECT_ROOTS[mod] = key.name)
    end
    PROJECT_ROOTS
end

# The places of the modules of the packages of `graph` that the process loaded.
function collect_places(graph)
    roots = PROJECT_ROOTS
    found = Dict{Tuple{Module, Symbol, Int32}, Vector{Method}}()
    Base.visit(Core.methodtable) do method
        haskey(roots, Base.moduleroot(method.module)) || return
        push!(get!(() -> Method[], found, (method.module, method.file, method.line)), method)
    end
    places = Place[]
    for ((mod, file, line), methods) in found
        package = roots[Base.moduleroot(mod)]
        push!(places, Place(package, graph.depth[package], mod, String(file), Int(line), methods,
                            filter(!is_generated_name, methods)))
    end
    sort!(places; by = place -> (place.layer, place.package, place.file, place.line))
end

struct PlaceReach
    own::Int             # the valid code of the methods of the place
    own_project_entries::Int
    callers::Int         # the method instances above the place whose code ends
    code::Int            # the code that ends
    entries::Int
    project_entries::Int
    depth::Int           # the longest of the shortest chains of calls
end

get_ended_count(reach::PlaceReach) = reach.own_project_entries + reach.project_entries

function measure_places(places::Vector{Place})
    methods = Method[method for place in places for method in place.methods]
    own = Base.IdSet{Core.CodeInstance}()
    for method in methods, instance in Base.specializations(method), code in collect_codes(instance)
        code.owner === nothing && is_valid(code) && push!(own, code)
    end
    ended = collect_ended(Method[method for place in places for method in place.replaced])
    callers = Base.IdSet{Core.MethodInstance}()
    code_count = entries = project_entries = depth = 0
    for (code, steps) in ended
        code in own && continue
        push!(callers, get_instance(code))
        code_count += 1
        entry = has_entry(code)
        entries += entry
        project_entries += entry && is_project_code(code)
        depth = max(depth, steps)
    end
    PlaceReach(length(own), count(code -> has_entry(code) && is_project_code(code), own), length(callers), code_count,
               entries, project_entries, depth)
end

# ── The check against Julia ─────────────────────────────────────────────────

const FILE_FORMS = Dict{String, Dict{Tuple{String, Int}, Any}}()

get_first_line(@nospecialize(body)) =
    body isa Expr && body.head === :block && !isempty(body.args) && body.args[1] isa LineNumberNode ? body.args[1].line : 0

# The method definitions at the top level of the modules of `form`, by the name of the
# function and the line of the definition, each with no docstring.
function collect_definitions!(found::Dict{Tuple{String, Int}, Any}, @nospecialize(form))
    form isa Expr || return found
    if form.head in (:toplevel, :block)
        foreach(argument -> collect_definitions!(found, argument), form.args)
        return found
    end
    whole = form
    while form isa Expr && form.head === :macrocall
        name = read_macro_name(form.args[1])
        if name == "@doc" && length(form.args) >= 4
            form = whole = form.args[4]
        elseif name in DEFINITION_MACROS
            form = form.args[end]
        else
            break
        end
    end
    form isa Expr || return found
    if form.head === :module
        collect_definitions!(found, form.args[3])
    elseif is_method_definition(form)
        line = get_first_line(form.args[2])
        line == 0 || (found[(read_function_name(strip_signature(form.args[1])), line)] = whole)
    end
    found
end

# The text of the place as a form to evaluate, or `nothing` when the line of the place
# holds no plain method definition at the top level of a module.
function find_form(place::Place)
    isfile(place.file) || return nothing
    forms = get!(FILE_FORMS, place.file) do
        collect_definitions!(Dict{Tuple{String, Int}, Any}(), Meta.parseall(read(place.file, String); filename = place.file))
    end
    isempty(place.replaced) ? nothing : get(forms, (get_place_name(place), place.line), nothing)
end

# Evaluate the text of each place again in this process, and compare the code that
# Julia ends with the code that `collect_ended` gives before the evaluation. This
# changes the process: the code of the callers is ended after it.
function check_places(places::Vector{Place})
    forms = [find_form(place) for place in places]
    any(isnothing, forms) && return nothing
    replaced = Method[method for place in places for method in place.replaced]
    predicted = collect_ended(replaced)
    first_world = Base.get_world_counter()
    record = ccall(:jl_debug_method_invalidation, Any, (Cint,), 1)::Vector{Any}
    try
        for (place, form) in zip(places, forms)
            Core.eval(place.mod, form)
        end
    finally
        ccall(:jl_debug_method_invalidation, Any, (Cint,), 0)
    end
    last_world = Base.get_world_counter()
    actual = Base.IdSet{Core.CodeInstance}()
    disabled = Base.IdSet{Method}()
    for index in 1:length(record) - 1
        item, mark = record[index], record[index + 1]
        if item isa Method && mark == "jl_method_table_disable"
            push!(disabled, item)
        elseif item isa Core.MethodInstance && mark isa Int32
            for code in collect_codes(item)
                first_world <= UInt(read_field(code, :max_world)) < last_world && push!(actual, code)
            end
        end
    end
    (predicted = length(predicted), actual = length(actual),
     only_predicted = count(code -> !(code in actual), keys(predicted)),
     only_actual = count(code -> !haskey(predicted, code), actual),
     replaced = length(replaced), disabled = count(in(disabled), replaced))
end

# ── The report ──────────────────────────────────────────────────────────────

get_quantile(sorted::Vector{Int}, share::Float64) =
    isempty(sorted) ? 0 : sorted[clamp(ceil(Int, share * length(sorted)), 1, length(sorted))]

write_share(count::Int, total::Int) = total == 0 ? "-" : string(round(100 * count / total; digits = 2), " %")

function take_option!(rest::Vector{String}, name::String, count::Int)
    found = Vector{String}[]
    while (index = findfirst(==(name), rest)) !== nothing
        push!(found, rest[index + 1:index + count])
        deleteat!(rest, index:index + count)
    end
    found
end

function write_summary(io::IO, totals::Totals, places::Vector{Place}, reaches::Vector{PlaceReach})
    println(io, "code of the process: ", totals.code, ", with an entry ", totals.entries, "; of the project ",
            totals.project, ", with an entry ", totals.project_entries)
    source = [index for index in eachindex(places) if !endswith(places[index].package, "Test")]
    with_code = [index for index in source if reaches[index].own > 0]
    println(io, "places: ", length(places), "; of packages with no Test at the end of the name: ", length(source),
            "; of these with code: ", length(with_code))
    println(io, "For a place with code: the code of the project with an entry that an edit of the place ends, own and callers.")
    println(io, rpad("layer", 7), rpad("packages", 10), rpad("places", 9), rpad("with code", 11), rpad("median", 9),
            rpad("90 %", 9), rpad("99 %", 9), rpad("largest", 9), "largest as a share of all")
    write_row(name, packages, all, indices) = begin
        counts = sort!(Int[get_ended_count(reaches[index]) for index in indices])
        println(io, rpad(name, 7), rpad(packages, 10), rpad(all, 9), rpad(length(indices), 11),
                rpad(get_quantile(counts, 0.5), 9), rpad(get_quantile(counts, 0.9), 9), rpad(get_quantile(counts, 0.99), 9),
                rpad(get_quantile(counts, 1.0), 9), write_share(get_quantile(counts, 1.0), totals.project_entries))
    end
    for layer in sort!(unique(places[index].layer for index in source))
        all = [index for index in source if places[index].layer == layer]
        write_row(layer, length(unique(places[index].package for index in all)), length(all),
                  [index for index in all if reaches[index].own > 0])
    end
    write_row("all", length(unique(places[index].package for index in source)), length(source), with_code)
    counts = Int[get_ended_count(reaches[index]) for index in with_code]
    part(test) = write_share(count(test, counts), length(counts))
    println(io, "places with code where no caller ends: ",
            write_share(count(index -> reaches[index].callers == 0, with_code), length(with_code)))
    println(io, "places with code by the code of the project with an entry that ends: 10 or less ", part(<=(10)), ", 100 or less ",
            part(<=(100)), ", 1,000 or less ", part(<=(1000)), ", more than 1 % of all ",
            part(>(totals.project_entries / 100)), ", more than 10 % of all ", part(>(totals.project_entries / 10)))
    println(io, "the places with the largest reach:")
    for index in first(sort(with_code; by = index -> -get_ended_count(reaches[index])), 15)
        place, reach = places[index], reaches[index]
        println(io, "    ", rpad(get_ended_count(reach), 8), rpad(write_share(get_ended_count(reach), totals.project_entries), 10),
                "callers ", rpad(reach.callers, 8), "depth ", rpad(reach.depth, 4), "layer ", rpad(place.layer, 3),
                place.package, " ", get_place_name(place), " ", basename(place.file), ":", place.line)
    end
end

function write_table(file::String, places::Vector{Place}, reaches::Vector{PlaceReach})
    open(file, "w") do io
        println(io, "package\tlayer\tmodule\tname\tfile\tline\tmethods\treplaced\town\town_project_entries\tcallers\tcode\tentries\t",
                "project_entries\tdepth")
        for (place, reach) in zip(places, reaches)
            println(io, join((place.package, place.layer, place.mod, get_place_name(place), place.file, place.line,
                              length(place.methods), length(place.replaced), reach.own, reach.own_project_entries, reach.callers,
                              reach.code, reach.entries, reach.project_entries, reach.depth), '\t'))
        end
    end
end

function write_check(io::IO, title::String, result)
    if result === nothing
        println(io, "check ", title, ": no plain method definition at the place")
    else
        println(io, "check ", title, ": the script ", result.predicted, ", Julia ", result.actual, ", only the script ",
                result.only_predicted, ", only Julia ", result.only_actual, "; methods replaced ", result.disabled, " of ",
                result.replaced)
    end
end

function main_reach(arguments::Vector{String})
    rest = copy(arguments)
    unions = [String.(split(only(group), ',')) for group in take_option!(rest, "--union", 1)]
    checked = take_option!(rest, "--check", 1)
    check_count = isempty(checked) ? 0 : parse(Int, only(only(checked)))
    packages_folder, out_folder, setup_file = abspath(rest[1]), mkpath(abspath(rest[2])), abspath(rest[3])
    Core.eval(Main, :(const REACH_ARGUMENTS = $(rest[4:end])))
    seconds = @elapsed Base.include(Main, setup_file)
    println("SETUP ", round(seconds; digits = 1), " s")
    graph = read_package_graph(packages_folder)
    note_project_roots!(graph)
    totals = Base.invokelatest(count_code)
    places = Base.invokelatest(collect_places, graph)
    seconds = @elapsed reaches = PlaceReach[measure_places([place]) for place in places]
    println("COUNT ", round(seconds; digits = 1), " s for ", length(places), " places")
    write_table(joinpath(out_folder, "reach.tsv"), places, reaches)
    open(joinpath(out_folder, "summary.txt"), "w") do file
        for io in (stdout, file)
            write_summary(io, totals, places, reaches)
        end
        groups = Vector{Place}[]
        for names in unions
            group = [place for place in places if get_place_name(place) in names]
            push!(groups, group)
            reach = measure_places(group)
            for io in (stdout, file)
                println(io, "union ", join(names, ","), ": ", length(group), " places with ",
                        sum(place -> length(place.replaced), group; init = 0), " methods; callers ", reach.callers, ", code ",
                        reach.code, ", with an entry ", reach.entries, ", of the project with an entry ", reach.project_entries, " (",
                        write_share(reach.project_entries, totals.project_entries), " of all), depth ", reach.depth)
            end
        end
        # The checks change the process, so they are last. The places of the check
        # are spread over the places with a caller, from the smallest reach up. A
        # place of a `--union` group is checked with its group only: a second
        # evaluation of a place ends nothing.
        if check_count > 0
            grouped = Set(place for group in groups for place in group)
            candidates = sort!([index for index in eachindex(places) if reaches[index].callers > 0 &&
                                !endswith(places[index].package, "Test") && !(places[index] in grouped) &&
                                find_form(places[index]) !== nothing];
                               by = index -> reaches[index].callers)
            steps = unique(round.(Int, range(1, length(candidates); length = min(check_count, length(candidates)))))
            for index in candidates[steps]
                place = places[index]
                result = check_places([place])
                for io in (stdout, file)
                    write_check(io, string(place.package, " ", get_place_name(place), " ", basename(place.file), ":", place.line),
                                result)
                end
            end
            for (names, group) in zip(unions, groups)
                result = isempty(group) ? nothing : check_places(group)
                for io in (stdout, file)
                    write_check(io, string("union ", join(names, ",")), result)
                end
            end
        end
    end
    0
end

end # module Reach

abspath(PROGRAM_FILE) == (@__FILE__) && exit(Reach.main_reach(ARGS))
