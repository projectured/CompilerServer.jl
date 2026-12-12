# The tree of holders needs less time and memory

> **Status (2026-12-12): the owner said "write the potential improvements into a plan and let's
> probe". The probes start.**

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

### P0 The setup of the runs, and the base run

1. Make the folders of the points B0, B1 and B2 again from the commits `8982cf753`, `05d92309b`
   and `670e5c157` of projectured-julia. Only the server way runs, so each worktree is a plain
   folder with the kernel sources of its point, and no worktree of git or depot is needed.
2. Make the record of the calls of the 10 parts again (`holder_tree.jl record`): the traces of
   step 4 are not in the study.
3. Run the base: the run of step 4 with no change. Its numbers must repeat those of `server-p1`
   and `server-p2`. The child also writes the time of the collector during inference (a fact for
   P5), the list of the reached parts (for P2) and the count of P7. These are facts only: they
   change no work of the run.

### P1 The files of the holders on disk

1. A config key `store` names a folder. When the folder of a holder (R, B1, B2) is in the store,
   the driver sends `load` with that folder and sends no `compile`. When it is not, the driver
   makes the file as today and copies it into the store.
2. Run one time with an empty store (the first setup after a commit), and one time with the full
   store (a later setup). The second run starts a new process R, so it also shows whether a
   process that did not fork the child can load its file.
3. The measures: the setup time, the peak and the processor time of the setup, for both runs; and
   each measure after the edit, which must not get worse.

### P2 Only the reached parts

1. From the base run: for each worktree, the parts that the child lists as reached. And for each
   part that is not reached, its compile time after the change against its compile time before:
   a part that the list missed compiles again, and the run shows it.
2. A config key `only_reached`: after the change, the driver runs only the reached parts of each
   worktree. One run.
3. The measures: the edit to the last result of each worktree, and the processor time after the
   edit.

### P3 A lower level of optimization

1. An option `--opt-level N` of `holder_tree.jl`: a compiler child sets the level of Julia to N
   before its exit.
2. One run with the level 1.
3. The measures: the time, the processor time and the peak of each child; the time of the parts
   before and after the change; and each measure of the run.

### P4 All the cores for the machine code

1. One run with the full store of P1 and with no `--image-threads` option, so the exit uses each
   core of the job.
2. The measures: the time and the peak of each child, and each measure after the edit.

### P5 The collector during inference

1. From the base run: the time of the collector in the inference of each child.
2. If that time is more than a fifth of the inference of the child of W2, one run where a child
   infers with the collector off, and collects one time after the inference.
3. The measures: the inference time and the peak of each child.

### P6 All the parts at one time

1. One run with `parts_at_a_time` = 10.
2. The measures: the time of the parts of each worktree, the edit to the last result, and the
   peak of the sum of Pss.

### P7 The count for the stop at an equal summary

1. In the child, after the apply: each method instance whose code the change ended, and of these
   the instances of a changed method and the instances whose ended code holds inlined code of a
   changed method (from the debug information of the code instance).
2. The measure, for each worktree: the count of the ended instances, and the count that a stop
   at an equal summary would still compile. This count is a lower limit: a caller that inference
   gave a result from the body of the changed method with constant arguments also needs new code,
   and the count does not find it.

### P8 The improvements together

1. The rule for what goes in, a decision of the assistant: an improvement goes into the last run
   when its probe made a measure better and made no measure worse than the bar of the stock way.
   The report names each measure that an improvement made worse than the base run.
2. Two runs with these improvements together.
3. The table of the result: the bar of the stock way, the base (P0), and the two runs.

### P9 The results

The results go into `documentation/study/one-server/holder-tree/README.md`, into the README of
the study, and into this plan. The record of each run goes into `holder-tree/record/`.

## 5. Not in this plan

- The change of Julia for the stop at an equal summary.
- The whole platform suite, and the suites of the domains.
- A new run of the stock way.
- The implementation of the tree of holders in a product.
