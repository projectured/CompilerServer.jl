# The probes show whether a tree of holders holds

> **Status (2026-12-12): approved by the owner ("Yes"). The probes H0, H1, H2 and H3 are done:
> the probes with no change of Julia. The owner then said "Yes" to the start of H4, and H4 is
> done. The owner said "yes" to the start of H5 on 2026-12-12, with a first try that needs no
> change of Julia. That try is done, and it removes the cost of the leaf cache. The owner said
> "yes" to the start of H6 on 2026-12-12, and gave the shape of the run. The kernel run of H6
> (its step 3) is done. The owner then said on 2026-12-12: "whatever I said before, we need to
> beat the stock method in every measure, so let's cook for that". That is the start of H7. H7 is
> done (2026-12-12): with its rule, the tree beats the cycle of today in each measure. The owner
> said "yes, run the platform sample" on 2026-12-12, and step 4 of H6 is done: with the rule of H7
> and inference on 16 threads, the tree beats the cycle of today in each measure for a sample of
> 10 parts of the platform suite. Each probe of the plan is done, and the owner said "yes, move the
> plan to done" on 2026-12-12.** The owner gave the design and confirmed how the assistant reads it. The owner
> asked for the measures on 2026-12-11: "Of course we need to probe things and do measurements
> for the important characteristics. Time, memory, sharing, etc."

## 1. The frame

- **The goal** is the goal of the plan `a-change-only-adds-and-each-process-shares-what-did-not-change.md`,
  with its three measures: the time from an edit to the result of a test part, the memory that
  one more agent costs, and the machine time of the tests and of the waits.
- **The design** is the tree of holders of section 2. The study
  `documentation/study/one-server/README.md` has the facts of the source of Julia that it
  stands on.
- **A probe** tries one claim of the design with the least code that can measure it. A probe is
  not the implementation. Its scripts stay in `documentation/study/<probe>/`. A change of Julia
  for a probe stays on a local branch, in a worktree of its own, and no product uses it.
- **The owner judges each result.** This plan fixes no number that makes a claim hold or fail.
- **The list of the probes is fixed.** A result can end the plan early. A new probe needs the
  word of the owner.

## 2. The design

The owner, 2026-12-11: "There are holder processes, more than one, a tree of processes. The
root holds the base, each holder can fork and load from the store. The compiler is always a
forked child at any level of the tree. The compiler simply writes the store. Git commits and
worktrees can have their holder forks. The part test is a fork at any level. An application can
also start as a fork."

```
root holder               the base image and the store, mapped
└─ holder of a commit     a fork of a holder, and a load from the store
   └─ holder of a worktree
      ├─ compiler child   applies a change, infers, compiles, writes the store, exits
      ├─ test part        runs, sends its result, exits
      └─ application
```

A compiler child, a test part and an application can be a fork of a holder at each level.

The owner confirmed this reading on 2026-12-11 ("Yes, this was the idea"):

- A holder never evaluates a definition and never compiles. It maps the base and the store, it
  loads, and it forks.
- A child applies a change, compiles, writes the result to the store, and exits.
- A holder of a commit or of a worktree is a fork of a holder, and a load of the difference
  from the store.

The conditions that the assistant named, and that the probes try or leave to the design:

1. A load must be fast and must write little.
2. Sharing goes only down the tree, so a piece must be ready after a map.
3. The store needs a key of the content of a piece.
4. Each holder freezes its heap before it forks (the change `jl_gc_freeze` of Julia).
5. A leaf needs threads.
6. A fork gets its terminal, its environment, its arguments and its limits from the process that
   asked for it.

## 3. What is measured already

A memory number of this plan counts 1,024 kB for 1 MB.

| What | Number | Measure |
| --- | --- | --- |
| the start of a copy of a process | 6 to 33 ms | copy-writes, 2026-12-10 |
| a kernel part in a copy of a parent with compiled code, alone | median 5 to 16 MB | copy-writes, 2026-12-10 |
| the same with a frozen parent for all parts | median 10.8 MB, mean 38.6 MB | run F1, 2026-12-11 |
| one full collection in a copy: pages of the parent that it writes | 321 MB, and 12 MB with a frozen parent | run F1 |
| the freeze of a heap of 404 MB | 424 ms | run A1, 2026-12-11 |
| the apply of one kernel edit alone, in a copy | 17 and 39 ms; 20.1 and 57.1 MB alone | run A1 |
| the compile of the ended code in the same process | 15.5 and 94.1 s; 1.19 and 1.54 GB alone | run A1 |
| the load of a file of changes for one edit, test project of `bench/` | restore 0.6 to 1.5 ms, check 0.5 to 0.9 ms | probe of 2026-11-23 |

## 4. The claims

- **T1** A holder gets a version by a load, with no evaluation and no compile in it.
- **T2** A load is fast, and it writes little in the holder.
- **T3** A load on a holder that loaded before works. So a holder can stand for each commit and
  for each worktree.
- **T4** Two holders with the same parent share what is large.
- **T5** A test part in a fork of a holder compiles nothing, and it has little memory alone.
- **T6** A compiler child gives its memory back, and each later holder finds its results in the
  store.
- **T7** A leaf has threads.
- **T8** A fork gets its terminal, its environment, its arguments and its limits from the
  process that asked for it.
- **T9** The whole tree gives the three measures of the goal better than the cycle of today.

## 5. The probes

Each probe reports time, memory and sharing. Memory is the pages that a process has alone, by
kind, with the method of the copy-writes study. Sharing is the pages of equal content that two
processes each have alone.

### H0 What the apply of an edit writes — done (2026-12-11)

The run A1 of the copy-writes study. The apply of one kernel edit alone takes 17 or 39 ms and
writes 20.1 or 57.1 MB. 19.6 MB of each is the end of each of the 48,451 entries of the leaf
cache of the dispatch. The compile of the ended code in the same process adds 1.2 to 1.5 GB.
So the compile is a child, and a load must not pay the leaf cache.

### H1 A holder loads what a child wrote (T1, T2, T5, T6) — done (2026-12-11)

No change of Julia. The kernel of projectured-julia, the two edits of A1.

1. A holder A holds the kernel tests with their compiled code, and it freezes its heap.
2. A compiler child, a fork of A, applies one edit, compiles the ended code, and writes a file
   of changes with the functions of `src/changes.jl`. Then it exits.
3. A holder B, another fork of A, loads the file (`changes_load`) and freezes its heap.
4. B makes a fork for each of some test parts.

The measures:

- the time of each step: the apply, the compile and the write in the child, the load and the
  freeze in B;
- the largest memory of the child, and the size of the file;
- what B has alone after the load, by kind, with the code pages of the JIT apart;
- for a part of B: its compile time, its memory alone, its result. The compare is a part of the
  process E of A1, which applied and compiled by itself.

The risk: the file of changes is built for a program that comes from the image of a loaded
process. A holder that loaded package files the stock way can be outside what it supports. Then
the probe reports what blocks, and the owner decides the next step.

**The result (run H1, 10 kernel parts).** The risk did not come: the functions of
`src/changes.jl` work in a copy of a process that loaded its packages the stock way, and the
exit of a copy writes the file. The script is `copy_writes.jl` with `--load`, on the branch
`copy-parent`, and the rows are in `record/kernel-load/` of the copy-writes study.

| | `Base.show` of a cell | `Base.getindex` of a cell, a low method |
| --- | --- | --- |
| the compiler child: the apply | 7 ms | 17 ms |
| specializations that it compiles again | 5, in 13.9 s | 1,898, in 89.5 s |
| the child, from its start to its end | 28.1 s | 125.9 s |
| the child has alone before its exit | 1.14 GB | 1.36 GB |
| the file: code instances, size | 55, 1.3 MB | 4,882, 15.1 MB |
| the link, in a new process | 0.08 s | 0.10 s |
| the load in the holder | 11.3 ms | 44.7 ms |
| compile in the holder | 0 ms | 0 ms |
| the holder has alone after the load | 32.4 MB | 71.7 MB |
| the holder has alone after its freeze | 41.6 MB | 79.7 MB |
| a part of the holder, alone: median / mean | 28.3 / 39.4 MB | 27.7 / 39.9 MB |
| the 10 parts of the holder: time | 1,516 ms | 1,553 ms |

For compare: a part of the parent with no edit has 27.4 / 41.0 MB alone, and the 10 parts take
1,481 ms. Each part passes in each parent.

- **T1 holds.** A holder gets the version by a load, with no evaluation and no compile in it.
- **T2 holds for the time, and not yet for the memory.** The load takes 11 to 45 ms. It
  writes 32 to 72 MB, more than the apply alone (20 and 38 MB in this parent).
- **T5 holds.** A part of the holder compiles what a part of the parent compiles, and has the
  same memory alone.
- **T6 holds for the memory.** The child has 1.1 to 1.4 GB alone, and it gives them back at
  its exit. Its time, 28 to 126 s, is the compile: it compiles the ended code two times, one
  time when it compiles again and one time when its exit writes the machine code.

Facts of the run:

- The holder has its code from an image. An environment before `environment/worktree` on the
  load path gives the kernel test package the preference `precompile_calls = "recorded"`. Then
  the parent compiles nothing (0.5 s for the list), and it has 251 MB of its own, against
  1.70 GB for a parent that compiled the list by itself.
- The package CompilerServer comes from `environment/build-compiler-server` of
  projectured-julia, on the load path.
- A new Julia process does the link. The holder starts it with `system`.
- 5 code instances of each file do not pass the check of the load. The run did not examine them.

### H2 A chain of loads, and two holders with one parent (T3, T4) — done (2026-12-11)

No change of Julia. It stands on H1.

1. A child of B writes a second edit. A holder C, a fork of B, loads it.
2. A holder D, a fork of A, loads the first edit, as B did.

The measures: the same as H1 for C. For B and D: the pages of equal content that each has alone,
by kind. That is the price of no sharing between two holders with one parent, and it says how
much a piece that is ready after a map can gain.

**The result (run H2, 10 kernel parts).** The script is `copy_writes.jl` with `--load --chain
--pairs`, on the branch `copy-parent`, and the rows are in `record/kernel-chain/` of the
copy-writes study.

The chain: B is the holder of `Base.show`. Its compiler child writes the file of
`Base.getindex`, and C, a fork of B, loads it.

| `Base.getindex` of a cell | C, on the holder B | a holder on A, in the same run |
| --- | --- | --- |
| the compiler child: the apply | 11 ms | 17 ms |
| specializations that it compiles again | 1,898, in 88.0 s | 1,898, in 88.2 s |
| the child, from its start to its end | 124.0 s | 123.8 s |
| the child has alone before its exit | 1.31 GB | 1.21 GB |
| the file: code instances, size | 4,882, 15.1 MB | 4,882, 15.1 MB |
| the load in the holder | 35.4 ms | 44.7 ms |
| code instances of the file that are valid after the load | 4,669 of 4,674 | 4,669 of 4,674 |
| compile in the holder | 0 ms | 0 ms |
| the holder has alone after the load | 48.8 MB | 71.1 MB |
| the holder has alone after its freeze | 56.5 MB | 79.2 MB |
| entries of the leaf cache that the load ends | 32 | 8,210 |
| a part of the holder, alone: median / mean | 28.3 / 40.0 MB | 28.2 / 39.5 MB |
| the 10 parts of the holder: time | 1,585 ms | 1,513 ms |

Two holders with one parent: two copies of A each load one file at the same time. The pages
that each of the two has alone at the same address:

| the two files | equal content | other content | only one has the page alone |
| --- | --- | --- | --- |
| `Base.show` and `Base.show` | 29.7 MB | 0.3 MB | 0.0 MB |
| `Base.getindex` and `Base.getindex` | 58.4 MB | 9.7 MB | 0.0 MB |
| `Base.show` and `Base.getindex` | 22.1 MB | 7.6 MB | 0.3 MB and 38.2 MB |

The equal content by kind, for the two different files: 19.4 MB of the pool, 1.4 MB of the
`malloc` heap, 0.8 MB of the images, 0.4 MB of other memory.

- **T3 holds.** A load on a holder that loaded before works: no evaluation, no compile, each
  part passes. The compiler child of a holder costs what the compiler child of A costs.
- **T4 holds for what the parent holds, and not for the loads.** Two holders with one parent
  share the parent, which has about 735 MB resident here. Each has its load alone, 32 to 71 MB.
  Two holders that load the same file write equal pages for 86 to 99 %. So two holders that need
  the same file must be forks of one holder that loaded it. The tree gives that.
- **The leaf cache is paid one time in a chain.** The first load makes the leaf cache empty.
  The second load then writes 22 MB less than the same load on A. Two holders with different
  files each pay these 22 MB, with equal content. A root holder with an empty leaf cache can
  remove them with no change of Julia. No probe tried that. It makes H5 smaller.

Facts of the run:

- A holder must put the module of each file that it loads into the list of the loaded modules,
  as the stock loader does for a package. Then the file of its compiler child names that module
  as a requirement. The writer of Julia refuses an object of an image that the file does not
  require. The probe does this step (`register_changes_module!`). The run did not try the chain
  with no such step. `changes_load` of this package does not do it today.
- The time of the 10 parts is 2 to 7 % more in a holder that loaded than in A: 1,513 to
  1,585 ms against 1,480 ms. The run did not examine the cause.
- In the 9.7 MB of the pages with other content, 41,338 words differ. The run did not examine
  these words.

### H3 A fork that belongs to the process that asked (T8) — done (2026-12-11)

No change of Julia. A small client sends its terminal, its environment, its arguments and the
job of `bounded-run` that it runs in to a holder. The holder makes a fork, and the fork takes
them and runs a test part.

The measures: the time from the request to the first output of the part; the exit code at the
client; a part that passes the memory limit of the job stops, and the holder stays.

**The result.** The probe is in `documentation/study/one-server/client-fork/`: a holder
(`holder.jl`), a client (`client.c`) and a measure (`measure.py`), with the rows and a document.
The holder is a Julia process with one thread that holds the kernel tests, in a job of
`bounded-run`. Each client runs in another job.

Each time starts at the start of the client and is the median of 20 clients. The first output is
the first byte on the terminal of the client. The end is the time when no process holds that
terminal.

| the request | first output | end |
| --- | --- | --- |
| a fork that only exits | | 3.5 ms |
| the fork prints what it got | 2.0 ms | 3.7 ms |
| the part `test_reference_builder`, 61 checks | 31.1 ms | 37.0 ms |
| the part `test_search_query`, 61 checks, 0.2 s of its own | 107.0 ms | 235.1 ms |
| the part `test_kernel_layering`, 13 checks, 0.5 s of its own | 524.2 ms | 538.3 ms |

These times are of a holder that has the code for the output of a fork. With the plain holder,
a fork compiles that code: the first output of `test_reference_builder` comes after 137.9 ms,
and its end after 149.7 ms.

- **T8 holds.** In 40 of 40 runs the fork had the terminal of the client as its three standard
  files, its folder, its arguments, its environment, its control group, its cores and its score
  for the out-of-memory killer.
- **The exit code arrives at the client**: 0, 7 and 41 in the check.
- **The memory limit of the client holds for the fork, and not for the holder.** A client in a
  job with a cap of 1 GB asked for a fork that takes 3 GB. The kernel stopped the fork at 1 GB.
  The job of the client records one out-of-memory kill and the exit code 137. The holder stayed
  at 313 MB in its job, and it served the next request.
- **The mechanism takes 3.5 ms.** The `fork` call in the holder takes 1.3 to 7.5 ms.

What a fork needs, as the probe found:

- Its own file for the compiler. The compiler of Julia writes machine code through an open file
  of the memory of its process. A fork has the file of the holder, so a fork that compiles writes
  into the holder. The first check stopped with a segmentation fault for this reason. The probe
  opens the memory of the fork in the place of that file. A Julia that supports a fork must do
  this step itself. It belongs to H4.
- Standard streams with no event loop, or an event loop of its own. The probe gives the fork
  streams of the type `IOStream`.
- The code for its output. The stream type of a fork must be the stream type of the run that
  recorded the calls. If not, each fork compiles about 100 ms for a part.

Not examined: a signal of the terminal, which goes to the client and not to the fork; the time
bound of `bounded-run`; many clients at one time; the input from the terminal, its size and its
colors; a part that uses a timer or a file of the event loop; the limits of `ulimit`; the
sandbox of `julia-worktree run`, which a fork has from the holder and not from the client; and
who can ask at the socket.

### H4 Threads in a leaf (T7) — done (2026-12-12)

A change of Julia on a local branch. A fork of a process with one thread starts threads that
run tasks.

The measures: the time to start the threads; 1,000 forks that each run a workload with
`Threads.@spawn`; a test part of projectured-julia that uses threads passes in a fork.

**The result.** The owner said "Yes" to the start of H4 on 2026-12-11. The change of Julia is
the commit `c5bf1d88c4` on the local branch `fork-threads`, on `gc-freeze`, in the worktree
`julia-fork-threads`: 212 lines in 8 files. Nothing is pushed. The probe is in
`documentation/study/one-server/fork-threads/`: a holder that makes the forks
(`fork_threads.jl`), the rows and a document. The holder of H3 has a new option for the threads
of a fork.

The change adds two functions for a child of `fork`:

- `jl_reinit_forked_child` makes the child a process of its own. The child gets its own files
  for the event loop, a signal listener, its own file for the code of the compiler, and new
  random states. This is the step that H3 gave to H4.
- `jl_start_more_threads(ndefault, ninteractive)` starts the threads of the two pools, with the
  stock thread function of Julia.

Each time is a median. The job of the holder has 6 cores.

| the measure | the result |
| --- | --- |
| `jl_reinit_forked_child` in a child | 0.1 to 0.3 ms |
| the start of 2 + 1, 4 + 1 and 8 + 1 threads | 0.15, 0.18 and 0.29 ms |
| 1,000 forks, one at a time: 4 + 1 threads, 16 tasks from `Threads.@spawn`, one collection | 1,000 pass; 22.3 ms from the `fork` call to the end of the child |
| 1,000 forks, 8 at a time | 1,000 pass; 67.7 ms for one, with 40 threads on 6 cores |
| the workload in a child, in a usual process with the same threads, in the holder with its one thread | 17.6 ms, 10.9 ms, 27.1 ms |
| the memory that a child has alone after the start of 2 + 1 threads | 1.2 MB, and 0.2 MB with no new thread |
| 7 test parts of the kernel that use threads, 5 forks each, 2 + 1 threads | 35 of 35 pass |
| each of the 90 parts of the kernel suite, one fork each, 2 + 1 threads | 90 pass: 5,607 checks pass, 0 fail, 0 give an error |
| the holder after 2,210 forks | one thread; it runs the workload, compiles a new function, and its event loop works |

What a child needs of its own, with the call `jl_reinit_forked_child` and without it:

| the check | with | without |
| --- | --- | --- |
| the child ends at SIGTERM | 3 of 3 | 0 of 3 |
| two children get different random values | yes | no |
| 8 children at a time use the event loop | 40 of 40 pass | 10 of 40 pass |

- **T7 holds.** A leaf has threads: a fork of a holder with one thread starts them in 0.2 ms,
  and the test parts of the kernel pass in it.

The facts for the design:

- The holder must have one thread and no thread of the collector. A child starts no thread of
  the collector, so its collection runs on one thread. A usual worker with `--threads=2` has 2
  such threads.
- The pools of a fork must be those of a usual worker: 2 threads of the default pool and 1
  interactive thread for `--threads=2`. With no interactive thread, `test_editor_held_frames`
  fails one check in 5 of 5 forks.
- libuv of Julia has no `uv_loop_fork`. The change does that work with two internal functions
  of libuv.
- A fork takes the environment of the client. The part `test_supervised_runs` starts Julia
  processes of its own, so the client must run in the environment of its worktree.
- The standard stream of a fork must have a copy of its descriptor. The holder of H3 did not
  do that, and the output after a block `redirect_stdout(devnull) do` was lost. The holder
  does it now.
- The first run of the workload in a child takes 5 to 7 ms more than a later run.
- The static analysis of Julia passes for the five changed files with code.

Not examined: a child that ends with `exit` runs the exit hooks of the holder; the worker
threads of libuv in a child; a process handle of the parent in a child; the profiler in a
child; a stop signal that comes when the main thread is not in a wait; the memory of a child
after its work; the time of a part against a usual worker.

### H5 A load that does not pay the leaf cache (T2) — done with no change of Julia (2026-12-12)

A change of Julia on a local branch: the insert of a method does not store into each entry of
the leaf cache. The run A1 again, and H1 again.

The measures: what the apply and the load write, against 20.1 and 57.1 MB; the time and the
memory of a part after the load, against H1.

**The start.** The owner said "yes" on 2026-12-12 to a first try with no change of Julia: the
root holder empties the leaf cache before its freeze, so a load in a holder below it finds an
empty cache. A stock insert of a method that shadows a cached method instance does that: Julia
ends each entry and empties the cache. A small test: one such insert takes 0.24 ms, and the
cache goes from 40,220 entries to 6. The change of Julia comes only if the try does not remove
the cost. The run: H2 again with the option `--empty-leaf`, beside the same run without it.

**The result.** The option `--empty-leaf` of the probe of the copy-writes study makes A empty
the leaf cache before its freeze. Three runs of 5 minutes each, with no chain: `base` with no
empty step, `empty-1` and `empty-2` with it. The rows are in `record/kernel-empty-leaf/` of the
study. A number of `empty-2` is in parentheses where it differs from `empty-1`. Each part
passes in each run.

| the measure | base | with the empty step |
| --- | --- | --- |
| the empty step in A: entries of the leaf cache, time | | 8,210 to 0, 1.8 ms (1.7 ms) |
| the freeze of A: the bytes of the pages that hold a live object | 172.9 MB | 130.5 MB (130.1 MB) |
| A has of its own after the freeze | 277.6 MB | 237.4 MB (236.2 MB) |
| the apply alone of `Base.show`, line 912: the copy has alone | 20.0 MB | 0.5 MB |
| the apply alone of `Base.getindex`, line 315: the copy has alone | 37.3 MB | 18.8 MB (18.6 MB) |
| a copy that only loads the file of line 912: alone | 29.9 MB | 11.0 MB (11.2 MB) |
| a copy that only loads the file of line 315: alone | 68.1 MB | 49.7 MB (49.4 MB) |
| the load in the holder, line 912 / line 315 | 11.0 / 41.2 ms | 4.4 / 35.0 ms (35.2 ms) |
| the holder has alone after the load, line 912 / line 315 | 31.6 / 71.3 MB | 12.8 / 52.9 MB |
| the holder has alone after its freeze, line 912 / line 315 | 39.3 / 79.2 MB | 19.9 / 60.8 MB |
| entries of the leaf cache in the holder before the load | 8,218 | 47 (48) |
| two holders with different files: pages of equal content, each alone | 22.5 MB | 3.3 MB (3.5 MB) |
| a part of A, alone: median / mean; the 10 parts: time | 28.6 / 40.9 MB; 1,526 ms | 29.6 / 36.4 MB; 1,493 ms |
| a part of the holder of line 315: median / mean; time | 28.5 / 39.7 MB; 1,528 ms | 28.4 / 38.1 MB; 1,527 ms |
| the compiler child: the apply, line 912 / line 315 | 7 / 17 ms | 1 / 11 ms |
| the compiler child: the compile, line 912 / line 315 | 14.1 / 89.3 s | 14.1 / 88.6 s (91.0 s) |

- **The try removes the cost of the leaf cache.** The apply and the load each write about
  19 MB less. So H5 needs no change of Julia. A holder must empty its leaf cache right before
  its freeze. A load does that too, but the code that the holder runs after it adds entries
  again: 47 entries before the next copy.
- **T2 holds for the time, and for the memory it holds in proportion to the change.** A load
  takes 4 to 35 ms. What the apply and the load write now grows with the code that the edit
  makes stale: the apply has 0.5 MB alone for an edit that makes the code of 5 method instances
  stale, and 18.8 MB for one that makes 1,898 stale. A load has 11 MB alone for a file of 65 code instances, and 50 MB for one of
  4,674.
- **T4 is better.** Two holders with different files share 3.3 MB of equal pages that each has
  alone, in place of 22.5 MB.
- **The parts do not change.** A small part has 0.4 to 0.9 MB more alone: the copy fills its
  own leaf cache. The time of the 10 parts changes by less than 3 %. The compiler child keeps
  its cost: its compile takes 14 s and 89 s, and it has 1.11 to 1.37 GB alone, as in H1 and H2.

Facts of the run:

- The empty step frees pages of A. After the freeze, A has 0.7 MB fewer live bytes, and 42 MB
  fewer pages that hold a live object. The likely cause: many entries of the leaf cache were
  the only live objects of their pages. The run did not examine each page.
- `test_cell_example` inserts a method. In a copy of A of the base run it ends the 8,210 entries
  and has 68.3 MB alone, and 49.6 MB with the empty step.
- Two large parts, `test_kernel_layering` and `test_search_query`, have 10 to 18 MB less alone
  with the empty step. They end no entry, but their copies collect more often. The run did not
  examine the rule of the collector that decides it.
- The resident memory of A is 45 MB more in the runs with the empty step, before the step. The
  collector gives a free page back with `MADV_FREE`, and such a page stays resident until the
  kernel needs it. The probe does not record these pages.

### H6 The whole tree (T9) — done (2026-12-12): the kernel run, and the platform sample (step 4)

A root holder, two holders of commits, four holders of worktrees, an edit in each worktree, and
three test parts for each. First the kernel, then a sample of the platform suite.

The measures, against the cycle of today with an open test session:

- the time from an edit to the result of a part;
- the memory that one more worktree costs: the sum of what its holder, its compiler child and
  its parts have alone;
- the machine time of the parts.

**The start.** The owner said "yes" to the start of H6 on 2026-12-12, and gave this shape: "I
would like to see a two-three worktree test with separate git branching points, with
small/medium/large changes to be tested with stock Julia way and with compiler server way. I
expect the holder tree to start at the base branching point and each branching point would have
a child holder and the worktrees would have their own, then the tests could be run as a child as
in the plan. As for the stock Julia case, it's up to you to decide how it is the best way to run
such tests using the stock Julia. The measurement would tell me the timing and memory
consumption (shared or otherwise) for the concurrent tests of the worktrees. The goal is to see
if the compiler server solution really scales better than the stock Julia case when multiple
agents work on multiple worktrees branching at different positions and having different
changes." The owner also said that the assistant can change the shape where that makes more
sense.

**The design of the run** (the decisions of the assistant):

- **The versions.** The base point B0 is `main` of projectured-julia, `8982cf753`: the seed of
  the depots of today is at that commit. The point B1 is a commit on B0, and B2 a commit on B1.
  Each changes the bodies of some methods of the kernel. They stay on local branches and are
  never pushed.
- **The worktrees.** W0 starts at B0, W1 at B1, W2 at B2. Each is a worktree of `julia-worktree`
  with its own depot from the seed. At the same time, each gets one change, which is not
  committed: W0 a small one, W1 a medium one, W2 a large one.
- **The changes.** A change edits the bodies of existing methods, so that each method does the
  same work. The runtime then ends the same code as for a real edit of these methods. The size
  of a change is the count of the method instances whose code it makes stale: about 5 for
  small, some hundreds for medium, and about 2,000 for large. A trial of the reach of each
  candidate method selects them.
- **The tests.** Each worktree runs the 10 kernel parts of H1 to H5, once before its change
  and once after it.
- **The stock way** is the cycle of today, as `CLAUDE.md` of projectured-julia gives it, on
  the Julia of today: for each worktree, a test session (`tool/run-tests.jl --stay`, with
  Revise) in its own job of `bounded-run` with 6 GB and 6 cores, `--workers auto --threads 2
  --memory-from auto`. A session grows its job when a worker needs more memory. A worktree compiles each package with no recorded calls, so a part
  compiles what it uses. The change goes to the files, and a request (`--send`) runs the
  parts.
- **The compiler server way** runs on the Julia of the probe, the branch `fork-threads`. That
  Julia is the Julia of today plus the commits of `gc-freeze` and `fork-threads`. One job holds
  the tree, with the same cores and memory as the three jobs of the stock way together:

  ```
  root holder R      B0: the images of the kernel test package with the recorded calls
  ├─ holder B1       a load of the changes from B0 to B1
  │  ├─ holder B2    a load of the changes from B1 to B2
  │  │  └─ holder W2
  │  └─ holder W1
  └─ holder W0
  ```

  A compiler child of a holder makes each file of changes. It compares the text of the version
  of its holder with the text of its target, evaluates each changed top-level expression
  (`SourceDiff.changed_expressions` of CompilerServer.jl), compiles again the code that this
  ends, and writes the file. Each holder loads its file, empties its leaf cache, freezes and
  waits. The change of a worktree goes to its files. Then a compiler child of its holder makes
  the file, the holder loads it, and the parts run as forks of the holder, with 2 + 1 threads.
  A holder runs at most 3 parts at a time, as a session with 6 cores and 2 threads for each
  worker. The limits are 6 GB and 6 cores, not 8: `bounded-run` refused a job of 24 GB, because
  the caps of all jobs on this machine are 48 GB at most together.
- **The places.** The tree runs in one sandbox of `julia-worktree`, so the code of each holder
  names the files at the neutral path, where the files of B0 are. A compiler child reads the
  new text from the folder of its target, and evaluates it with the neutral path as its place.
  So a part that reads the source files reads those of B0 in this way. Of the 10 parts, only
  `test_kernel_layering` reads source files: the files of the kernel, for the names that each
  file uses. The changes add no name, so this part gives the same result for the files of B0
  and for the files of the worktree. A holder can not show the files of its version at
  the neutral path: this machine gives a process no mount namespace of its own
  (`kernel.apparmor_restrict_unprivileged_userns = 1`), and the sandbox refuses one too.
- **The measures.** A sampler reads `/proc/PID/smaps_rollup` of each process of each way every
  half second: Pss, the memory that a process has alone, and the shared memory. A process belongs
  to the worktree of its nearest ancestor with a name. The sum of Pss is the memory of a way.
  The control groups of the jobs give the processor time. Each part gives its time, its compile
  time and its memory alone. The two ways run one after the other, not at the same time.

**The decisions and the facts of the work:**

- The changes are on long-form `function` methods only. A change prefixes the first statement of
  the body with `nothing; `, and the short form `f(x) =` + a new line can not take that prefix.
- A holder serves other requests while its compiler child runs. In the first check, the root
  holder waited for the compiler child of B1, and the fork of W0 waited 50 s for no reason.
- A test session stores the record of a run of a commit with no change in the store of the
  records of the user (`~/.cache/projectured-test-records`). W0 is at the commit of `main`, so
  its session wrote a record of `main` with 10 rows. The check of the stock way made three such
  files; the assistant deleted them. In the runs, each session reads and writes a copy of the
  store in the folder of the run (`PROJECTURED_TEST_RECORDS`).
- The driver of the stock way runs in a job with no limit of cores: `bounded-run` takes its pool
  of cores from the affinity of the process that starts a job, so a job with one core can not
  start a job with six.
- Before each run of the stock way, the depots of the three worktrees are new copies of the seed
  (`julia-worktree depot --fresh`), so both runs start from the same state.

The steps:

1. ~~The versions: the trial of the reach, the commits B1 and B2, the three worktrees and their
   changes.~~ Done. The reach of 2,176 method definitions: median 5 stale method instances,
   largest 2,268. The changes: W0 1 method (4 stale), W1 3 methods (529), W2 5 methods (2,618).
2. ~~The probe in `documentation/study/one-server/holder-tree/`: the holders, the compiler
   children and the parts (`holder_tree.jl`), and the driver with the sampler (`drive.py`).~~
   Done, with `analyze.py` for the measures.
3. ~~The kernel run: the stock way, then the compiler server way, two times each.~~ Done: the
   runs stock-1, server-1, stock-2, server-2, in this order.
4. ~~The same run with a sample of the platform suite, with the rule of H7.~~ Done, with the
   result below. The owner said "yes,
   run the platform sample" on 2026-12-12, after the result of H7. The design (the decisions of
   the assistant):
   - **The parts.** 10 fast parts of `ProjecturedPlatformTest test_platform`: in the list of the
     fast parts in the order of the suite, with N parts, the part at the place
     round((k − ½) · N / 10) for k = 1 to 10. If a part of the sample took more than 30 s in the
     newest full record of the suite in the store of the records, the next part of the list
     takes its place.
   - **The images.** The image of ProjecturedPlatformTest holds no recorded calls, also in the
     main checkout: the list of its fast parts did not build in 20 GB (`compile-ahead.md`,
     Decision 11). So R loads the images with no recorded calls, which are in the seed, as a
     worktree of today does. Before its freeze, R compiles each call of the records of the
     parts of the sample (`--compile-calls`). Its time is in the setup of the server way.
   - **The record.** The calls of each part of the sample at B0, as in step 1 of H7.
   - **The points, the worktrees and the changes** are those of the kernel run. The platform
     depends on the kernel, so the same changes make more code stale.
   - **The jobs.** Each session of the stock way has a job of 7 GB and 6 cores, and the tree one
     job of 21 GB and 18 cores. `CLAUDE.md` of projectured-julia says 8 GB for a session after a
     change in a low package, but `bounded-run` refused a cap of 24 GB: 29.6 GB of the machine
     was free, and it keeps 6 GB in reserve. A session grows its job when it needs more.
   - **The runs.** stock-p1, server-p1, stock-p2, server-p2, in this order. Before each run of the
     stock way, the depots of the worktrees are new copies of the seed.

   The facts of the work:
   - The suite has 302 fast parts. The sample is `test_searching`, `test_primitive`,
     `test_view_families`, `test_size_range_main_axis`, `test_widget_tree`, `test_roster_table`,
     `test_program_task`, `test_tooltip_note`, `test_file_workload` and `test_window_wrap`. No
     part of it took more than 30 s; `test_window_wrap` is not in the record of the store.
   - The record took 141 s, 462 s of processor time and a peak of 7.4 GB. Each part passed in its
     fork, also `test_program_task`, which starts `sh` processes. The parts compile 45 to 8,049
     calls each, 18,904 in all, in 456 s of compile; 11,391 calls are different.
   - So R can not compile the calls with the JIT before its freeze: one thread would need minutes.
     In place of `--compile-calls`, R prepares through a compiler child whose base and target are
     B0. It marks each call, and R loads its file. A file needs one changed method, so the child
     adds a method `holder_tree_prepared() = 0` to the test package.
   - With this many calls, the exit of the child infers on one thread. So C3 of H7 is in this
     step: the child infers the marked instances on 16 threads before it gives the changes to
     Julia (`--infer-threads 16`), and the exit only makes the machine code. For R: 11,345
     instances, inferred in 17 to 18 s; the child takes 54 s and a peak of 11,435 to 11,682 MB.
   - The load of the first files failed with `AssertionError: !image_backedges_only`. The file of a
     compiler child holds each closure that the child runs, and the load scans the source of each
     method of the file. The source of a closure of the inference named the type of another
     closure, which Julia made after the last `require`. The work of a thread is now a value of a
     struct with a call method, not a closure.
   - A check run of the server way passed: each of the 60 runs of a part passed; the worktrees were
     ready after 103 s; the edit to the last result took 8.3 / 17.6 / 44.1 s; the peak of the sum
     of Pss was 11,798 MB in the setup and 9,227 MB after the edit. The child of W2 marks 6,687
     instances and takes 37 s and 8,815 MB.
   - stock-p1 gave: ready after 285.4 s; the edit to the last result 63.3 / 56.0 / 119.2 s; the
     peak of the sum of Pss 8,613 MB in the setup and 12,370 MB after the edit; 8,585 MB at rest;
     946 / 388 s of processor time. Each of its 60 runs of a part passed. So the check lost only
     the peak of the setup, which the preparation child of R makes.
   - The threads of the inference kept one interpreter each, and an interpreter keeps the local
     results of each inference that it ran. With one interpreter for each instance, as the JIT
     has, the preparation child of R holds 3,959 MB alone after the inference in place of
     7,982 MB, and peaks at 7,624 MB in place of 11,638 MB.
   - A full collection after the inference gave back almost nothing (3,773 MB alone before it,
     3,776 MB after), so it is not in the probe.
   - The exit makes the machine code on one thread for each core of the job, 18. With 8
     (`--image-threads 8`, which sets `JULIA_IMAGE_THREADS` in the child), the preparation child
     of R peaks at 6,673 MB in place of 7,508 MB and takes 56 s in place of 47 s; the edit of W2
     takes 48.5 s in place of 40.3 s. The runs use 8: then each measure beats stock-p1 by at least 20 %.
   - The tree has a job of 20 GB in the runs: other programs held more of the memory of the
     machine, and 26.6 GB was free. The peak of the tree stays far below the cap.
   - `bounded-run` refused the tree of server-p1 from the job of the series: that job of 1 GB
     counted against the room for 20 GB. So the order of the runs is stock-p1, stock-p2,
     server-p1, server-p2.

   **The result of step 4.** Each of the 240 runs of a part passed (2,376 checks in each run).
   Each cell gives the range of the two runs of the way; the bar is the better stock run:

   | measure | the bar | stock-p1, stock-p2 | server-p1, server-p2 |
   | --- | --- | --- | --- |
   | the edit to the last result: W0 / W1 / W2 | 56.4 / 26.1 / 113.9 s | 56.4 to 63.3 / 26.1 to 56.0 / 113.9 to 119.2 s | 8.4 to 8.5 / 17.9 to 18.0 / 46.3 to 46.9 s |
   | the three worktrees ready | 284.6 s | 284.6 to 285.4 s | 108.2 to 108.3 s |
   | the peak of the sum of Pss: setup / after the edit | 8,613 / 12,033 MB | 8,613 to 8,625 / 12,033 to 12,370 MB | 6,858 to 6,989 / 5,485 to 5,497 MB |
   | the sum of Pss when the worktrees are ready | 8,585 MB | 8,585 to 8,625 MB | 773 to 1,174 MB |
   | the processor time: setup / after the edit | 946 / 301 s | 946 to 951 / 301 to 388 s | 468 to 470 / 240 to 242 s |

   - The preparation child of R marks 11,345 instances and takes 56.6 to 56.8 s, 271 to 274 s of
     processor time and a peak of 6,697 to 6,839 MB. R holds 677 to 679 MB alone after the load
     of its file of 153,960 code instances.
   - The child of W2 marks 6,687 instances and takes 39.2 to 39.8 s and a peak of 5,063 to
     5,072 MB. The 10 parts take 6.4 to 6.6 s.
   - The smallest margins: the processor time after the edit, 240 to 242 s against 301 s; the
     peak of the setup, 6,858 to 6,989 MB against 8,613 MB; the edit of W1, 17.9 to 18.0 s
     against 26.1 s.
   - The record of the parts costs 141 s, 462 s of processor time and a peak of 7.4 GB, once for
     a commit of `main`. With it in the setup, the tree still beats the bar: 249 s against 285 s,
     and 932 s of processor time against 946 s.
   - In the stock way, the session of W0 needs 56 to 63 s after a change of one method:
     `test_file_workload` compiles 37 s again.

   So T9 holds for the platform sample with the rule of H7 and inference on 16 threads.
5. ~~The results in the study and in this plan.~~ Done for step 3 and for step 4.

**The result of the kernel run (step 3).** Each of the 240 runs of a part passed (2,298 checks
in each run). Each cell gives the two runs of the way:

| measure | stock way | server way |
| --- | --- | --- |
| the time from the edit to the last result: small / medium / large change | 14.9 / 14.4 / 16.5 s and 14.5 / 14.1 / 12.3 s | 2.0 / 61.5 / 137.2 s and 2.1 / 60.8 / 137.4 s |
| the three worktrees ready, from the start | 41.5 and 41.4 s | 154.4 and 152.5 s |
| the sum of Pss when the worktrees are ready and no part runs | 3,909 and 3,782 MB | 707 and 683 MB |
| the memory of one more worktree at rest | 1.0 to 1.5 GB | 60 to 80 MB |
| the peak of the sum of Pss after the edit | 4,870 and 4,946 MB | 4,648 and 4,177 MB |
| the processor time of the setup / after the edit | 130 / 58 s and 128 / 53 s | 296 / 376 s and 292 / 374 s |

- The tree works: a chain of two loads, forks at each level, three compiler children at the same
  time, and 120 parts in forks.
- The tree gives the result of a small change in 2 s, and the cycle of today in 14 to 15 s.
- The tree needs 61 s for the medium change and 137 s for the large one. The cycle of today
  needs 12 to 17 s. The cause is the rule of the compiler child: it compiles each method
  instance that the change makes stale (529 and 2,618), and the parts need much less. After one
  large change, the 10 parts in one fork compile 176 to 197 calls in 10 to 12 s (the trace pass).
  The compiler child of the large change compiles for 104 s.
- The points cost the same way. The compiler child of B1 needs 49 s and the one of B2 101 s, and
  B2 starts only after B1 loaded. They take 274 to 277 s of the processor time of the setup.
- A compiler child makes the peak of the tree: 1.9 to 2.0 GB for B1, 3.6 GB for B2, 3.9 to 4.3 GB
  for W2. Its memory goes back when it exits.
- The compiler children of B2 and W2 need more time and memory than the one of B1 for a similar
  count of stale instances (B2: 73.6 s of compile for 767, B1: 35.8 s for 771). The cause is not
  examined.

So T9 holds for the memory at rest and for a small change, and it does not hold for the time and
the processor time of a medium or a large change, with this rule of the compiler child.

**The recommendation of the assistant (not decided).** Do not run step 4 with this rule: the
platform depends on the kernel, so a change makes more of its code stale, and step 4 would show
the same result, larger. First, try a compiler child that compiles only the stale code that the
recorded calls of the parts reach. The owner said on 2026-12-11 that the server prepares the code
from the recorded workload. That try is a new probe, so it needs the word of the owner.

### H7 A tree that beats the cycle of today in each measure — done (2026-12-12)

**The start.** The owner, 2026-12-12, after the result of the kernel run of H6: "whatever I said
before, we need to beat the stock method in every measure, so let's cook for that". So the
earlier answers of the owner do not bind the design of this probe.

**The bar** is the better of the two runs of the stock way in H6 for each number:

| measure | the bar |
| --- | --- |
| the time from the edit to the last result: W0 / W1 / W2 | 14.5 / 14.1 / 12.3 s |
| the three worktrees ready, from the start | 41.4 s |
| the peak of the sum of Pss: setup / after the edit | 3,838 / 4,870 MB |
| the sum of Pss when the worktrees are ready | 3,782 MB |
| the processor time: setup / after the edit | 128 / 53 s |

**A fact of H6 that the check showed:** some parts compile 2 to 310 ms of code in each fork,
before and after a change, in H6 as in H7. That code is not in the image of R. It is in the time
of the parts.

**The causes in H6,** from the runs and from the code of the compiler child:

1. The compiler child calls `precompile` in a process that is not in the mode of a build. So
   Julia makes the machine code at once, with the JIT, one call at a time. At the exit, the
   writer of the file infers and makes the same code again. The writer makes machine code on
   all the cores of the job.
2. The child compiles each stale method instance: 529 for W1, 2,618 for W2. The 10 parts need a
   small share: after one large change, they compile 176 to 197 calls.
3. Each point has the same cost, and B2 starts only when B1 is loaded.

**The changes** (the decisions of the assistant):

- **C1.** The compiler child selects and gives the changes to Julia first (`changes_write!`),
  which sets the mode of a build. Then `precompile` only marks a method instance, and Julia
  infers it and makes its machine code one time, at the exit.
- **C2.** The child marks only the method instances that the parts to run call and that have
  no valid code. The calls of each part come from a record at B0: a holder whose images hold no
  recorded calls forks once for each part, and the fork records what its part compiles
  (`--trace-compile`). The record is made once for a commit of `main`, as the record of the
  calls of a land is now. Its time is reported apart.
- **C3,** only if C1 and C2 do not beat the bar: the child infers the marked instances on more
  than one thread before its exit.

The steps:

1. ~~The record of the calls of each of the 10 parts at B0.~~ Done (`holder_tree.jl record`):
   11 s, 40 s of processor time, a peak of 2.1 GB. The parts compile 28 to 167 calls each, 764
   different calls in all. The images of the test package with no recorded calls were in the
   depot already.
2. ~~C1 and C2 in `holder_tree.jl`, with a check on the change of W2.~~ Done, with a check of
   the whole run (`h7-check`): each of the 60 runs of a part passed; the three worktrees were
   ready after 12.3 s; the edit to the last result took 2.0 / 6.6 / 7.5 s; the peak of the job
   was 1.9 GB; the processor time was 26 s for the setup and 36 s after the edit. The compiler
   child of W2 marks 170 method instances, and its exit takes 5.9 s.
3. ~~The kernel run of H6 again with the server way, two times. The numbers of the stock way in
   H6 stay the bar. The stock way also runs two more times, between the server runs, so that a
   change of the load of the machine since H6 shows.~~ Done: the runs stock-3, h7-server-1,
   stock-4, h7-server-2. The runs stock-3 and stock-4 give the numbers of H6 again.
4. ~~If a measure does not beat the bar: C3, and step 3 again. Else this step is skipped.~~
   Skipped: each measure beats the bar.
5. ~~The results in the study and in this plan.~~ Done.

**The result.** Each of the 240 runs of a part passed (2,298 checks in each run). Each cell
gives the range of the runs:

| measure | the bar | stock-3, stock-4 | h7-server-1, h7-server-2 |
| --- | --- | --- | --- |
| the edit to the last result: W0 / W1 / W2 | 14.5 / 14.1 / 12.3 s | 14.2 to 14.6 / 14.0 to 14.3 / 12.0 to 12.2 s | 2.0 / 7.0 to 7.1 / 7.7 to 8.0 s |
| the three worktrees ready | 41.4 s | 41.4 to 41.5 s | 12.0 to 12.3 s |
| the peak of the sum of Pss: setup / after the edit | 3,838 / 4,870 MB | 3,725 to 3,807 / 4,780 to 4,880 MB | 1,201 to 1,219 / 1,893 to 1,960 MB |
| the sum of Pss when the worktrees are ready | 3,782 MB | 3,630 to 3,740 MB | 548 to 566 MB |
| the processor time: setup / after the edit | 128 / 53 s | 129 / 53 s | 26 to 28 / 37 to 40 s |

- The compiler child of W2 marks 170 method instances, in place of 2,618 stale ones. It takes
  7.0 to 7.2 s and a peak of 1.2 GB, in place of 136 s and 3.9 to 4.3 GB.
- The record of the parts (step 1) costs 11 s, 40 s of processor time and a peak of 2.1 GB,
  once for a commit of `main`. With it in the setup, the tree still beats the bar: about 23 s
  and 66 to 68 s of processor time.
- The smallest margin is the processor time after the edit: 37 to 40 s against 53 s.
- The tree runs on the Julia of the branch `fork-threads`, and the stock way on the Julia of
  today. The image of R holds the recorded calls of the test package; the images of a worktree
  of today do not, by the design of the cycle of today.

So T9 holds for the kernel with the rule of H7: the tree gives each measure of the goal better
than the cycle of today.

### The order

1. H1, H2 and H3 need no change of Julia. They run first, one after the other.
2. The owner judges their results.
3. H4 and H5 need a change of Julia. Each starts on the word of the owner. H4 is done. H5 is
   done with no change of Julia.
4. H6 runs last.

## 6. Not in this plan

These are work of the design, and no probe of this plan tries them:

- the key of the content of a piece;
- code that two holders with one parent share: a piece with slots, at one address range of the
  store. H2 gives its possible gain first;
- the addresses of the pieces after a restart of the root holder;
- an insert that ends only the code that the store names, for a change that gives an equal
  summary;
- the process that takes the requests of the agents and decides what to prepare;
- the choice of the test parts that a change reaches;
- the live update of an application that runs.

## 7. Where the results go

The scripts and the rows of a probe go to `documentation/study/`. This plan gets the numbers
and the word of the owner for each probe. When the last probe is judged, the plan moves to
`plan/done/`.

## 8. Beside the other plans

The plan `a-change-only-adds-and-each-process-shares-what-did-not-change.md` is approved, and
its steps 1 to 3 describe a process for each worktree that compiles by itself. The tree of
holders changes these steps. That plan changes on the word of the owner.
