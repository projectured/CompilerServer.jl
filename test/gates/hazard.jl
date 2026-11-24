# The gate of HazardApp: the edits of the oracle gate and of gate B of the
# reactive compiler (`tool/m6_hazard` of the fork) as one chain, then the
# program against fresh loads of the final sources (`check_chain`). A second
# chain edits only `data.txt`, which HazardApp reads at its top level without
# `include_dependency`: stock Julia records no such read, so that chain must
# show the difference (D5 of the plan).
#
#   julia --project=<CompilerServer.jl> test/gates/hazard.jl <work dir> [<folder m6_hazard> [data]]   (default: test/fixtures/m6_hazard)
using CompilerServer
import Pkg
const CS = CompilerServer

# The trial of each apply compares each candidate, and the gate fails when a
# candidate differs that the rule of the reach left out. With the argument
# `no-reach-check`, the trial compares only the candidates that the rule gives.
const check_reach = !("no-reach-check" in ARGS)
filter!(argument -> argument != "no-reach-check", ARGS)
work = abspath(ARGS[1])
hazard = abspath(get(ARGS, 2, joinpath(@__DIR__, "..", "fixtures", "m6_hazard")))
rm(work; recursive = true, force = true)
mkpath(work)
pkg = joinpath(work, "HazardApp")
cp(joinpath(hazard, "HazardApp"), pkg)
src = joinpath(pkg, "src")
original = joinpath(hazard, "HazardApp", "src")

# The gates never track `untracked.jl`: a type that it names makes a refusal.
tracked(app) = filter(p -> basename(p.first) != "untracked.jl", CS.chain_tracked(app))
put(from, name) = cp(from, joinpath(src, name); force = true)
text(name) = read(joinpath(src, name), String)

# The state of the sources after each step, so that an undo writes it again.
saved = Dict{String, Dict{String, String}}()
snapshot!() = Dict(name => text(name) for name in readdir(src) if endswith(name, ".jl") || endswith(name, ".txt"))
function restore!(state)
    for name in readdir(src)
        (endswith(name, ".jl") || endswith(name, ".txt")) && !haskey(state, name) && rm(joinpath(src, name))
    end
    for (name, body) in state
        write(joinpath(src, name), body)
    end
end
function step(name, edit!)
    state = Ref{Dict{String, String}}()
    return CS.ChainStep(name, () -> (state[] = snapshot!(); edit!()), () -> restore!(state[]))
end

# One change of each category of the catalog, a new file and a renamed file.
function edit_categories!()
    put(joinpath(hazard, "changes-after.jl"), "changes.jl")
    put(joinpath(hazard, "HazardApp-after.jl"), "HazardApp.jl")
    put(joinpath(hazard, "extra.jl"), "extra.jl")
    mv(joinpath(src, "renamed.jl"), joinpath(src, "renamed2.jl"))
end
# F1: a module option. The edit is one line in the text of now.
edit_option!() = write(joinpath(src, "HazardApp.jl"),
                       replace(text("HazardApp.jl"), "using Libdl\n" => "using Libdl\nBase.Experimental.@optlevel 1\n"; count = 1))
# The reverse edit: the sources of the start. It removes a `using`, which
# stock Julia can not take back (D6 of the plan).
function edit_reverse!()
    for name in ("shapes.jl", "changes.jl", "HazardApp.jl", "renamed.jl")
        put(joinpath(original, name), name)
    end
    rm(joinpath(src, "extra.jl"); force = true)
    rm(joinpath(src, "renamed2.jl"); force = true)
end

steps = CS.ChainStep[
    step("shapes-1", () -> put(joinpath(hazard, "shapes-after.jl"), "shapes.jl")),
    step("shapes-2", () -> put(joinpath(hazard, "shapes-after-2.jl"), "shapes.jl")),
    step("categories", edit_categories!),
    step("reformat", () -> put(joinpath(hazard, "changes-reformat.jl"), "changes.jl")),
    step("option", edit_option!),
    # B2: a type whose redefinition reaches a method of the untracked file.
    step("untracked", () -> put(joinpath(hazard, "changes-corner.jl"), "changes.jl")),
    step("reverse", edit_reverse!),
]
must_refuse = Set(["option", "untracked", "reverse"])

insert!(LOAD_PATH, 2, Base.active_project())
Pkg.activate(pkg)
Pkg.instantiate()

# The output without its `bench:` lines, which measure times.
output = "filter(line -> !startswith(line, \"bench:\"), vcat(split(HazardApp.report(), '\\n'), split(HazardApp.changes_report(), '\\n')))"
report(result) = begin
    println("=== applied ", count(==(:applied), values(result.outcomes)), ", refused ",
            count(==(:refused), values(result.outcomes)), ", faults ", count(==(:fault), values(result.outcomes)))
    println("=== steps against expectation: ", isempty(result.faults) ? "none" : join(result.faults, ", "))
    println("=== digest: ", result.lines, " lines, noise ", result.noise, ", missing ", length(result.missing_lines),
            ", extra ", length(result.extra_lines))
    foreach(line -> println("    missing: ", first(line, 220)), result.missing_lines)
    foreach(line -> println("    extra:   ", first(line, 220)), result.extra_lines)
    println("=== reach: ", check_reach ? "checked" : "not checked", "; ", count(line -> occursin("each candidate", line), result.reach),
            " of ", length(result.reach), " trials took each candidate; misses ", length(result.reach_misses))
    foreach(line -> println("    ", first(line, 260)), result.reach_misses)
end

if get(ARGS, 3, "") == "data"
    # The edit of a file that the top level reads: the apply sees no change,
    # and the fresh load reads the new text, so the two must differ.
    data = CS.ChainStep[step("data", () -> put(joinpath(hazard, "data-after.txt"), "data.txt"))]
    println("=== the chain of data.txt: 1 step")
    result = CS.check_chain(pkg, data; digest = ["HazardApp"], output, tracked, work = joinpath(work, "data"), check_reach)
    report(result)
    gap = !isempty(result.missing_lines) || !isempty(result.extra_lines)
    println(gap ? "=== DATA CHAIN: the gap of D5 shows, as expected" : "=== DATA CHAIN: no difference, against D5")
else
    println("=== the chain of HazardApp: ", length(steps), " steps")
    chain = CS.check_chain(pkg, steps; digest = ["HazardApp"], output, must_refuse, tracked, work = joinpath(work, "chain"), check_reach)
    report(chain)
    chain_ok = isempty(chain.faults) && isempty(chain.missing_lines) && isempty(chain.extra_lines) && isempty(chain.reach_misses)
    println(chain_ok ? "=== HAZARD CHAIN: the program equals the fresh load" : "=== HAZARD CHAIN: the program differs")
end
