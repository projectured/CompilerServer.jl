# The probes show whether a tree of holders holds

> **Status (2026-12-11): approved by the owner ("Yes"). The probes H0 and H1 are done. H2 and H3
> run next, with no change of Julia. Then the owner judges, and H4 and H5 each start on the word
> of the owner.** The owner gave the design and confirmed how the assistant reads it. The owner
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

### H2 A chain of loads, and two holders with one parent (T3, T4)

No change of Julia. It stands on H1.

1. A child of B writes a second edit. A holder C, a fork of B, loads it.
2. A holder D, a fork of A, loads the first edit, as B did.

The measures: the same as H1 for C. For B and D: the pages of equal content that each has alone,
by kind. That is the price of no sharing between two holders with one parent, and it says how
much a piece that is ready after a map can gain.

### H3 A fork that belongs to the process that asked (T8)

No change of Julia. A small client sends its terminal, its environment, its arguments and the
job of `bounded-run` that it runs in to a holder. The holder makes a fork, and the fork takes
them and runs a test part.

The measures: the time from the request to the first output of the part; the exit code at the
client; a part that passes the memory limit of the job stops, and the holder stays.

### H4 Threads in a leaf (T7)

A change of Julia on a local branch. A fork of a process with one thread starts threads that
run tasks.

The measures: the time to start the threads; 1,000 forks that each run a workload with
`Threads.@spawn`; a test part of projectured-julia that uses threads passes in a fork.

### H5 A load that does not pay the leaf cache (T2)

A change of Julia on a local branch: the insert of a method does not store into each entry of
the leaf cache. The run A1 again, and H1 again.

The measures: what the apply and the load write, against 20.1 and 57.1 MB; the time and the
memory of a part after the load, against H1.

### H6 The whole tree (T9)

A root holder, two holders of commits, four holders of worktrees, an edit in each worktree, and
three test parts for each. First the kernel, then a sample of the platform suite.

The measures, against the cycle of today with an open test session:

- the time from an edit to the result of a part;
- the memory that one more worktree costs: the sum of what its holder, its compiler child and
  its parts have alone;
- the machine time of the parts.

### The order

1. H1, H2 and H3 need no change of Julia. They run first, one after the other.
2. The owner judges their results.
3. H4 and H5 need a change of Julia. Each starts on the word of the owner.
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
