# From a saved edit to a test result, with the tree of holders

> **Kind:** design · **For:** developer · **Status:** current · **Stands on:** [information-flow.md](information-flow.md), [tour-server.md](tour-server.md)

The document [information-flow.md](information-flow.md) says what is computed from what, and it
names no process. This document puts each of those steps in a place: a process, its memory, or a
disk. It does this for one use: a person or an agent saves an edit in a worktree and wants the
results of the tests.

The code is in `src/tree.jl`, `src/holder.jl`, `src/compiler_child.jl`, `src/keep.jl` and
`src/rounds.jl`. Its first user is projectured-julia: `tool/run-tests.jl --tree` runs the suites of
its kernel and its platform in the tree.

## 1. The answer

- **The program is in shared memory one time.** A process, the root, loads the packages. Each
  other process that runs tests is a fork of it, or a fork of such a fork.
- **The compile is in a process that ends.** Its result is a file on a disk, the file of changes.
  A worktree loads the file and evaluates nothing.
- **An edit compiles only the code that it made wrong.** Stock Julia ends the code of each caller
  of a changed method. The tree finds which of that code stays correct, and keeps it.
- **A test part runs in a fork of its own.** It changes nothing in the process that it came from,
  so no part sees what another one did.

Section 8 has the measures against the same work in test sessions and in new processes.

## 2. The goals that decide

| Goal | The measure |
| --- | --- |
| a short cycle | the time from the saved edit to the last result |
| memory is limited, and a disk is cheap | the sum of Pss of all worktrees, and its peak. Pss counts a page that n processes share as one n-th for each. |
| little machine time | the processor time after an edit |
| a correct result | the result is that of a new process that loads the same files |

## 3. The flow

![The steps of an edit, and the place of each](diagrams/edit-to-result.svg)

### 3.1 The processes

| Process | What it does | How long it lives |
| --- | --- | --- |
| the tree (`serve_tree`) | gives each worktree its holder, and decides what runs when nobody waits. It loads no package of the program. | one for a machine |
| the root | loads the package files of one commit | until something changes that no file of changes carries, such as the Julia or a manifest |
| the holder of a base | holds the program of one commit of the main branch, with the machine code of each recorded call | while a worktree starts from that commit |
| the holder of a worktree | holds the program of the files of that worktree | while the folder of the worktree exists |
| a compiler child | writes one file of changes | about 5 s for a small edit |
| a test part | runs one part of a suite | as long as the part |

A **holder** only loads files and makes forks. It has one thread, because a process with one thread
is the only one that can fork safely. The fork then starts threads of its own. Each process below
the root is a fork. It starts in some milliseconds, and it shares each page that it does not write.

### 3.2 One request

1. The client names its worktree, and the commit where the worktree left the main branch.
2. The tree gives the holder of the worktree the program of the files. When a file changed, a
   compiler child writes a file of changes, and the holder loads it.
3. The client runs each test part in a fork of the holder. The holder does not change while the
   client is connected, so the parts see one program.
4. The client gives the tree the lists of the calls that the forks compiled, and disconnects.
5. After the client left, the tree compiles these calls. The next request has their code.

The compiler child and the forks of a client belong to the client: they are in its control group,
on its processors, and in the sandbox of its worktree. So the memory limit of the client holds
for them, and the end of the client ends them. A fork gives up its capabilities when it enters
the sandbox, because a program that starts in the sandbox has none.

### 3.3 One file of changes

| Step of the compiler child | What it gives |
| --- | --- |
| 1. Compare the files with those of the holder | the top-level expressions that differ |
| 2. Apply them (`rc_apply_request`) | the new methods, types and constants. An expression that used something that the edit changed is evaluated again. |
| 3. Keep the code that stays correct (`keep.jl`) | the list of the code that must be compiled again. The rest of the ended code is valid again. |
| 4. Infer the recorded calls that have no valid code, on many threads | typed code. Then the questions of `rounds.jl`: the child infers again until no question finds wrong code. |
| 5. Exit | Julia makes the machine code, on many threads, and writes the package file |

**The recorded calls** are the calls that the test parts made, in one list for each part. They say
what is worth a compile. An edit of a low method can end the code of 13,514 method instances, and
the parts call only some of them.

**A child runs the compiler in the world of the system image,** as the JIT does. In the newest
world, Julia must compile parts of the compiler itself again, because new methods made their code
invalid. That took 3 s in each child.

**A count of calls limits the memory of a child.** When more calls have no code, the child says how
many are left. The holder loads the file, and a next child compiles more. A client waits only for
the code that the edit ended. The rest is work for the time with no client.

### 3.4 What each place is for

- **Shared memory** holds what many processes read: the program. The root has it, and each holder
  adds only its difference.
- **Memory of its own** holds what is large and needed for a short time: the work of the compiler,
  and the data of a test.
- **A disk** holds what must stay when a process ends: the files of changes, the lists of calls and
  the state of each holder. A file of changes stays as long as a holder has its code, because Julia
  reads the lines of a stack trace from it.

## 4. The life

| Event | What happens |
| --- | --- |
| the first request of a machine | the root starts. The base gets the code of the recorded calls, beside the clients. A part that runs before that compiles what it calls. At its next request, a worktree gets a new fork of the base with the code of that moment. |
| a new worktree | its holder is a fork of the holder of its base. When no holder has that commit, the nearest older one gets the difference first. |
| the main branch moves | nothing. The next request of a worktree that starts from the new commit makes its holder. Only the newest base gets the code of new calls. |
| many edits in one worktree | the holder loads each file on top of the last one. When it has more memory alone than a limit, a new holder takes its place, with one file of all edits. This runs when no client is there. |
| a worktree leaves | its holder ends, and its files go |
| no worktree starts from a commit any more | its holder ends. The holder of the next commit gets its files, so the count of the holders stays small. |
| the tree or the machine starts again | each holder starts at its next request, and loads its files from the disk |
| a `Project.toml`, a manifest or the Julia changes | a new root. The old one ends after its last client. |
| the memory is short | the holder that waited the longest ends. Its files stay. |
| an edit that no file of changes carries | a new holder tries the whole difference to the base. When that fails too, the tree refuses the request with the reason, and the client runs its tests as it does with no tree. |

**The work with no client gives way.** It has the lowest priority, and it asks the program that
started the tree for memory (`take_memory` of `TreeHost`). A client that comes does not wait for
it: the compile goes on beside the client, and a holder loads its file after its own client left.
The base has no client of its own, so it goes on with the recorded calls while the worktrees work.

**The tree knows no test and no repository.** The program that starts it says where the sources of
a commit are, how a process enters the sandbox of a worktree, how a root starts, and which commit
is newer (`TreeHost`). The protocols of the tree and of a holder are at the top of `src/tree.jl` and
`src/holder.jl`.

## 5. What real edits need

This count reads the 917 commits of projectured-julia on `main` from 2026-11-15 to 2026-12-15 that
are no merges. 363 of them change code outside a comment or a docstring. A commit collects many
saved edits, so a single edit asks for less than this table says.

| The lowest package that the commit changes | Commits |
| --- | --- |
| kernel | 52 (14 %) |
| platform | 147 (40 %) |
| a domain, an adapter or a backend | 64 (18 %) |
| an entry file of a package | 25 (7 %) |
| only tests | 75 (21 %) |

Each row of the next table adds one kind of change to the rows above it:

| A tree that takes | Commits that it then takes completely |
| --- | --- |
| a changed or a new function | 116 (32 %) |
| + a function that is deleted | 123 (34 %) |
| + a new type, constant, file or module | 129 (36 %) |
| + a changed `using`, `export` or `include` | 189 (52 %) |
| + a changed or deleted constant | 244 (67 %) |
| + a changed or deleted type | 301 (83 %) |
| + a macro, another top-level form, a deleted file, a `Project.toml` | 363 (100 %) |

So a tree that takes only functions sends two of three commits to the slow way. The apply takes
functions, types, constants, `using`, `export`, `include` and macros, new and deleted ones. A replay
of 100 real commits gave the share that a file of changes carries: **62 of 77 states, which is
80.5 %**. 20 more states were refused only because the sources had loops at the top level, which a
rule of that repository removed since. For 3 states there was no root. The other reasons are in
[step A7 of the plan of the apply](../../plan/done/the-apply-evaluates-only-what-an-edit-touched.md).

## 6. The correct result

Kept code is the one place where the tree does less than stock Julia. Code is kept only when each
question that the compiler asked for it has the same answer after the edit. Three changes of Julia
make this possible: each code instance records what the compiler used (`read-trace`,
`complete-record`), and each method knows the top-level expression that defined it
(`definition-places`).

**What checks it:**

- The test of the holder makes pairs and chains of edits on small packages, and compares the
  program after each with that of a new process.
- The two suites ran in the tree and in new processes after the same edits. The kept code caused
  no difference.
- The CI of the repository runs the same suites in new processes after each push. **A part that
  passes in the tree and fails in the CI at the same commit is a fault of the tree** until somebody
  shows another cause.

**What is open:** no proof says that the record names each thing that the compiler uses. A
function whose author declares its effects (`Base.@assume_effects`) can call something that no
record names.

## 7. The limits

- The tree needs Linux, and a Julia whose process can fork and give the fork threads.
- No part that opens a window or a database of its own ran in a fork yet.
- During the first compile of the recorded calls, a part can take minutes, because it compiles
  what it calls. This happens one time for each root, and section 8 has the numbers.

## 8. The measures

These numbers are of 2026-12-17, on a machine with 32 processors and 61 GB of memory. Three worktrees of
projectured-julia worked at the same time. Each one took the same ten edits, one after the other: the
differences between ten commits of `main`. After each edit, each worktree ran 10 to 21 test parts: ten
fixed parts, and each part of the test files that the edit changed. Then each worktree ran both whole
suites (390 parts) on 8 processors.

**Today** is a test session for each worktree. It applies an edit with Revise, or loads its packages
again when Revise can not (7 of the 10 edits). Whole suites run in new processes. Each way ran two
times, and other programs used the machine too.

| Measure | Today | The tree |
| --- | --- | --- |
| from the edit to the last result, median of 60 requests | 112 s | 23 s |
| the longest one | 277 s | 54 s |
| the median of the three edits that Revise applied | 48 s | 26 s |
| both whole suites, the six runs | 640 to 1,054 s | 93 to 143 s |
| memory of the three worktrees at rest, before the first edit | 7.3 and 9.8 GB | 3.0 and 3.4 GB |
| the same, after the ten edits | 14.2 and 14.0 GB | 4.5 and 4.3 GB |
| the highest memory during the ten edits | 17.2 and 15.7 GB | 9.7 and 8.1 GB |
| the highest memory during the whole suites | 9.4 to 14.6 GB | 8.3 to 10.4 GB |
| processor time of the ten edits in three worktrees | 4,632 and 4,068 s | 1,724 and 1,516 s |
| processor time of one run of both suites | 2,018 to 2,403 s | 208 to 370 s |

A third run of the tree with the final code gave a median of 26 s, 58 s for the longest one, 95 s for each run of
both suites, and at most 10.3 GB.

The memory is the sum of Pss of all processes of the way. The processor time of the tree has the work
with no client in it. The time of an edit starts when the command starts.

**The results are the same.** Each of the 60 requests gave the same count of passes in both ways. In the
whole suites, 1 to 4 of the 390 parts had another count, and none of them because of kept code: a check
that the test skips when both test packages are loaded, a test of the watches of files, which this
machine does not have, a time limit of a frame, and a race in the stop of a task.

**Where the tree is not better:**

- **An edit that no file of changes carries** takes the time of today and the time until the tree says
  no. That is 17 s in the median of 33 such edits, and 114 s at the most.
- **A very wide edit is slow.** A file of changes carried 18 of the 21 commits of one week, in 36 s in
  the median. A commit of 93 to 198 files took 2.7 to 4.4 minutes, on a loaded machine. The other 3
  commits got a new root, in 1.1 to 3.7 minutes.
- **The first requests after a new root are slow.** A new Julia, a new version of the tree or a commit that no file carries
  makes a new root, and all 67,000 recorded calls compile again. This takes about 15 minutes with no other work. The first
  request of each of the three worktrees took 10 minutes in this time, and all processes together had 19.5 GB at
  the most. Today, the first request takes 1.6 to 5 minutes, with at most 9.8 GB. The edits after it took 12 to 90 s, and 41 to
  277 s today.
- **The first whole run on a machine** has no recorded calls, so no fork shares the code that another
  one compiled. It took 55 minutes in place of 11 to 18. The tree then compiled the calls in 12 minutes.
- **When three worktrees ask at the same moment**, an edit of a low package took 45 to 49 s in one of the
  two runs. The quickest sessions of today took 41 to 43 s for it.

## 9. The decisions

| | Question | Decision |
| --- | --- | --- |
| Q1 | For what can a result of the tree be used? | For the edit loop and for the run before a land. The CI is the normal run (section 6). |
| Q2 | What does the first tree take? | The suites of the kernel and the platform, with each kind of change that the apply takes. Other suites can follow. |
| Q3 | What does a root hold? | The packages that these two suites load, one root for each set of dependencies. |
| Q4 | How does a holder take many edits? | It loads each file on top of the last one, and a new holder takes its place above a limit of memory. After 100 states on one holder, a small edit took 9 % more time than after 1. |
| Q5 | When does the work start? | At a request, and not at each save of a file. |
| Q6 | Which parts run? | Those that the client names. The holder knows which compiled code an edit reaches, but not which file a part reads. |
| Q7 | Who pays for the work? | The client, for what it waits for: its control group and its processors. The tree, for the rest, with the lowest priority. |

The plan of this work, with each step and what failed on the way, is
[the tree of holders runs the tests of the kernel and the platform](../../plan/done/the-tree-of-holders-runs-the-tests-of-the-kernel-and-the-platform.md).
