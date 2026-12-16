# Each need of the agentic cycle has an upstream item

> **Status (2026-12-15):** in work. The owner asked for an issue or a pull request for each change
> that an efficient development cycle of coding agents needs. The owner posts each text.

**Goal:** each need has an item in Julia or in Revise, so this package gets smaller. It can become
empty when upstream covers each need in its own way.

**Rules for a text:** start with the problem, not with our solution. Use one script that runs on
official builds, and show its output. Search for duplicates first. End with the disclosure of the
AI tool, because the contribution rules of Julia ask for it.

## The list

| # | Need | Where | Item | State |
| --- | --- | --- | --- | --- |
| 1 | An edit compiles only the code that depends on it | Julia | [#65716](https://github.com/JuliaLang/julia/issues/65716) | posted |
| 2 | Worktrees share package caches | Julia | [#65717](https://github.com/JuliaLang/julia/issues/65717) | posted |
| 3 | An edit does not rebuild its whole package and each package above it | Julia | [#65735](https://github.com/JuliaLang/julia/issues/65735) | closed by vtjnash on 2026-12-16; upstream works on its own caches, see the notes |
| 4 | A small edit in a low-level package of a large program does not stop the sharing of memory | Julia | issue to post | to write again; needs a measure on a large public program |
| 5 | A clean process starts from a loaded and compiled state (`fork`, in a limited form) | Julia | discussion or issue to post | first draft exists |
| 6 | The compiled code of a session survives the end of the session | Julia | issue to post | a text of November exists, not sent; [#65489](https://github.com/JuliaLang/julia/pull/65489) and [#65672](https://github.com/JuliaLang/julia/pull/65672) cover a part, so ask only for the rest |
| 7 | Worktrees share the object cache of the JIT | Julia | issue to post | needs a test first |
| 8 | A changed macro or constant reaches the code that used it | Revise | issue to post | needs a test first; Revise #20 is closed |
| 9 | The code of replaced methods is freed | Julia | [#14495](https://github.com/JuliaLang/julia/issues/14495) | open since 2015, not ours |
| 10 | Exceptions stay fast in a long session | Julia | [#65482](https://github.com/JuliaLang/julia/issues/65482) | open; [#62395](https://github.com/JuliaLang/julia/pull/62395) closes it |
| 11 | Two builds of the same sources give the same image | Julia | [#63149](https://github.com/JuliaLang/julia/issues/63149), [#63150](https://github.com/JuliaLang/julia/pull/63150) | rebased, with a fourth commit; pushed 2026-12-15, the CI is green |
| 12 | A full collection does not write to the whole heap (`GC.freeze`) | Julia | comment on [#56646](https://github.com/JuliaLang/julia/issues/56646) | that issue is closed; needed only with item 5 |
| 13 | The peak of the memory is low when Julia compiles a package or writes a system image | Julia | [#65762](https://github.com/JuliaLang/julia/issues/65762) | posted 2026-12-16 |
| 14 | The GC heap stays small after much compilation | Julia | issue to post | the draft is at the end of this file, not posted |
| 15 | An edit tells which tests it can reach, and only those run | Julia, the standard library Test | issue to post | the draft is at the end of this file, not posted |

## The end state

If the items are done, Revise applies the edit and Julia compiles only the code that depends on it.
CompilerServer.jl only holds the processes and starts compiler children, tests and applications. Its
own store, file format, evaluation of changes and rules for valid code are then not necessary. This
is an estimate, not a measure.

- The core is items 1, 5, 6, 8, 12 and 15. Items 9, 10 and 14 keep long-lived processes healthy. Items 2,
  3, 7, 11 and 13 mostly help people who do not use the holder tree.
- The record of the calls that each test makes can move to the test framework of Julia (item 15).
  CompilerServer.jl then only reads it. The record has two uses: it tells which tests an edit can
  reach, and it tells which code to compile for them. In the kernel sample, a medium edit took 61 s
  without it and 7 s with it.
- A small edit can have about the same speed as now. A medium and a large edit depend on item 1. In
  the platform sample, our way to keep valid code lowered them from about 17.5 to 8 s and from about
  35 to 18 s.

**Gaps in the list for this end state:**

- Revise must apply the difference between two folders, because a holder has the code of the main
  branch and the edit is in another worktree.
- The code of tests needs a low optimization level. Our Julia branch does this for images, and it
  lowered the large edit from about 19 to 15 s.
- The compiler child must be able to start threads after `fork`.

## Notes

- **Item 3:** [#64480](https://github.com/JuliaLang/julia/pull/64480) (draft) reuses machine code
  when Julia builds a package image. It covers the LLVM part only.
- **Item 3, the answer of upstream:** vtjnash closed the issue on 2026-12-16 with this text: "We're
  working on adding some AOT caches, so that each small edit can use Revise to quickly test, but also
  recompile quickly too. But otherwise this is by-design that code recompiles to get it up-to-date
  without stale cache effects." The text names no pull request. Ask what these caches save (only the
  work of LLVM, or also inference) before another text on this need.
- **Item 3, our direction:** keep the old cache files and write a small file on top, with the changed
  methods and the code that depends on them. The issue only asks if this is possible. The holder tree
  does it with its file of changes, which loads in 4.4 ms for a small edit and in 35 ms for a large
  one. Stock Julia blocks it with "Method overwriting is not permitted during Module precompilation".
  The same mechanism helps items 4 and 6. It does not run code again that ran during the precompile,
  for example an expanded macro or a computed constant.
- **Item 4:** four sessions of DataFrames, each ran the test file `data.jl` and stays open. The
  table gives the sum of Pss. Three of the four worktrees have an edit in
  DataFrames, the package at the top, and it makes no difference.

  | | 1.14.0-beta2 | nightly 1.15.0-DEV.1290 |
  | --- | --- | --- |
  | one session | 786 MB | 814 MB |
  | four sessions, one worktree | 2,618 MB | 2,452 MB |
  | four sessions, four worktrees | 2,576 MB | 2,330 MB |

  On the nightly, each further session needs about 550 MB: 450 MB of anonymous memory, 85 MB of
  image pages that the process wrote to, and 10 MB of other memory.
- **Item 4, the case that the issue must show:** [#64840](https://github.com/JuliaLang/julia/pull/64840)
  lets processes share the pages of the same image file. An edit in a low-level package makes a new
  file for each package above it. So two worktrees share nothing of those packages, not even the
  machine code that did not change. Item 4 is the memory side of item 3.

  | Case | Images that #64840 shares | What `fork` adds |
  | --- | --- | --- |
  | no edit | most pages | heap, JIT code |
  | an edit in a package at the top | all except one file | heap, JIT code |
  | an edit in a low-level package of a large program | almost only the system image | all that the edit does not reach |

- **Item 4, the example:** DataFrames is too small. Only five packages are above DataAPI, and an
  edit there adds only about 15 MB for each process. The example must be a large public program, for
  example Makie with an edit in a package below it. It must only load the packages, because the free
  space of the GC (item 14) hides the effect when tests run. Not measured yet.
- **Item 5, where `fork` wins:** the memory of a child depends on the effect of the edit, not on the
  size of the program. The child also does not build or load the packages again. Three limits:
  - The effect of an edit can be large, for example a changed struct or a small inlined function.
    Item 1 makes it smaller.
  - A full collection in the child writes to the shared pages. Item 12 prevents this.
  - `fork` is not the only solution. If Julia wrote only the changed code to a small new image on top
    of the old one (a solution of item 3), the old files would stay shared. This also works on Windows
    and after the process ends, but it does not share the heap and the JIT code.
- **Item 5, an open question:** three idle worktree sessions of the platform sample need about 1 GB
  with the holder tree, and 8.6 GB without it. A part of this gain can come from item 14, because the
  test parts compile in children that end. The size of that part is not known.
- **Item 14:** the largest part of a warm session is free space in the GC heap, between a few live
  objects in each page. It is not a regression. The GC log gives these numbers after a full
  collection:

  | Example | Version | Live objects | Heap | Live part |
  | --- | --- | --- | --- | --- |
  | 100 small test steps, no package | 1.12.7 | 27 MB | 179 MB | 15 % |
  | 100 small test steps, no package | 1.14.0-beta2 | 29 MB | 199 MB | 15 % |
  | 100 small test steps, no package | nightly 1.15.0-DEV.1290 | 31 MB | 207 MB | 15 % |
  | DataFrames, after the test file `data.jl` | nightly 1.15.0-DEV.1290 | 61 MB | 305 MB | 20 % |

  The GC also keeps some empty pages on purpose
  ([#64040](https://github.com/JuliaLang/julia/pull/64040)), but only 36 MB of them in the DataFrames
  example. `--heap-size-hint=100M` lowers the heap of the small example from 207 to 92 MB, and its
  time goes from 3.9 to 4.6 s. It is not a good workaround for real tests: for the DataFrames example
  the heap goes to 128 MB, but the time goes from 8 to 16 s. Hints of 100M, 150M and 200M give the
  same result.
- **Item 14, the measure with a package (2026-12-16):** the draft now uses the test file `data.jl` of
  DataFrames in place of the artificial code. On the nightly, the heap has 305 to 385 MB in seven
  runs, and the free space is about half of the private memory of the process (538 to 630 MB).
  - The compiler is not special here. Any code that keeps a few objects between many short-lived ones
    gives the same result. With 80 million small objects of which 1 % stay alive (33 MB), the heap has
    41 MB if 1000 live objects are in a row, and 696 MB if each one is alone. This is the answer if a
    developer asks for an example with no compilation:

    ```julia
    function work(n, group, keep = Any[])
        for i in 1:n
            s = Ref((i, i + 1, i + 2))
            i % (100 * group) < group && push!(keep, s)
        end
        keep
    end
    const kept = work(80_000_000, 1)    # or 1000 in place of 1
    GC.gc(); GC.enable_logging(); GC.gc()
    ```
  - The free space grows with the compiled code. The whole suite of DataFrames in one session leaves
    1,066 MB free in a heap of 1,735 MB, after 322 s of compilation. In our own project, the kernel and
    the JSON tests leave 466 MB free in a heap of 749 MB, after 374 s of compilation, and the process
    has 2.2 GB of private memory.
  - So the size of the problem depends on where the live objects are, not on their number. A change
    that puts the short-lived objects of the compiler on their own pages can help. This is not tested.
  - The whole test suite of JSON on 1.12.7 leaves 427 MB of live objects in a heap of 1,213 MB, 35 %.
    On 1.14.0-beta2 that run did not end in 14 minutes, against 6 minutes on 1.12.7. The cause is not
    known.
- **Item 15, the idea of the owner:** the record of the code that each test reaches belongs to the
  test framework of Julia, so an edit can tell which tests must run. If the result of a test depends
  only on its code and its arguments, this can be fully automatic.
  - Julia knows more than a tool that reads line coverage: it tracks which compiled code depends on
    which methods, also when a new method takes over a call. An edit reaches a test when it makes code
    stale that the test called.
  - Calls with dynamic dispatch are missing there, so a record at run time is necessary.
    `--trace-compile` is not enough, because it does not write a call whose code was already compiled.
  - The holder tree does this with the record of the calls. In the platform sample, the small change
    reaches 0 of 10 test parts, the medium change 6, and the large change 10.
- **Item 15, how automatic it can be:**
  - Without risk: Test lists the tests that an edit reaches, and a person or an agent decides.
  - Automatic: Test skips the other tests and keeps their result of before. This is correct only for a
    test that reads nothing but its code and its arguments. Files, the clock, the network, environment
    variables, random numbers and the state that another test left are also inputs.
  - Julia can prove this by its effect analysis only for simple code. For other tests, the test needs a
    declaration, or Julia must record these inputs too. The test cache of Go does the second for files
    and environment variables.
- **Item 15, the measure (2026-12-16):** the suite of DataFrames 1.8.3 on the nightly, with a record of
  the lines that each testset runs. The short script gives the same counts on 1.14.0-beta2.
  - The median function is reached by 5 of the 577 testsets. The median of the last 100 commits that
    changed a function reaches 22 testsets, 4 % of them, and 5 % of the test time. 78 commits reach at
    most 10 % of the testsets, and 8 reach more than half. This counts the lines of each commit that are
    still in the release.
  - The unit must be the testset. By test file, the median commit reaches 7 of 29 files, but these
    take about half of the time.
  - Coverage costs little on the nightly: 15 minutes against 14 for the whole suite with two threads.
    Its limit is what it can see: not a new method, and not a changed constant. The validity of the
    compiled code shows both, on 1.12.7, 1.14.0-beta2 and the nightly.
  - `jl_write_coverage_data` appends to a file that exists. A record for each testset needs a new file
    each time.
- **Item 15, related work:** [#59437](https://github.com/JuliaLang/julia/pull/59437) and
  [#33672](https://github.com/JuliaLang/julia/pull/33672) (both open) run only the testsets that the
  user names. This is the other half: a way to run the tests that the record selects. The first issue
  must ask only for the list of the reached tests. The maintainers can prefer a package for the choice
  of the tests, but the record of the calls needs Julia.
- **Item 6, related work:** [#65489](https://github.com/JuliaLang/julia/pull/65489) and its opt-in form
  [#65672](https://github.com/JuliaLang/julia/pull/65672) (both drafts of IanButterworth) save the code
  of packages and of Base that a script compiled, and load it in the next run of the script. This is
  read from the source on 2026-12-16, not measured.
  - Not covered: an edited package (the saved code belongs to the old build), the code of the script
    itself, interactive sessions, and tests that `Pkg.test` starts, because it uses `--eval`.
  - The key is the path of the script and the load path. IanButterworth thinks about a key by the
    combination of the packages. Agents need that key, because each new small script has a new path.
  - vtjnash wrote that it is fine as a package, but that the code looks "quite hacky" for Base.
- **Items 4 and 5 are separate.** Item 4 is the problem. Item 5 is a mode of operation that solves
  it, and that also gives a run with no state of earlier runs and a start in milliseconds.
- **Item 5, the limited form:** the maintainers refused general support for `fork`
  ([#8295](https://github.com/JuliaLang/julia/issues/8295)). xal-0 wrote in
  [#63152](https://github.com/JuliaLang/julia/pull/63152): "I don't think we should take this unless
  we have a good reason to support fork()ing a Julia process". So a limited form with a good reason
  is open for discussion.
  - The parent has one thread. It only loads code, compiles and forks. Julia can stop with an error
    when the parent does not meet this.
  - The child gets its own event loop, JIT memory and random seeds, and it can start threads.
  - Linux only at first.
  - The risk: the limited form can break when Julia changes, so it needs a small promise and a test
    in Julia, not only a patch.
  - Post it after the issue of item 4, because that issue gives the reason.
- **Item 5:** `jl_reinit_forked_child` of our branch was made for a JIT that writes through
  `/proc/self/mem`. On the nightly, the JIT code is in a shared memory file. There, a child and its
  parent overwrite the code of each other.
- **Item 11:** the branch `pr-reproducible-image-code-rebased` of `julia-reproducible-images` is on
  the master of 2026-12-15. The three commits of the pull request were not enough: the table of the
  functions also had the order of the addresses. A fourth commit (`df011bf919`) sorts it by name.
  Now each text object of two builds is equal (three comparisons). The data heap still differs.
- **Item 13:** upstream works on the part of LLVM now.
  [#63363](https://github.com/JuliaLang/julia/pull/63363) made the peak smaller (merged 2026-09-30).
  [#63531](https://github.com/JuliaLang/julia/pull/63531) is open: it frees the heap before LLVM
  compiles. No issue that is open names the whole peak.
- **Item 13, the measure (2026-12-15):** the workload is not the peak. After it, the process has only
  0.15 GB for DataFrames. The peak comes later, when Julia infers the whole program, makes its LLVM
  code and compiles it. The numbers are in [#65762](https://github.com/JuliaLang/julia/issues/65762).
  - In the old IDE build on Julia 1.13.4, the LLVM threads added 12 GiB, from 17.6 to 29.5 GiB. Since
    #63363 they add about 1 to 2 GB in the examples, so a newer Julia must lower that part.
  - The compiler server, which compiles in parts, needs 9.6 GiB for the same IDE, against 28 to 30 GiB.
  - `JULIA_HEAP_SIZE_HINT=2G` lowers the peak of the DataFrames image by about 1 GB at no cost. With 1G
    the peak is almost the same as with 2G, but the build takes 109 s in place of 73 s.
  - The free space in the GC heap is the same problem as item 14.
  - When Julia compiles packages one by one, the largest process of CairoMakie needs 3.2 to 3.3 GB.
  - #63531 does not build on Linux now. `jl_gc_release_heap_at_exit` reads one flag bit of each entry
    of `mallocarrays`, but the entries have two (`GC_MALLOCD_FLAGS`). With both bits it works.
- **Item 3:** the build id of a module is a random number, so each rebuild makes the packages above
  it stale. [#63568](https://github.com/JuliaLang/julia/pull/63568) (open) makes the build id the
  checksum of the cache file. With item 11, a rebuild that gives the same content can then leave the
  packages above it valid. This covers a comment, but not a changed function body.

## What has no place upstream

- The server that holds the processes and starts the runs.

## Drafts that are ready to post

### Item 14: the GC heap

Not posted yet (2026-12-16). The script and each number were measured on the official builds.

**Title:** After much compilation, most of the GC heap is free space that stays in the process

````markdown
In a session that compiled much code, for example because it ran some tests, live objects fill only 16 to 40% of the GC heap. A full collection frees the other objects, but the process keeps the memory, because most pages still hold a few live objects.

This example runs one test file of DataFrames, which spends 98% of its time in compilation:

```bash
mkdir heap && cd heap
julia --project=. -e 'using Pkg; Pkg.add(["DataFrames", "CategoricalArrays"])'
cat > heap.jl <<'END'
using DataFrames
@time include(joinpath(pkgdir(DataFrames), "test", "data.jl"))

GC.gc()
println("live objects: ", Base.gc_live_bytes() / 2^20, " MB"); flush(stdout)
GC.enable_logging()
GC.gc()
END
julia --project=. heap.jl
```

The end of the output on 1.15.0-DEV.1290, with DataFrames 1.8.3:

```
  8.139718 seconds (81.69 M allocations: 4.779 GiB, 10.54% gc time, 97.98% compilation time: 2% of which was recompilation)
live objects: 61.64594268798828 MB

GC: pause 24.15ms. collected 2.367218MB. full recollect
Heap stats: bytes_mapped 384.09 MB, bytes_resident 384.09 MB,
heap_size 318.64 MB, heap_target 453.18 MB, Fragmentation 0.193
```

The size of the heap changes from run to run, but it is not a regression:

| | live objects | `heap_size` in several runs | live part |
| --- | --- | --- | --- |
| 1.12.7 | 61 MB | 272 to 287 MB | 21 to 22% |
| 1.14.0-beta2 | 61 MB | 290 to 354 MB | 17 to 21% |
| 1.15.0-DEV.1290 | 62 MB | 305 to 385 MB | 16 to 20% |

Empty pages that the GC keeps on purpose (#64040) are only 36 MB of this.

The free space grows with the amount of compiled code. This is the nightly again, with more test files of DataFrames in the same session:

| | live objects | `heap_size` | free space | private memory of the process |
| --- | --- | --- | --- | --- |
| package loaded | 17 MB | 31 MB | 14 MB | 132 MB |
| after 3 test files | 71 MB | 380 MB | 309 MB | 639 MB |
| after 14 test files | 498 MB | 1,241 MB | 743 MB | 2,077 MB |
| after all 29 test files | 669 MB | 1,735 MB | 1,066 MB | 2,918 MB |

Later allocations can use the free space, so this is not a leak. But it is a cost for each process. With agentic development, several coding agents work on one machine, and each keeps a warm session that waits most of the time. The free space in the GC heap is a third to a half of the private memory of such a session. Five sessions that each ran the whole suite of DataFrames would hold about 5 GB of memory that nothing uses.

`--heap-size-hint=100M` makes the heap smaller, 128 MB, but then the test file takes 16 s in place of 8 s.

Could the GC heap stay denser in this case, for example if objects that the compiler needs only for a short time had their own pages? Or is this a limit of a GC that does not move objects (#56819)?

Disclosure: I used a generative AI tool (Claude) for the measurements and this text.
````

### Item 15: the tests that an edit can reach

Not posted yet (2026-12-16).

**Title:** Test: tell which testsets an edit can reach

````markdown
After a small edit, Julia does not tell which tests can change their result. A developer runs the whole test suite, which is often slow, or guesses from the names of the files. With agentic development this is a large part of each cycle: a coding agent makes many small edits, and after each one it waits for the whole suite or runs too few tests.

Most edits reach only a few tests. The suite of DataFrames 1.8.3 has 577 testsets and takes 11 minutes. I recorded which lines of the package each testset runs (the script is at the end), and then ran only the testsets that reach one function:

| edited function | testsets that reach it | time of only these, in a new session |
| --- | --- | --- |
| `flatten` | 4 | 8 s |
| `unstack` | 19 | 17 s |
| `dropmissing` | 8 | 40 s |
| `innerjoin` | 31 | 3 min |
| all | 577 | 11 min |

I also looked at the last 100 commits that changed a function of the package. For the lines of each commit that are still in the release, I counted the testsets that reach the changed functions. The median commit reaches 22 testsets, 4% of them. Only 8 commits reach more than half.

Line coverage can give this record today, but it only sees lines that ran. It misses an edit that adds a method or changes a constant. Julia already tracks these edits for the code that it compiled:

```julia
const limit = 10
weight(x) = 1
check(x) = weight(x) < limit

# is the compiled code of check(::Int) still valid?
valid() = only(Base.specializations(only(methods(check)))).cache.max_world == typemax(UInt)

check(1);  println(valid())      # true
other(x) = 2
println(valid())                 # true
weight(x::Int) = 2
println(valid())                 # false: the new method takes over the call
check(1);  println(valid())      # true: compiled again
const limit = 20
println(valid())                 # false: the constant changed
```

The missing part is which compiled code each testset called. I found no option that records it. `--trace-dispatch` writes a call only the first time in a process, so a second testset that makes the same call leaves no trace.

With this record, an edit reaches a testset if it makes code invalid that the testset called. Could `Test` keep the record, and list the testsets that the edits in a session can reach?

`Test` does not need to skip tests by itself. A test can also depend on a file, on the clock or on the state that another test left, so the developer, the agent or the test runner must decide. #33672 and #59437 fit well here, because they run only selected testsets.

<details>
<summary>The script that counts the testsets for each function</summary>

```bash
mkdir reach && cd reach
julia --project=. -e 'using Pkg; Pkg.add(["DataFrames", "CategoricalArrays", "Combinatorics", "Compat", "DataAPI", "DataStructures", "DataValues", "Dates", "InlineStrings", "IteratorInterfaceExtensions", "Logging", "Markdown", "OffsetArrays", "PooledArrays", "Random", "ShiftedArrays", "SortingAlgorithms", "SparseArrays", "StableRNGs", "Statistics", "TableTraits", "Tables", "Test", "Unicode", "Unitful"])'
src=$(julia --project=. -e 'using DataFrames; print(joinpath(pkgdir(DataFrames), "src"))')
julia --project=. --code-coverage=@$src reach.jl    # 10 minutes
```

```julia
# reach.jl
using DataFrames, Dates, InlineStrings, Random, Test    # as the runtests.jl of DataFrames

const reached = Set{String}[]    # for each testset, the lines of DataFrames that it ran

function covered_lines()
    file = tempname() * ".info"
    ccall(:jl_write_coverage_data, Cvoid, (Cstring,), file)
    lines = Set{String}()
    path = ""
    for line in eachline(file)
        startswith(line, "SF:") && (path = line[4:end])
        data = match(r"^DA:(\d+),[1-9]", line)
        data === nothing || push!(lines, "$path:$(data[1])")
    end
    return lines
end

# `include` calls this for each expression of a test file
function record(expr)
    if Meta.isexpr(expr, :module)
        return Expr(:module, expr.args[1:2]..., Expr(:block, map(record, expr.args[3].args)...))
    elseif Meta.isexpr(expr, :macrocall) && expr.args[1] === Symbol("@testset")
        return quote
            ccall(:jl_clear_coverage_data, Cvoid, ())
            $expr
            push!(Main.reached, Main.covered_lines())
        end
    end
    return expr
end

tests = joinpath(pkgdir(DataFrames), "test")
for name in eachmatch(r"\"(\w+\.jl)\"", read(joinpath(tests, "runtests.jl"), String))
    include(record, joinpath(tests, name[1]))
end

for edited in (flatten, unstack, dropmissing, innerjoin)
    lines = Set(join(functionloc(method), ":") for method in methods(edited))
    println(edited, ": ", count(!isdisjoint(lines), reached), " of ", length(reached), " testsets")
end
```

</details>

Disclosure: I used a generative AI tool (Claude) for the measurements and this text.
````
