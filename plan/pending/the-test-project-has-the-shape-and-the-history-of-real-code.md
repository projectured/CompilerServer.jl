# The test project has the shape and the history of real code

> **Status (2026-12-04): done. Steps 1 to 10 are done.** The owner asked for the plan on 2026-12-03: "Yes,
> write the plan". After the report of the plan, the owner wrote: "Meanwhile we go on with the
> compiler stuff". The session reads these words as the word to start, and the owner gave no
> separate word on a proposed decision. A proposal of the session is marked as a proposal.
> Each number names what was measured, when, and on which code.
> The work is on the branch `realistic-test-project`, in the worktree
> `CompilerServer.jl-realistic-test-project`. Nothing is pushed.

## The problem

The incremental compiler of this package needs a test project for its own development cycle.
Two projects exist, and each one fails in one way.

- **projectured is real code, and a run on it is slow.** A load of its 124 packages from text
  takes about 200 s. A first build by the command of this package takes about 28 minutes in a
  job of 30 GB. So a change of the compiler gets its numbers after about an hour.
- **The generated project of `bench/generate.jl` is fast, and its code is flat.** It is three
  packages, and each file holds copies of one small unit. A unit calls no other unit. An edit
  of the body of a leaf function gives 12 new parts there. One edit in the kernel of
  projectured ends 14,424 pieces of machine code. The project has no history: the harness
  applies one edit to the base and takes it back.

So a change of the compiler that looks good on the generated project can be slow or wrong on
real code, and the test on real code comes too late.

## What the owner decided (2026-12-03)

- "I think we should work with a test project which is smaller, not trivial but makes the
  development cycle of the incremental compiler faster than using projectured. For that we
  already has something, that something should cover the various edit use cases perhaps with a
  git history, etc. So we can quickly measure our changes to the compiler server."
- "Yes, we should make it more realistic but still faster than testing with projectured."
- The time limits ("Yes"):
  - for each change of the compiler: one edit step in less than 5 s, and the whole history in
    less than 5 minutes, on 4 cores with 4 GB;
  - before a land: a larger size of the same generator, in less than 30 minutes;
  - projectured only as the last check, and rarely.
- The peak memory of a compile, after the plan was written: "It doesn't matter how much he
  has, we should bring this down, incremental or not, the compilation peak should be much
  smaller to be able to run multiple tests, ides, etc. on the same machine". And: "Yes, add the
  peak memory tracking". The owner gave no number. The requirement is for a build of an
  executable and for a build of package binaries. Decision D16 below says what this plan
  tracks.

## What exists

| What | Where | What it is |
| --- | --- | --- |
| The generator | `bench/generate.jl` | three packages in a chain (`GenLow`, `GenMid`, `GenApp`) from a seed, in the sizes `small` (8 units in each file group) and `medium` (36); nine kinds of unit; a test file for each unit; an application with a session of use, frames, a stack trace and a C entry |
| The named edits | `bench/edits.jl` | 19 edits, each a rule on the text of fixed files and fixed names |
| The harness | `bench/run.jl`, `guard.jl`, `measures.jl`, `table.jl`, `report.jl` | a git repository with two commits; each edit and its taking back; new worktrees; 2, 4 and 8 worktrees at the same time; each step against stock |
| The loaded cycle | `bench/reactive.jl` | one process keeps the packages loaded, applies each edit, runs the workload and gives the store the new parts |
| The edit cases | `test/fixtures/r1_cases`, `test/gates/cases.jl` | 57 small modules, each before and after one hard edit; the last recorded run (2026-11-29): 44 applied, 13 refused, no fault |
| The replay | `test/gates/replay.jl` | applies the last N commits of a repository one after the other and compares the program with a fresh load |

The generated project at seed 1 (counted 2026-12-03, package `a5a8ff0`): `small` is 12 source
files with 1,735 lines, and `medium` is 12 source files with 7,111 lines. A new process runs
the workload with its compile in 1.6 s (`small`) and 6.1 s (`medium`).

What names the present shape, outside the generator and the edits (searched 2026-12-03):

- `src/` and `test/runtests.jl` do not use the generated project.
- Four gates use it: `changes.jl`, `executable.jl`, `fork_image.jl`, `project_run.jl`. They
  name the three packages, the files `part1.jl` and `part3.jl`, the function `leaf1`, the text
  of the C entry, the last `end` of a module file, the prefix `Gen` of a module, and the lines
  that the application prints.
- In `bench/`: `run.jl`, `reactive.jl`, `fork_image.jl`, `changes_base.jl`, `phases.jl`,
  `against_stock.jl`, `run_tests.jl`, and the text of `measures.jl`. `guard.jl` names one edit,
  "a comment".
- In `docs/`: `probe/first_call.jl`, `probe/pg_explore.jl`, `probe/pg_probe.jl`,
  `probe/pg_owner.jl`, `probe/pg_small.sh`, `probe/pg_design.sh`, and the three scripts and the
  README of `probes/changes`.

## The shape of real code, measured

Each number is from 2026-12-03, on projectured-julia `f067d2a50`, unless the line says more.

**The source, from its syntax trees, with no load.** The folder `source` of projectured against
the generated project at the size `medium`. A method is counted by the last part of its
function name.

| | projectured | The generated project |
| --- | --- | --- |
| Files, lines | 925 files, 255,395 lines | 12 files, 7,111 lines |
| Top-level forms | 23,160 | 3,883 |
| Methods | 15,540, which is 67 % | 3,143, which is 81 % |
| `using` and `import` lines | 1,869, which is 8 % | 3 |
| Calls of a macro as a form | 1,625, which is 7 %; four macros that define things give 1,354 of them | 1 |
| `struct` definitions | 889 | 288 |
| `include` lines, `export` lines | 800 and 704 | 9 and 0 |
| Constants that code computes | 721 | 328 |
| Function names with one method | 8,473 of 9,810, which is 86 % | 8 of 945 |
| The widest function | 382 methods; 7 names have 100 or more, and 83 have 10 to 99 | 11 methods |
| Methods with keyword arguments | 1,796, which is 12 % | 217, which is 7 % |
| Forms with a docstring | 4,247, which is 18 % | 108, which is 3 % |
| Arrow functions | 4,486 | 544 |
| Macro definitions | 33 | 108 |
| Packages | 81, and 41 test packages; the longest chain is 10; a package has 7.2 direct dependencies in the mean; 117 packages are above the kernel | 3 in a chain |

**The history.** The last 400 commits that change a file under `source`, with no merge commit.
A form is compared before and after the commit with no line number.

| In one commit | Median | 75 % | 90 % | Largest |
| --- | --- | --- | --- | --- |
| Changed forms | 10 | 24 | 44 | 473 |
| Changed files | 2 | 5 | 8 | 94 |
| Changed folders of a package slice | 1 | 2 | 4 | 42 |

| Kind of edit | Forms in the 400 commits | Commits that hold one |
| --- | --- | --- |
| A new method | 3,173 | 318 |
| A method with a changed body | 1,975 | 333 |
| A method that leaves | 1,388 | 196 |
| A new `export`, `using` or `import` line; one that leaves | 479; 310 | 179; 145 |
| A call of a macro as a form: changed; new; one that leaves | 187; 175; 52 | 100; 53; 19 |
| A constant: new; changed; one that leaves | 168; 44; 25 | 83; 36; 15 |
| A type: new; changed; one that leaves | 110; 42; 18 | 54; 36; 13 |
| Only a docstring changes | 225 | 48 at most for one kind |
| A new file; a new `include` line | 59; 58 | 40; 41 |
| A function with no method: new | 44 | 24 |
| A macro definition: changed; new | 4; 2 | 3; 2 |
| Other code at the top level, such as a loop: new | 4 | 3 |
| A file with a new name; a file that leaves | 3; 2 | 3; 2 |

**How far an edit reaches.** From the test of 21 commits that change only function bodies, on
Julia 1.15.0-DEV.911, in a process that loaded projectured and ran 196 fast test parts.

- 3 commits end no code. 15 commits end the typed code of 0 to 171 callers. Two commits end
  520 and 1,643. One edit of two kernel functions ends 41,164 callers, up to 50 calls above the
  functions, and 14,424 of them had machine code.
- A caller with new typed code is at the first or the second call above the edit.
- An edit of a function with keyword arguments gives new typed code in 57 of 171 callers,
  because Julia copies that body into each caller.

Step 1 measured the share of all compiled functions that an edit ends; the numbers are at
step 1. The three counts are the tools `bench/shape.jl`, `bench/history_mix.jl` and
`bench/reach.jl`.

## What the time limits can not hold today

The limit "the whole history in less than 5 minutes" does not fit a build of an executable.
On the size `small`, the gate of the project run measured on 2026-12-01: the first build
257.7 s, a whole image from the image of before 21.7 s, and a small file of changes 2.4 s to
2.7 s for the whole command. The four checks of the package took about 28 minutes together, in
a job with 6 cores and 12.9 GB.

So the run for each change can not hold a first build of an executable. Proposed decision PD9
says what each of the two runs holds.

## Proposed decisions

These are proposals of the session.

- **PD1. One generator, and its project is a value.** The generator makes a model first: the
  packages, their files, and each top-level form with its kind and its parameters. It prints
  the files from the model. An edit is a function from a model to a model. So an edit names no
  text of a fixed file, edits go one on top of the other, and each commit of a history is a
  valid program. No second generator stays beside it.
- **PD2. The packages have roles, in a graph.** One low package under all others (`GenLow`),
  one or two middle packages (`GenMid`), part packages (`GenPart1`, `GenPart2`, …), and one
  application above all (`GenApp`). A part depends on the low package, on a middle package,
  and on 0 to 2 parts before it. Each package has a test package.
- **PD3. The low package holds what all code calls.**
  - A few wide functions with a fallback method. Each package adds a method for each of its
    types.
  - A macro that defines a type with its constructor, its methods of two wide functions, its
    docstring and its entry in a table. The macro calls helper functions when it expands.
  - Small helper functions that callers inline, and a walk over a tree of nodes that goes
    through the wide functions. A few helpers get many callers, and most get few.
- **PD4. The nine kinds of unit of today stay**, because they are the kinds of code that
  matter for the parts: types, generic functions, chains of inlined functions, closures,
  keyword arguments, generated functions, macros, constants, and methods for a package below.
  New in each package: types by the macro of the low package, methods of the wide functions,
  and functions that call into the layers below.
- **PD5. Top-level code that runs.** A table that each package fills at its load, a loop that
  defines functions with `@eval`, a loop that exports names, and `export`, `using` and
  `import` lines in the ratio of the measure.
- **PD6. The tests are parts.** A test package has parts, and each part tests one group of
  units of its package. So one part uses a small share of the code. The generator computes
  each expected value from the model, for each commit.
- **PD7. The history is generated.** From the seed, the generator makes N commits on `main`.
  - The count of edits in a commit, and the count of its files and packages, follow the
    measured numbers: a median of 10 changed forms in 2 files of 1 package.
  - The kind of each edit follows the measured ratio of the kinds.
  - Each kind of the list of step 5 is in the history at least one time, also a rare one.
  - Some commits take back the commit before them.
  - A file beside the sources lists the edits of each commit, and the commit message names
    their kinds.
- **PD8. "Realistic" is a measure, not a claim.** Three tools give the same numbers for a real
  project and for the generated one: the shape of the source, the mix of the history, and how
  far an edit reaches. The goals are in the table below. A change of the generator must keep
  them.
- **PD9. Two runs, and what each one holds.**
  - **For each change of the compiler:** the size `small`, with the two ways that need no
    image. The first way applies each commit in a loaded process and compares the program
    with a fresh load. The second way is the loaded cycle: apply, workload, new parts. The
    limits: each step in less than 5 s, the whole run in less than 5 minutes with the
    generation and the first load, on 4 cores with 4 GB.
  - **Before a land:** the size `medium`, with the same two ways, the package files against
    stock, and the builds of the executable. The limit is 30 minutes. If the builds of the
    executable do not fit, they run on the first commits that fit, and the report says how
    many.
  - A commit that the apply refuses costs a new load of the project. The report counts these
    commits.
- **PD10. The generator writes a description of the project,** and each tool reads it: the
  packages in load order with their roles, the application and its entry, the workload, the
  test packages with their parts, and the functions that a gate can edit. No file outside the
  generator names a unit, a file or a package of the project. The names `GenLow`, `GenMid` and
  `GenApp` stay for the three roles that exist today.
- **PD11. The same seed gives the same files on each Julia.** The generator uses a small
  random number generator of its own. The streams of the `Random` library can differ between
  two versions of Julia, and the project is generated on more than one.
- **PD12. The 57 edit cases stay as they are.** They hold one hard edit each, in a form that a
  history can not hold. The replay runs on the generated repository with no change.
- **PD13. A run reports each commit.** One row for each commit and each way: the kinds of its
  edits, the outcome (applied, refused, a fault), the way that the build took, equal to a fresh
  load or not, the time, the new and the kept parts, the functions that LLVM compiled, and the
  peak memory. A summary groups the rows by the kind of edit. A run compares itself with the
  stored record of the last accepted run.
- **PD14. The bounds of the guard are measured again.** The bounds of `guard.jl` belong to
  the project of today. One run on the new project gives the new values. The report names
  each bound that the new project does not meet. No bound gets wider with no word of the
  owner.
- **PD15. The generated project copies no code and no name of projectured.** It has the shape
  of real code. It is not a small projectured.

A decision of the owner (2026-12-03: "Yes, add the peak memory tracking"). How the plan does
it is a proposal of the session.

- **D16. Each run tracks the peak memory.**
  - Each row of a run (PD13) has two numbers: the largest resident size of the process of the
    step, and the largest memory of the job with each child process.
  - Each build of the run before a land reports the peak of each of its phases: the load of
    the project, the compile, the write of the image, the link. For the package files it
    reports the largest writer and the sum of the writers that run at the same time.
  - The report of a run starts with the peaks, beside the times.
  - The stored record of the last accepted run keeps each peak. The guard has a bound for
    each one (PD14). A run whose peak is above the record by more than the tolerance fails, in
    the same way as a run that is too slow.
  - The limit of 4 GB of the run for each change (PD9) is the limit of the whole job.

### The goals of the shape (proposal)

| Measure | projectured | Goal for the generated project |
| --- | --- | --- |
| The share of each kind of form that has 2 % or more in projectured | methods 67 %, `using` and `import` 8 %, macro calls 7 %, `struct` 4 %, `include` 3 %, computed constants 3 %, `export` 3 %, functions with no method 2 % | between half and double of the share of projectured |
| Function names with one method | 86 % | 70 % or more |
| The widest function | 382 methods | 30 or more at `small`, 100 or more at `medium` |
| Methods with keyword arguments | 12 % | 6 % to 20 % |
| Forms with a docstring | 18 % | 10 % to 30 % |
| The longest chain of packages | 10 of 81 | 5 or more at `small`, 7 or more at `medium` |
| Packages above the low package | 117 of 121 | all |
| Changed forms in a commit, median | 10 | 5 to 20 |
| The share of each kind of edit that has 2 % or more | the table of the history | between half and double |
| The largest share of the compiled functions that an edit of one function of the low package ends | 16.9 % | 8 % or more |
| The places whose edit ends more than 1 % of the compiled functions | 1.14 % of the places with code | 0.5 % to 2.5 % |
| The compiled functions that an edit of the median place ends | 7 | 4 to 14 |

## The steps

The steps are fixed. A step is done when its check passes. A fact that a step finds goes into
this file at the step.

The order of the work (2026-12-03): step 8 comes before step 7. Step 8 gives numbers on the
compiler for each commit of a history at once, and it needs only the description and the
history. Step 7 moves the four older checks of the package to the new project. Until step 7 is
done, the gates of the project run, of the executable and of the file of changes and the
harness `bench/run.jl` do not run on the generated project: they name files and functions of
the project of before. The unit tests of the package do not use the generated project.

- [x] **Step 1. The three measures are tools, and the goals are complete.**
  - `bench/shape.jl`: the shape of a source folder from its syntax trees.
  - `bench/history_mix.jl`: the kinds of edit in the last N commits of a repository.
  - `bench/reach.jl`: one process loads a project and runs a workload. For each function of a
    sample, a copy of the process evaluates the function again with the same text and reads
    the list of what Julia ends: how many instances, how many with machine code, how deep. The
    sample has functions of each layer of the package graph.
  - Run the three on projectured and on the generated project of today, each pair on one
    Julia.
  - Check: the two first tools give the numbers of this plan again. For the two kernel
    functions of the measure above, the third tool gives a count of the same order as
    41,164 callers. The last row of the table of goals has numbers.
  - **Done 2026-12-03.** What the step decided and found:
    - `bench/shape.jl` and `bench/history_mix.jl` give each number of this plan again, on the
      Julia of the series.
    - `bench/reach.jl` does not evaluate a function in a copy of the process, as the step
      said. It reads the lists of callers that Julia keeps, by the rule of the runtime
      (`_invalidate_backedges` in `src/gf.c`): the code that names an instance of the replaced
      method as a callee ends, and then the code that names a code that ended. The read
      changes nothing, so it covers each place, not a sample, and a copy of the process is not
      needed. A copy by `fork` that compiles can write into the memory of its parent through
      the handle of the JIT, so the tool would need the fork code of the package.
    - The unit of the tool is a place: the methods of one module that one line of one file
      defines. An evaluation of the text of a place replaces each of its methods, less a
      method with a name that Julia generates, such as the body of a keyword function.
    - With `--check`, the tool evaluates the text of some places again in the process and
      compares its list with the invalidation log of Julia. The two lists are equal in each
      check: 55 on the generated project, and 21 on projectured, of which one ends 96,444
      pieces of code.
    - The code of the project is the code that no image holds, or that the image of a
      package of the project holds. An entry is machine code or a constant result.
    - projectured (2026-12-03, `f067d2a50`, Julia 1.15.0-DEV of the series, loaded from text
      in 385 s, a workload of 186 fast test parts in 1,316 s, 6.2 GB resident, 2 cores): the
      process holds 560,143 pieces of code of the project, 222,694 with an entry, in 13,847
      places with code of the source packages. For a place with code, the code with an entry
      that an edit ends, own and callers: median 7, 90 % of the places 135 or less, 99 % of
      the places 2,489 or less. 1.14 % of the places end more than 1 % of all, and 0.19 % end
      more than 10 %. The functions of the reactive cell of the kernel end 37,535, which is
      16.9 %, up to 27 calls above. The two kernel functions of the measure above end 40,211
      callers, 14,251 with an entry (the measure above: 41,164 and 14,424).
    - The generated project of before this plan (`a5a8ff0`): `small` 2,829 pieces of code with
      an entry, median 12, largest 28 (1.0 %); `medium` 10,745, median 9, largest 44 (0.4 %).
    - The count takes 12 s for the 37,929 places of projectured.
- [x] **Step 2. The model and the printer.** The generator makes the model and prints the
  files (PD1), with its own random numbers (PD11). In this step the model holds the project
  of today: three packages and the nine kinds of unit.
  - Check: two runs with one seed give the same bytes, on two versions of Julia. The project
    loads on stock Julia and its tests pass. The workload prints its line of checksums.
  - **Done 2026-12-03.** What the step decided and found:
    - The model is a value of `bench/generate.jl`: a model holds packages, a package holds
      files and units, a file holds forms. A form has a shape, a name and the parameters of
      the shape. A form names each other definition that it uses in its parameters (`callee`,
      `on`, `owner`, `table`, …), so the model knows who calls whom.
    - A shape has two rules that stand side by side: the text of the form (`gen_text`) and
      the value of a call of the function that the form defines (`gen_value`). The value rule
      uses the arithmetic of Julia on real values, and a small object for a value of a type of
      the project. So the generator computes the expected value of each test from the model,
      with no run of the project. A decision of the session: the generator does not evaluate
      the printed code in a module of its own for these values, because then a test could
      not fail when the text and the model differ, and a change of a type or a method that
      leaves would need the redefinition rules of Julia inside the generator.
    - The calls of the workload, of the session of use and of the tests are values of the
      model too (`GenExpr`): a literal, a call, a function as a value, a call of a value, a
      field. The text of a test and its expected value come from the same value.
    - The random numbers are SplitMix64, and the hash for the UUID of a package is FNV-1a,
      both in the file. The generator uses no `Random` and no `hash` of Julia.
    - The text keeps the format of before, so each of the 19 named edits of `edits.jl`, which
      are rules on the text, applies and comes back with no change of `edits.jl` (checked).
      Three differences: a file ends with one line end; a kind with no form in a package gives
      no empty lines; the lines of the application in the precompile workload are indented.
    - The check: the same seed gives the same bytes on Julia 1.15.0-DEV of the series and on
      stock Julia 1.13.1, for both sizes (`small` 46 files, `medium` 130 files; equal hash of
      all files). On stock 1.13.1 each test of each unit passes for `small` and for
      `medium`, and for `small` also on the Julia of the series; the workload prints its line
      of three checksums, and the line of `small` is equal on the two versions of Julia.
- [x] **Step 3. The roles, the wide functions, the macro, the top-level code.** The model gets
  the graph of packages (PD2), the content of the low package (PD3), the new content of each
  package (PD4) and the top-level code (PD5).
  - Check: the project loads on stock Julia. `bench/shape.jl` gives each goal of the source
    for both sizes.
  - **Done 2026-12-03.** What the step decided and found:
    - The sizes: `small` is 5 packages (`GenLow`, `GenMid`, `GenPart1`, `GenPart2`, `GenApp`)
      with 4 units each; `medium` is 8 packages (two middle packages, four parts) with 12
      units each. A part depends on the low package, on one middle package, on the part before
      it, and from the third part on at some times on one more part. Step 9 sets the final
      counts.
    - A number belongs to one unit of the project, so a name such as `leaf9` exists one time.
      A unit is two files: `unit9.jl` with the nine kinds, and `tree9.jl` with three types by
      the macro, their methods of the wide functions, a tree, three functions that call
      earlier functions, and a method of a function that the unit declares with no method.
    - The low package has the file `nodes.jl`: the type `Node`, four wide functions that are
      declared with no method (`kind`, `children`, `weight`, `render`), the macro `@node` with
      its two helper functions, the walk `total` and `count_nodes`, and the table `REGISTRY`.
      The macro gives a type its methods of `kind` and `children`; the text of a package gives
      each of its types a method of `weight` and of `render`.
    - A table that code of another package fills at the top level does not stay in a package
      file. So the macro writes into the table `NODES` of the package of the call, and a
      package puts its entry into `REGISTRY` of the low package in its `__init__` function.
    - A caller takes each callee from the functions that exist before it, of its own package
      and of the packages that it depends on directly. The function at the place n of these
      has the weight 1/n, so the first functions of the low package get the most callers.
    - A unit file has `using` and `import` lines: the macro and the type of the low package,
      the two wide functions that the file extends, and the names of one package that its code
      calls. A package uses the whole low package too. The code writes a name with no package
      name when a line brings it, and with the package name when no line does.
    - The file of a module has code that runs at the load: a loop that defines two functions
      with `@eval`, and a loop that exports their names.
    - The shape (`bench/shape.jl`, on the Julia of the series; projectured in parentheses):

      | Measure | `small` | `medium` |
      | --- | --- | --- |
      | Top-level forms | 1,229 | 5,696 |
      | Methods (67 %) | 68.0 % | 69.1 % |
      | `using` and `import` lines (8 %) | 5.0 % | 4.9 % |
      | Calls of a macro as a form (7 %) | 5.0 % | 5.1 % |
      | `struct` definitions (4 %) | 4.6 % | 4.8 % |
      | `include` lines (3 %) | 3.3 % | 3.4 % |
      | Constants that code computes (3 %) | 5.9 % | 5.4 % |
      | `export` lines (3 %) | 3.3 % | 3.4 % |
      | Functions with no method (2 %) | 2.0 % | 1.8 % |
      | Function names with one method (86 %) | 94.6 % | 95.2 % |
      | The widest function (382 methods) | 60 | 288 |
      | Methods with keyword arguments (12 %) | 7.3 % | 7.3 % |
      | Forms with a docstring (18 %) | 13.3 % | 13.5 % |
      | The longest chain of packages (10) | 5 | 8 |

      Each goal of the source holds for both sizes.
    - The same seed gives the same bytes on Julia 1.15.0-DEV of the series and on stock
      1.13.1 (`small` 82 files, `medium` 322 files). On stock 1.13.1 each test set passes:
      20 for `small`, 96 for `medium`. The workload prints one checksum for each package.
    - How far an edit reaches in the new project (`bench/reach.jl`, the Julia of the series,
      packages loaded from their package files, the workload of the project). The code of
      the project with an entry point: 2,986 (`small`) and 11,706 (`medium`). An edit of the
      median place ends 12. The largest reach is a function of the low package: 132, which is
      4.4 % (`small`), and 569, which is 4.9 % (`medium`). Before this step the largest reach
      was 28 of 2,829 and 44 of 10,745. In 26 checks the list of the tool is equal to the list
      of Julia after a real evaluation.
    - What does not work until a later step: the 19 named edits of `edits.jl` are rules on
      the text of the files of before, so they do not apply (step 5). The harness and the
      gates name three packages and the files of before (step 7).
- [x] **Step 4. The tests, the workload, the application and the description.** Test packages
  with parts (PD6). The workload calls each unit and walks a tree with nodes of each part. The
  application keeps its session of use, its frames, its stack trace and its C entry. The
  generator writes the description (PD10).
  - Check: each test part passes on stock Julia. One test part compiles less than a tenth of
    the functions that the whole workload compiles. The description names each package, each
    part and each entry.
  - **Done 2026-12-03.** What the step decided and found:
    - Each package has a test package beside it (`GenLowTest` for `GenLow`), with one part for
      each unit: a function `test_unit9` in a file of its own. `run_part(:unit9)` runs one
      part and `run_all()` runs each one. The folder `test` of a package is gone.
    - A test package keeps its parts in a table whose values have the type `Function`. With a
      tuple of the functions, Julia compiled the code of every part of the package when one
      part ran: the call through the tuple names each part, and the JIT compiles each callee
      that a function names. With the table, a run of one part compiles only that part.
    - The application has `forest()`, one tree of each package, and `walk()`, the weight of
      all of them. The workload runs the walk through the report of the application.
    - The generator writes `description.toml`: the seed and the size, the workload, the
      application with its three entries, each package with its role, its direct
      dependencies, its files, its units, its test package and the parts of that, and the
      definitions of the first unit of each package as targets of an edit (90 for `small`,
      144 for `medium`).
    - `bench/check_project.jl` checks a project through its description only: each file
      exists, each part of each test package passes, each entry of the application exists,
      each target is in its file, and the workload runs. On stock Julia 1.13.1: `small` 912
      checks in 20 parts, `medium` 4,005 checks in 96 parts, all pass.
    - `bench/part_share.jl` counts the functions that a new process compiles, with the
      packages loaded from package files with no machine code. `small`: the workload compiles
      1,040 functions of the project, and one part 38 to 63, which is 3.7 % to 6.1 %.
      `medium`: 4,905 functions, and one part 38 to 73, which is 0.8 % to 1.5 %.
    - The same seed gives the same bytes on the two versions of Julia (`small` 88 files,
      `medium` 331 files).
- [x] **Step 5. The edits are functions on the model.** The 19 named edits of today keep
  their names. The new kinds:
  - a method that leaves, with a change of each caller; a changed signature;
  - the body of a function with keyword arguments; the body of a function that holds a
    closure; the body of a helper of the macro;
  - a call of the macro: new, changed, one that leaves;
  - a type, a constant, an `export`, `using` or `import` line: new, changed, one that leaves;
  - a method of a wide function: new, one that leaves;
  - a file: new with its `include` line, one that leaves;
  - a changed loop at the top level; a changed docstring;
  - a new part package, at the size `medium` only.
  - Check: for each edit alone, the edited project loads on stock Julia and its tests pass.
    `gen_apply_edit!` applies an edit by its name and gives the function that takes it back.
  - **Done 2026-12-03.** What the step decided and found:
    - `bench/edits.jl` has 43 named edits: the 19 names of before, and 24 names for the kinds
      of the list above. An edit is a function of the model and a source of choices. With no
      source it takes the first place that fits, which is in the first unit of the low
      package or of the first middle package; with random numbers it takes any place that
      fits. Each edit has the kind that the count of a history gives it.
    - What keeps the project valid after an edit: a function that leaves gives each caller
      another callee, one that existed before it, so no call can come back to its caller; a
      type by the macro that leaves takes its methods of the wide functions with it and
      leaves each tree; each `export`, `using` and `import` line loses a name that its package
      does not define any more; and each call of the workload and of the tests that the
      model can not give a value any more leaves its unit.
    - The names that the code of a package writes with no package name follow from its
      forms at each write. Two cases follow the load order of the files: the call of the macro
      and the head of a method by a short name need the line that brings the name before
      them. The first run of the check found this in two edits (a `using` line and an
      `import` line that leave); it is corrected.
    - `gen_apply_edit!` makes the model of the folder from its description (the seed, the
      size, and the names of the edits that the files hold), applies the edit, and writes
      only the files with another text. The function that it answers gives the files of
      before again.
    - The second wide function, `render`, has a method for two of the three types of a unit,
      so that an edit can add the third.
    - A new part package has two units.
    - `bench/check_edits.jl`: on stock Julia 1.13.1, at the size `small`, each of the 43 edits
      alone applies, the edited project passes `check_project.jl`, and the files of before
      come back. One edit changes 2 to 23 files with the test parts.
- [x] **Step 6. The history.** The generator makes the repository with its commits (PD7).
  - Check: each commit of both sizes loads on stock Julia and its tests pass.
    `bench/history_mix.jl` on the generated repository gives the two goals of the history.
    Each kind of step 5 is in the history of `medium`.
  - **Done 2026-12-03.** What the step decided and found:
    - `bench/history.jl` writes a git repository: the project as the first commit, then N
      commits. A commit takes a count of edits from a fixed list (1 to 34), one package, and
      one unit of it whose two files get the edits first; each fourth edit can go to a second
      package. The kind of an edit comes from 21 kinds with the counts of the real history as
      weights. An edit that finds no place is left out.
    - The commit n holds the kind n of the list one time at least, so 21 commits hold each
      kind. At the size `medium`, commit 22 adds a part package. Commit 24 takes back commit
      23, and from there each commit does so with a chance of 1 in 25.
    - The date of a commit and the name of its author are fixed, so the same seed, size and
      count give the same commit hashes: `c63f018` (`small`) and `d51d6a6` (`medium`) for 30
      commits, on Julia 1.15.0-DEV of the series and on stock 1.13.1.
    - `history.tsv` of the repository lists the kind and the package of each edit of each
      commit, and the message of a commit names the kinds with their counts.
    - `bench/check_history.jl`: on stock Julia 1.13.1 each of the 31 commits of each size
      passes `check_project.jl`.
    - `bench/history_mix.jl` on the two repositories (the sources with no test package):
      changed forms in a commit: median 11 for both sizes, where the goal is 5 to 20; changed
      files: median 4 (projectured 2). The share of each kind that has 2 % or more in
      projectured, for `small` and `medium`, with projectured in parentheses: new methods
      30 % and 37 % (37 %), changed methods 28 % and 19 % (23 %), methods that leave 19 % and
      15 % (16 %), new `export`, `using` or `import` lines 5.5 % and 7.7 % (5.6 %), such lines
      that leave 3.4 % and 4.2 % (3.6 %), changed calls of the macro 2.2 % and 1.8 % (2.2 %),
      new calls 1.0 % and 1.9 % (2.1 %), new constants 2.2 % and 3.2 % (2.0 %). Each share is
      between half and double, less one: the new calls of the macro at `small` are 4 of 415
      forms, and half of the real share is 4.3 forms. With 30 commits a rare kind has few
      forms; step 9 sets the count of the commits.
    - A new function adds a call to the report of its unit, so the count sees one more
      changed method in the file of the module. This is why a commit changes 4 files in the
      median and not 2.
    - The history of `medium` holds each of the 21 kinds, the new package and one commit that
      takes back the one before it.
    - `bench/history_mix.jl` takes more than one folder or pathspec now.
    - **A correction after the first replay (2026-12-03).** The replay gate of the package
      ran on the first history of `small` with no change of the gate. It refused 13 of 30
      commits, 12 of them because a name leaves an `export` line while the module has a
      statement that can export names. A count on projectured: in its last 400 commits that
      change a source file, a name leaves an `export` statement in 24 commits and a name
      arrives in 125. The first history had 12 of 30 and 5 of 30. Now half of the new lines of
      names are `export` lines or new names of one, 3 of 20 of the lines that leave are of
      `export`, and the second `export` line of a unit names no function that an edit of a
      history removes. The histories of now: a name leaves in 3 (`small`) and 2 (`medium`) of
      30 commits, and a name arrives in 7 and 8.
    - The same replay showed that two edits could give one function the same new method for
      a text two times. A function gets one such method at most now.
    - The numbers of this step are those of the histories after the two corrections; each of
      their 31 commits passes on stock Julia 1.13.1 again.
- [x] **Step 7. Each tool reads the description.** The files of the list "What names the
  present shape" take the packages, the files, the entry and the edits from the description
  and from the names of the edits.
  - Check: the unit tests and the gates of the project run, of the executable and of the file
    of changes pass on the new `small` size. A search finds no name of a unit, a file or a
    package of the project outside the generator.
  - **Done 2026-12-03.** What the step decided and found:
    - `bench/description.jl` reads the description: the names of the packages in load order,
      the application and its entry, the package of a role, the direct dependencies of a
      package, the file of a module, and the first target of an edit of a shape in a package.
    - The gates of the executable and of the file of changes take the description of the
      model of their seed and size (`gen_model_description`), because they need the names
      before they generate the project. The gate of the project run, the gate of the fork
      image and the scripts of `bench/` read the file of the folder.
    - The text edits of the gates stay text edits, on the file of the first leaf function of
      the low package and on the file of a module: an edit of the model would write the
      files of the model again and take back the text edits of the gate.
    - Three edits of the gate of the executable change their place, because the new project
      has what they added: the low package exports its leaf function already, so the gate
      exports a function that no line exports (the top of the chain of inlined functions);
      the middle package uses the low package already, so the gate adds a `using` of the
      middle package in a part package, which imports it and does not use it.
    - The readers that the name edits add get no call of the workload: no build compiles them,
      and the gate of the file of changes calls each function of a module whose name starts
      with `probe` in the program. This keeps the check of the edits of before, whose reader
      `probe_reader` no build compiled.
    - The tests of the harness load the test packages from their sources
      (`--compiled-modules=existing`), and each package of the project from the package file
      of the build. A package of the project that loads from its sources gives a line
      `source`, which fails the step: the tests then did not test the build.
    - The constant `GEN_PACKAGES` of the three names of before is gone.
    - The scripts of `docs/probe` and `docs/probes` keep the names of the project of before.
      They are the scripts of measures that the documents of the package cite with their
      numbers, and a run on the new project gives other numbers. The search of the check
      leaves out `docs/`, `bench/generate.jl`, `bench/edits.jl` and `bench/history.jl`. This
      is a proposal of the session.
    - The depot of the tests of before (`/var/tmp/julia-compiler-server-depot`) is gone. The
      checks ran with the depot `/var/tmp/cs-realistic/depot-cs`, into which `Pkg.instantiate`
      put PackageCompiler 2.4.5 and three packages that it needs.
    - The check (2026-12-03 evening, Julia 1.15.0-DEV of the series, one job at a time with 6
      cores and a limit of 8 GB or 16 GB, a machine with a land job of another session):

      | Check | Result | Time | Peak of the job |
      | --- | --- | --- | --- |
      | The unit tests | 325 of 325 pass | 1 min 45 s | 1.4 GB |
      | The gate of the project run | passes | 5 min 38 s | 12.0 GB |
      | The gate of the executable | passes | 13 min 58 s | 12.2 GB |
      | The gate of the file of changes | passes, 20 cases | 8 min 21 s | 10.2 GB |

      The four take 29 min 42 s together, against about 28 minutes on the project of before
      (2026-12-01, 6 cores, 12.9 GB). On the new `small` project: the first build of the
      executable 257.8 s (257.7 s before); a file of changes 1.8 to 2.6 s for the whole
      command; the whole image from the image of before 17.1 to 20.6 s; a refused edit (the
      signature of a C entry) 69.0 s; a changed workload 187.2 s; the process of the changes
      for one edit 0.43 to 1.78 s.
    - A search for the names of the project of before (`GenLow`, `GenMid`, `GenApp`,
      `part1.jl` to `part3.jl`, `leaf1`, `GEN_PACKAGES`, `genapp_main`) in `bench/`, `test/` and
      `src/` finds them only in the three files of the generator.
- [x] **Step 8. The run of a history.** The harness gets the scenario of the history: the two
  ways of each change, and the two more ways before a land (PD9). It writes the rows and the
  summary (PD13), with the peak memory of each row and of each phase of a build (D16). The
  replay gate runs on the generated repository.
  - Check: a run on `small` gives one row for each commit and each way. Each row has its two
    peaks, and each build has the peak of each phase. A fault put into the
    apply by hand, a form that the apply skips, shows as a commit that is not equal to its
    fresh load, and the row names the commit and its kinds of edit.
  - **Done 2026-12-03, for the two ways of each change.** What the step decided and found:
    - `bench/history_run.jl` runs a history through the package. A process loads the project
      from its sources at a commit and applies each commit after it, as a server applies an
      edit. After an applied commit it runs the workload, gives the store the new parts, and
      writes the digest of its program. A commit that the apply does not take ends the
      process, and a new process loads at that commit. Then a fresh process for each commit
      loads its sources, and the two digests are compared. So each commit is compared, not
      only the last commit of a segment as in the replay gate.
    - `bench/loaded.jl` holds what a script needs from a loaded process: the load, the apply,
      the workload, the parts, and the two peaks of D16. `bench/reactive.jl` has its own copy
      of these functions; step 7 makes it use the file.
    - A row of `rows.tsv`: the commit, its kinds of edit, the outcome, the reason, the time of
      the apply or the load, the workload, the parts, the functions with new code, the new and
      the held parts, the peak of the process, the peak of the job, and the comparison.
    - The digest calls the report of each package through its module. A first version took
      the output after a `using` of the packages in `Main`: the loaded process then wrote the
      digest of a commit after the `using` of the commit before it, and 588 lines of methods
      printed other names than in the fresh process.
    - The words of the value of a global are sorted before the comparison: a table by object
      identity prints its entries in the order of their addresses.
    - One store for the whole run, so a process after a commit that the apply did not take
      finds the parts of the processes before it.
    - The run on the history of `small` (30 commits, Julia 1.15.0-DEV of the series, a job of
      4 cores and 4 GB, 2026-12-03 evening):

      | Measure | Value |
      | --- | --- |
      | Commits applied; not taken; loads | 26; 4; 5 |
      | Not taken because a name leaves an `export` line; a loop at the top level changed | 3; 1 |
      | Commits not equal to a fresh load | 7 (commits 8 to 13 and 20) |
      | The apply of a commit: median; largest | 1.8 s; 7.3 s |
      | The apply, the workload and the parts: median; largest | 2.3 s; 9.5 s (commit 1, 26 edits) |
      | A load with its workload: median | 2.5 s and 0.3 s |
      | Functions with new code after an applied commit: median; largest | 54; 1,148 |
      | The largest process; the job | 1,006 MiB; 2,401 MiB |
      | The whole run: the loads and the applies; with the fresh loads | 156 s; 198 s |

    - **A fault of the apply that the run shows.** Commits 8 and 20 each remove a call of the
      macro `@node`. The apply takes the commit, and the table `NODES` of the package keeps
      the entry of the removed type, so the digest and the output of the workload differ
      from a fresh load. The loaded process keeps the stale entry up to its next load, so
      commits 9 to 13 differ too. The old test project could not show this: no code of it
      wrote into a table at the load. This plan does not change the compiler; the fault is
      reported to the owner.
    - The check: with `--fault 2`, the apply of commit 2 sees the text of before of one
      changed file. The run shows commit 2 as not equal (4 lines: a method and the output),
      the row names its kinds of edit, and commit 3 is equal again.
    - The time of the same run differs with the load of the machine: a second run took 335 s
      in place of 198 s. So the limit of 5 minutes holds on a quiet machine only, and the
      largest step (9.5 s) is above the limit of 5 s. Step 9 sets the sizes.
    - Not in the rows yet: the count of the functions that LLVM compiled (PD13).
    - **The run before a land, a first run (2026-12-03 evening).** The harness `bench/run.jl`
      on the new `small` project, with stock and parts, two agents, and the executable for
      some steps: 32 min 42 s, a job peak of 8.7 GB, 6 cores. Its guard: 16 of 369 checks fail.
      - 4 checks: the run of the executable compiles 2 functions, with stock and with parts.
        The two are calls of `println` with 15 arguments: the output line of the application
        had one argument for each package, and the recorded list of the executable covered
        the call with 3 packages and not with 5. **A fault of the generator, corrected:** the
        reports are one text before the output line now, and a run of the stock executable
        compiles nothing (checked with `--trace-compile`; the output line is the same text).
      - 11 checks: the package files of a step with parts do not have the bytes of a whole
        build of the same sources, from the first edit that adds a function on ("a new
        function", "a new method of a function of the package below", "the type of a field
        of a struct", "lines that move", two of their takings back, the new worktrees and the
        two worktrees at the same time). The `.so` files differ by 23 or 24 bytes, and the
        `.ji` files by 32 KB to 902 KB. On the project of before, each of the 25 steps with
        parts wrote the bytes of a whole build (plan `test-project-builds.md`, step S2).
        A probe reproduces it in 30 s: the sources of the first build, a build with parts
        into a store, the edit "a new function", then a build with that store (2,317 parts
        held, 4 new) and a build with an empty store. The `.ji` files of the two have the same
        size and differ in 1,072 places, most of them after byte 1.2 MB of 1.77 MB (the low
        package). Two builds of the same sources with parts give the same bytes, with an empty
        store each and with the store of the first. So the bytes of a package file with parts
        depend on the parts that the store held of other sources. **A fault of the compiler
        server; this plan does not change it.**
      - 1 check: the whole build of the step "taking back: the body of a function that
        callers inline" failed, so no file could be compared. Not explained.
      - 1 check: the executable of a new worktree with the shared store does not have the
        bytes of a whole build of the executable (53.5 MB differ). Not explained; it can
        follow from the fault above.
      - **A fact of stock Julia on the new project:** two stock builds of the same sources
        into one depot do not give the same bytes. The `.ji` files differ by 85 KB to 320 KB,
        with and without the edit. Two builds with parts give the same bytes.
      - Not built: the peak of each phase of a build of the executable (D16) in the rows of
        the harness; the harness reports the peak of a writer and of a whole build.
    - **The run before a land, `bench/land_run.jl` (2026-12-04).** It runs the scenario of
      PD9 on a history in a budget of 1800 s: the two ways of each change (`history_run.jl`),
      then the package files of each commit with stock and with parts while half of the time
      that is left lasts, then the executable of each commit with stock and with the one
      command (`CompilerServer.executable_build`) while the rest lasts. A version keeps its
      depot and its store from commit to commit, as a worktree does. A task of the run reads
      `/proc` of each process below it once a second. Each row has the peak of the job of the
      run in the build and the largest resident size of one process with its command. Each
      build of the one command has a row for each step that the command times.
      - The first run on `medium` (8 cores, 24 GB) showed four faults of the tool, corrected:
        - It took 1,859.5 s of its budget of 1,800 s, because it started the last pair of
          builds 28 s before the end. Now a pair after the first one of its phase starts only
          when the longest pair before it can end in the phase.
        - The steps that the loaded process reports (`load`, `apply`, `prepare`, `save` and
          others) run inside the step of that process. The tool put them after it, so they
          got the peaks of other times or none.
        - The sum of the resident sizes counted each page of the fork of the loaded process
          twice. The sum of the job is now the sum of the proportional sizes (`Pss`), which
          divides a shared page between the processes that share it.
        - The command of the largest process kept its first 120 characters, which are the
          same for each Julia process. Now it keeps the name of the program and the end of
          the command.
      - Its numbers (with the faults above, so the peak of the job is too high where a
        process forks):

        | Phase | Result |
        | --- | --- |
        | The two ways | 508 s; 26 commits applied, 4 not taken, 5 loads; 8 not equal to a fresh load, each one fault 1 of step 9 |
        | The package files | 23 of 31 commits; a pair of stock and parts 14 to 54 s; the largest writer 0.9 GB |
        | The executable, first build | stock 99 s and 6.1 GB; the one command 285.5 s (a normal build 195 s, the loaded process 83 s) and 5.7 GB |
        | The executable, later builds | stock 86 to 89 s; the one command 1.5 s and 1.7 s with a file of changes, 31.8 s from the image |
        | The executable | 4 of 31 commits |
- [x] **Step 9. The sizes, the reach and the bounds.** Set the counts of packages, units and
  commits of each size to the largest ones that meet the limit of PD9 with a reserve of a
  fifth. Measure the bounds of the guard again (PD14), with a bound for each peak of D16. Store
  the record of the run.
  - Check: three runs of each size meet their limit, in a `bounded-run` job with the cores
    and the memory of the limit. `bench/reach.jl` gives the two goals of the reach. The
    report lists each bound of the guard with its old and its new value.
  - **Done 2026-12-04.** The reach and the sizes, decided and measured:
    - The step tunes the generator, not a count of callers alone. A stronger weight 1/n^s
      for a callee raised the reach of one function only, and it made too few places above
      1 % at `medium`.
    - **The core chain of the low package** (a decision of the session): 16 functions in
      `nodes.jl` of the low package, each of which calls the next one. A caller takes the top
      of the chain in one of two choices of a callee (`GEN_CORE_SHARE`), and the bottom of the
      inlined chain (`deepA`) and the small inlined function (`inl`) of each unit call it. So
      an edit of a function of the chain ends the code of each caller of its top, as an edit
      of the reactive cell of projectured ends a large part of its code. An edit of the history
      can change the body of a function of the chain.
    - **A trap of the measure:** the reach tool counts each piece of code that its process
      compiled. A process that also ran the generator counted the code of the generator too,
      and gave 4,645 pieces in place of 3,025. Each number here comes from `bench/reach.jl` in
      a process of its own; two runs in a row give 3,040 and 3,025.
    - **The sizes** (a decision of the session): `small` is 5 packages with 6 units each, and
      `medium` 8 packages with 12 units each. With 4 units at `small`, 37 of 958 places (3.86 %)
      ended more than 1 % of the code, above the band of the goal: 1 % of the code of `small`
      is 30 pieces, and the 16 functions of the core chain are 1.7 % of the places alone.
    - The reach of the first build (`bench/reach.jl`, the Julia of the series, the workload
      of the project; projectured in parentheses):

      | Goal | `small` | `medium` |
      | --- | --- | --- |
      | The largest reach of one function, 8 % or more (16.9 %) | 13.3 % | 15.0 % |
      | Places that end more than 1 % of all, 0.5 % to 2.5 % (1.14 %) | 2.44 % | 0.55 % |
      | The reach of the median place, 4 to 14 (7) | 12 | 12 |

      Each goal of the reach holds for both sizes. The list of the tool equals the list of
      Julia in each of 26 more checks, 13 for each size.
    - **Three faults of the generator that the first run of the guard showed, corrected.**
      - Two packages could get the same method `leaf2(::AbstractString)` of the low package:
        the edit that adds such a method looked only at the places of its focus. The edits
        that look for what exists now take each place of the model (`gen_all_places`).
        The checks did not see it, because Julia loads a package from its sources when its
        precompile fails, and the tests then pass. The check of the edits and the check of
        the history now fail on the warning of an overwritten method and on a precompile
        that fails.
      - The reports of the units were in the file of the module, so a new call of a unit
        changed that file in each commit. They are a file of their own, `reports.jl`.
      - Each package had a loop at the top level, so each change of a file of a module
        forced a whole image. Projectured has 11 such loops in 81 packages. Now only the low
        package has them.
    - The shape of both sizes holds each goal of step 3 again (`small`: 1,790 forms, methods
      68.6 %, `using` and `import` 4.8 %, computed constants 5.7 %, names with one method
      95.1 %, the widest function 90 methods, keyword methods 7.4 %, docstrings 13.6 %, a
      chain of 6 packages; `medium`: 5,612 forms, a chain of 9 packages, the widest function
      288 methods).
    - Each check of the steps before passes again: the same bytes on two versions of Julia;
      each test on stock 1.13.1 (`small` 1,307 checks in 30 parts, `medium` 4,001 in 96 parts);
      each of the 43 edits alone; each of the 31 commits of each history (`small` `d325096`,
      `medium` `8b9667a`); a median of 9 changed forms in a commit for both sizes.
    - **The run of each change** (`bench/history_run.jl`, the history of 30 commits, a job of 4
      cores and 4 GB, 4 fresh loads at the same time, 2026-12-03 23:30):

      | Measure | `small` | `medium` |
      | --- | --- | --- |
      | The whole run, with no generation (limit for `small`: 5 minutes) | 259 s | 679 s |
      | The peak of the job (`memory.peak`, with the file cache); of the largest process | 3.9 GB; 1.4 GB | 4.0 GB (the limit), 1 process killed; 2.1 GB |
      | One step of an applied commit: median; largest (limit 5 s) | 2.4 s; 17.1 s | 5.6 s; 16.0 s |
      | Commits applied; not taken; loads | 25; 5; 6 | 25; 5; 6 |
      | Commits not equal to a fresh load | 7 | 7 |

      The `small` run meets its limit of 5 minutes, but not the reserve of a fifth (240 s),
      and the time of the generation is not in it. The median step meets the limit of 5 s,
      and the largest steps do not (the three runs below say why). The run of 4 units took
      283 s, so the count of units is not the cause. In the
      `medium` run the kernel killed one trial of the apply for the memory of the job, so its
      commit was not taken.
    - **The fresh loads run beside the chain** (a decision of the session, 2026-12-04). With
      the generation of the history (9 s) in the same job, the run took 308 s: the chain
      181 s, then the fresh loads 112 s, 3 at a time. A fresh load needs only the sources of
      its commit, so the run now starts the fresh loads at its start, 2 at a time beside the
      process of the chain (`--tasks`, 2 with no option), and compares when the chain ends.
      The chain takes 20 s more, because it shares the cores, and the fresh loads end before
      it. The run before a land takes 6 fresh loads in its job of 8 cores.
    - **The run of each change, three runs** (`small`, 30 commits, the generation of the
      history and the run in one job of 4 cores and 4 GB, 2026-12-04 01:24 to 01:35, a load
      of the machine of 4 to 7 on 32 cores):

      | Measure | Run 1 | Run 2 | Run 3 |
      | --- | --- | --- | --- |
      | The job, from its start to its end (limit 300 s, with the reserve 240 s) | 220 s | 219 s | 213 s |
      | The chain; with the fresh loads | 205.4 s; 205.8 s | 204.4 s; 204.7 s | 199.1 s; 199.4 s |
      | `memory.peak` of the job (with the file cache); the largest process | 3.7 GB; 1,460 MiB | 3.7 GB; 1,492 MiB | 3.9 GB; 1,413 MiB |
      | One step of an applied commit: median; largest (limit 5 s) | 2.7 s; 17.4 s | 2.8 s; 16.9 s | 2.6 s; 15.9 s |
      | Commits applied; not taken; loads; not equal | 25; 5; 6; 7 | the same | the same |

      Each run meets the limit of 5 minutes with the reserve of a fifth, and the kernel
      killed no process. The memory of the job reaches the limit because the file cache
      counts in it; the largest process is 1.5 GB. The largest step is above the limit of
      5 s in each run: commit 26, whose apply takes 13.0 s. One of its 12 edits changes the
      body of `node_code` of the low package, which many callers use. That is a time of the
      compiler, which no size of the project changes. The step of commit 1, with 26 edits,
      takes 7.7 s. The 7 commits that are not equal are fault 1. So `small` keeps 5
      packages, 6 units and 30 commits.
    - **Two faults of the compiler that the runs show.** (1) A call of the macro `@node` that
      leaves keeps the entry of its type in the table `NODES` (commits 8 to 13 and 20 of both
      sizes). (2) A method whose code does not change keeps its old line after lines above
      it move in its file: `render` of a type in `tree12.jl` has line 35 in the loaded process
      and line 37 in the sources (commits 22 to 30 of `small`, up to the next load). The
      histories of the corrected generator do not show fault 2.
    - **The run before a land, three runs** (`bench/land_run.jl`, `medium`, 30 commits, a job
      of 8 cores and 24 GB, 6 fresh loads at the same time, 2026-12-04 01:35 to 03:13, one
      after the other):

      | Measure | Run 1 | Run 2 | Run 3 |
      | --- | --- | --- | --- |
      | The whole run (budget 1,800 s) | 1,718.3 s | 1,709.1 s | 1,703.6 s |
      | `memory.peak` of the job (with the file cache) | 12.6 GB | 13.5 GB | 14.9 GB |
      | The two ways: the time; the peak of the job; the largest process | 449.3 s; 8,380 MiB; 6,887 MiB | 436.7 s; 8,588 MiB; 6,680 MiB | 436.5 s; 8,566 MiB; 6,923 MiB |
      | The two ways: commits applied; not taken; loads; not equal | 26; 4; 5; 8 | the same | the same |
      | The package files: commits that fit | 22 | 23 | 23 |
      | The package files of the first commit: stock; parts | 22.8 s; 32.4 s | 22.6 s; 31.3 s | 23.1 s; 31.6 s |
      | The package files of the later commits, the sum: stock; parts | 292.1 s; 296.9 s | 299.8 s; 305.7 s | 299.2 s; 306.1 s |
      | The package files: the peak of the job, stock; parts | 975 MiB; 850 MiB | 975 MiB; 893 MiB | 1,012 MiB; 891 MiB |
      | The executable: commits that fit | 3 | 3 | 3 |
      | The first build of the executable: stock; the one command | 102.7 s; 296.4 s | 103.0 s; 291.3 s | 100.8 s; 292.5 s |
      | Its steps: `normal_build`; `loaded_process` (`prepare`, `save`) | 202.5 s; 86.1 s (60.3 s, 12.9 s) | 199.1 s; 84.5 s (59.8 s, 11.9 s) | 201.2 s; 83.8 s (58.6 s, 12.5 s) |
      | The first build: the peak of the job, stock; the one command | 6,703 MiB; 9,440 MiB | 6,821 MiB; 9,651 MiB | 6,837 MiB; 10,862 MiB |
      | The first build: the largest process, stock; the one command | 6,362 MiB; 4,932 MiB | 6,420 MiB; 5,347 MiB | 6,437 MiB; 5,609 MiB |
      | Commit 1, way `whole`: stock; the one command | 99.3 s; 32.6 s | 92.5 s; 32.1 s | 90.6 s; 32.2 s |
      | Commit 2, way `changes`: stock; the one command | 91.6 s; 1.7 s | 92.4 s; 1.7 s | 89.1 s; 1.7 s |

      What the runs show:
      - Each run ends in its budget, 82 s to 96 s before its end. The two ways take a quarter
        of the budget, so `medium` keeps 8 packages, 12 units and 30 commits.
      - The 8 commits that are not equal are the fault of the table `NODES` above (commits 8
        to 14 and 20).
      - The largest process of the two ways is the process of the chain that loads the first
        commit: 6.7 GB to 6.9 GB on `medium`, against 1.4 GB to 1.5 GB on `small`.
      - The package files with parts of a later commit take the time of stock (1.016 to 1.023
        times), with half of its CPU time: a build keeps about 9,000 parts and makes 14 to 496
        new ones, and the rest of the build takes the time.
      - The first build of the executable with the one command takes 2.83 to 2.90 times the
        time of stock (1.98 times on `small`). Its normal build alone takes two times the whole
        build of stock, with the same 8 image threads. This plan does not change the compiler,
        so the run reports it.
      - The peak of the job of that first build is 9.4 GB to 10.9 GB, against 6.7 GB to 6.8 GB
        for stock, but its largest process is smaller than the one of stock. The peak is in the
        step `save`: `image_save` forks the loaded process, the parent stays loaded, and the
        writer of the image in the fork adds its own memory. The guard of `bench/run.jl` takes
        the largest resident size of one process (`exe_build_peak_mib`), so it does not see this
        peak. The record of the run before a land has it.
      - A later build with the one command takes a third of stock for the way `whole` and a
        fiftieth for the way `changes`.
    - **The record of a run** (PD13, D16; the tolerances are a decision of the session).
      `bench/record.jl` compares the measures of a run with a stored record. Each run writes its
      measures in `summary.tsv`, and with `--record FILE` it compares them and exits with 1 when
      one is worse than the record by more than the tolerance of its kind: a time 1.25 times, a
      peak 1.15 times, a time against stock in the same run 1.10 times, and a count not at all.
      A stored record holds the worst value of each measure of the accepted runs, so the
      tolerance is above the spread of the runs. The count of the commits that fit in the
      budget is a time, so it is not a measure. With `--record` the run of each change exits
      with the comparison, because the record holds the count of the commits that are not
      equal. The two records are `bench/record/each-change-small.tsv` and
      `bench/record/land-medium.tsv` (the three runs above, from their `land.tsv`). Each of the
      three runs before a land is in its record. A test with a changed summary fails for a
      slower build, a failed build, a lower count of applied commits and a missing measure.
      - The record of the run of each change comes from three new runs with the code of the
        record (2026-12-04 03:17 to 03:28, the same job): the job 218 s, 218 s and 220 s; the
        run with no generation 202.5 s, 203.7 s and 204.6 s; the largest step 15.9 s, 16.8 s
        and 16.2 s; the largest process 1,747 MiB, 1,556 MiB and 1,596 MiB; the counts of
        before (25; 5; 6; 7). Each run is in the record.
      - The peak of the job of the run of each change is `memory.peak` of its cgroup, with
        the file cache: 3.9 GB of the 4 GB. Its bound in the record is above the limit of
        the job, so the limit of the job is the real bound of that peak.
    - **The bounds of the guard (PD14).** The harness `bench/run.jl` on `small` (stock and
      parts, two agents, the executable for some steps), two runs: the first one on the
      generator before its three corrections (34 min 50 s, a job peak of 9.3 GB with 6 cores),
      and one on the corrected generator (2026-12-04 01:36 to 02:13, 37 min 13 s, a job peak of
      9.0 GB, beside the first run before a land). The machine had jobs of other sessions. The
      worst ratio of parts to stock in a step, for each bound:

      | Bound of the guard | Old value | Before the corrections | The corrected project |
      | --- | --- | --- | --- |
      | Gap: the wall time of a founding | 3.0 | 1.37 | 1.41 |
      | Gap: the CPU time of a founding | 6.0 | 1.62 | 1.65 |
      | Gap: the peak of a founding | 1.15 | 1.05 | 1.02 |
      | Gap: the wall time of a step with new parts | 1.25 | 1.12 | 1.09 |
      | Gap: the peak of a step with new parts | 1.15 | 1.02 | 1.00 |
      | The bytes of the `.ji` files | 1.01 | 1.002 | 1.002 |
      | The bytes of the `.so` files | 1.13 | 1.10 | 1.10 |
      | The bytes of the image of the executable | 1.07 | 1.064 | 1.064 |
      | The bytes of the app folder | 1.02 | 1.015 | 1.015 |
      | The time of the first build of the executable | 2.2 | 1.96 | 1.98 (179.3 s against 90.7 s) |
      | The time of a later build of the executable | 1.6 | 1.38 | 1.39 |
      | The peak of a build of the executable (one process) | 1.03 | 0.86 | 0.89 |
      | The start of the executable | 1.05 | **1.074** (81.0 ms against 75.4 ms) | 1.011 |
      | The peak of a run of the executable | 1.2 | 1.13 | 1.13 |
      | Functions that a run of the executable compiles | 0 more than stock | 0 (stock 0) | 0 (stock 0) |
      | Functions that the session of use compiles | 0 more than stock | 0 more (11 each) | 0 more (11 each) |
      | The peak of the session of use | 1.02 | 1.01 | 1.007 |

      On the corrected project each bound holds. The start of the executable passed its bound
      in 1 of the 4 steps with an executable of the first run, and it holds in the second one.
      No bound of the guard changed: a wider bound needs the word of the owner, and a narrower
      one needs more than one run on a busy machine.
    - The guard of the run on the corrected project: 11 of 369 checks fail. 10 are the bytes of
      the package files against a whole build, and 1 the bytes of the executable of a new
      worktree: the fault of the store of step 8 (the bytes of a package file with parts
      depend on the parts that the store held of other sources). The first run had the same 11
      and the start of the executable.
      The 17 gaps of `guard.jl` that the run does not show are listed as closed.
- [x] **Step 10. The documents.** The design document of the package gets a section on the
  test project: the model, the roles, the history, the two runs, the goals. The file of the
  numbers of the package gets the numbers of step 9.
  - Check: each command of the section runs as it is written.
  - **Done 2026-12-04.** Section 13 of `docs/architecture.md`: the model, the roles, the
    history, the measures of how real it is, the two runs with the record of a run, and the
    commands. Section 12 names the new files. `STATUS.md` (not tracked) has section 3k with the
    numbers of step 9.
  - The check (2026-12-04 03:29 to 04:38): a script ran each command of section 13.6 as it is
    written, from the folder of the package, each in a `bounded-run` job. Each command ended
    with the exit code 0:

    | Command | Wall | Peak of the job | Result |
    | --- | --- | --- | --- |
    | `generate.jl`, `history.jl` (small, 30 commits) | 2 s, 12 s | 0.4 GB | the project and the history |
    | `check_project.jl` | 19 s | 0.7 GB | 1307 tests pass |
    | `check_edits.jl` (4 cores) | 364 s | 3.2 GB | 43 of 43 edits pass |
    | `check_history.jl` (4 cores) | 269 s | 3.1 GB | 31 of 31 commits pass |
    | `shape.jl`, `history_mix.jl`, `reach.jl` | 1 s, 2 s, 15 s | 0.6 GB | largest reach 13.3 % |
    | `history_run.jl --record` (4 cores, 4 GB) | 210 s | 3.9 GB | not worse than its record |
    | `record.jl --store` | 1 s | 0.2 GB | a record from one summary |
    | `land_run.jl --record` (medium, 8 cores) | 1705 s | 13.9 GB | 1703.3 s of 1800 s; not worse than its record |

    These two runs are a fourth run of each kind, apart from the three of the records. The run
    of each change: the whole run 207.5 s (record 204.6 s), the largest step 17.0 s (record
    16.8 s), the job 3975 MiB (record 4019 MiB). The run before a land: the two ways 437.9 s
    (record 449.3 s), the first build of the executable 288.3 s (record 296.4 s), its job
    10837 MiB (record 10862 MiB).

## What this plan does not do

- It does not change the compiler: no file of `src/` changes. One exception is possible in
  step 8: an option of the chain check that gives the digest of the program after each step.
- It does not change Julia.
- It does not measure the typed code of each caller before and after an edit. That measure
  exists as a test script in projectured-julia. This plan gives it a project and a history.
- It does not make the four checks of the package faster. Step 7 moves them to the new
  project, and step 9 measures them again.
- It does not change projectured. The three tools only read it.
- It does not lower the peak memory of a build. It makes each peak a number that a run
  reports and guards (D16), so that a change of the compiler shows its effect on the memory.

## The risks

- **A history of valid programs.** A method that leaves must lose each caller, and a changed
  type must change its constructors and its tests. The model knows each call that it made, so
  it can do this. It is the largest part of the work, in steps 5 and 6.
- **The reach of generated code.** Julia decides what it copies into a caller. So the reach of
  an edit in the generated project is a result, not a parameter. Step 9 tunes the count of the
  callers of the low helpers until the measure meets the goal. If no count meets it, the plan
  stops there and the report says why.
- **The limit of 4 GB.** The memory of the loaded process with this package and the project
  is not measured for the two ways of PD9. Step 9 measures it.
- **The time of the size `medium` with the executable.** The first build of the executable on
  `medium` is not measured. PD9 has the rule for this case.

## Notes for the work

- The work is in a worktree of this package, on a branch of its own. One commit for each
  step. No push and no land without the word of the owner.
- Each Julia run is a `bounded-run` job, with the Julia of the package and its depot.
- The peak of a process is `VmHWM` of `/proc/<pid>/status`. A process starts the peak of a
  new phase with a write of `5` to `/proc/self/clear_refs`. The peak of a job is
  `memory.peak` of its control group, which also counts the file cache.
- The checks of the package before a land of this plan are the four of today: the unit tests,
  and the gates of the project run, of the executable and of the file of changes.
