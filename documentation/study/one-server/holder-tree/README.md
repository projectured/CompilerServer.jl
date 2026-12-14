# The probes H6 and H7: the whole tree of holders against the cycle of today

The probes H6 and H7 of the plan `the-probes-show-whether-a-tree-of-holders-holds.md`. Three worktrees of
projectured-julia start at three points of the history. At the same time, each gets one change and
runs the same 10 test parts of the kernel again. Step 4 of H6 does the same with a sample of 10
parts of the platform suite, and the plan `the-tree-of-holders-needs-less-time-and-memory.md`
tries seven improvements of that run. The run uses two ways, one after the other: the cycle of today (the
stock way), and a tree of holders (the server way). A memory number counts 1,024 kB for 1 MB.

## The answer

**With the rule of H7, the tree beats the cycle of today in each measure.** With the rule of
H6, it did not. Each cell gives the range of the runs: four runs of the stock way, two of each
rule of the server way. Each of the 480 runs of a part passed.

| measure | stock way | server way, H6: the JIT compiles all stale code | server way, H7: the exit compiles the marked calls of the parts |
| --- | --- | --- | --- |
| the time from the edit to the last result: small change (W0) | 14.2 to 14.9 s | 2.0 to 2.1 s | 2.0 s |
| the same: medium change (W1) | 14.0 to 14.4 s | 60.8 to 61.5 s | 7.0 to 7.1 s |
| the same: large change (W2) | 12.0 to 16.5 s | 137.2 to 137.4 s | 7.7 to 8.0 s |
| the three worktrees ready, from the start | 41.4 to 41.5 s | 152.5 to 154.4 s | 12.0 to 12.3 s |
| the sum of Pss when the three worktrees are ready and no part runs | 3,630 to 3,909 MB | 683 to 707 MB | 548 to 566 MB |
| the peak of the sum of Pss: setup | 3,725 to 3,957 MB | 3,826 to 3,856 MB | 1,201 to 1,219 MB |
| the peak of the sum of Pss: after the edit | 4,780 to 4,946 MB | 4,177 to 4,648 MB | 1,893 to 1,960 MB |
| the processor time: setup | 128 to 130 s | 292 to 296 s | 26 to 28 s |
| the processor time: after the edit | 53 to 58 s | 374 to 376 s | 37 to 40 s |

The rule of H7 needs a record of the calls of each part, made once at B0, as the record of the
calls of a land is made once for a commit of `main`. The record of the 10 parts took 11 s, 40 s
of processor time and a peak of 2.1 GB. With the record in the setup, the tree still beats the
cycle of today: about 23 s and 66 to 68 s of processor time, against 41 s and 128 s.

**With the rule of H7 and inference on 16 threads, the tree also beats the cycle of today for a
sample of the platform suite** (step 4 of H6, the section below). Each cell gives the range of two
runs of each way. Each of the 240 runs of a part passed, with 2,376 checks in each run.

| measure | stock way | server way |
| --- | --- | --- |
| the time from the edit to the last result: small change (W0) | 56.4 to 63.3 s | 8.4 to 8.5 s |
| the same: medium change (W1) | 26.1 to 56.0 s | 17.9 to 18.0 s |
| the same: large change (W2) | 113.9 to 119.2 s | 46.3 to 46.9 s |
| the three worktrees ready, from the start | 284.6 to 285.4 s | 108.2 to 108.3 s |
| the sum of Pss when the three worktrees are ready and no part runs | 8,585 to 8,625 MB | 773 to 1,174 MB |
| the peak of the sum of Pss: setup | 8,613 to 8,625 MB | 6,858 to 6,989 MB |
| the peak of the sum of Pss: after the edit | 12,033 to 12,370 MB | 5,485 to 5,497 MB |
| the processor time: setup | 946 to 951 s | 468 to 470 s |
| the processor time: after the edit | 301 to 388 s | 240 to 242 s |

The record of the 10 platform parts took 141 s, 462 s of processor time and a peak of 7.4 GB.
With the record in the setup, the tree still beats the cycle of today: 249 s against 285 s, and
932 s of processor time against 946 s.

**Five improvements together make the tree better than that result.** The files of the holders
stay on disk, only the parts that a change reaches run, a compiler child makes its machine code
with the level 1 of optimization and on each core, and the parts of a worktree run at one time.
Then the edit to the last result takes 2.0 to 2.1 / 17.5 to 18.0 / 34.6 to 35.1 s, where step 4
has 8.4 to 8.5 / 17.9 to 18.0 / 46.3 to 46.9 s. A later setup takes 12.5 to 13.2 s and 23 s of
processor time, where step 4 has 108 s and 468 to 470 s. The peak after the edit is 2 to 5 %
higher. A count shows that a stop of a change at an equal summary, which needs a change of Julia,
would leave 87 method instances to compile for the large change, in place of 13,514. A section
below has the results.

**The cause of the slow edit in H6** is one rule of the probe:
a compiler child compiles again all the code that the change makes stale, before any part runs.
The medium change makes 529 method instances stale, and the large change makes 2,618. The 10
parts need much less of that code. After one large change, the 10 parts in one process compile
176 to 197 calls in 10 to 12 s (the trace pass, `record/trace.tsv`). The compiler child of the
large change compiles for 104 s.

## The rule of H7

The probe H7 changes only the compiler child. In H6 it called `precompile` for each stale method
instance in a process that was not in the mode of a build, so the JIT made the machine code at
once, one call at a time. At the exit, the writer of the file inferred and made the same code
again. In H7 the child:

1. applies the change, as in H6;
2. selects the changes and gives them to Julia (`changes_write!`), which sets the mode of a
   build;
3. marks each call of the records of the parts whose method instance has no valid code. In the
   mode of a build, `precompile` only puts the method instance on the list of the exit
   (`jl_compile_method_instance`, `gf.c`);
4. exits. The exit infers the marked instances and their callees one time, and makes their
   machine code on all the cores of the job (`compute_image_thread_count`, `aotcompile.cpp`).

The record (`holder_tree.jl record`) is a holder whose images of the test package hold no
recorded calls. It forks once for each part, at one time, and each fork records what its part
compiles (`--trace-compile`). The 10 records hold 989 calls, 764 of them different. 34 do not
resolve in the holder; they are types that a part makes when it runs.

| the compiler child, H7 | B1 | B2 | W0 | W1 | W2 |
| --- | --- | --- | --- | --- | --- |
| marked method instances | 102 | 73 | 60 | 76 | 170 |
| the child: time; processor time | 4.3 s; 6.6 to 6.9 s | 5.4 to 5.6 s; 12.6 to 13.3 s | 1.3 s; 1.1 s | 6.3 s; 15.0 to 15.4 s | 7.0 to 7.2 s; 15.6 to 17.2 s |
| the peak of the child | 817 to 821 MB | 1,074 to 1,102 MB | 476 MB | 1,044 to 1,062 MB | 1,157 to 1,173 MB |
| the load of the file; the holder has alone after it | 9 ms; 35 MB | 12 ms; 21 MB | 3 ms; 10 MB | 9 to 12 ms; 14 MB | 46 to 48 ms; 41 MB |

W0 marks 60 instances for a change that makes 4 stale: 56 calls of the records have no code in
R. The 10 parts after the edit take 0.56 to 0.65 s.

## The platform sample (step 4 of H6)

The run is the run of H7 with 10 parts of `ProjecturedPlatformTest test_platform` in place of the
kernel parts. The points, the worktrees and the changes are the same. The platform depends on the
kernel, so the same changes make more code stale.

**The sample.** The suite has 302 fast parts. With N parts in the order of the suite, the sample
takes the part at the place round((k − ½) · N / 10) for k = 1 to 10, and the next part if a part
took more than 30 s in the newest full record of the suite. No part was replaced:
`test_searching`, `test_primitive`, `test_view_families`, `test_size_range_main_axis`,
`test_widget_tree`, `test_roster_table`, `test_program_task`, `test_tooltip_note`,
`test_file_workload` and `test_window_wrap`.

**What differs from the kernel run:**

- The image of ProjecturedPlatformTest holds no recorded calls, also in the main checkout: the list
  of its fast parts did not build in 20 GB. So R loads the images with no recorded calls, the
  images of the seed, as a worktree of today does.
- The 10 parts compile 18,904 calls in their records, 11,391 of them different, in 456 s of
  compile. One thread can not compile that in R before the freeze in useful time. So R prepares
  through a compiler child whose base and target are B0, and loads its file. A file needs one
  changed method, so that child adds `holder_tree_prepared() = 0` to the test package.
- The exit of a build infers on one thread (`compile_and_emit_native`, `precompile.jl`). So each
  compiler child infers the marked instances on 16 threads before it gives the changes to Julia
  (C3 of H7, `--infer-threads 16`), with one interpreter for each instance. Inference outside the
  mode of a build keeps the source with `jl_set_type_infer_preserve_ir`, and the exit finds it
  in the cache and only makes the machine code.
- The exit makes the machine code on 8 threads (`--image-threads 8`, `JULIA_IMAGE_THREADS`), not
  on one for each of the 18 cores. In two checks, that took the peak of the preparation child of R
  from 7,508 MB to 6,673 MB, and added 8 s to the edit of W2.
- The jobs: 7 GB for each session of the stock way, 20 GB for the tree. The peak of a stock job
  was 3,866 to 5,548 MB, and 13,182 to 13,571 MB for the three; the peak of the tree was 6,823 to
  7,029 MB.

| the compiler child | R | B1 | B2 | W0 | W1 | W2 |
| --- | --- | --- | --- | --- | --- | --- |
| marked method instances | 11,345 | 1,642 | 3,300 | 187 | 1,728 | 6,687 |
| the child: time; processor time | 56.6 to 56.8 s; 271 to 274 s | 10.5 to 10.7 s; 35 to 37 s | 27.1 to 27.6 s; 123 s | 1.6 to 1.7 s; 2 s | 11.3 to 11.4 s; 35 to 36 s | 39.2 to 39.8 s; 177 to 178 s |
| of it, the inference on 16 threads | 11.8 to 12.2 s | 1.9 s | 6.3 to 6.4 s | 0.0 s | 1.8 s | 10.8 to 10.9 s |
| the peak of the child | 6,697 to 6,839 MB | 2,192 to 2,197 MB | 4,188 to 4,319 MB | 789 to 791 MB | 1,786 to 1,788 MB | 5,063 to 5,072 MB |
| the code instances of the file; the load | 153,960; 488 to 499 ms | 8,234; 39 to 41 ms | 22,784; 144 ms | 1,099; 10 to 12 ms | 9,626; 43 to 48 ms | 49,751; 333 to 341 ms |
| the holder has alone after the load | 677 to 679 MB | 54 to 55 MB | 160 MB | 17 MB | 50 to 51 MB | 244 MB |

The 10 parts take 6.4 to 6.6 s in the server way, before and after a change. `test_file_workload`
takes 5.6 to 5.8 s of it, of which 0.4 to 0.5 s is compile of code that its record does not name.
In the stock way, a session of W0 needs 56 to 63 s after a change of one method:
`test_file_workload` compiles 37 s again after the edit.

## The improvements of the platform sample

The plan `plan/done/the-tree-of-holders-needs-less-time-and-memory.md` tries seven improvements of
the platform sample, each with one probe. Each run is the server way of the platform sample
(`config-platform-folders.json`): the same points, changes and parts, on the same machine, with
the Julia of `fork-threads`. Only the server way runs, so each worktree is a plain folder with
the kernel sources of its point. The bar of the stock way is the pair `stock-p1`, `stock-p2`.
The base is the run with no improvement (`base-1`, `store-1`); it repeats step 4.

**With the improvements together, the tree is better than the base in the time of each change,
in the setup and in the processor time, for 2 to 5 % more peak memory.** Each cell gives the
range of its runs (1 MB = 1,024 kB):

| measure | the bar (stock way) | the base | together, the first setup after a commit (`all-1`) | together, a later setup (`all-2`, `timings-1`) |
| --- | --- | --- | --- | --- |
| the edit to the last result: W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 8.7 / 17.9 to 18.0 / 46.5 to 47.6 s | 2.0 / 18.0 / 35.1 s | 2.0 to 2.1 / 17.5 to 17.7 / 34.6 to 35.0 s |
| the three worktrees ready | 284.6 s | 108.3 to 108.7 s | 84.5 s | 12.5 to 13.2 s |
| the peak of the sum of Pss: setup / after the edit | 8,613 / 12,033 MB | 6,833 to 7,007 / 5,518 to 5,550 MB | 7,165 / 5,633 MB | 3,047 to 3,273 / 5,730 to 5,846 MB |
| the processor time: setup / after the edit | 946 / 301 s | 464 to 467 / 240 to 242 s | 384 / 203 s | 23 / 199 to 202 s |
| the sum of Pss 2 s after the last worktree is ready | 8,585 MB | not sampled so | 904 MB | 907 to 929 MB |

The runs together have the improvements 1, 2, 3, 4 and 6 of the table below. The medium change
(W1) gains nothing: one piece of the work of LLVM bounds its compiler child (a fact below).

| improvement | its run | the result against the base |
| --- | --- | --- |
| 1. The files of the holders stay on disk (`store`) | `store-2` | A new process R loads the files that the children of another run wrote: R in 430 ms, B1 in 41 ms, B2 in 153 ms. The setup takes 13.1 s (108.3 to 108.7 s), 22 s of processor time (464 to 467 s) and a peak of 2,944 MB (6,833 to 7,007 MB). The three files have 349 MB on disk. The measures after the edit stay. |
| 2. Only the reached parts run (`only_reached`) | `reached-1` | The change of W0 reaches 0 of the 10 parts, that of W1 6, that of W2 10. The last result of W0 comes after 2.1 s (8.4 to 8.7 s), that of W1 after 17.3 s (17.7 to 18.0 s). No part outside a list compiles more after the change than before it. |
| 3. The level 1 of optimization (`--opt-level 1`) | `opt1-1` | The child of R takes 46.5 s (55.4 to 56.1 s), that of B2 24.0 s (27.8 s), that of W2 34.0 s (39.5 to 40.5 s). The edit to the last result of W2 takes 41.1 s. The processor time is 351 s in the setup and 192 s after the edit. The children of B1 and of W1 gain nothing. The peaks and the time of the parts (6.3 to 6.5 s) stay. |
| 4. All the cores for the machine code (no `--image-threads`) | `cores-1` | The child of W2 takes 32.1 s (39.1 s with 8 threads), and its last result comes after 38.9 s (46.0 s). The peak after the edit is 5,846 MB (5,344 MB), and the processor time after the edit 260 s (237 s). The child of W1 gains nothing. |
| 5. Inference with the collector off (`--infer-gc off`) | `gcoff-1` | Not usable. The collector takes about half of the inference: 6.1 of 12.3 s in the child of R, 4.9 to 6.0 of 10.0 to 11.2 s in the child of W2. With the collector off, the child of W1 infers in 1.1 s (1.4 s) and its peak is 3,391 MB (1,895 MB). The child of W2 had 12.9 GB after 7 s, and the limit of the job (14 GB) stopped it. |
| 6. All the parts of a worktree at one time (`parts_at_a_time` = 10) | `parts10-1` | The parts of a worktree take 5.7 to 5.8 s (6.2 to 6.5 s). The peak is 3,096 MB in the setup (2,944 MB) and 5,530 MB after the edit (5,344 MB). |
| 7. The stop of a change at an equal summary | `stop-s6a`, `stop-s6b` | Made in a later plan, with a Julia that writes a trace of its reads (the branch `read-trace`). The last result of W1 comes after 7.9 to 8.1 s, and that of W2 after 18.1 to 18.2 s. The peak after the edit is 2,793 to 3,129 MB, and the processor time after the edit 40 to 41 s. The paragraph "The stop in the tree" below has more. |

**The count for the stop at an equal summary.** A change of a method ends the code of each caller
through the back edges, also when the result type and the effects of the method stay. With a
stop, only the instances of the changed methods and the instances that hold inlined code of one
need new code. The child counts them after the apply, from the debug information of each ended
code instance:

| the change of | ended instances | of a changed method | with inlined code of a changed method | code instances that the child writes today |
| --- | --- | --- | --- | --- |
| B1 (3 methods) | 2,949 | 3 | 0 | 8,234 |
| B2 (3 methods) | 6,784 | 316 | 69 | 22,785 |
| W1 (3 methods) | 3,502 | 28 | 4 | 9,626 |
| W2 (5 methods) | 13,514 | 85 | 2 | 49,755 |

Of the ended instances, 88 % hold inlined code of some method (11,946 of 13,514 for W2), so the
debug information is there. The count is a lower limit: it does not find a caller that got a
result from the body of a changed method by constant arguments.

With the option `--count-cone`, a child also counts over each code instance that its apply ended,
by a safe rule that reads only the stored data. For W2, about 9,700 of 49,676 method instances
need new code. The study [equal-summary](../equal-summary/README.md) has the rule, the tables and
the reading (`record/equal-summary`).

**The stop in the tree.** The plan
`plan/done/a-change-stops-at-an-equal-summary-in-the-tree-of-holders.md` made the stop in
`stop.jl`. With the option `--stop`, a compiler child makes the list of the method instances that
need new code, from the trace of each ended code instance. It makes the other code of the cone
valid again, infers, and tests the summary of each member of the list. A holder does the same
between the install of a file and the stock check of its code, and then writes a jump at each old
entry. With the option `--check-stop`, a child does not keep: it infers the whole cone again and
compares each kept method instance with its old code. The runs `stop-s1a` to `door-4` use the
branch `read-trace` of the fork. The runs from `current-3` on use the branch `current-code`,
which adds a rule to Julia: a caller of the current world that asks for an instance of a
replaced method, or for ended code, gets the current code. The stop needs that Julia. The runs
`close-1-generator` to `close-8b` use the branch `atomic-copies`, whose compiler names in the
trace each callee that the pass of an atomic modify can copy. The runs from `exact-1-generator`
on use the branch `generated-bodies`, whose compiler writes into the trace each body that a
generator gave. Each branch is local.

| | no stop (`stop-s2a`, `stop-s2b`) | the stop (`stop-s6a`, `stop-s6b`) | the stop with the rules and the Julia of `current-code` (`current-5a`, `current-5b`) | the stop with the rules of D6, D7 and N6 and the Julia of `generated-bodies` (`exact-7a`, `exact-7b`) |
| --- | --- | --- | --- | --- |
| the edit to the last result, W0 / W1 / W2 | 1.9 / 17.4 to 17.6 / 35.4 to 35.5 s | 2.1 / 7.9 to 8.1 / 18.1 to 18.2 s | 2.2 / 8.1 to 8.2 / 18.3 to 18.5 s | 2.3 / 8.2 to 8.3 / 18.8 to 18.9 s |
| the three worktrees ready, empty store and full store | 86.8 and 12.5 s | 58.6 and 13.0 s | 58.5 and 13.5 s | 59.9 and 13.8 s |
| the peak of the sum of Pss after the edit | 5,613 to 5,889 MB | 2,793 to 3,129 MB | 2,812 to 2,974 MB | 2,805 to 2,957 MB |
| the sum of Pss 2 s after the last worktree is ready | 810 to 973 MB | 1,002 to 1,015 MB | 1,009 to 1,066 MB | 1,044 to 1,059 MB |
| the processor time after the edit | 195 to 199 s | 40 to 41 s | 40 to 41 s | 42 to 43 s |
| the compiler child of W2 | 29.0 to 29.3 s | 11.4 s | 11.3 to 11.4 s | 11.6 to 11.8 s |

The study [equal-summary](../equal-summary/README.md), "The third probe", has the list, the
tables and the check of the kept code. That check is not exact, so the proof that the kept code
is correct is open. The section "The audit: each place that reads a callee" of that study lists
five doors. The rules over the stored data close four of them in `stop.jl` (`add_by_rules!`,
and a jump at each old entry in `write_jumps!`), and `holder-tree/check_rules.jl` checks them on
a small case. The Julia of `current-code` closes the fifth door, a call with the old method
instance of a changed method (that study, "The change of Julia"). The stop also compares the
whole form of the entry of the old and the new code, and the refined result as an object
(`find_form_difference`, `has_same_refined_result`), and `check_rules.jl` checks both on a small
case (that study, "The checks of N3 and N5, and the read of N4"). A read of the places that the
audit did not read found two more doors, D6 and D7, and one case that is not sure, N6 (that
study, "The read of the places that the audit did not read"). Their rules are in `stop.jl`
(`find_generator_reason`, `end_file_code!`) and in the compilers of `atomic-copies` and
`generated-bodies`, and `check_rules.jl` checks the rules of `stop.jl` on a small case (that
study, "The rules of D6, D7 and N6"). With them, the stop keeps the same code as before them.

**The facts found in this work:**

- 187 calls of the records never get an entry point. Their method instance has a valid code
  instance in an image of the seed, with no machine code, and a file of changes does not give
  machine code to a code instance of another image. Each compiler child marks them again: the
  child of W0 works 1.8 s and writes 1,099 code instances, and its change ended no code of the
  parts. Each process that calls one compiles it with the JIT (`record/less-time-and-memory/lacking.txt`).
- The file of each child also holds the 829 code instances that R compiled with the JIT before
  its freeze: the selection takes each valid code instance that no image holds.
- Julia refuses a package file whose level of optimization is not the level of the process
  ("Pkgimage flags mismatch"). For the probe, a holder sets the level of the file for the time of
  the load. A product needs one level for each process and each file of a tree.
- The work of LLVM is not even (`timings-1`, `JULIA_IMAGE_TIMINGS`). The child of W1 has 18 pieces
  with 24.8 s of processor time, and one piece takes 6.8 s of the 7.3 s. The child of W2 has 36
  pieces with 100 s, and the longest takes 7.3 s of the 9.5 s. Half of a long piece is the
  optimization, half the write of the object file. So the child of W1 (11.7 s) does not get
  faster with more cores or a lower level.
- The child of W2 with the improvements (28.4 s): the apply and the scans 1.4 s, inference
  10.3 s, LLVM 9.5 s, and about 7 s for the rest of the exit, which makes the LLVM code of
  49,755 code instances and writes the file.
- A compiler child has one collector thread, and the collector takes about half of the inference
  on 16 threads.
- The sum of Pss at the moment when the last parts end is not the memory at rest: a process that
  ends still shares pages, and the sampler does not see it. The runs of this plan wait 2 s
  (`rest_seconds`) and give 903 to 929 MB. The 773 to 1,174 MB of step 4 came from a sample
  at that moment.

## The exit of a compiler child

The plan `the-exit-compiles-the-code-of-the-tests-at-level-0.md`. The exit of a compiler child
now makes the machine code of the tests at level 0, and the code of the product at level 1. The
last result of the large change comes 3.8 s earlier with an empty store (15.1 s, against 18.9 s
in `exact-7a`), and 4.2 s earlier with the full store (14.6 s, against 18.8 s in `exact-7b`).
Each part gives the same result, and the stop keeps the same code. Each other measure is at
most 5 % worse, or better.

**The problem.** In the large change (W2 of the run `exit-1`), the edit to the last result takes
19.0 s: the compiler child 11.94 s, the link 0.10 s, the load and the stop 1.14 s, and the parts
5.81 s. The child works 4.71 s before its exit. The exit takes 7.04 s: 0.76 s for the collections,
`jl_create_native` and the write of `Changes.ji`, then 6.28 s of LLVM. LLVM makes 18 partitions
on 16 threads. One partition holds only the test function `test_widget_tree`, with 735,824 bytes
of machine code, and takes 5.83 s: 3.28 s for the optimization and 2.43 s for the object file.
Four more test functions take 1.04 to 2.15 s each, and the 13 other partitions take 0.26 to
0.36 s each. A run of `test_widget_tree` takes 0.31 s. With `-time-passes` (run `exit-2`), the
largest passes are `InstCombinePass` (2.75 s), the greedy register allocator (1.30 s) and the
instruction selection of x86 (0.53 s).

**The cause.** The JIT gives the code of a module the level that the module declares with
`Base.Experimental.@optlevel` (`selectOptLevel` in `jitlayers.cpp`). The compile of an image used
one level for the whole image (`aotcompile.cpp`).

**The probe** (`level_probe.jl`, `record/exit/level-probe`). The JIT compile of the five test
functions, with their inference:

| The function | Level 1 | Level 0 | The interpreter | A run at level 1 / level 0 / in the interpreter |
| --- | --- | --- | --- | --- |
| `test_widget_tree` | 7.07 s | 2.06 s | 0.39 s | 0.124 / 0.123 / 0.22 s |
| `test_roster_table` | 2.90 s | 1.34 s | 0.69 s | 0.66 / 0.58 / 1.05 s |
| `test_primitive` | 1.35 s | 0.54 s | 0.12 s | |
| `test_window_wrap` | 1.25 s | 0.55 s | 0.13 s | |
| `test_tooltip_note` | 1.45 s | 0.81 s | 0.48 s | |

Each variant gives the same counts of passes. Six test functions that count allocations with
`@allocated` give the same counts at each level.

**The change of Julia** is on the local branch `image-levels` (commit `42d934bcb5`, from
`generated-bodies`):

- The level of a function in an image is the level of the image, or the level that its module
  declares when that is lower, and not below `--min-optlevel`. This is the rule of the JIT.
- `partitionModule` puts the code of each level into partitions of its own. Each level gets a
  share of the partitions by its weight, and at least one. A group of globals takes the lowest
  level of its functions. A call does not join two functions into a group, so a callee of the
  tests keeps the level of the image.
- An image whose code has two levels has at least two shards.
- `add_output_impl` makes a partition with the passes and the code generation of its level.
- `JULIA_IMAGE_TIMINGS` names the level of each shard, and prints the line `Partition levels`.
- `get_fvars_gvars` reads an array of indexes that holds only zeros. LLVM keeps such an array as
  a `ConstantAggregateZero`. Before the change, only a large image took the partition path, and
  a large image has many slots. The first test run of the change crashed there (commit
  `5f32daadf3` of the fork).

The tests `precompile`, `cmdlineargs` and `Compiler` of Julia pass as on `generated-bodies`, with
a new check of 4 tests in `test/precompile.jl`. The static analysis of `aotcompile.cpp` gives the
same 11 errors and 1 warning on both branches, in older code of the fork, and none in the change.
`REPL` and `InteractiveUtils` declare `@optlevel 1`, so their code in an image now gets level 1,
as in the JIT.

**The option of the tree.** With `--test-level N`, the root sets the level N for the module of
the tests before its first compile, and each holder has it from the root.

**The measure** (`record/exit/level-4a` with an empty store, `level-4b` with the full store, on
a quiet machine):

| The measure of W2 | `exit-1` | `level-4a` (`level-4b`) |
| --- | --- | --- |
| The LLVM step of the exit, wall time | 6.09 s | 1.68 s (1.51 s) |
| The longest partition | 5.83 s, `test_widget_tree` at level 1 | 1.37 s (1.22 s), `test_widget_tree` at level 0 |
| The other partitions of the tests | 1.04 to 2.15 s at level 1 | 0.43 to 0.83 s (0.44 to 0.74 s) at level 0 |
| The partitions of the product, at level 1 | 0.26 to 0.36 s, 13 partitions | 0.44 to 0.56 s, 6 partitions |
| The exit, from the write of `facts.tsv` to the write of `Changes.o.a` | 7.03 s | 2.70 s (2.60 s) |
| Of it, before LLVM | 0.76 s | 0.79 s (0.87 s) |
| The compiler child | 11.94 s | 7.82 s (7.5 s) |

| The measure | The stock way | `exact-7a`, `exact-7b` | `level-4a`, `level-4b` |
| --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.3 / 8.3 / 18.9 s | 2.4 / 8.5 / 15.1 s |
| The same, full store | | 2.3 / 8.2 / 18.8 s | 2.4 / 8.3 / 14.6 s |
| The three worktrees are ready | 284.6 s | 59.9 and 13.8 s | 61.9 and 14.2 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,805 and 2,957 MB | 2,868 and 2,997 MB |
| The processor time after the edit | 301 s | 43 and 42 s | 37 and 35 s |

Each of the 46 part runs ends with `done`, with the counts of passes of `exact-7a` and
`exact-7b`. No part makes or compiles an old body, the stock check refuses no code, no member
fails the test of the summaries, and the check of the form of the entry (`jump_other_form`)
refuses none. The cone, the list and the kept code of each holder are those of `exact-5`.

**The facts found in this work:**

- The share by weight gives level 0 twelve of the 18 partitions of W2, because the test
  functions are large: 407 thousand of the weight, against 216 thousand for the product. Five of
  the twelve hold only globals, and the product has 6 partitions of about 260 functions each.
  The code of level 0 takes less time for each unit of weight, so the partitions of the product
  (0.44 to 0.56 s) end well before the longest partition of the tests (1.22 to 1.37 s).
- The machine code of a function at level 0 is about 1.5 times as large: `test_widget_tree` has
  1,115,109 bytes, against 735,824.
- The count of the code instances of the cone changes by one from run to run (20,886 or 20,887
  in B2, 49,777 or 49,778 in W2), with the same method instances.
- A copy of a built tree of Julia needs its own `basecompiler`: the build made the system image
  again, but not `basecompiler`, whose copy named the sources of the other tree, and the test
  `Compiler/special_loading` failed.
- The new system image needs new package files in the depot: 12 packages in 1 min 30 s.
- The run `level-3` passed each check, but its times are not valid: another session ran three
  builds of C++ with `-j 16` each, and the load average was 54 to 95.

## The waits of a workload

**The problem.** After the exit of level 0, the part `test_file_workload` ends last after the
medium and the large change. It takes 5.57 to 5.68 s in each holder, and the next longest part
takes 1.65 to 1.77 s. A warm run of its workload takes 5.27 to 5.55 s of wall time, and 0.64 to
0.95 s of processor time. So the part waits for about 90 % of its time:

- Before each of its 12 steps, and after the last step, the workload waited until the window
  stayed quiet for 0.25 s: 13 × 0.25 s = 3.3 s.
- After each of its three clicks, the workload waits for the tooltip timer of the pointer (the
  dwell), which fires after 0.5 s: 1.5 s.

**The change** (projectured-julia, plan `a-workload-step-waits-only-for-what-the-window-declares.md`,
branch `workload-waits`, not landed). A wait ends at the first look that sees the window quiet.
The window is quiet when the last frame applied no input, and no wake, timer or input of the
backend waits. These are what the editor and the backend declare. Probe 2 (`quiet_probe.jl`) ran
the real workloads 32 times with the old wait: in 552 waits, no look saw the window busy again
after the first quiet look.

**The tooltip timer stays at 0.5 s.** The plan also gave the window of a workload the lowest
pointer limits of `PointerSettings`, 0.1 s for the dwell and for the double click time. A check
of the compiled code (`code_check.jl`, `code_check.py`) compares the lists of `--trace-compile`
of the window workload and the file workload of each type, two processes for each side:

| The side | Stable lines of before that it lacks | Its lines that no list of before holds |
| --- | --- | --- |
| The new wait and the pointer limits of 0.1 s | 5 | 657 |
| The new wait only | 0 | 3, each a method of `Base` |
| The pointer limits of 0.1 s only | 5 | 715 |
| The new wait, a dwell of 0.2 s and a double click time of 0.1 s | 2 | 306 |

A shorter dwell shows a tooltip in more places, and so changes the code that the workloads run.
With 0.1 s for each, the two timers fire in one frame, and three join functions get other
argument types. With a dwell of 0.2 s, these three come back, but a call of
`annotate_reference_types` on two panes with a `ConcreteReference` stays lost. So the workload
keeps the defaults, and only the new wait stays.

**The probes after the change.** Probe 1 (`workload_probe.jl`, `record/workload/steps-2.log`): a
warm run of the file workload of `TextFile` takes 2.02 and 2.06 s, against 5.27 and 5.55 s. The
quiet time of the 12 waits before the steps is 0.14 to 0.15 s, against 3.07 to 3.10 s, and the
three dwell waits keep their 1.50 s. Probe 2 with `--plain` (`record/workload/quiet-2.log`): a warm
file workload of each of the 15 types takes 2.10 to 2.66 s, against 5.38 to 5.98 s, and a warm
window workload takes 28.14 s, against 46.55 s. Each run ends with no error. The suite
`test_platform` gives 306 parts, each `done`, with 0 fail, 0 error and 45 broken.

**The tree** (`record/workload/workload-a` with an empty store, `workload-b` with the full
store), with the Julia, the options, the parts and the points of `level-4a` and `level-4b`, from
the worktree of the branch:

| The measure | The stock way | `level-4a`, `level-4b` | `workload-a`, `workload-b` |
| --- | --- | --- | --- |
| The edit to the last result, W0 / W1 / W2, empty store | 56.4 / 26.1 / 113.9 s | 2.4 / 8.5 / 15.1 s | 2.3 / 5.3 / 11.4 s |
| The same, full store | | 2.4 / 8.3 / 14.6 s | 2.4 / 5.1 / 11.3 s |
| The three worktrees are ready, empty store and full store | 284.6 s | 61.9 and 14.2 s | 57.2 and 11.3 s |
| The peak of the sum of Pss after the edit | 12,033 MB | 2,868 and 2,997 MB | 2,732 and 3,215 MB |
| The processor time after the edit | 301 s | 37 and 35 s | 34 and 34 s |
| `test_file_workload` in a holder | | 5,564 to 5,683 ms | 2,420 to 2,568 ms |

- The last result of the medium change comes 3.2 s earlier, and that of the large change 3.3 to
  3.7 s earlier.
- `test_file_workload` stays the longest part after the edit. The next is `test_roster_table`,
  with 1.72 and 1.83 s.
- The peak of Pss after the edit of `workload-b` is 7.3 % above `level-4b`, and that of
  `workload-a` is 4.7 % below `level-4a`.
- Each run has 46 part runs, each `done`, with the counts of `level-4a` and `level-4b`. No part
  made or compiled an old body, and `stop_failed`, `jump_failed` and `jump_other_form` are 0.

## The run

**The versions.** The base point B0 is `main` of projectured-julia at `8982cf753`. The points B1
and B2 are commits on the local branches `h6-w1` and `h6-w2`: B1 is a commit on B0, and B2 a
commit on B1. Each point changes three method bodies of the kernel. Each change prefixes the first
statement of the body of a method with `nothing; `, so the method does the same work, and Julia
ends its code as for any edit.

**The worktrees and their changes.** Each change is written to the files of its worktree, and is
not committed. The three changes are written at one time, when the three worktrees are ready.

| worktree | point | change | method instances that the change makes stale |
| --- | --- | --- | --- |
| W0 | B0 | small: 1 method, `ReferenceBuilder.jl:116` | 4 |
| W1 | B1 | medium: 3 methods, `ReferenceStep.jl:346`, `SearchQuery.jl:185`, `GesturePattern.jl:102` | 529 |
| W2 | B2 | large: 5 methods, `ReactiveCell.jl` 875, 524 and 573, `DeclaredType.jl:253`, `FaultRecord.jl:130` | 2,618 |

The trial of the reach (`holder_tree.jl reach`, `record/reach.tsv`) gave the count of stale
method instances for each of 2,176 method definitions of the kernel. The median is 5, and the
largest count is 2,268.

**The test parts.** Each worktree runs the 10 kernel parts of the probes H1 to H5 once before its
change (the setup) and once after it.

**The stock way** is the cycle of today, from `CLAUDE.md` of projectured-julia, on the Julia of
today. Each worktree has its own depot, a new copy of the seed by hard links, and its own test
session in its own job of `bounded-run`, with 6 GB and 6 cores:

```
tool/run-tests.jl --stay SESSION --workers auto --threads 2 --memory-from auto
```

The driver writes the request files of a session as `--send` writes them. Before each request, the
workers of a session apply the changes of the files with Revise. The worktree environment compiles
each package with no recorded calls, so each part compiles what it uses. Each session ran its parts
in 2 workers. A session grew the cap of its job from 6 GB to 10.5 GB (W0) or to 12.5 GB (W1,
W2), and the peak of each job was 1.6 to 1.7 GB.

**The server way** runs on the Julia of the branch `fork-threads` (the Julia of today, plus the
branches `gc-freeze` and `fork-threads`). One job of `bounded-run` holds the tree, with 18 GB and
18 cores:

```
root holder R      B0: the images of the kernel test package with the recorded calls
├─ holder B1       a load of the file of changes from B0 to B1
│  ├─ holder B2    a load of the file of changes from B1 to B2
│  │  └─ holder W2
│  └─ holder W1
└─ holder W0
```

A compiler child is a fork of a holder. It compares the text of the version of its holder with the
text of its target, evaluates each changed top-level expression
(`SourceDiff.changed_expressions`), compiles again each stale method instance, writes the file of
changes at its exit, and a link makes the file of code. The holder of the target is a fork of the
same holder, which loads the file. Each holder empties its leaf cache, freezes its heap and waits.
A part is a fork of the holder of its worktree with 2 + 1 threads. A holder runs at most 3 parts at
a time, as a session with 6 cores and 2 threads for each worker.

**The measures.** A sampler reads `/proc/PID/smaps_rollup` of each process of the jobs of the way
every half second. A process of the server way belongs to the holder of its nearest ancestor, so a
compiler child and a part belong to the holder that forked them. A process of the stock way belongs
to the job of its worktree. The control groups of the jobs give the processor time.

## The results of H6

The tables of each run are in [record/analysis.md](record/analysis.md).

**The setup.** The stock way had the three worktrees ready after 41 s. A session of W1 or W2
compiles the three packages that its point changed in 9 s. The server way had them ready after
152 to 154 s:

| step of the server way | run 1 | run 2 |
| --- | --- | --- |
| R loads and waits | 1.8 s | 1.4 s |
| W0: fork, then the 10 parts | ready at 2.6 s | ready at 2.2 s |
| compiler child of B1: 771 stale; compile; peak | 49.6 s; 35.8 s; 1,979 MB | 49.3 s; 35.7 s; 2,067 MB |
| the load of B1: 2,797 code instances; B1 has alone after the load | 59 ms; 31 MB | 62 ms; 45 MB |
| compiler child of B2, a fork of B1: 767 stale; compile; peak | 101.9 s; 73.6 s; 3,667 MB | 100.7 s; 73.2 s; 3,698 MB |
| W2 ready | 154.4 s | 152.5 s |

The two compiler children of the points take 274 to 277 s of the 292 to 296 s of processor time
of the setup.

**After the edit.**

| worktree | the way | the compiler child | the load | the 10 parts | edit to last result |
| --- | --- | --- | --- | --- | --- |
| W0 | server | 1.2 s, 4 stale, peak 465 MB | 42 ms | 0.73 to 0.76 s | 2.0 to 2.1 s |
| W1 | server | 60 s, 529 stale, peak 2.2 to 2.3 GB | 52 ms | 0.74 to 0.76 s | 60.8 to 61.5 s |
| W2 | server | 136 s, 2,618 stale, peak 3.9 to 4.3 GB | 126 ms | 0.75 to 0.76 s | 137.2 to 137.4 s |
| W0 | stock | Revise, then each part compiles what it uses | | | 14.5 to 14.9 s |
| W1 | stock | | | | 14.1 to 14.4 s |
| W2 | stock | | | | 12.3 to 16.5 s |

In the stock way, the first result came 3.8 to 7.3 s after the edit.

**Memory at rest.** When the three worktrees are ready and no part runs:

| the way | what | Pss | alone |
| --- | --- | --- | --- |
| stock | the session of a worktree, with its 2 workers | 988 to 1,491 MB | 953 to 1,422 MB |
| server | R | 104 to 112 MB | 23 to 26 MB |
| server | the holder of a point, B1 or B2 | 61 to 81 MB | 1 MB |
| server | the holder of W0 or W1 | 61 to 63 MB | 0 to 1 MB |
| stock | the sum of all processes | 3,782 to 3,909 MB | |
| server | the sum of all processes | 683 to 707 MB | |

So one more worktree costs 1.0 to 1.5 GB in the stock way, and 60 to 80 MB in the server way.
The sample of W2 of the server way came as its last parts ended, so its row is not given. After
its large change, the holder of W2 has 76 to 77 MB alone, from the load of its file of 11,580
code instances.

**The peaks.** The peak of the sum of Pss is about the same in both ways: 3.8 to 4.9 GB. In the
server way, a compiler child makes the peak: the processes of W2 have 3.7 to 4.2 GB Pss at the
peak, nearly all in its compiler child.

## What the results of H6 show

- **The tree holds.** A chain of two loads (R, B1, B2), forks at each level, three compiler
  children at the same time on three holders, and 120 parts in forks: each part passes.
- **The memory at rest scales.** A holder shares nearly all its pages with its parent.
- **The time and the processor time do not scale with this compile rule.** The compiler child
  compiles each stale method instance. Most of them are not used by the parts. The stock way
  compiles only what a part calls, when it calls it.
- **A long chain costs at each point.** B2 can start its compiler child only after B1 loaded.
  Each point compiles all its stale code, so W2 was ready only after 152 s.

## The facts found in the work

- A holder must serve other requests while its compiler child runs. In the first check, the root
  holder waited for the compiler child of B1, and the fork of W0 waited 50 s.
- A compiler child of B2 or W2 needs more time and more memory than a compiler child of B1 for a
  similar count of stale instances: 73.6 s and 3.6 GB for 767 stale in B2, against 35.8 s and
  1.9 to 2.0 GB for 771 in B1. The cause is not examined.
- A test session of today stores the record of a run of a commit with no change in the store of
  the records of the user. W0 is at the commit of `main`, so a session of W0 writes a record of
  `main`. The driver gives each session a copy of the store (`PROJECTURED_TEST_RECORDS`).
- `bounded-run` takes its pool of cores from the affinity of the process that starts a job. So the
  driver of the stock way runs in a job with no limit of cores.
- A change can prefix only the body of a long-form `function`. The body of the short form
  `f(x) =` on a new line can not take the prefix `nothing; `.
- `test_kernel_layering` reads the source files of the kernel. In the server way it reads the files
  of B0 at the neutral path. The changes add no name, so it gives the same result.
- The file of a compiler child holds the closures that the child runs, and the load scans the
  source of each method of the file (`scan_new_method!`, `bindinginvalidations.jl`). It refused a
  closure whose source names the type of another closure, because Julia makes that type after the
  last `require`: `AssertionError: !image_backedges_only`. The work of a thread of the inference
  is a value of a struct with a call method, not a closure.
- An interpreter keeps the local results of each inference that it ran. With one interpreter for
  each thread, the preparation child of R held 7,982 MB alone after the inference and peaked at
  11,638 MB; with one for each instance, 3,959 MB and 7,624 MB.
- A full collection after the inference gave back almost no memory: 3,773 MB alone before it,
  3,776 MB after.
- `bounded-run` keeps 6 GB of the free memory in reserve, and counts the cap of each running job.
  So the tree can not start from a job of 1 GB when the cap of the tree and that 1 GB pass the free
  memory less the reserve. The run server-p1 came after stock-p2 for this reason.

## Not examined

- Inference on more than one thread in the kernel run: H7 beat the bar there without it.
- The whole platform suite, and the suites of the domains.
- A split of one large function for the work of LLVM. The section "The exit of a compiler child"
  shows what the long piece holds.
- Collector threads in a compiler child: they need a change of Julia.
- A compiler child that does not mark the 187 calls with no entry point again, and a selection
  that leaves out the code that R compiled with the JIT.
- The level 0 for the code of the product, and a share of the partitions by the cost of each
  level in place of its weight.
- The 0.76 s of the exit before LLVM, and the time of `InstCombinePass` on a large function.
- Two worktrees with the same change, which can share the file of changes.
- The cause of the larger cost of the compiler children below B1.

## How to run

The driver runs the way, the sampler and the changes, and writes the changes back at the end.

```bash
S=documentation/study/one-server/holder-tree
# the stock way: outside a sandbox, in a job with no limit of cores
bounded-run start h6-stock --memory 1G --time 45m -- python3 $S/drive.py stock $S/config-kernel.json OUT
# the server way: in the sandbox of the worktree at main, with the Julia of fork-threads
bounded-run start h6-server --memory 18G --cores 18 --time 30m -- \
  env JULIA_WORKTREE_JULIA=.../julia-fork-threads/usr/bin/julia \
  JULIA_LOAD_PATH=":RECORDED-ENV:WORKTREE/environment/build-compiler-server" \
  julia-worktree run WORKTREE -- python3 $S/drive.py server $S/config-kernel.json OUT
python3 $S/analyze.py OUT...
```

`RECORDED-ENV` is an environment whose preference file sets `precompile_calls = "recorded"` for
`ProjecturedKernelTest`, as in H1. The platform sample needs no such environment: its load path is
`":WORKTREE/environment/build-compiler-server"`, and its config is `config-platform-parts.json`.
Before its first run, make the sample and the record of its calls in the same sandbox:

```bash
J="julia --startup-file=no --threads=1 --gcthreads=1,0 --project=environment/all $S/holder_tree.jl"
O="--package ProjecturedPlatformTest --suite test_platform"
$J list /var/tmp/h6/platform-parts.txt $O        # then take the sample into platform-sample.txt
$J record /var/tmp/h6/calls-platform $O --parts-file /var/tmp/h6/platform-sample.txt
```
 The folders `/var/tmp/h6/points/B0`, `B1` and `B2` hold
`package/ProjecturedKernel` and `source/kernel` of each point: a compiler child compares them.

The runs of the improvements use plain folders in place of worktrees, and options of the driver:

```bash
# the folders of the points and of the worktrees, from the commits of the points
for n in 0 1 2; do git -C projectured-julia archive COMMIT-B$n package/ProjecturedKernel source/kernel | tar -x -C /var/tmp/h8/points/B$n; done
for n in 0 1 2; do cp -a /var/tmp/h8/points/B$n /var/tmp/h8/work/W$n; done
# one run; each --set gives one key of the config
... python3 $S/drive.py server $S/config-platform-folders.json OUT \
  --set 'store="/var/tmp/h8/store"' --set 'only_reached=true' --set 'parts_at_a_time=10' --set 'rest_seconds=2' \
  --set 'serve_args=["--prepare","parts","--calls","/var/tmp/h8/calls-platform","--infer-threads","16","--opt-level","1"]'
```

A run of the stop adds `"--stop"` (or `"--check-stop"`) to `serve_args`, and runs on the Julia
of the branch `generated-bodies` with
`JULIA_WORKTREE_JULIA=.../julia-generated-bodies/usr/bin/julia`. With `"--refuse-jumps"` in
`serve_args` as well, a holder writes no jump, and each old entry takes the way back. The first
run with a new build of Julia compiles the package files of the depot again, so its setup takes
longer. The check of the rules runs in one process with the same Julia:

```bash
bounded-run start check-rules --memory 4G --time 10m -- \
  .../julia-generated-bodies/usr/bin/julia --startup-file=no $S/check_rules.jl
```

## The files

- `holder_tree.jl`: the holder, the compiler child, the part, and the trial of the reach.
- `stop.jl`: the stop of a change at an equal summary, for the options `--stop`,
  `--check-stop` and `--refuse-jumps`.
- `check_rules.jl`: a check of the rules of the list of the stop, of the rule of the generators
  and its compare of two bodies, of the rule of N6, of the compare of a refined result as an
  object, and of the compare of the form of the entry, on small cases, in one process.
- `level_probe.jl`: the probe of the levels: the JIT compile and the run of five test functions
  of the platform sample at level 1, at level 0 and in the interpreter.
- `workload_probe.jl`: probe 1 of the waits of a workload: where the time of the steps of
  `run_file_workload(TextFile)` goes.
- `quiet_probe.jl`: probe 2 of the waits of a workload: what the quiet time of 0.25 s catches,
  and with `--plain` the time of each real workload.
- `code_check.jl` and `code_check.py`: the check of the compiled code of the workloads, for the
  sides `before`, `after`, `wait`, `pointer` and `apart`.
- `drive.py`: the driver of both ways, the sampler, and the changes.
- `analyze.py`: the measures of runs.
- `config-kernel.json`: the points, the worktrees, the changes, the parts and the limits.
  `config-kernel-parts.json` is the same with the rule of H7 for the holders.
  `config-platform-parts.json` is the platform sample, with the rule of H7 and inference on 16
  threads.
- `record/stock-1`, `stock-2`, `server-1`, `server-2`: the rows of each run (`events.tsv`,
  `parts.tsv`, `samples.tsv`, `processes.tsv`, `summary.json`), the facts of each compiler child
  (`facts-*.tsv`), and the logs of the holders or of the sessions.
- `record/reach.tsv`: the trial of the reach. `record/trace.tsv`: the calls that the 10 parts
  compile in one fork after one change.
- `record/analysis.md`: the tables of the four runs of H6. `record/analysis-h7.md`: the tables
  of the runs of H7, `stock-3`, `h7-server-1`, `stock-4` and `h7-server-2`.
- `record/calls`: the record of the calls of each part (`PART.jl`), its facts (`PART.tsv`) and
  its log.
- `record/stock-p1`, `stock-p2`, `server-p1`, `server-p2`: the runs of the platform sample, in
  the form of the runs above. `record/analysis-platform.md`: their tables.
- `config-platform-folders.json`: the platform sample with plain folders for the worktrees, for
  the runs of the improvements.
- `record/less-time-and-memory`: the runs of the improvements, in the form of the runs above,
  with the reached parts of each worktree (`reached-*.tsv`), the calls with no entry point
  (`lacking.txt`), the facts of the new record of the calls, and the tables of the runs
  (`analysis.md`).
- `record/equal-summary`: the runs `named-1` and `cone-1` of the count for a stop of a change at
  an equal summary, in the form of the runs above, and their tables (`analysis.md`). The run
  `cone-1` has `"--count-cone"` in its `serve_args`. The runs of the stop are there too:
  `stop-s1a` and `stop-s1b` (the base), `stop-s2a`, `stop-s2b` and `stop-s4a` (the trace, no
  stop), `stop-s3f`, `stop-s3g` and `stop-s4h` (the stop in the work), `stop-s5a` and `stop-s5b`
  (the check of the kept code, with the two sources and the reads of each difference), and
  `stop-s6a` and `stop-s6b` (the measure). A run of the stop has the facts of each child
  (`facts-*.tsv`), and the facts of each holder in the rows `loaded` of `events.tsv`. The run
  `rule-4` is the count of the rules of the audit: it has `"--count-rules"` in its `serve_args`,
  the counts `rule_*` in the facts, and the notes of each holder (`stop-holder-*.tsv`). The
  folders `audit-exct` and `audit-old-instance` have the output of the two probes of the audit.
  The runs of the rules have the counts of old bodies in `parts.tsv` and in the facts:
  `door-1a` (no stop) and `door-1b` (the stop with no rule), `door-2` (the rules and the jumps),
  and `door-4` (the forward, with the code that the stock check refused in
  `stop-refused-*.tsv`). The runs with the Julia of `current-code` are `current-3` (the stop),
  `current-4` (the check of the kept code, with `check-*.tsv` and the sources of each
  difference), and `current-5a` and `current-5b` (the measure). The run `proof-3` is the stop
  with the checks of the form of the entry and of the refined result as an object, and its facts
  have the counts `stop_refined_*`. The folders `call-form` and `pass-probe` have the output of
  the probes `equal-summary/trace/call_form_probe.jl` and `equal-summary/trace/pass_probe/`. The
  folders `unread-generator` and `unread-atomic-copy` have the output of the probes
  `equal-summary/trace/generator_macro_probe.jl` and `equal-summary/trace/atomic_copy_probe/`.
  The runs with the Julia of `atomic-copies` are `close-5` (the stop with the first form of the
  rules of D6, D7 and N6), `close-6` (the same with `--refuse-jumps`), `close-7` (the check of
  the kept code) and `close-8a` and `close-8b` (the measure). The runs with the Julia of
  `generated-bodies` are `exact-5` (the stop with the exact rule of the generators), `exact-6`
  (the check of the kept code) and `exact-7a` and `exact-7b` (the measure). A run of the stop
  has the notes of the rules of a holder in `stop-child-*.tsv` and `stop-holder-*.tsv`: of each
  holder in `close-6` and `close-8a`, of W1 and W2 in `close-8b`, and of W2 in the others. The
  folders
  `close-1-generator`, `close-4-generator`, `exact-1-generator` and `exact-4-generator` have the
  output of the probe `equal-summary/trace/generator_stop_probe/`, and `close-1-atomic` and
  `close-4-atomic` that of `equal-summary/trace/atomic_copy_probe/` with a chain of callees.
- `record/exit`: the runs of the exit of a compiler child, in the form of the runs of the stop,
  with the image timings of W2 (`image-timings-W2.txt`), the times of the files that each child
  wrote (`file-times.txt`) and the functions of each partition of W2 (`partitions-W2.txt`).
  `exit-1` is the exit before the change (the Julia of `generated-bodies`), `exit-2` has the
  times of the passes of LLVM of W2 (`passes-W2.txt`), and `level-probe` the output of
  `level_probe.jl`. With the Julia of `image-levels` and `--test-level 0`: `level-3` (the checks)
  and `level-4a` and `level-4b` (the measure).
- `record/workload`: the waits of a workload. `steps-1.log` and `steps-2.log` are probe 1
  before and after the change, `quiet-1.log` and `quiet-2.log` probe 2. `code-check-1` holds the
  lists of `--trace-compile` of each side, the lines that each side lacks (`missing.txt` for the
  side `after`, `missing-SIDE.txt` for the others) and adds (`only-SIDE.txt`), and the times of the runs (`halves.log`). `workload-a` and
  `workload-b` are the runs of the tree, in the form of the runs of the stop.
- `record/calls-platform`: the facts of the record of each platform part (`PART.tsv`), its log,
  the list of the fast parts and the sample. The calls themselves (16 MB) are not in the study:
  `holder_tree.jl record` makes them again.
