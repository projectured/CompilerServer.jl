# The gate of the edit cases: the table of small edits of the reactive compiler
# (`tool/r1_cases` of the fork), each one applied as a server applies it, then
# the program against fresh loads of the final sources (`check_chain`).
#
#   julia --project=<CompilerServer.jl> test/gates/cases.jl [no-reach-check] <work dir> [<folder r1_cases> [case ...]]   (default: test/fixtures/r1_cases)
#
# The trial of each apply compares each candidate, and the gate fails when a
# candidate differs that the rule of the reach left out. With `no-reach-check`,
# the trial compares only the candidates that the rule gives, as a build does.
#
# The application CaseApp loads the path package CaseLib. Each file of
# CaseLib/src/cases holds one module with a function `shown`, and the file of
# the same name in cases-after holds the module after the edit; a case of more
# than one file has a folder of its name beside its file. A case that
# must-refuse.txt names must be refused, and each other case must be applied.
using CompilerServer
import Pkg
const CS = CompilerServer

const check_reach = !("no-reach-check" in ARGS)
filter!(argument -> argument != "no-reach-check", ARGS)
work = abspath(ARGS[1])
cases_dir = abspath(get(ARGS, 2, joinpath(@__DIR__, "..", "fixtures", "r1_cases")))
rm(work; recursive = true, force = true)
src = joinpath(work, "src")
mkpath(src)
for name in ("CaseApp", "CaseLib")
    cp(joinpath(cases_dir, name), joinpath(src, name))
end
library = joinpath(src, "CaseLib", "src")
case_names = sort!([splitext(f)[1] for f in readdir(joinpath(library, "cases")) if endswith(f, ".jl")])
isempty(ARGS[3:end]) || filter!(name -> name in ARGS[3:end], case_names)
case_module(name) = match(r"^module ([A-Za-z_][A-Za-z_0-9]*)"m, read(joinpath(cases_dir, "CaseLib", "src", "cases", name * ".jl"), String))[1]
open(joinpath(library, "CaseLib.jl"), "w") do io
    println(io, "# The library of the gate of the edit cases: one module for each case.")
    println(io, "module CaseLib")
    for name in case_names
        println(io, "include(\"cases/$name.jl\")")
    end
    println(io, "const CASES = (", join((":" * case_module(name) for name in case_names), ", "), ",)")
    println(io, "end")
end

# Put the text of a case from the folder `from` into the sources: its file, and
# its folder when it has one.
function put_case(from, name)
    cp(joinpath(from, name * ".jl"), joinpath(library, "cases", name * ".jl"); force = true)
    rm(joinpath(library, "cases", name); recursive = true, force = true)
    isdir(joinpath(from, name)) && cp(joinpath(from, name), joinpath(library, "cases", name))
end
after = joinpath(cases_dir, "cases-after")
before = joinpath(cases_dir, "CaseLib", "src", "cases")
steps = CS.ChainStep[CS.ChainStep(name, () -> put_case(after, name), () -> put_case(before, name)) for name in case_names]
must_refuse = Set{String}(filter(!isempty, strip.(readlines(joinpath(cases_dir, "must-refuse.txt")))))
# The cases that stock Julia refuses and the fork applies (D6 of the plan): an
# own binding leaves the module, and a used module exports the same name, so
# the guard that `Base.delete_binding` leaves would hide that export.
const STOCK_REFUSE = Set(["orphaned_binding_realias", "retract_removed_bindings"])
union!(must_refuse, STOCK_REFUSE)

# The processes of the checks load CompilerServer.jl from the environment of
# this process, behind the environment of the application.
insert!(LOAD_PATH, 2, Base.active_project())
Pkg.activate(joinpath(src, "CaseApp"))
Pkg.instantiate()

output = "[string(\"shape: \", name, \" = \", CaseApp.shown(name)) for name in CaseLib.CASES]"
println("=== cases: ", length(steps))
result = CS.check_chain(joinpath(src, "CaseApp"), steps; digest = ["CaseApp", "CaseLib"], output, must_refuse,
                        work = joinpath(work, "chain"), check_reach)
applied = count(==(:applied), values(result.outcomes))
refused = count(==(:refused), values(result.outcomes))
faults = count(==(:fault), values(result.outcomes))
println("=== applied ", applied, ", refused ", refused, ", faults ", faults)
println("=== steps against expectation: ", isempty(result.faults) ? "none" : join(result.faults, ", "))
println("=== digest: ", result.lines, " lines, noise ", result.noise, ", missing ", length(result.missing_lines),
        ", extra ", length(result.extra_lines))
for line in result.missing_lines
    println("    missing: ", first(line, 220))
end
for line in result.extra_lines
    println("    extra:   ", first(line, 220))
end
println("=== reach: ", check_reach ? "checked" : "not checked", "; ", count(line -> occursin("each candidate", line), result.reach),
        " of ", length(result.reach), " trials took each candidate; misses ", length(result.reach_misses))
foreach(line -> println("    ", first(line, 260)), result.reach_misses)
ok = isempty(result.faults) && isempty(result.missing_lines) && isempty(result.extra_lines) && isempty(result.reach_misses)
println(ok ? "=== CASES GATE: the program equals the fresh load" : "=== CASES GATE: the program differs")
