# The replay gate: the commits of a real package, one after the other, each
# applied as a server applies an edit, and the program against fresh loads of
# the sources of the commit (`check_chain`). It comes from `tool/gate_replay.sh`
# of the reactive compiler in the fork, in one process for each segment: a
# refused commit ends a segment, and the next segment starts at that commit, as
# the fork makes the store whole again there.
#
#   julia --project=<CompilerServer.jl> test/gates/replay.jl <work dir> <repository> <package folder> <paths> <count>
#
# <package folder> is the folder of the package in the repository, <paths> the
# folders whose commits the replay takes, separated by commas, and <count> the
# count of those commits. The commits come from the main line of the history
# (`--first-parent`), so the replay does not jump into a side branch whose tree
# lacks a package of the main line.
using CompilerServer
import Pkg
import TOML
const CS = CompilerServer

git(dir, args...) = readchomp(`git -C $dir $args`)

if ARGS[1] == "--segment"
    work, clone, package, commits_file, start = ARGS[2], ARGS[3], ARGS[4], ARGS[5], parse(Int, ARGS[6])
    commits = readlines(commits_file)
    checkout(commit) = run(`git -C $clone checkout -q --force $commit`)
    checkout(commits[start])
    pkg = joinpath(clone, package)
    insert!(LOAD_PATH, 2, Base.active_project())
    Pkg.activate(pkg)
    Pkg.instantiate()
    name = String(TOML.parsefile(joinpath(pkg, "Project.toml"))["name"])
    steps = CS.ChainStep[CS.ChainStep(commits[k][1:10], () -> checkout(commits[k]), () -> checkout(commits[k - 1]))
                         for k in (start + 1):length(commits)]
    digest = unique!(vcat(name, [splitext(basename(file))[1] for (file, root) in CS.chain_tracked(pkg) if isempty(root)]))
    result = CS.check_chain(pkg, steps; digest, output = "String[]", stop_at_refusal = true,
                            work = joinpath(work, "segment-$start"))
    stopped = result.stopped_at === nothing ? length(commits) : start + result.stopped_at
    equal = isempty(result.missing_lines) && isempty(result.extra_lines)
    open(joinpath(work, "segment-$start.toml"), "w") do io
        TOML.print(io, Dict{String, Any}(
            "start" => start, "next" => stopped, "refused" => result.stopped_at !== nothing,
            "applied" => count(==(:applied), values(result.outcomes)),
            "equal" => equal, "lines" => result.lines, "noise" => result.noise,
            "missing" => result.missing_lines, "extra" => result.extra_lines,
            "reasons" => Dict(k => first(split(v, '\n')) for (k, v) in result.reasons)))
    end
    exit(0)
end

work, repo, package, paths, count = abspath(ARGS[1]), abspath(ARGS[2]), ARGS[3], split(ARGS[4], ','), parse(Int, ARGS[5])
rm(work; recursive = true, force = true)
mkpath(work)
clone = joinpath(work, "repo")
run(`git clone -q --shared $repo $clone`)
listed = reverse(split(git(clone, "log", "--first-parent", "--format=%H", "-n", string(count), "--", paths...), '\n'))
commits = vcat(git(clone, "rev-parse", listed[1] * "^"), listed)
commits_file = joinpath(work, "commits.txt")
write(commits_file, join(commits, '\n') * "\n")
println("=== replay: ", length(listed), " commits of ", package, " after ", commits[1][1:10])
start = 1
segments = 0
unequal = 0
applied = 0
refused = 0
while start < length(commits)
    global start, segments, unequal, applied, refused
    ok = success(`$(Base.julia_cmd()) --startup-file=no --project=$(Base.active_project()) $(@__FILE__) --segment $work $clone $package $commits_file $start`)
    result_file = joinpath(work, "segment-$start.toml")
    if !ok || !isfile(result_file)
        # A segment that fails is a fault; the next one starts at the next commit.
        println("=== segment from ", commits[start][1:10], ": FAULT: the process of the segment failed")
        segments += 1
        unequal += 1
        start += 1
        continue
    end
    segment = TOML.parsefile(result_file)
    segments += 1
    applied += segment["applied"]
    segment["refused"] && (refused += 1)
    segment["equal"] || (unequal += 1)
    println("=== segment from ", commits[start][1:10], ": ", segment["applied"], " applied",
            segment["refused"] ? string(", refused at ", commits[segment["next"]][1:10], ": ",
                                        first(values(segment["reasons"]), 1)...) : "",
            "; digest ", segment["lines"], " lines, noise ", segment["noise"], ", ",
            segment["equal"] ? "equal" : string("DIFFERS: missing ", length(segment["missing"]), ", extra ", length(segment["extra"])))
    foreach(line -> println("    missing: ", first(line, 200)), segment["missing"])
    foreach(line -> println("    extra:   ", first(line, 200)), segment["extra"])
    start = segment["next"]
end
println("=== applied ", applied, ", refused ", refused, ", segments ", segments, ", unequal ", unequal)
println(unequal == 0 ? "=== REPLAY GATE: each segment equals the fresh load" : "=== REPLAY GATE: a segment differs")
