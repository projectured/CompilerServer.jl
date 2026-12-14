# A probe for the plan of the exit of the compiler child: the JIT compile and the run of a test
# function of ProjecturedPlatformTest at the level 1, at the level 0, and in the interpreter. Each
# variant defines the test functions of a file again in the module, so the next call compiles them.
using Test
using ProjecturedPlatformTest
const T = ProjecturedPlatformTest
const ROOT = normpath(joinpath(pkgdir(T), "..", "..", "test", "platform"))

function run_counted(f)
    seconds = Ref(-1.0)
    try
        ts = redirect_stdout(devnull) do
            @testset "probe" begin
                seconds[] = @elapsed Base.invokelatest(f)
            end
        end
        c = Test.get_test_counts(ts)
        return seconds[], (pass = c.passes + c.cumulative_passes, fail = c.fails + c.cumulative_fails,
                           error = c.errors + c.cumulative_errors, broken = c.broken + c.cumulative_broken)
    catch e
        e isa Test.TestSetException || rethrow()
        for failure in e.errors_and_fails
            println("  ", first(sprint(show, failure), 400))
        end
        return seconds[], (pass = e.pass, fail = e.fail, error = e.error, broken = e.broken)
    end
end

function set_variant!(variant::Symbol)
    if variant === :interpreter
        ccall(:jl_set_module_compile, Cvoid, (Any, Cint), T, 3)   # JL_OPTIONS_COMPILE_MIN
        ccall(:jl_set_module_optlevel, Cvoid, (Any, Cint), T, -1)
    else
        ccall(:jl_set_module_compile, Cvoid, (Any, Cint), T, 1)   # JL_OPTIONS_COMPILE_DEFAULT
        ccall(:jl_set_module_optlevel, Cvoid, (Any, Cint), T, variant === :level0 ? 0 : 1)
    end
end

function probe(file::String, name::Symbol, variants)
    for variant in variants
        set_variant!(variant)
        Base.include(T, joinpath(ROOT, file))
        f = getglobal(T, name)
        Base.cumulative_compile_timing(true)
        compile_before = Base.cumulative_compile_time_ns()[1]
        first_s, counts = run_counted(f)
        compile_s = (Base.cumulative_compile_time_ns()[1] - compile_before) / 1e9
        Base.cumulative_compile_timing(false)
        second_s, counts_again = run_counted(f)
        println(rpad(string(name), 24), rpad(string(variant), 13), "first call ", round(first_s; digits = 2),
                " s (compile ", round(compile_s; digits = 2), " s), second call ", round(second_s; digits = 3),
                " s, ", counts, counts_again == counts ? "" : string(" again ", counts_again))
        flush(stdout)
    end
end

const LARGE = [("projection/WidgetTreeTest.jl", :test_widget_tree),
               ("roster/RosterTableTest.jl", :test_roster_table),
               ("document/PrimitiveDocumentTest.jl", :test_primitive),
               ("shell/WindowWrapTest.jl", :test_window_wrap),
               ("projection/TooltipNoteTest.jl", :test_tooltip_note)]
const ALLOCATED = [("document/DocumentReflectionTest.jl", :test_document_reflection),
                   ("document/DocumentWalkTest.jl", :test_document_walk),
                   ("document/BoundedSyncTest.jl", :test_bounded_sync),
                   ("document/FontFaceTest.jl", :test_font_face),
                   ("projection/TextFoldingTest.jl", :test_text_folding),
                   ("projection/TextToGraphicsTest.jl", :test_text_to_graphics)]

println("Julia ", VERSION, ", process level ", Base.JLOptions().opt_level, ", threads ", Threads.nthreads())
for (file, name) in LARGE
    probe(file, name, (:level1, :level1, :level0, :interpreter))
end
for (file, name) in ALLOCATED
    probe(file, name, (:level1, :level0, :interpreter))
end
