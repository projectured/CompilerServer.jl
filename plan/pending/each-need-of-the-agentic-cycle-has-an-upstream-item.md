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
| 4 | Sessions of a large program share their memory, also when the code differs a little | Julia | issue to post | the draft is at the end of this file, not posted |
| 5 | A clean process starts from a loaded and compiled state (`fork`, in a limited form) | Julia | issue to post | the draft is at the end of this file, not posted; post it after item 4 |
| 6 | The compiled code of a session survives the end of the session | Julia | issue to post | the draft is at the end of this file, not posted; [#65489](https://github.com/JuliaLang/julia/pull/65489) and [#65672](https://github.com/JuliaLang/julia/pull/65672) cover a part |
| 7 | Worktrees share the object cache of the JIT, and an edit does not empty a part of it | Julia | issue to post | the draft is at the end of this file, not posted |
| 8 | A changed macro reaches the code that used it | Revise | [Revise #1173](https://github.com/timholy/Revise.jl/issues/1173), [#1174](https://github.com/timholy/Revise.jl/issues/1174) | both posted 2026-12-16; computed constants are refused ([#1163](https://github.com/timholy/Revise.jl/pull/1163), [#1168](https://github.com/timholy/Revise.jl/pull/1168)) |
| 9 | The code of replaced methods is freed | Julia | [#14495](https://github.com/JuliaLang/julia/issues/14495) | open since 2015, not ours |
| 10 | Exceptions stay fast in a long session | Julia | [#65482](https://github.com/JuliaLang/julia/issues/65482) | open; [#62395](https://github.com/JuliaLang/julia/pull/62395) closes it |
| 11 | Two builds of the same sources give the same image | Julia | [#63149](https://github.com/JuliaLang/julia/issues/63149), [#63150](https://github.com/JuliaLang/julia/pull/63150) | rebased, with a fourth commit; pushed 2026-12-15, the CI is green |
| 12 | A full collection does not write to the whole heap (`GC.freeze`) | Julia | comment on [#56646](https://github.com/JuliaLang/julia/issues/56646) | that issue is closed; needed only with item 5 |
| 13 | The peak of the memory is low when Julia compiles a package or writes a system image | Julia | [#65762](https://github.com/JuliaLang/julia/issues/65762) | posted 2026-12-16 |
| 14 | The GC heap stays small after much compilation | Julia | [#65763](https://github.com/JuliaLang/julia/issues/65763) | posted 2026-12-16 |
| 15 | An edit tells which tests it can reach, and only those run | Julia, the standard library Test | [#65764](https://github.com/JuliaLang/julia/issues/65764) | posted 2026-12-16 |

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
  branch and the edit is in another worktree. This needs no upstream item, because Revise 3.18.0 does
  it: when `Pkg.develop` gives a loaded package another folder, Revise evaluates only the methods that
  differ. The test was good with a new file, a removed method, a changed struct and two packages at
  once (1.14.0-beta2 and the nightly). In a session of CairoMakie, the switch of GeometryBasics to
  another worktree took 1.0 s in Revise. Revise learns of the switch from a watch of the manifest.
  A child of `fork` does not have the watch of its parent, so it must make the switch in another way.
  That case is not tested.
- The code of tests needs a low optimization level. This needs no upstream item: one line in the test
  module, `Base.Experimental.@optlevel 0`, is enough when the JIT compiles the tests. A test function
  with 400 checks then takes 2.5 to 2.9 s in place of 5.7 s for its first call (1.14.0-beta2 and the
  nightly). Julia ignores the line when it writes the code into an image. Our Julia branch changes
  that, and it lowered the large edit from about 19 to 15 s. A child of `fork` that compiles with the
  JIT does not need this change, but that case is not measured.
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
- **Item 4, the measure with CairoMakie (2026-12-16):** the edit is not the problem. Each session
  loads CairoMakie and saves one plot. The table gives the sum of Pss.

  | | 1.14.0-beta2 | nightly 1.15.0-DEV.1290 |
  | --- | --- | --- |
  | one session | 757 MB | 823 MB |
  | four sessions, one checkout | 2,244 MB | 2,351 MB |
  | four sessions, four checkouts, each with a line in GeometryBasics | 2,379 MB | 2,475 MB |
  | one loaded session and three idle children of `fork` | 776 MB | 860 MB |

  - We expected that an edit in a low-level package stops the sharing. It adds only 5 %, because
    sessions that load the same files also share little.
  - On the nightly, each session copies 212 of the 294 MB that it uses from the package images. Only
    the system image has a preferred address. A preferred address for package images alone saves 2 MB,
    and fixed addresses for all images save 12 MB. The other pages have a pointer to a type, a method
    instance, a symbol or a function that gets its address when the process runs.
  - The same edit with Revise in one open session adds about 50 MB on the nightly and 30 MB on the beta.
  - A child of `fork` crashes on a stock Julia when it makes a plot, so only idle children are measured.
- **Item 5, where `fork` wins:** the memory of a child depends on the effect of the edit, not on the
  size of the program. The child also does not build or load the packages again. Three limits:
  - The effect of an edit can be large, for example a changed struct or a small inlined function.
    Item 1 makes it smaller.
  - A full collection in the child writes to the shared pages. Item 12 prevents this.
  - `fork` is not the only solution. If Julia wrote only the changed code to a small new image on top
    of the old one (a solution of item 3), the old files would stay shared. This also works on Windows
    and after the process ends, but it does not share the heap and the JIT code.
- **Item 5, the measure with CairoMakie (2026-12-16):** one parent and three children on our Julia
  branch, against four sessions on 1.14.0-beta2. Each process saves a plot. An edited function is
  `widths`, `maximum` or `minimum` of a `Rect` in GeometryBasics, and the plot calls each of them
  several hundred times. The table gives the sum of Pss and the time until the plot is saved.

  | | four sessions | parent and children | the same, with a frozen GC heap |
  | --- | --- | --- | --- |
  | same code | 2,241 MB, 2 s | 1,216 MB, 0.05 s | 924 MB, 0.05 s |
  | three different edits | 2,360 MB, about 70 s | 1,756 MB, 1.6 to 2.5 s | 1,480 MB, 1.6 to 2.4 s |

  - So the edit costs memory also in a child, about 180 MB for each of these edits. A child with an edit
    that its plot does not use costs almost the same as a child with no edit.
  - The time with an edit in normal sessions was 65, 66, 71, 72 and 110 s. Other jobs ran at that time.
  - A child is ready 6 to 15 ms after the start of `fork`, with its threads.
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
- **Item 14, the measure with a package (2026-12-16):** [#65763](https://github.com/JuliaLang/julia/issues/65763) uses the test file `data.jl` of
  DataFrames in place of artificial code. On the nightly, the heap has 305 to 385 MB in seven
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
    1,066 MB free in a heap of 1,735 MB, after 322 s of compilation. Our own project, with its tests in
    one session on our Julia 1.14:

    | After the tests of | Compile time | Live objects | Heap | Free | Private memory |
    | --- | --- | --- | --- | --- | --- |
    | the kernel | 247 s | 200 MB | 601 MB | 401 MB | 1,808 MB |
    | and JSON | 374 s | 283 MB | 749 MB | 466 MB | 2,197 MB |
    | and the platform | 1,914 s | 1,066 MB | 1,960 MB | 894 MB | 5,175 MB |

  - The rest of the private memory is mostly free room of other allocators. After the platform tests,
    4,817 MB are private: 1,937 MB in the GC heap with 1,068 MB live, 2,040 MB free in `malloc`, 724 MB
    in use in `malloc`, and about 100 MB of the system image. One call of `malloc_trim(0)` gives 1,191 MB
    back. Julia calls it after a full collection only when the peak of the memory grew by 25 %.
  - The nightly puts the large objects in mimalloc (#60568). With the whole suite of DataFrames,
    `malloc` has 518 MB free on 1.14.0-beta2 and 7 MB on the nightly. But the total is not smaller,
    2,870 MB against 3,341 MB: mimalloc has about 400 MB free, and the GC heap is larger.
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
- **Item 6, one lookup for each function is too slow:** a prototype in
  [#64480](https://github.com/JuliaLang/julia/pull/64480) kept each result of inference in the object
  cache. A rebuild went from 9 to 38 s, because a lookup took about 1 ms and the inference of one code
  instance about 30 µs. So the results must load as a whole, as our file of changes does.
- **Item 6, the measure (2026-12-16):** the test file `data.jl` of DataFrames takes 25 s in a first
  process, 8 s in the next one, and 1 to 2 s again in the same session (nightly). The object cache has
  every function in the next process, so the rest is mostly inference. #65672 was not measured.
  - The text of November asked for one mechanism: a package image that carries a new body for a method
    of another image. It is not in the new draft, because it is a solution and not the problem. Our
    file of changes needs it only if upstream does not save the code of a session itself.
  - The scale with our own project, the tests of the kernel, JSON and the platform on our Julia 1.14:

    | Process | Compile time | Hits | Misses |
    | --- | --- | --- | --- |
    | first | 1,996 s | 16,739 | 48,161 |
    | next, object cache of 512 MB (the default) | 2,070 s | | |
    | the same tests again in that process | 184 s | | |
    | next, object cache of 8 GB | 602 s | 64,784 | 26 |

    The code needs 650 MB in the cache. With the default size, the next process gets almost nothing from
    it. A second first process, with more other load on the machine, needed 2,969 s.
- **Item 7, the measure (2026-12-16):** the key of the object cache is a hash of the LLVM module, and
  the module has the path and the line numbers of the source. With the test file `data.jl` of DataFrames
  on the nightly, a process with a full cache takes 8 s. A comment line at the top of one source file
  gives 228 misses in 1,620 lookups and 13 s. An identical copy in another folder gives 519 misses and
  20 s. Without the cache it takes 26 s. An edit that moves no line gives no miss in other functions.
  - [#64480](https://github.com/JuliaLang/julia/pull/64480) uses the cache for package images. It
    removes the path of the depot from the debug information, but not the line numbers.
- **Item 8, the test (2026-12-16):** Revise 3.18.0 on 1.12.7, 1.14.0-beta2 and the nightly.

    | An edit of | The functions that use it |
    | --- | --- |
    | a constant that a function reads | get the new value |
    | a constant from which another constant is computed | keep the old value |
    | a macro, or a function that the macro calls | keep the old expansion |
    | a function that a generated function calls | keep the old code |

  - Revise gives no message in the last three cases. `revise(MyModule)` corrects all of them, but it
    costs about as much as a restart for DataFrames, and there it stops with an error
    ([Revise #1174](https://github.com/timholy/Revise.jl/issues/1174): an `include` inside an `if` block).
  - The maintainer wrote on 2026-12-05 that he does not want to track how data depends on code. So the
    draft asks only for the macros.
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

### Item 4: the memory of many sessions

Not posted yet (2026-12-16).

**Title:** Each further session of a large program needs about 500 MB of its own, even when it loads the same files

````markdown
Two sessions that load the same large program share only a small part of their memory. This sets a limit to the number of coding agents that can work on one machine, because each agent has at least one session of its own.

This script starts one session of CairoMakie, then four at the same time, and adds up their proportional set size (Pss), which counts a shared page only once:

```bash
mkdir sessions && cd sessions
julia --project=. -e 'using Pkg; Pkg.add("CairoMakie")'
cat > session.jl <<'END'
using CairoMakie
save("plot-$(getpid()).png", scatter(1:10, rand(10)))
GC.gc()
sleep(20)    # until all sessions are ready
println(match(r"Pss:\s+(\d+)", read("/proc/self/smaps_rollup", String))[1])
sleep(5)     # until all sessions printed their number
END
for n in 1 4; do
    for i in $(seq $n); do julia --project=. session.jl & done |
        awk -v n=$n '{ s += $1 } END { print n, "sessions:", int(s / 1024), "MB" }'
done
```

With CairoMakie 0.15.17 on Linux:

| | 1.14.0-beta2 | 1.15.0-DEV.1290 |
| --- | --- | --- |
| one session | 727 MB | 802 MB |
| four sessions, the same files | 2,230 MB | 2,351 MB |
| four sessions, each with another one-line edit in GeometryBasics | 2,379 MB | 2,475 MB |

So a further session costs about 500 MB, and it makes little difference if the sessions run the same code or slightly different code. On the nightly, the 500 MB are:

| | |
| --- | --- |
| anonymous memory of the process | 219 MB |
| pages of the package images that the loader wrote to | 212 MB |
| pages of the system image that the process wrote to | 64 MB |

#64840 made most of the system image shareable. A fixed address for the package images alone would not do the same for them. I compared their pages in memory with the files: 210 of the 212 MB are pages that have a pointer into the same image, but almost all of them also have a pointer to the system image, or to a type, a method instance, a symbol or a function that gets its address when the process runs. With fixed addresses for all images, only 12 MB of the 212 MB would stay shared.

A system image with CairoMakie inside shares more, but it takes minutes and much memory to build (#65762), and each edit makes it stale.

Is there a plan to let sessions share the state after the load? The most direct way on Linux is that one process loads the program, and the sessions start as its children with `fork`. As a test of the limit, I forked an idle session three times: the four processes together have 860 MB, against 2,351 MB. This is not usable now, because Julia does not support `fork`, and a child crashes when it makes a plot. In #63152 the question was for a good reason to support it, and this would be mine. A limited form would be enough: the parent has one thread and only loads code. But another way to share the loaded state would solve the problem as well.

Disclosure: I used a generative AI tool (Claude) for the measurements and this text.
````

### Item 5: a limited form of fork

Not posted yet (2026-12-16). Post it after item 4, and then add the number of that issue to the first paragraph.

**Title:** Feature request: a limited `fork`, to start clean sessions from a process that already loaded the program

`````markdown
A coding agent makes a small edit, runs something in a clean process, and does this many times in an hour, often in several worktrees at once. Each run loads the same large program again. After an edit in a low-level package, it first precompiles that package and every package above it (#65735). With `fork`, one process could load the program once, and each run could start as its child: with all the compiled code, and with shared memory for everything that the run does not change.

General support for `fork` was declined in #8295, and in #63152 the question was for a good reason to support it. This is my reason, and I only ask for a limited form.

I tried it with CairoMakie and a prototype. There are four processes, and each one saves a plot. In the last two rows, three of them have a one-line edit of `widths`, `maximum` or `minimum` of a `Rect` in GeometryBasics:

| | four sessions, 1.14.0-beta2 | one session and three children, prototype on 1.14 |
| --- | --- | --- |
| same code: until the plot is saved | 2 s | 0.05 s |
| same code: memory of all four (sum of Pss) | 2,241 MB | 1,216 MB |
| edited code: until the plot is saved | about 70 s | 1.6 to 2.5 s |
| edited code: memory of all four (sum of Pss) | 2,360 MB | 1,756 MB |

A child applies its edit with `eval`, as Revise does. One long session with Revise is as fast, but there the runs share their state and have to wait for each other.

Without changes in Julia, a child can run code that is already compiled, but it is not safe to compile in it. In this script, the parent and its child each compile 300 functions and check the results:

```julia
work(n) = all(k -> Base.invokelatest(eval(:(x -> x + $(1000n + k))), 1) == 1 + 1000n + k, 1:300)

function main()
    work(1)
    pid = ccall(:fork, Cint, ())
    ok = try work(pid == 0 ? 2 : 3) catch; false end
    pid == 0 && ccall(:_exit, Cvoid, (Cint,), ok ? 0 : 1)
    status = Ref{Cint}()
    ccall(:waitpid, Cint, (Cint, Ptr{Cint}, Cint), pid, status, 0)
    println("parent: ", ok ? "correct" : "wrong", ", child: ", status[] == 0 ? "correct" : "wrong")
end
main()
```

I ran it 40 times with `JULIA_OBJCACHE=0 julia -t1,0 --gcthreads=1 fork.jl` on Linux x86_64:

| | 1.14.0-beta2 | 1.15.0-DEV.1290 |
| --- | --- | --- |
| both correct | 0 | 22 |
| child wrong | 39 | 10 |
| parent wrong | 0 | 8 |
| both wrong | 1 | 0 |

On 1.14.0-beta2, the child still writes its machine code through the `/proc/self/mem` file of its parent. On the nightly, both processes write their machine code into the same shared memory file. The child also shares the files of the event loop with its parent, it has the same random numbers as its siblings, and it has no way to start threads.

The limited form that I have in mind:

- It works on Linux only, and the documentation says so.
- The parent has one Julia thread and one GC thread. It only loads packages, compiles code and forks. Otherwise the call gives an error.
- The child first gets its own event loop, signal handling, JIT memory and random seeds. Then it can start its threads, and from there it is a normal session.

The prototype does this for 1.14 in [212 lines](https://github.com/levy/julia/commit/c5bf1d88c4e351b7066e0e5e4fdfd0479ce9fd8c). In a stress test, 1,000 of 1,000 children ran tasks on four threads without an error. There are three open points:

- It does not cover the shared memory file that the JIT uses on master. That needs another solution.
- The parent still has a few threads that do not run Julia code, for example for signals and OpenBLAS. A lock that one of them holds at the moment of the `fork` stays locked in the child.
- A full collection in a child writes to pages that it shares with the parent. With a function like `gc.freeze()` of CPython (see my comment in #56646), the 1,216 MB become 924 MB, and the 1,756 MB become 1,480 MB.

Would such a limited form be acceptable, with a test for it in CI? Or is there a better way to start a clean session from a program that is already loaded?

Disclosure: I used a generative AI tool (Claude) for the prototype, the measurements and this text.
`````

### Item 6: the code that a process compiled

Not posted yet (2026-12-16).

**Title:** Each new process infers again the code that an earlier process already compiled

````markdown
When a Julia process ends, the object cache of the JIT (#61527) keeps the machine code that it compiled. But the next process runs type inference again for all of this code, also when nothing changed.

With agentic development this cost comes back all the time. A coding agent starts a new process for each small script and for many test runs. Its warm sessions also end, for example after a crash or after an edit that Revise can not apply.

This example runs one test file of DataFrames in two processes:

```bash
mkdir again && cd again
export JULIA_OBJCACHE_PATH=$PWD/objcache    # starts empty
julia --project=. -e 'using Pkg; Pkg.add(["DataFrames", "CategoricalArrays"])'
cat > tests.jl <<'END'
using DataFrames
for n in 1:parse(Int, ARGS[1])
    @time include(joinpath(pkgdir(DataFrames), "test", "data.jl"))
end
END
julia --project=. tests.jl 1    # the first process
julia --project=. tests.jl 3    # the next process, three times the same file
```

The times of the test file:

| | 1.14.0-beta2 | 1.15.0-DEV.1290 |
| --- | --- | --- |
| first process, the object cache is empty | 30 s | 25 s |
| next process | 9 s | 8 s |
| the same file again in that process | 2.4 s, then 1.1 s | 2.2 s, then 1.1 s |

In the next process, the object cache has the machine code of every function: 1,620 hits and no miss on the nightly. A profile of the main thread shows where the 8 s go:

| | part of the time |
| --- | --- |
| type inference and the Julia optimizer | 70% |
| garbage collection | 10% |
| link the machine code | 10% |
| make the LLVM IR, which is the key of the cache | 8% |
| run the tests | 2% |

Most of this code does not belong to the test file. 1,366 of the 1,594 compiled signatures name only types and functions of Base and of packages.

The cost grows with the code that a process uses. This is the whole test suite of DataFrames in one process, on the nightly:

| | whole suite | part of it that is compilation |
| --- | --- | --- |
| first process, the object cache is empty | 824 s | 576 s |
| next process | 444 s | 188 s |

So with one test file and with the whole suite, the next process still pays about a third of the compilation of the first one. For the whole suite this is 3 minutes in each new process, with nothing changed.

For larger programs this becomes long. Three test suites of an application of ours, on a build of the 1.14 branch, need about 2,000 s of compilation in the first process and 600 s in the next one. This is only so with a larger `JULIA_OBJCACHE_CAPACITY`. The code needs 650 MB in the object cache, and with the default of 512 MB the next process needs the full 2,000 s again, because most entries are evicted before it reads them.

#65672 helps one part of this: it keeps the package code for a script that runs again. It does not cover the functions of the script itself or a session, and it starts again when a package changes. For an agent, new scripts, sessions and packages that change are the normal case.

#64480 describes a test that kept the results of inference in the object cache, with one lookup for each function. It made a rebuild about four times slower, and the conclusion there is that a hit has to restore everything at once, as the load of an image does.

In #65735 the answer was that AOT caches are in work. Will they also keep the code that a normal process compiled, with the results of inference? If not, could a process write this code to an image when it ends, and could the next process load it and use the part that is still valid?

Disclosure: I used a generative AI tool (Claude) for the measurements and this text.
````

### Item 7: the key of the object cache

Not posted yet (2026-12-16).

**Title:** The object cache of the JIT misses unchanged code when a line moves or the checkout is in another folder

````markdown
The key of the object cache of the JIT (#61527) is a hash of the LLVM module, and the module contains the path and the line numbers of the source. So code that did not change misses the cache when a line is added above it, or when the same file is in another folder.

```bash
mkdir lines && cd lines
export JULIA_OBJCACHE_PATH=$PWD/objcache    # starts empty
export JULIA_OBJCACHE_LOG=$PWD/log          # prints the hits and misses at the end
cat > shapes.jl <<'END'
struct Circle; r::Float64; end
struct Square; a::Float64; end
area(c::Circle) = 3.14 * c.r^2
area(s::Square) = s.a^2
total(shapes) = sum(area, shapes)
largest(shapes) = sort(shapes; by = area)[end]
describe(shape) = string(typeof(shape), " of area ", area(shape))
shapes = [Circle(1), Square(2), Circle(3)]
println(total(shapes), ", ", describe(largest(shapes)))
END
run() { echo "$1:" $(julia "$2" 2>&1 | grep -E "cache (hit|miss)"); }
run "first process" shapes.jl
run "nothing changed" shapes.jl
{ echo "# a comment"; cat shapes.jl; } > new.jl && mv new.jl shapes.jl
run "a comment line on top" shapes.jl
mkdir copy && cp shapes.jl copy/
run "a copy in another folder" copy/shapes.jl
```

On 1.15.0-DEV.1290 (1.14.0-beta2 gives the same 5 misses):

```
first process: cache hit: 0 cache miss: 13
nothing changed: cache hit: 13 cache miss: 0
a comment line on top: cache hit: 8 cache miss: 5
a copy in another folder: cache hit: 8 cache miss: 5
```

With a real package, I ran the test file `data.jl` of DataFrames 1.8.3 in a new process each time, with a checkout of DataFrames as a development package. The times are for the test file only, without the precompilation of the package:

| nightly | time | cache misses |
| --- | --- | --- |
| nothing changed | 8 s | 0 of 1,620 |
| a comment line at the top of one source file | 13 s | 228 |
| an identical copy of the checkout in another folder | 20 s | 519 |
| no object cache | 26 s | |

With agentic development, this is the normal case. Almost every edit of a coding agent adds or removes a line, and each agent works in a git worktree of its own. So the cache helps least where new processes start most often.

#64480 wants to use the same cache for package images. It already names the files of a package without the path of the depot, but its text says that the code in a changed file still misses, because the line numbers move. #64958 removes another cause of misses, the set of functions that are compiled together. With it, the module of each function below a new line still changes.

Could the key leave out the path and the line numbers? For example, the debug information could use lines that are relative to the start of the method, and Julia could add the first line and the path when it loads the object file.

Disclosure: I used a generative AI tool (Claude) for the measurements and this text.
````
