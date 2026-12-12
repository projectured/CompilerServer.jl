# The tree of holders needs less time and memory

> **Status (2026-12-12): done. The owner said "write the potential improvements into a plan and
> let's probe". Each probe ran. Five improvements together take the edit to the last result of the
> three worktrees from 8.7 / 17.9 to 18.0 / 46.5 to 47.6 s to 2.0 to 2.1 / 17.5 to 18.0 / 34.6 to
> 35.1 s, and a setup after the first from 108 s to 13 s. One improvement is not usable (the
> collector off). The count for the stop at an equal summary: 87 method instances in place of
> 13,514 for the large change.**

## 1. The frame

- **The goal** is the goal of the session: a more efficient use of the resources and a shorter
  development cycle. The three measures are the time from an edit to the result of a test part,
  the memory that one more agent costs, and the machine time of the tests and of the waits.
- **The base** is the result of step 4 of the probe H6 in
  `plan/done/the-probes-show-whether-a-tree-of-holders-holds.md`: the tree of holders with a
  sample of 10 parts of the platform suite, three worktrees W0, W1 and W2 at the points B0, B1 and
  B2, with a small, a medium and a large change at the same time. The tree beats the cycle of
  today in each measure there. This plan tries to make the tree better than that result.
- **A probe changes one thing** of the run of step 4 and measures the same things. Each probe is
  compared with the base run of this plan (P0), on the same machine and the same day.
- **The bar of the stock way** is the pair of runs `stock-p1` and `stock-p2` of step 4. This plan
  makes no new run of the stock way.
- **The list of the probes is fixed.** A new probe needs the word of the owner.
- **No change of Julia and no change of a product.** The code of each probe is in
  `documentation/study/one-server/holder-tree/`, on the branch `one-server`. The Julia is that of
  the branch `fork-threads`, as in step 4.
- **The owner judges each result.** Section 4 has a rule only for what goes into the last run.

## 2. Where the time and the memory go

The numbers are those of the run `server-p2` of step 4 (1 MB = 1,024 kB).

| the piece | time | what it is |
| --- | --- | --- |
| the setup, until the three worktrees are ready | 108.2 s | |
| of it: R loads the images | 5.8 s | |
| of it: the preparation child of R | 56.6 s | 11,345 marked instances; the peak of the setup, 6,697 MB |
| of it: the children of B1 and of B2, one after the other | 10.5 s and 27.6 s | |
| of it: the parts of a worktree before the change | 6.4 s | |
| the edit to the last result of W2 (the large change) | 46.9 s | |
| of it: the compiler child | 39.8 s | 6,687 marked instances; 178 s of processor time; a peak of 5,063 MB |
| of the child: the apply and the scans | 1.0 s | |
| of the child: inference on 16 threads | 10.9 s | |
| of the child: the exit, which makes the machine code and writes the file | about 27.5 s | on 8 threads |
| of it: the load of the file in the holder | 0.5 s | |
| of it: the 10 parts, 3 at a time | 6.5 s | `test_file_workload` alone takes 5.6 to 5.8 s |
| the edit to the last result of W0 (the small change) | 8.5 s | the child takes 1.7 s, the parts 6.7 s |

## 3. The improvements

Each improvement has one probe in section 4.

1. **The files of the holders stay on disk.** The preparation child of R compiles the same code
   in each setup. The children of B1 and of B2 compile the same code for each worktree that
   starts at their commit. A file of changes that a child wrote can stay in a store, with the
   commit as its key. A later setup only loads it. The first setup after a commit makes the file,
   as today.
2. **Only the parts that a change reaches run.** After the apply, a compiler child knows each
   recorded call of each part whose code the change ended. A part with no such call has the same
   code as before, so its result is the same. The child already marks only the calls that lost
   their code. So this improvement lowers the time of the parts and not the time of the child.
3. **A lower level of optimization for the machine code of a compiler child.** The exit of a
   child makes the machine code with the level of the process (`-O2`). The level `-O1` does less
   work in LLVM. The parts then run code that is less optimized.
4. **All the cores for the machine code.** Step 4 limits the exit to 8 threads, to keep the peak
   of the preparation child of R under the bar. With improvement 1, that child is not a part of a
   later setup. Then each child can use each core of the job.
5. **Less work of the collector during inference.** A compiler child has one collector thread,
   and 16 threads that infer and allocate. The share of the collector in the 10.9 s is not known.
   If it is large, a child can infer with the collector off, at the cost of a higher peak.
6. **All the parts of a worktree at one time.** The driver runs 3 parts at a time. The longest
   part takes 5.6 to 5.8 s of the 6.5 s.
7. **The stop of a change at an equal summary.** A change that keeps the result type and the
   effects of a method ends the code of each caller today. With a stop, only the method and the
   callers that hold a copy of its body (inlined code) need new code. The stop needs a change of
   Julia, which is not in this plan. This plan only counts how much code the stop would leave to
   compile, so that the owner can judge the worth of that change.

## 4. The probes

Each run is the run of step 4 (`drive.py server` with `config-platform-parts.json`), in one job of
`bounded-run`, with the changes that the probe names. The measures of each run are those of step
4: the edit to the last result of W0, W1 and W2, the time until the three worktrees are ready, the
sum of Pss at rest and its peak in the setup and after the edit, and the processor time of the
setup and after the edit.

### P0 The setup of the runs, and the base run — done

1. Make the folders of the points B0, B1 and B2 again from the commits `8982cf753`, `05d92309b`
   and `670e5c157` of projectured-julia. Only the server way runs, so each worktree is a plain
   folder with the kernel sources of its point, and no worktree of git or depot is needed.
2. Make the record of the calls of the 10 parts again (`holder_tree.jl record`): the traces of
   step 4 are not in the study.
3. Run the base: the run of step 4 with no change. Its numbers must repeat those of `server-p1`
   and `server-p2`. The child also writes the time of the collector during inference (a fact for
   P5), the list of the reached parts (for P2) and the count of P7. These are facts only: they
   change no work of the run.

**The result.** The folders are in `/var/tmp/h8`. The runs start in the sandbox of the worktree
`projectured-julia-copy-parent`, which is at `8982cf753`, each in a job with 14 GB and 18 cores.
The record took 139 s and has 18,904 calls, as in step 4. The base repeats step 4 in two runs
(`base-1`, and `store-1`, which only copies its files into an empty store): the edit to the last
result 8.7 / 17.9 to 18.0 / 46.5 to 47.6 s, the worktrees ready after 108.3 to 108.7 s, the peak
6,833 to 7,007 MB in the setup and 5,518 to 5,550 MB after the edit, the processor time 464 to
467 s and 240 to 242 s.

Decisions of the assistant in the work:

- The runs after P1 take the files of R, B1 and B2 from the full store, which saves 95 s for each
  run. Their base for the measures after the edit is the run `store-2`.
- From the run `opt1-1` on, the driver waits 2 s between the ready of the last worktree and the
  write of the changes (`rest_seconds`). The sum of Pss at the moment when the last parts end is
  not the memory at rest: it was 658 to 1,490 MB in runs with equal holders, and 903 to 929 MB
  after the wait.
- The list of the reached parts counts only the calls whose code the change ended. 187 calls of
  the records have no entry point before any change (a fact below), and the first form of the
  list counted them for each part.

### P1 The files of the holders on disk — done

1. A config key `store` names a folder. When the folder of a holder (R, B1, B2) is in the store,
   the driver sends `load` with that folder and sends no `compile`. When it is not, the driver
   makes the file as today and copies it into the store.
2. Run one time with an empty store (the first setup after a commit), and one time with the full
   store (a later setup). The second run starts a new process R, so it also shows whether a
   process that did not fork the child can load its file.
3. The measures: the setup time, the peak and the processor time of the setup, for both runs; and
   each measure after the edit, which must not get worse.

**The result** (`store-1`, `store-2`). A new process R loads the files that the children of
another run wrote: R in 430 ms (153,959 code instances), B1 in 41 ms, B2 in 153 ms. Each of the
60 runs of a part passes. A later setup takes 13.1 s (108.3 to 108.7 s), 22 s of processor time
(464 to 467 s) and a peak of 2,944 MB (6,833 to 7,007 MB). The measures after the edit stay:
8.4 / 17.7 / 46.0 s. The three files have 349 MB on disk (R 242 MB, B1 24 MB, B2 83 MB).

### P2 Only the reached parts — done

1. From the base run: for each worktree, the parts that the child lists as reached. And for each
   part that is not reached, its compile time after the change against its compile time before:
   a part that the list missed compiles again, and the run shows it.
2. A config key `only_reached`: after the change, the driver runs only the reached parts of each
   worktree. One run.
3. The measures: the edit to the last result of each worktree, and the processor time after the
   edit.

**The result** (`reached-1`). The change of W0 reaches 0 of the 10 parts, that of W1 6
(`test_primitive`, `test_widget_tree`, `test_roster_table`, `test_program_task`,
`test_file_workload`, `test_window_wrap`), that of W2 10. In three runs where each part ran, no
part outside a list compiled more after the change than before it. The last result of W0 comes
after 2.1 s (8.4 to 8.7 s), that of W1 after 17.3 s (17.7 to 18.0 s). The processor time after
the edit is 233 s (237 s). The child of W0 still works 1.8 s: it marks the 187 calls with no
entry point again.

### P3 A lower level of optimization — done

1. An option `--opt-level N` of `holder_tree.jl`: a compiler child sets the level of Julia to N
   before its exit.
2. One run with the level 1.
3. The measures: the time, the processor time and the peak of each child; the time of the parts
   before and after the change; and each measure of the run.

**The result** (`opt1-1`, with an empty store of its own). The first run failed at the load of
the file of R: Julia refuses a package file whose level is not the level of the process
("Pkgimage flags mismatch"). So a holder sets the level of the file for the time of the load. The
child of R takes 46.5 s (55.4 to 56.1 s) and 194 s of processor time (268 s), that of B2 24.0 s
(27.8 s), that of W2 34.0 s (39.5 to 40.5 s) and 135 s (177 to 178 s). The children of B1 and of
W1 gain nothing. The edit to the last result of W2 takes 41.1 s (46.5 to 47.6 s). The processor
time is 351 s in the setup and 192 s after the edit. The peaks stay, and the parts take 6.3 to
6.5 s, as before.

### P4 All the cores for the machine code — done

1. One run with the full store of P1 and with no `--image-threads` option, so the exit uses each
   core of the job.
2. The measures: the time and the peak of each child, and each measure after the edit.

**The result** (`cores-1`, against `store-2`). The child of W2 takes 32.1 s (39.1 s), and its
last result comes after 38.9 s (46.0 s). The peak after the edit is 5,846 MB (5,344 MB), and the
processor time after the edit 260 s (237 s). The child of W1 gains nothing: 11.6 s (11.3 s).

### P5 The collector during inference — done: not usable

1. From the base run: the time of the collector in the inference of each child.
2. If that time is more than a fifth of the inference of the child of W2, one run where a child
   infers with the collector off, and collects one time after the inference.
3. The measures: the inference time and the peak of each child.

**The result** (`gcoff-1`). The collector takes about half of the inference: 6.1 of 12.3 s in the
child of R, 3.3 of 6.3 s in that of B2, 4.9 to 6.0 of 10.0 to 11.2 s in that of W2. With the
collector off, the child of W1 infers in 1.1 s (1.4 s), and its peak is 3,391 MB (1,895 MB). The
child of W2 had 12.9 GB after 7 s, and the limit of the job (14 GB) stopped it. The driver wrote
the sources back. A child has one collector thread; more need a change of Julia.

### P6 All the parts at one time — done

1. One run with `parts_at_a_time` = 10.
2. The measures: the time of the parts of each worktree, the edit to the last result, and the
   peak of the sum of Pss.

**The result** (`parts10-1`, against `store-2`). The parts of a worktree take 5.7 to 5.8 s (6.2
to 6.5 s). The edit to the last result is 7.9 / 16.9 / 46.0 s (8.4 / 17.7 / 46.0 s). The peak is
3,096 MB in the setup (2,944 MB) and 5,530 MB after the edit (5,344 MB).

### P7 The count for the stop at an equal summary — done

1. In the child, after the apply: each method instance whose code the change ended, and of these
   the instances of a changed method and the instances whose ended code holds inlined code of a
   changed method (from the debug information of the code instance).
2. The measure, for each worktree: the count of the ended instances, and the count that a stop
   at an equal summary would still compile. This count is a lower limit: a caller that inference
   gave a result from the body of the changed method with constant arguments also needs new code,
   and the count does not find it.

**The result** (the same numbers in each run):

| the change of | ended instances | of a changed method | with inlined code of a changed method | code instances that the child writes today |
| --- | --- | --- | --- | --- |
| B1 (3 methods) | 2,949 | 3 | 0 | 8,234 |
| B2 (3 methods) | 6,784 | 316 | 69 | 22,785 |
| W1 (3 methods) | 3,502 | 28 | 4 | 9,626 |
| W2 (5 methods) | 13,514 | 85 | 2 | 49,755 |

The change of W0 ends no code that an image holds. Of the ended instances, 88 % hold inlined code
of some method, so the debug information is there. A method with keyword arguments has a body
method with a new name after each evaluation; the count does not take its instances as instances
of a changed method.

### P8 The improvements together — done

1. The rule for what goes in, a decision of the assistant: an improvement goes into the last run
   when its probe made a measure better and made no measure worse than the bar of the stock way.
   The report names each measure that an improvement made worse than the base run.
2. Two runs with these improvements together.
3. The table of the result: the bar of the stock way, the base (P0), and the two runs.

**The result.** The improvements 1, 2, 3, 4 and 6 go in. Improvement 4 makes the peak after the
edit 0.5 GB higher and the processor time after the edit 23 s higher than the base; both stay
under the bar. The run `all-1` starts with an empty store (the first setup after a commit), the
run `all-2` with the full store (a later setup). A third run, `timings-1`, is `all-2` with the
times of the steps of LLVM (`--image-timings`): the assistant added it to find why the child of
W1 gains nothing.

| measure | the bar (stock way) | the base | `all-1` | `all-2`, `timings-1` |
| --- | --- | --- | --- | --- |
| the edit to the last result: W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 8.7 / 17.9 to 18.0 / 46.5 to 47.6 s | 2.0 / 18.0 / 35.1 s | 2.0 to 2.1 / 17.5 to 17.7 / 34.6 to 35.0 s |
| the three worktrees ready | 284.6 s | 108.3 to 108.7 s | 84.5 s | 12.5 to 13.2 s |
| the peak of the sum of Pss: setup / after the edit | 8,613 / 12,033 MB | 6,833 to 7,007 / 5,518 to 5,550 MB | 7,165 / 5,633 MB | 3,047 to 3,273 / 5,730 to 5,846 MB |
| the processor time: setup / after the edit | 946 / 301 s | 464 to 467 / 240 to 242 s | 384 / 203 s | 23 / 199 to 202 s |
| the sum of Pss 2 s after the last ready | 8,585 MB | not sampled so | 904 MB | 907 to 929 MB |

- The peak is 2 to 5 % higher than the base: 7,165 MB in the first setup, and 5,633 to 5,846 MB
  after the edit.
- The child of W2 takes 28.4 to 28.8 s: the apply and the scans 1.4 s, inference 10.3 s, LLVM
  9.5 s, and about 7 s for the rest of the exit.
- The child of W1 takes 11.7 to 12.1 s, as in the base. One of its 18 pieces of the work of LLVM
  takes 6.8 s of the 7.3 s; the others have 24.8 s of processor time together. The build of an
  image does not split that piece.

**The facts for a next plan,** each not in the list of this plan:

- 187 calls of the records get no entry point from any file: their valid code instance is in an
  image of the seed, with no machine code. Each child marks them again, and each process
  compiles them with the JIT.
- The file of each child holds the 829 code instances that R compiled with the JIT before its
  freeze.
- A child has one collector thread, and the collector takes about half of the inference.
- One piece of the work of LLVM bounds the child of a medium change.
- The stop at an equal summary would leave 87 instances in place of 13,514 for the large change.

### P9 The results — done

The results are in `documentation/study/one-server/holder-tree/README.md`, in the README of
the study, and in this plan. The record of each run is in
`holder-tree/record/less-time-and-memory/`.

## 5. Not in this plan

- The change of Julia for the stop at an equal summary.
- The whole platform suite, and the suites of the domains.
- A new run of the stock way.
- The implementation of the tree of holders in a product.
