# The exit of a compiler child compiles the code of the tests at level 0

> **Status (2026-12-14): done.** Each step L1 to L5 is done, and each bar of section 6 holds:
> the last result of the large change comes 15.1 s (empty store) and 14.6 s (full store) after
> the edit, in place of 18.9 and 18.8 s. The change of Julia is on the local branch
> `image-levels` (`42d934bcb5`). Nothing is pushed.
>
> The owner said "yes, implement the plan" to the question "Do you approve the plan, so that I
> implement it from step L1?".
>
> The owner said "yes, write the plan for the exit of the compiler child" to the question "Do you want me to write a plan for the next open
> point, the exit of the compiler child? It is now the largest part of the time of the large
> change."

## 1. What this plan does, and why

The goals of the session, in the words of the owner: "more efficient use of resources and
shortening the development cycle" (2026-12-10), "we need to beat the stock method in every
measure" (2026-12-12), and "correctness is important" (2026-12-13). This plan is for the second
goal. It keeps the bars of the other two (section 6).

- **The problem.** In the large change (W2), the last result comes 18.9 to 19.0 s after the edit.
  The compiler child takes 11.8 to 11.9 s of it, and the exit of Julia in the child takes 7.0 s
  of the child.
- **The cause.** The exit makes the machine code in 18 partitions on 18 threads. One partition
  holds one function, the test function `test_widget_tree`, and needs 5.83 s. The other
  partitions end after 0.26 to 2.15 s. LLVM can not split one function between threads, so the
  exit waits for this one thread. The four next partitions also hold one test function each.
- **A test function runs once.** After the edit, the part `test_widget_tree` runs in 0.31 s. The
  LLVM work for the machine code of its test function takes 5.83 s, 19 times as long.
- **Julia has a declared level for each module, but the compile of an image does not use it.**
  `Base.Experimental.@optlevel` gives a module a level of optimization. The JIT uses it for each
  function. The compile of an image uses one level for the whole image.
- **This plan makes the compile of an image use the level of each function, and gives the module
  of the tests level 0.** The change of Julia is in the code generator only. The tree sets the
  level of the module of the tests in each holder. A probe shows that the JIT compile of
  `test_widget_tree` at level 0 needs 2.06 s in place of 7.07 s, inference included, and that 11
  test functions give the same results at level 0.
- **This plan does not change the stop.** The level changes only the passes of LLVM and the
  emit. Inference, the trace, the list and the kept code stay the same.

## 2. The facts

The runs `exit-1` and `exit-2` are the run of `exact-7a` with the option `--image-timings`, and
`exit-2` also with `JULIA_LLVM_ARGS=-time-passes`. Their facts are in
`holder-tree/record/exit/`. The line numbers are those of the tree `julia-generated-bodies`
(`161b4589bd`).

### Where the time of the large change goes

The run `exit-1`, from the edit to the last result of W2:

| The step | The time |
| --- | --- |
| The compiler child, from the fork to the reap | 11.94 s |
| The link of its file (`link_ms`) | 0.10 s |
| The load of the file, the stop in the holder, and the jumps | 1.14 s |
| The 10 parts | 5.81 s |
| The edit to the last result | 19.0 s |

The compiler child of W2, from the times that it writes and the times of its files:

| The step | The time |
| --- | --- |
| The apply, the find, the counts and the scans | 1.06 s |
| The stop in the child: the list, the keep, the test | 0.86 s |
| The select | 0.39 s |
| The inference on 16 threads, of which the collector takes 1.23 s | 2.00 s |
| The rest before the exit: the start of the child, the reads and the writes | about 0.4 s |
| The exit: two full collections, `jl_create_native`, two more collections, the image data and the write of `Changes.ji` | 0.76 s |
| The exit: the passes of LLVM and the emit of the object files (`jl_dump_native`) | 6.28 s |
| The end of the process and the reap | about 0.2 s |

### The partitions of the large change

The file of W2 has 18 partitions (`Changes.o.a`, `partitions-W2.txt`), and the exit makes them on
18 threads. The wall time of the LLVM step is 6.09 s, and its processor time is 14.9 s
(`image-timings-W2.txt`).

| The partition | Its functions | Machine code of the largest | The optimize | The emit | Its time |
| --- | --- | --- | --- | --- | --- |
| 0 | `test_widget_tree` | 735,824 bytes | 3.28 s | 2.43 s | 5.83 s |
| 2 | `test_roster_table` | 384,126 bytes | 0.98 s | 1.10 s | 2.15 s |
| 6 | `test_primitive` | 231,122 bytes | | | 1.19 s |
| 17 | `test_window_wrap` | 230,672 bytes | | | 1.10 s |
| 14 | `test_tooltip_note` | 212,947 bytes | | | 1.04 s |
| the 13 others | 112 to 123 each | 9,150 to 49,882 bytes | | | 0.26 to 0.36 s |

- **The time grows faster than the size.** `test_widget_tree` has 1.9 times the machine code of
  `test_roster_table`, and its optimize takes 3.3 times as long.
- **Three passes take the most time** (`exit-2`, `passes-W2.txt`, the sum of all partitions with
  the timer on): `InstCombinePass` 2.75 s in its largest line, the greedy register allocator
  1.30 s, and the instruction selection of x86 0.53 s. The report does not name the partition of
  a line.
- **The five test functions get new code in the child of W2.** The change of W2 changes methods
  of `ReactiveCell.jl`, `DeclaredType.jl` and `FaultRecord.jl` of the kernel. The notes of the
  stop do not name the rule of the copy, so this plan does not say which rule puts each of them
  into the list.
- **W0 and W1 do not wait for a large function.** The change of W0 reaches no part, and its last
  result comes 2.3 s after the edit. The file of W1 has no function above 29,142 bytes, and its
  child needs 2.1 to 2.2 s. In W1 the last result comes after the part `test_file_workload`,
  which runs 5.71 s by itself. In W2 the same part runs 5.67 s.

### The level of a function in Julia

- The code generator gives each function the attribute `julia-optimization-level` when the
  module of its method has a level (`codegen.cpp:9559-9564`). `jl_set_module_optlevel` sets that
  level (`module.c:787-790`), and a submodule takes the level of its parent
  (`module.c:792-800`). `Base.Experimental.@optlevel` calls it.
- The JIT compiles each function at the lowest level of the process and of the attribute, and
  not below `--min-optlevel` (`jitlayers.cpp:726-749`).
- The compile of an image ignores the attribute. It makes each partition with the passes of
  `jl_options.opt_level` (`aotcompile.cpp:2163`) and with the code generation of that level
  (`aotcompile.cpp:2770`). `partitionModule` (`aotcompile.cpp:1843-2006`) puts the functions
  into partitions by weight only.
- So `Base.Experimental.@optlevel` in a package changes the JIT code of the package, and not the
  code in its package file.
- Inference and the inline step of Julia do not read the level of a module. So the level does not
  change the code that inference gives, nor the trace.

### The probe of the levels

The probe `holder-tree/level_probe.jl` loads `ProjecturedPlatformTest` in one process of the
copy of the worktree, at the process level 2. For each variant, it sets the level of the test
module, defines the test functions of a file again in the module, and calls the function twice.
The first call compiles it with the JIT. The output is `record/exit/level-probe/output.txt`.

| The function | Compile, level 1 | Compile, level 0 | Compile, interpreter | Run, level 1 / level 0 / interpreter |
| --- | --- | --- | --- | --- |
| `test_widget_tree` | 7.07 s | 2.06 s | 0.39 s | 0.124 / 0.123 / 0.22 s |
| `test_roster_table` | 2.90 s | 1.34 s | 0.69 s | 0.66 / 0.58 / 1.05 s |
| `test_primitive` | 1.35 s | 0.54 s | 0.12 s | 0.001 / 0.001 / 0.002 s |
| `test_window_wrap` | 1.25 s | 0.55 s | 0.13 s | 0.087 / 0.084 / 0.086 s |
| `test_tooltip_note` | 1.45 s | 0.81 s | 0.48 s | 0.21 / 0.19 / 0.20 s |

- The compile of the JIT includes the inference of the function, which is the same at each level.
  The level 1 is the second run at level 1, after the first one compiled the callees.
- **Each function gives the same counts with each variant.** `test_window_wrap` has 8 errors with
  each variant, also at level 1: the probe defines its file again outside its place in the
  package, and the file does not find two names there.
- **Six files of the platform tests measure allocations with `@allocated`**, for example
  `@test (@allocated read_path()) == 0` (`FontFaceTest.jl:82`). At level 0, no pass of LLVM
  removes an allocation. Each of the six test functions gives the same counts at level 1, at
  level 0, and in the interpreter: `test_document_reflection` 57 passes, `test_document_walk` 59,
  `test_bounded_sync` 93, `test_font_face` 139, `test_text_folding` 24 and
  `test_text_to_graphics` 200.
- At level 0 their compile needs 0.13 to 1.13 s, against 0.70 to 16.09 s at level 1.

## 3. The alternatives

| Alternative | Correct? | Cost |
| --- | --- | --- |
| A. The compile of an image uses the level of each function. The tree gives the module of the tests level 0 | Yes: the same semantics, the same inference, the same trace. The probe gives the same results for 11 functions | a change of the code generator of Julia; a test function runs at level 0 |
| B. The code of the module of the tests runs in the interpreter (`jl_set_module_compile`, the value `JL_OPTIONS_COMPILE_MIN`) | Yes, with the same results in the probe | no change of Julia. But a call of the test code goes through dispatch, so the records of the calls of the parts no longer hold, and a part can run slower (1.6 times in `test_roster_table`) |
| C. The part compiles its test function with the JIT, and the child leaves it out | Yes: the same code as today | no change of Julia. The work only moves, the processor time stays, and the store holds no code of the test function, so each run of the part compiles it again |
| D. The exit makes the large functions first, before the inference of the rest ends | Yes | the inference of the function must end first: at most the 2.0 s of inference are won |
| E. A change of `InstCombinePass` and of the register allocator of LLVM | Yes | the cause in LLVM is not known; a change of LLVM and a build of LLVM |
| F. Smaller test functions: each `@testset` in a function of its own | Not sure: `return` in a test set changes its sense | a change of the tests or of `Test` |
| G. The whole image at level 0 | Yes | the code of the product runs at level 0 in each part |

## 4. The decisions

1. **The plan is for the exit of the compiler child (the owner's yes).**

   The next decisions were proposed by the assistant, and are approved with the plan
   (2026-12-14).
2. **Alternative A.** It removes the work, not only moves it, and it keeps each part of the stop
   and of the records as it is. *Rejected:* B, because it changes how the tests call the code of
   the product, so the records of the calls and the rule of the reached parts would need a new
   form; C and D, because they move the work or win little; E, because its cause is not known;
   F, because it changes the tests; G, because it slows the code under test.
3. **The change of Julia.** In `src/aotcompile.cpp`:
   - The level of a function is the level of the image, or the level of its attribute
     `julia-optimization-level` when that is lower, and not below `--min-optlevel`. This is the
     rule of the JIT (`jitlayers.cpp:726-749`).
   - `partitionModule` puts functions of different levels into different partitions. The count
     of the partitions stays the count of the threads. Each level gets a share of the partitions
     by its weight, and at least one when it has a function.
   - `add_output_impl` makes a partition with the passes of its level and the code generation of
     its level.
   - `JULIA_IMAGE_TIMINGS` names the level of each partition.
   - A call from a function of one level to a function of another level is a call between two
     partitions, as each call between partitions is today.
4. **The level of the module of the tests is a fact that the tree declares.** The option
   `--test-level N` of `holder_tree.jl` sets the level N for the module of the tests (the module
   that the configuration names) in each holder, before its first compile. The run of this plan
   uses `--test-level 0`. Its submodules take the level. The packages of the product keep the
   level of the process.
5. **The tests of Julia.** The tests `precompile`, `cmdlineargs` and `Compiler` run on the new
   build. One new check in `test/precompile.jl`: a package with a submodule at `@optlevel 0` gets
   the code of level 0 for the functions of that submodule in its package file, and the code of
   the image level for its other functions. Step L1 finds the form of the check, and the plan
   gets it. The static analysis of `aotcompile.cpp` runs too.
6. **The branch of Julia.** The change goes on a new local branch `image-levels`, made from
   `generated-bodies` (`161b4589bd`), in the worktree `julia-image-levels`. The built tree of
   `julia-generated-bodies` is copied into it, with the links of `usr/share/julia` set to the new
   tree. No other tree of Julia changes. Nothing is pushed: a push needs the owner's word.
7. **No check of the kept code.** The level does not change inference, so `--check-stop` would
   compare the same results as in `exact-6`. The tree run checks the entries of the jumps with
   the check of N3, which compares the whole form of the entry of the old and the new code.
8. **The depot and the records.** The tree of holders runs with the new Julia in the depot of
   `projectured-julia-copy-parent`. Each new record goes into `holder-tree/record/exit/` with a
   name that starts with `level-`.

## 5. The steps

Each run of the tree is the run of `exact-7a` (`drive.py server` with
`config-platform-folders.json`, the store, only the reached parts, the level 1 of optimization,
the options `--infer-threads 16` and `--stop`), with the options `--test-level 0` and
`--image-timings`, in one job of `bounded-run`. Each step ends with a commit, and the plan gets
the facts of each step.

### L1 The change of Julia

1. ~~Make the branch and the worktree of decision 6.~~ Done.
2. ~~Write the change of decision 3 and the check of decision 5.~~ Done: commit `42d934bcb5` on
   `image-levels` (local).
3. ~~Build, and run the tests and the static analysis of decision 5.~~ Done.
4. **The check:** each test passes as on `generated-bodies`, with the new check, and the static
   analysis finds no fault. **Holds**, with the reading of the static analysis below.

The facts of L1:

- **The form of the check.** The new test `code levels of a package image` writes a package
  `ImageLevels` whose submodule `Low` declares `@optlevel 0`. A function of `Low` calls a
  function of the image level, and a function of the image level calls `Low`. The test compiles
  the package with `JULIA_IMAGE_TIMINGS=1` and reads the line `Partition levels: [...]` of the
  output: it holds the levels 0 and the level of the image. Then it calls both functions. These
  are 4 checks.
- **A group keeps its level.** `partitionModule` joins two globals into one group only through a
  use in the initializer of a global (`ConstantUses<GlobalValue>`). A call does not join the
  caller and the callee, so a callee of the code of the tests keeps the level of the image.
- **An image with two levels has at least two shards.** A small package has one shard, and its
  writer does not partition. So the writer now gives the image at least one shard for each level.
  The count of partitions stays the count of the threads in each other case.
- **The partition path found a fault of the fork.** Commit `5f32daadf3` (the writer that takes
  code from the parts of a store) reads the arrays of indexes as `ConstantDataArray`. LLVM keeps
  an array that holds only zeros, such as `{0}` for one slot, as a `ConstantAggregateZero`. Before
  this change only a large image took the partition path, and a large image has many slots. The
  first test run crashed in `get_fvars_gvars` (signal 11, package `BadInvalidations`). The change
  reads both forms.
- **Two modules of Julia declare a level.** `REPL` and `InteractiveUtils` declare `@optlevel 1`.
  Their code in an image now gets level 1, as the JIT gives it.
- **The parts of a store.** The module of a part takes the lowest level of its functions.
- **The copied tree.** The build compiled the system image again, but not `basecompiler`, whose
  copy named the sources of `julia-generated-bodies`. So `Compiler/special_loading` failed. With
  `basecompiler` built again in the worktree (5 min 47 s), it passes. The system image of
  `image-levels` is not the one of `generated-bodies`, so the depot needs new package files.
- **The tests.** On `generated-bodies` and on `image-levels`: `cmdlineargs` gives 794 pass, 1 fail
  and 5 broken on both; its fail is line 1970 (`--bug-report=rr-local`, which installs the package
  `BugReporting` from the network). `precompile` gives 832 and 836 pass, 0 fail, 1 broken: the 4
  more are the new check. `Compiler` gives no fail and the same broken checks. The counts of
  `Compiler/tarjan` and `Compiler/datastructures` change from run to run of one build.
- **The static analysis** of `aotcompile.cpp` gives the same 11 errors and 1 warning on
  `generated-bodies` and on `image-levels`. They name the code of earlier commits of the fork (the
  parts writer and the compile apart: `8fb638bb47`, `9f8bdf1394`, `5f32daadf3`, `ea0e7129f4`,
  `7d68f4d404`, `bc5abf325c`) and one line of upstream. No error names a line of the change. The
  check is read as for the tests: the change adds no fault.

### L2 The option of the tree

1. ~~Add `--test-level N` to `holder_tree.jl` (decision 4).~~ Done. The root sets the level with
   `jl_set_module_optlevel` on the module of the tests, in `prepare_program!`, before the compile
   of the recorded calls. Each holder has it from the root through the fork.
2. ~~Run `check_rules.jl` with the Julia of `image-levels`.~~ Done.
3. **The check:** each of the 61 checks passes. **Holds**: 61 pass, 0 fail.

### L3 The tree with the level 0 for the tests

1. One run with an empty store (`level-3`). It is the first run with the new build, so its setup
   can compile package files again.
2. **The check — each item must hold:**
   - Each of the 46 part runs ends with `done`, with the counts of passes of `exact-7a`.
   - The stock check refuses no code, no part compiles an old body, and no load adds one.
   - No member fails the test of the summaries, and `jump_other_form` is 0 in each holder.
   - The cone, the list and the kept code of each holder are those of `exact-5`.
   - The image timings name level 0 for each partition of the five test functions of W2.
3. **The result:** the time of each partition of W2, the exit of the child of W2, and the edit to
   the last result of each worktree.

The facts of L3 (run `level-3`, record `holder-tree/record/exit/level-3`):

- Before the run, one job compiled the package files of the depot for the new system image, with
  the command of the root: 12 packages in 1 min 30 s.
- **Each check holds.** The 46 part runs end with `done`, with the counts of passes of `exact-7a`
  (0 differences). No old code, no refused code, `stop_failed` 0 and `jump_other_form` 0 in
  each holder. The cone, the list and the kept code of each holder equal those of `exact-5`. The
  count of the code instances of the cone is one lower in B2 and in W2 (20,886 and 49,777); the
  runs `current-3`, `proof-3`, `rule-4`, `stop-s6a` and `stop-s6b` have the same counts, so this
  count changes by one from run to run.
- **The partitions of W2** (`partitions-W2.txt`): each of the five test functions has a
  partition of level 0 alone, and two helpers of the tests (`_press_string_leaf`) have one each.
  The code of the product has 6 partitions of level 1, with about 260 functions each. Five
  partitions of level 0 hold only globals. The share by weight gives level 0 twelve of the 18
  partitions, because the test functions are large: 407 thousand of the weight, against 216
  thousand for level 1. The machine code of a function at level 0 is about 1.5 times as large:
  `test_widget_tree` has 1,115,109 bytes, against 735,824 at level 1.
- **The times of this run are not valid.** From 2 minutes before the run, another session ran
  three debug builds of a C++ project with `-j 16` each: the load average was 54 at the end of
  the run and 95 two minutes later. Each step of each holder took 1.5 to 4 times as long as in
  `exact-7a`, also the inference, which the level does not change. Even so, the LLVM step of the
  exit of W2 took 3.41 s of wall time, against 6.09 s in `exit-1`; its longest shards were
  `test_roster_table` (2.88 s) and `test_widget_tree` (2.77 s), both at level 0. The times of
  L3 come from `level-4a`, which runs the same configuration on a quiet machine.
- **The result** (from `level-4a`, and `level-4b` in parentheses; `image-timings-W2.txt` and
  `file-times.txt` of each record):

  | The measure of W2 | `exit-1` | `level-4a` (`level-4b`) |
  | --- | --- | --- |
  | The LLVM step of the exit, wall time | 6.09 s | 1.68 s (1.51 s) |
  | The longest partition | 5.83 s, `test_widget_tree` at level 1 | 1.37 s (1.22 s), `test_widget_tree` at level 0 |
  | The other partitions of the tests, at level 0 | 1.04 to 2.15 s at level 1 | 0.43 to 0.83 s (0.44 to 0.74 s) |
  | The 6 partitions of the product, at level 1 | 0.26 to 0.36 s, in 13 partitions | 0.48 to 0.51 s (0.44 to 0.56 s) |
  | The exit: the write of `facts.tsv` to the write of `Changes.o.a` | 7.03 s | 2.70 s (2.60 s) |
  | Of it, before LLVM | 0.76 s | 0.79 s (0.87 s) |
  | The compiler child | 11.94 s | 7.82 s (7.5 s) |
  | The edit to the last result | 19.0 s | 15.1 s (14.6 s) |

  The edit to the last result of W0 and W1: 2.4 and 8.5 s (2.4 and 8.3 s).

### L4 The measure

1. ~~One run with an empty store (`level-4a`), and one run with the full store (`level-4b`).~~
   Done, on a quiet machine (load average 1.9 to 4.5 of the last minute; one foreign process
   used one core). `level-4b` reads the store that `level-4a` filled.
2. **The check:** each bar of section 6 holds. **Holds.** Both runs also pass each check of L3:
   46 parts `done` with the counts of passes of `exact-7a` and `exact-7b`, no old code, no refused
   code, `stop_failed` 0, `jump_other_form` 0, and the cone, the list and the kept code of
   `exact-5`.

   | The measure | The stock way | `exact-7a`, `exact-7b` | `level-4a`, `level-4b` |
   | --- | --- | --- | --- |
   | The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.3 / 8.3 / 18.9 s | 2.4 / 8.5 / 15.1 s |
   | The same, full store | | 2.3 / 8.2 / 18.8 s | 2.4 / 8.3 / 14.6 s |
   | The three worktrees are ready | 284.6 s | 59.9 and 13.8 s | 61.9 and 14.2 s |
   | The peak of the sum of Pss after the edit | 12,033 MB | 2,805 and 2,957 MB | 2,868 and 2,997 MB |
   | The processor time after the edit | 301 s | 43 and 42 s | 37 and 35 s |

   - Each measure is better than the stock way.
   - W2 comes 3.8 s earlier than in `exact-7a`, and 4.2 s earlier than in `exact-7b` (bar 3.0 s).
   - W0 comes 0.1 s later (4 %), and W1 0.2 and 0.1 s later (2 % and 1 %); the bar is 10 %.
   - The ready time is 3 % later, the peak of Pss 2 % and 1 % higher, and the processor time 14
     % and 17 % lower; the bar is 10 %.

### L5 The result goes into the study

1. ~~Write the facts of section 2, the change, the probe and the measure into
   `holder-tree/README.md`, in a section "The exit of a compiler child".~~ Done.
2. ~~Update the lines of `one-server/README.md`, `equal-summary/README.md` and
   `plan/pending/README.md` that name the exit as open.~~ Done.
3. ~~Move this plan to `plan/done/`.~~ Done.

## 6. The measures and their bars

The numbers are those of the records (1 MB = 1,024 kB).

| The measure | The stock way | `exact-7a`, `exact-7b` |
| --- | --- | --- |
| The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.3 / 8.3 / 18.9 s |
| The same, full store | | 2.3 / 8.2 / 18.8 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 59.9 and 13.8 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,805 and 2,957 MB |
| The processor time after the edit | 301 s | 43 and 42 s |

The bars of L4:

- Each measure of `level-4a` and `level-4b` is better than the stock way.
- The last result of W2 comes at least 3.0 s earlier than in `exact-7a` and in `exact-7b`. The
  partition of `test_widget_tree` alone takes 5.83 s today, so a smaller win shows that the
  change does not do its work.
- The last result of W0 and of W1 comes at most 10 % later than in `exact-7a` and `exact-7b`.
- Each other measure of the table is at most 10 % worse than in `exact-7a` and `exact-7b`.

## 7. What can stop the work

When one of these is true, the work stops at that step, and the plan gets the facts:

- A part gives another result at level 0: a fail, an error, or another count of passes.
- A test of Julia fails on the new build, or the static analysis finds a fault.
- The check of N3 refuses a member that `exact-5` did not refuse.
- A bar of section 6 does not hold.

No step is added when the work stops.

## 8. Not in this plan

- The declaration of `Base.Experimental.@optlevel 0` in the test packages of projectured-julia,
  which would give the stock way the same gain in the JIT.
- The whole platform suite, and the suites of the domains, at level 0 for their tests.
- The part `test_file_workload`, which runs 5.67 to 5.71 s and comes last in W1 and W2.
- The 0.76 s of the exit before LLVM, and the collector in the inference (1.23 s of 2.00 s).
- The cause of the time of `InstCombinePass` on a large function.
