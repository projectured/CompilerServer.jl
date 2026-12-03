# The history of the generated project: a git repository whose first commit holds
# the project of a seed and a size, and whose next commits each hold some edits of
# `edits.jl`. The kinds of the edits follow the counts of a real history (the last
# 400 commits of projectured that change a source file, counted by
# `history_mix.jl`). The edits of a commit take their places in one package, and
# first in the two files of one unit of it. The first commits hold each kind one
# time at least: the commit `n` holds the kind `n` of the list. At the medium size
# the commit after them adds a part package. Two commits later, a commit takes back
# the commit before it, and from there on each commit does so with a chance of 1
# in 25. The same seed, size and count give the same commits.
#
#   julia bench/history.jl <folder> [seed] [small|medium] [commits]
#
# The file `history.tsv` of the repository lists the kind and the package of each
# edit of each commit, and the message of a commit names the kinds.

@isdefined(gen_model) || include(joinpath(@__DIR__, "generate.jl"))
@isdefined(gen_all_edits) || include(joinpath(@__DIR__, "edits.jl"))

# The shapes of a function whose body an edit of a history changes.
const GEN_BODY_SHAPES = (:leaf, :inl, :deep_bottom, :adder, :mapsum, :apply, :kw, :kwall, :caller_chain, :caller_kw, :hook_method,
                         :weight_method, :render_method, :bump, :box_outer, :gen, :plain_measure, :core_step)

# A function that the package can call and that exists in the model.
gen_usable_function(model, random, package) =
    gen_choose(random, [name for (name, owner) in model.builder.functions if owner == package.name || owner in package.deps])

function gen_edit_new_declaration!(model, random; package = gen_low(model))
    number = gen_next_added!(model)
    push!(gen_new_file(model, random, package).forms, GenForm(:declaration, "declared$number"; gap = true))
    return model
end

function gen_edit_new_doc!(model, random; fits = gen_in(gen_low(model)))
    bare = [place for place in gen_places(model, (:leaf, :inl, :twice, :deep_top, :mapsum, :lookup, :caller_chain); fits) if isempty(place.form.doc)]
    gen_choose(random, bare).form.doc = "A docstring that an edit adds."
    return model
end

# The kinds of edit of a history: the name of the kind, its weight (the count of the
# forms of that kind in the real history), and the edits that make it in a package.
const GEN_HISTORY_KINDS = [
    ("method: new", 3173, [
        (model, random, package) -> gen_edit_new_function!(model, random; package),
        (model, random, package) -> gen_edit_new_function!(model, random; package, doc = "A function that an edit adds."),
        (model, random, package) -> gen_edit_new_wide_method!(model, random; fits = gen_in(package)),
        (model, random, package) -> gen_edit_string_method!(model, random; package),
        (model, random, package) -> gen_edit_reader!(model, random, gen_usable_function(model, random, package); package)]),
    ("method: changed", 1975, [
        (model, random, package) -> gen_edit_body!(model, random, GEN_BODY_SHAPES; fits = gen_in(package)),
        (model, random, package) -> gen_edit_body!(model, random, GEN_BODY_SHAPES; fits = gen_in(package)),
        (model, random, package) -> gen_edit_body!(model, random, (:node_code,); fits = gen_in(package)),
        (model, random, package) -> gen_edit_param!(model, random, (:inl, :leaf), :annotation, annotation -> "Number";
                                                    usable = form -> !haskey(form.params, :annotation), fits = gen_in(package))]),
    ("method: removed", 1388, [
        (model, random, package) -> gen_edit_remove_function!(model, random; fits = gen_in(package)),
        (model, random, package) -> gen_edit_remove_wide_method!(model, random; fits = gen_in(package))]),
    # A name comes to an `export` statement in 125 of the 400 commits of the real
    # history, and a name leaves one in 24. So half of the new lines are of
    # `export`, and 3 of 20 of the lines that leave.
    ("export, using or import: new", 479, [
        (model, random, package) -> gen_edit_new_export!(model, random; package),
        (model, random, package) -> gen_edit_add_name!(model, random, :export_names; package),
        (model, random, package) -> gen_edit_new_using!(model, random; package),
        (model, random, package) -> gen_edit_add_name!(model, random, :using_names; package)]),
    ("export, using or import: removed", 310, vcat(
        [(model, random, package) -> gen_edit_remove_names!(model, random, :export_names; package)],
        fill((model, random, package) -> gen_edit_remove_name!(model, random, :export_names; package), 2),
        fill((model, random, package) -> gen_edit_remove_names!(model, random, :using_names; package), 8),
        fill((model, random, package) -> gen_edit_remove_name!(model, random, :using_names; package), 5),
        fill((model, random, package) -> gen_edit_remove_names!(model, random, :import_names; package), 4))),
    ("macro call: changed", 187, [
        (model, random, package) -> gen_edit_param!(model, random, (:node,), :code, code -> code == 9 ? 1 : code + 1; fits = gen_in(package))]),
    ("macro call: new", 175, [(model, random, package) -> gen_edit_new_node!(model, random; package)]),
    ("macro call: removed", 52, [(model, random, package) -> gen_edit_remove_node!(model, random; fits = gen_in(package))]),
    ("docstring only", 225, [
        (model, random, package) -> gen_edit_doc!(model, random, doc -> string(doc, " An edit adds this sentence."); fits = gen_in(package)),
        (model, random, package) -> gen_edit_doc!(model, random, doc -> ""; fits = gen_in(package)),
        (model, random, package) -> gen_edit_new_doc!(model, random; fits = gen_in(package))]),
    ("constant: new", 168, [(model, random, package) -> gen_edit_new_constant!(model, random; package)]),
    ("constant: changed", 44, [(model, random, package) -> gen_edit_change_constant!(model, random; fits = gen_in(package))]),
    ("constant: removed", 25, [(model, random, package) -> gen_edit_remove_constant!(model, random; fits = gen_in(package))]),
    ("type: new", 110, [(model, random, package) -> gen_edit_new_type!(model, random; package)]),
    ("type: changed", 42, [(model, random, package) -> gen_edit_change_type!(model, random; fits = gen_in(package))]),
    ("type: removed", 18, [(model, random, package) -> gen_edit_remove_type!(model, random; fits = gen_in(package))]),
    ("file: new", 59, [(model, random, package) -> gen_edit_new_file!(model, random; package)]),
    ("function with no method: new", 44, [(model, random, package) -> gen_edit_new_declaration!(model, random; package)]),
    ("macro definition: changed", 4, [
        (model, random, package) -> gen_edit_param!(model, random, (:times_macro,), :plus, plus -> something(plus, 0) + 1; fits = gen_in(package))]),
    ("code that runs: changed", 4, [(model, random, package) -> gen_edit_change_loop!(model, random; package)]),
    ("file: new name", 3, [(model, random, package) -> gen_edit_rename_file!(model, random; package)]),
    ("file: removed", 2, [(model, random, package) -> gen_edit_remove_file!(model, random; package)]),
]

# The counts of the edits of a commit, taken with equal chance.
const GEN_HISTORY_COUNTS = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 17, 21, 26, 34)

# One kind of `GEN_HISTORY_KINDS`, by the weights.
function gen_take_kind!(random::GenRandom)
    point = Int(gen_next!(random) % UInt64(sum(weight for (_, weight, _) in GEN_HISTORY_KINDS)))
    for kind in GEN_HISTORY_KINDS
        point < kind[2] && return kind
        point -= kind[2]
    end
    return last(GEN_HISTORY_KINDS)
end

# Try one edit of a kind in the package `name` of a copy of the model. Answer the
# copy with the edit, or `nothing` when the model has no place for it.
function gen_try_edit(model::GenModel, random::GenRandom, kind, name::String)
    trial = deepcopy(model)
    try
        gen_choose(random, kind[3])(trial, random, gen_package(trial, name))
        gen_index(trial)
        return trial
    catch
        return nothing
    end
end

# The model after the commit `commit` of a history, from the model before it and
# the model before that one, and the kind and the package of each of its edits.
function gen_history_step(model::GenModel, previous::Union{Nothing, GenModel}, commit::Int)
    random = GenRandom(gen_hash("$(model.seed):history:$commit"))
    first_back = length(GEN_HISTORY_KINDS) + 3
    if commit == first_back || (commit > first_back && gen_pick!(random, 1:25) == 1)
        back = deepcopy(previous)
        back.history = commit
        return back, [("the commit before is taken back", "")]
    end
    package = gen_pick!(random, model.packages).name
    unit = gen_pick!(random, gen_package(model, package).units).number
    second = gen_pick!(random, 1:4) == 1 ? gen_pick!(random, model.packages).name : package
    applied = Tuple{String, String}[]
    wanted = gen_pick!(random, GEN_HISTORY_COUNTS)
    model = deepcopy(model)
    model.builder.focus = ["unit$unit.jl", "tree$unit.jl"]
    if model.size === :medium && commit == length(GEN_HISTORY_KINDS) + 1
        gen_edit_new_package!(model, random)
        push!(applied, ("package: new", last(model.packages[1:end - 1]).name))
    end
    tries = 0
    while length(applied) < wanted && tries < 8 * wanted + 40
        tries += 1
        forced = commit <= length(GEN_HISTORY_KINDS) && isempty(applied)
        kind = forced ? GEN_HISTORY_KINDS[commit] : gen_take_kind!(random)
        target = forced ? gen_pick!(random, model.packages).name : length(applied) % 4 == 3 ? second : package
        trial = gen_try_edit(model, random, kind, target)
        trial === nothing && continue
        model = trial
        push!(applied, (kind[1], target))
    end
    model.builder.focus = String[]
    model.history = commit
    return model, applied
end

# The model of the project after `commits` commits of the history of a seed and a
# size.
function gen_history_model(; seed::Integer = 1, size::Symbol = :small, commits::Integer)
    model, previous = gen_model(; seed, size), nothing
    for commit in 1:commits
        model, previous = first(gen_history_step(model, previous, commit)), model
    end
    return model
end

function gen_git(folder::String, commit::Int, arguments::String...)
    date = "@$(946684800 + 60 * commit) +0000"
    environment = merge(copy(ENV), Dict("GIT_AUTHOR_DATE" => date, "GIT_COMMITTER_DATE" => date, "GIT_CONFIG_GLOBAL" => "/dev/null",
                                        "GIT_CONFIG_SYSTEM" => "/dev/null"))
    identity = ["-c", "user.name=generator", "-c", "user.email=generator@example.invalid", "-c", "commit.gpgsign=false"]
    run(pipeline(setenv(Cmd(`git $identity $(collect(arguments))`; dir = folder), environment); stdout = devnull))
    return nothing
end

# Write the repository of the history into `folder` (which must not exist): the
# project of the seed and the size as the first commit, and `commits` commits on it.
function gen_history(folder::String; seed::Integer = 1, size::Symbol = :small, commits::Integer = 30)
    model, previous = gen_model(; seed, size), nothing
    gen_write(folder, model)
    rows = ["commit\tkind\tpackage"]
    write(joinpath(folder, "history.tsv"), join(rows, "\n") * "\n")
    gen_git(folder, 0, "init", "-q", "-b", "main")
    gen_git(folder, 0, "add", "-A")
    gen_git(folder, 0, "commit", "-q", "-m", "the project of the seed $seed and the size $size")
    for commit in 1:commits
        (model, applied), previous = gen_history_step(model, previous, commit), model
        gen_sync!(folder, model)
        append!(rows, [string(commit, "\t", kind, "\t", package) for (kind, package) in applied])
        write(joinpath(folder, "history.tsv"), join(rows, "\n") * "\n")
        kinds = unique(first.(applied))
        message = string("commit ", commit, ": ", join((string(kind, " (", count(==(kind), first.(applied)), ")") for kind in kinds), ", "))
        gen_git(folder, commit, "add", "-A")
        gen_git(folder, commit, "commit", "-q", "--allow-empty", "-m", message)
    end
    return model
end

if abspath(PROGRAM_FILE) == @__FILE__
    folder = ARGS[1]
    seed = length(ARGS) >= 2 ? parse(Int, ARGS[2]) : 1
    size = length(ARGS) >= 3 ? Symbol(ARGS[3]) : :small
    commits = length(ARGS) >= 4 ? parse(Int, ARGS[4]) : 30
    model = gen_history(folder; seed, size, commits)
    println("a history of ", commits, " commits of ", length(model.packages), " packages in ", folder)
end
