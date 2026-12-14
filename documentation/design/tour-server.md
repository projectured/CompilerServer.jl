# The compiler server, one concept at a time

> **Kind:** why · **For:** developer · **Status:** current; parts A and B are code of the package, parts C and D are a study · **Stands on:** [tour.md](tour.md), [tour-julia.md](tour-julia.md)

This document builds the compiler server from the ground up. Each section adds one concept:
the cost that makes it necessary, what it is, and what it saves in numbers.
[tour.md](tour.md) gives the problem and the whole design. [tour-julia.md](tour-julia.md)
explains the changes of Julia that the concepts use.

**The compiler server keeps a program loaded and compiled. No user of the program then pays
for the load or for the compile a second time.** A user is a build, a test or an application.
The document has four parts:

| part | question | state |
| --- | --- | --- |
| A | How is machine code kept and used again? | code of the package |
| B | How does one loaded program take an edit? | code of the package |
| C | How do many versions of a program share one memory? | a study with probes |
| D | How does a change compile less code? | a study with probes |

Two words name two different things in this document. A **code part** is the machine code of
one function in a store. A **test part** is one unit of a test suite, which a test process
runs alone.

## Part A: machine code that is kept

### A1. The code part

**The cost.** LLVM is 0.25 s of the 1.09 s of a small package writer, and 21.7 s of the 68.9 s
of an executable build. After an edit, stock sends each function of each stale package through
LLVM again. But an edit of a leaf function changes the code of 12 to 21 functions of about
2,200.

**The concept.** A code part is the machine code of one function with given argument types,
as a relocatable object file. A call to another function is a symbol in the object, and each
reference to a Julia object goes through a slot. So the object does not depend on the process
that made it.

A code part has a name, a version and a record:

- **The name** is what a build knows before it compiles: the settings of the build, the method
  with its file inside its package, the hash of its source, the argument types and the return
  type. Two worktrees give the same name to the same function.
- **The record** says what the code read. It names the callees that the code calls by name,
  and the callees whose body the code holds. It holds the values of the globals that the code
  read, and the definitions of the types that it names.
- **The version** is a hash of the record. One name can have many versions.

A process can check a record alone. The code part is valid in a process with the same source,
types, callees and values of the globals.

### A2. The store of code parts

**The concept.** The store is one folder for all builds, all worktrees and all packages:

| path | what it holds |
| --- | --- |
| `pool/<name>/<version>.o` | the object file of a code part |
| `pool/<name>/<version>.record` | its record |
| `products/<product>` | the manifest of one product: the code parts that its last build took |
| `preludes/<hash>.jl` | a small script that tells a writer which provider to call |

Three rules make the store safe for many processes at one time:

1. A process writes a file whole, and gives it its name by a rename.
2. A file never changes after that. A new result is a new version.
3. A clean removes only a version that no manifest names and that no build took for 7 days.

The package owns the format. Julia reads no file of the store.

![The flow of a code part](diagrams/tour-parts.svg)

### A3. The provider and the writer

**The concept.** A writer is a stock process that writes one package file or one image. With
the changes of Julia, it asks a provider for its machine code. The provider is code of the
package that runs in the writer. For each function of the writer, the provider:

1. computes the name of the code part,
2. checks the record of each version in the store against this process, the newest first,
3. gives the object of the version that holds, or makes a new code part and stores it.

The writer links the objects and writes a file in the stock format.

**The numbers,** for the small test project of three packages:

| case | stock | with code parts |
| --- | --- | --- |
| an edit of a leaf function: processor time | 7.37 s | 4.12 s, with 21 new code parts |
| the same edit: time | 3.82 s | 3.94 s |
| a new worktree of the same commit: processor time | 8.34 s | 4.49 s; it compiles no function |
| an edit of only a comment | 3 writers, 2.82 s | 1 writer, 0.84 s |

The last row comes from the build id. A package file that takes code parts gets its build id
from its content. A file whose bytes did not change keeps its id, and the files above it stay
valid.

**The limit.** The time does not go down, and that is the lesson of part A. A code part
removes LLVM only, which is a quarter of a package writer and a third of an executable build.
Each writer is a new process. It starts, loads, evaluates and infers again, and it checks the
records: 38 s for the 127,000 code parts of projectured-julia. The larger cost is the process
that must learn the program again. Part B removes that cost for one program. Part C removes it
for many versions.

## Part B: one program that stays loaded

### B1. The loaded process and the apply of an edit

**The cost.** For the executable of the small project, the stages 1 to 5 take about 34 s of
68.9 s. A stock build of an executable has no check: a build after no change takes 71.3 s.

**The concept.** A loaded process holds the whole program in memory. It takes an edit as an
apply:

1. It compares the sources with the copy of before, by top-level expression.
2. It evaluates each changed expression. Julia ends the code that depends on a changed method,
   as for a definition at the REPL.
3. It finds each expression whose text is equal but whose result the edit can change, and
   evaluates it again. The use record of the runtime gives the bound for this step
   ([tour-julia.md](tour-julia.md), section 2.2).
4. It compiles again the code that the edit ended.

The apply runs first as a trial in a fork of the process. A bad edit then damages only the
fork.

### B2. The file of changes

**The cost.** After an apply, the process has the new program in memory, but a product is a
file. For the image of the small project, about 200 MB, the save takes 10.2 s and the link
3.8 s. For the image of projectured-julia, about 1 GB, the save takes 29 s and the link 14 s.

**The concept.** The executable keeps the image of its first build. Beside the image is one
small package file in the stock format, with one module `Changes`. It holds:

- the new methods of all the edits after the first build,
- their code instances with machine code,
- lists of data for what a method can not carry: the deleted methods, the names with a new
  meaning, the removed names, the used modules.

The program loads the file at its start, as it loads any package file. The load evaluates
nothing and compiles nothing.

**The numbers.**

| case | time |
| --- | --- |
| small project: a build after an edit, for ten kinds of edit | 0.6 to 1.8 s |
| small project: a whole image for the same edits | 19.6 to 21.0 s |
| projectured-julia: a build after a new body of a kernel function | 6.8 s, the largest process 1.2 GB |
| start of the program with the file | 0 to 15 ms more than with the image alone |

**The limit.** An edit that the file can not carry gets a whole image. An example is a new
global variable that code can name. The build command refuses no edit. It takes the slower way
and reports the reason.

**What part B does not solve.** The loaded process is one process with one version. Each
worktree needs its own, and each test worker loads the program and compiles its code alone.
Part C starts from that cost.

## Part C: many versions that share one memory

### C1. The cost of a version

**A process of stock Julia holds one version of the program.** The method table and the world
counter belong to the process. The versions of many worktrees are a tree: two worktrees share
a commit and differ in their edits. A world range is one interval on one line. It can not say
that a method is in two branches of the tree and not in a third.

So the cycle of today gives each worktree its own processes: a test session with workers,
where each worker loads the packages and compiles what it runs.

- A test session of the kernel suite with 2 workers has 988 to 1,491 MB.
- A test process that compiles what it runs has 205 to 225 MB of its own in the median, for
  one kernel test part. For a platform test part it has 567 MB.

Almost all of that memory is equal in each process: the same objects of the same packages, and
the same machine code.

### C2. The fork, and what a copy writes

**The concept.** A child of `fork` is a copy of its parent that shares each page of memory
with it. The kernel of Linux makes a private copy of a page only when one of the two writes
it. So a child costs the pages that it writes, and no more. The start of the copy takes 6 to
33 ms for a process that holds a test suite.

A study measured what a copy writes when it runs one test part
([copy-writes](../study/copy-writes/README.md)). "Alone" is the memory that only this process
has (`Private_Dirty`).

| the copy | alone, median for a kernel test part |
| --- | --- |
| runs nothing | 0.2 MB |
| compiles what it needs | 205 to 225 MB |
| finds the compiled code in its parent | 5 to 16 MB |

Three rules follow from the measures. Each rule is a concept below.

1. **The parent must hold the compiled code.** Compile work is 85 to 90 % of the memory of a
   copy that compiles. The machine code is 0.2 % of it. The rest is the work memory of the
   inference and of LLVM.
2. **The collector must not write the pages of the parent.** One full collection in a copy
   writes 321 MB of the pages of its parent. With `jl_gc_freeze` in the parent it writes
   12 MB ([tour-julia.md](tour-julia.md), Part 4).
3. **The process that holds a version must not compile.** A copy that applies one edit writes
   20 to 57 MB. When it then compiles in place, it has 1.19 to 1.54 GB of its own. Each
   later fork shares that work memory for no use.

### C3. The holder

**The concept.** A holder is a process that holds one version of the program, ready to run,
and that only waits. It does three things:

- It **loads** a file from the store.
- It **freezes** its heap after the load.
- It **forks** when a client asks.

A holder never evaluates a definition, never compiles, and never runs code of the program. It
has one thread, because a fork of a process with many threads is not safe. So its memory holds
only what each child needs, and its pages do not change after the freeze.

One detail shows how much a small write costs. The stock insert of a method ends each entry of
the leaf cache of the dispatch: 19.6 MB of pages for one edit. A holder empties the leaf cache
before its freeze. The empty step takes 1.8 ms, and the load of a small file then writes
12.8 MB in place of 31.6 MB.

### C4. The compiler child

**The concept.** A compiler child is a fork of a holder that makes the code of one change. It
evaluates the changed expressions, infers, compiles, writes one file into the store, and
exits.

The compile needs much memory for a short time: 1.14 GB and 1.36 GB of its own for two kernel
edits. Because the child exits, the system gets all of it back. The holder stays as small as it
was. The child has threads, because it is a leaf: it never forks.

The file of the child is a file of changes of part B, made by the same code of the package.
The holder loads the file of a small edit in 4.4 ms, and the file of a large edit in 35.0 ms.
A load restores objects and links machine code. It does not
evaluate and it does not compile.

### C5. The tree of holders

**The concept.** A holder of a new version is a fork of a holder of the version before it,
with one more file loaded.

![The tree of holders](diagrams/tour-tree.svg)

- **The root holder** has the base version: the packages of the main branch, loaded from their
  package files.
- **A holder of a commit** is a fork of the holder of its parent commit, with the file of the
  changes between the two.
- **A holder of a worktree** is a fork of the holder of its commit, with the file of its edit.
- **A compiler child, a test child and an application child** are forks at any level.

The tree has the shape of the versions, so it solves the problem of section C1 with no change
of the method table: each process has one version and one world line, as in stock.

The life of a holder is free. A holder can stop at any time, because its children keep their
pages. Its parent and the store can make it again.

### C6. How the tree shares memory

**Memory is shared down the tree, and only down.**

![The pages of each process in the tree](diagrams/tour-memory.svg)

Each process has as its own only the pages that it wrote after its fork. A holder writes pages
when it loads its file. A test child writes pages when it runs. Each other page is the page of
an ancestor.

- **Two kinds of pages are shared.** The base image of Julia is a file, and Linux holds one
  copy of each of its pages for all processes. The heap and the machine code of a holder are
  shared by `fork`.
- **Two holders do not share what they load.** Two holders that load the same file write the
  same content, 86 to 99 % equal pages, but each has its own pages. So two versions that need
  one file must be forks of one holder that loaded it. This is why a commit has a holder of
  its own.

The memory at rest, for the kernel sample:

| process | its share of the pages (Pss) |
| --- | --- |
| the root holder | 104 to 112 MB |
| a holder of a commit | 61 to 81 MB |
| a holder of a worktree | 61 to 63 MB |

One more worktree costs 60 to 80 MB, where the cycle of today costs 1.0 to 1.5 GB. The section
"The measurements" explains Pss.

### C7. The store of the tree

**The concept.** The store of the tree is a folder on a disk with one entry for each step of
the tree:

| entry | what it holds |
| --- | --- |
| the file of the root | the code that the test parts need in the base version |
| the file of a commit | the new methods and the new code between two commits |
| the file of a worktree | the new methods and the new code of its edit |
| the record of the calls of each test part | the list of the calls that the part compiles ([D1](#d1-the-record-of-the-calls-of-a-test-part)) |

Each file is a file of changes: a package file `Changes.ji` with its machine code
`Changes.so`. Its size follows the change. A file with 55 code instances has 1.3 MB, and a
file with 4,882 code instances has 15.1 MB. The three files of the root and of two commits of
the platform sample have 349 MB.

The store makes a holder cheap to make again. A new root holder loads its file in 430 ms, and
the holders of two commits load theirs in 41 and 153 ms. So three worktrees are ready in 12.5
to 13.5 s when the store has the files. With an empty store they are ready in 58.5 s, because
compiler children make the files first.

The store of the tree does not yet hold code parts. A file of changes is the unit, and the
probe names a file by its holder. A key from the content is a condition of the design that
no probe measured.

### C8. The test child

**The concept.** A test child is a fork of a holder that runs one test part. It makes itself a
process of its own and starts 2 + 1 threads ([tour-julia.md](tour-julia.md), Part 5). It runs
the part, writes its result and its output to files, and exits.

- The start costs 0.1 ms for the first call and 0.2 ms for the threads, after the `fork`.
- It has about 28 MB of its own for a kernel test part in the median.
- It compiles nothing when its holder has the code that it calls.

Each test part runs in a new process with a clean state. In the cycle of today, the parts of
one worker share the state of that worker.

### C9. The application child and the client

**The concept.** An application child is a fork of a holder that runs as if the user started
it. A client is a small program that the user starts in place of `julia`. The client sends to
the holder, over a socket:

- its three standard files,
- its control group, its set of cores and its score for the memory killer,
- its folder, its arguments and its environment.

The fork takes all of them, does the work, and the client exits with the exit code of the
fork. No change of Julia is necessary for this.

- In 40 of 40 runs, the fork had the terminal, the folder, the environment and the limits of
  its client.
- A fork that only exits takes 3.5 to 3.9 ms from the start of the client to its end. A stock
  process needs 80 ms with no program, and 0.44 s with an image of the application.
- The memory limit of the client holds for the fork. A client in a job with a limit of 1 GB
  asked for a fork that takes 3 GB. The kernel stopped the fork at 1 GB, and the holder served
  the next request.

A test child uses the same mechanism: the user who asks for a test is its client.

## Part D: a change that compiles less code

### D1. The record of the calls of a test part

**The cost.** The first tree compiled all the code that a change ended. A change of a low
method ends the code of thousands of method instances: 2,618 for the large change of the
kernel sample. The compiler child then worked 136 s, and the last test result came after
137 s. The cycle of today needs 12 to 17 s. It is faster there because its JIT compiles only
what the tests call.

**The concept.** One run for each commit of the main branch records, for each test part, the
calls that the part compiles. A compiler child then **marks** only the calls of the records
that have no valid code, and it compiles those. It infers them on all cores, and its exit
makes the machine code one time, in the mode of a build.

**The numbers,** for the large change of the kernel sample: the child marks 170 method
instances in place of 2,618. It works 7.0 to 7.2 s with a peak of 1.2 GB, in place of 136 s
with 3.9 to 4.3 GB. The record of the 10 kernel parts takes 11 s one time for each commit.

### D2. The reached test parts

**The concept.** The same records say which test parts a change can reach. A test part is
reached when the change ended the code of one of its recorded calls. Only a reached part runs
again. The others keep the result of before.

In the platform sample, the small change reaches 0 of 10 test parts, the medium change 6, and
the large change 10. The last result of the small change comes after 2.1 s in place of 8.4 to
8.7 s.

### D3. The stop at an equal summary

**The cost.** Julia ends the code of each caller of a changed method, level by level. The
large change of the platform sample ends the code of 13,514 method instances. Only 85 are
instances of the 5 changed methods.

**The concept.** A caller needs new code only when it read the body of the callee. A caller
that read only the summary keeps its code, when the summary of the new code is equal.

![The callers of a changed method, in stock and with the stop](diagrams/tour-stop.svg)

The stop has four parts:

1. **The list.** The read trace of each ended code instance says what the code took from a
   changed body: a copy, or a value from a run ([tour-julia.md](tour-julia.md), Part 6). These
   callers and the changed methods need new code.
2. **The test.** After the new inference, the stop compares the summary of each member of the
   list with its summary of before: the return type, the exception type, the constant result,
   the effects, and the form of the entry. When a summary differs, the kept callers of that
   member end again, as in stock.
3. **The keep.** The other ended code becomes valid again, with its machine code.
4. **The jump.** A kept caller holds a direct call to the old entry of a callee that got new
   code. The stop writes a jump of 14 bytes at the old entry, to the new entry.

A fifth case needs a rule of the runtime: a call that names a method instance of a replaced
method ([tour-julia.md](tour-julia.md), Part 7).

**The numbers,** for the platform sample:

| measure | no stop | the stop |
| --- | --- | --- |
| method instances that get new code, large change | the whole cone | 922 of 49,837 |
| the edit to the last result: medium / large change | 17.4 to 17.6 / 35.4 to 35.5 s | 8.1 to 8.2 / 18.3 to 18.5 s |
| the compiler child of the large change | 29.0 to 29.3 s | 11.3 to 11.4 s |
| the peak of the memory after the edit | 5,613 to 5,889 MB | 2,812 to 2,974 MB |
| the processor time after the edit | 195 to 199 s | 40 to 41 s |

### D4. The path of one edit

The picture puts the concepts of the parts C and D in the order of the work.

![The path of one edit in a worktree](diagrams/tour-edit.svg)

## The measurements

### What a run measures

**Each run compares two ways on one machine, with the same sources, the same changes and the
same test parts.**

- **The cycle of today:** one depot and one test session for each worktree. The session keeps
  its workers open and applies a change with Revise.
- **The tree of holders:** one root holder, a holder for each commit and each worktree, and
  one compiler child for each change.

A run has three commits of projectured-julia in a chain, and one worktree at each commit. Each
worktree gets one change: a small change of 1 method, a medium change of 3 methods, and a
large change of 5 methods. After the change, the 10 test parts of the sample run in each
worktree. Each case has two runs or more, and each cell of a table gives the range.

The measures:

| measure | what it is |
| --- | --- |
| the edit to the last result | the time from the change of the sources to the last result of the test parts of that worktree |
| the three worktrees ready | the time from the start to the moment when each worktree can run a test |
| the sum of Pss | the memory of all the processes of the way. Pss counts a page that n processes share as one n-th for each. So the sum is the physical memory that the way uses. |
| alone | the pages that only one process has and that it wrote (`Private_Dirty`) |
| the processor time | the time on all cores, from the control group of the way |

A probe reads the memory of each process every half second. 1 MB is 1,024 kB.

### The kernel sample

10 test parts of the kernel suite. Each test part run passed, in each way.

| measure | the cycle of today | the tree, all stale code compiled | the tree with the record of the calls |
| --- | --- | --- | --- |
| the edit to the last result: small change | 14.2 to 14.9 s | 2.0 to 2.1 s | 2.0 s |
| medium change | 14.0 to 14.4 s | 60.8 to 61.5 s | 7.0 to 7.1 s |
| large change | 12.0 to 16.5 s | 137.2 to 137.4 s | 7.7 to 8.0 s |
| the three worktrees ready | 41.4 to 41.5 s | 152.5 to 154.4 s | 12.0 to 12.3 s |
| the sum of Pss at rest | 3,630 to 3,909 MB | 683 to 707 MB | 548 to 566 MB |
| the peak of the sum of Pss: setup | 3,725 to 3,957 MB | 3,826 to 3,856 MB | 1,201 to 1,219 MB |
| the peak of the sum of Pss: after the edit | 4,780 to 4,946 MB | 4,177 to 4,648 MB | 1,893 to 1,960 MB |
| the processor time: setup | 128 to 130 s | 292 to 296 s | 26 to 28 s |
| the processor time: after the edit | 53 to 58 s | 374 to 376 s | 37 to 40 s |

The middle column shows why section D1 is necessary. The tree alone wins the memory at rest
by a factor of 5. It loses the time and the processor time of a medium and a large change,
because it compiles code that no test calls.

### The platform sample

10 of the 302 fast test parts of the platform suite. These parts compile 11,391 different
calls, where the kernel parts compile 764.

| measure | the cycle of today | the tree with the record of the calls | with the store, the reached parts and the faster child | with the stop |
| --- | --- | --- | --- | --- |
| the edit to the last result: small change | 56.4 to 63.3 s | 8.4 to 8.5 s | 2.0 to 2.1 s | 2.2 s |
| medium change | 26.1 to 56.0 s | 17.9 to 18.0 s | 17.5 to 17.7 s | 8.1 to 8.2 s |
| large change | 113.9 to 119.2 s | 46.3 to 46.9 s | 34.6 to 35.0 s | 18.3 to 18.5 s |
| the three worktrees ready | 284.6 to 285.4 s | 108.2 to 108.3 s | 12.5 to 13.2 s | 13.5 s |
| the sum of Pss at rest | 8,585 to 8,625 MB | 773 to 1,174 MB | 907 to 929 MB | 1,009 to 1,066 MB |
| the peak of the sum of Pss: after the edit | 12,033 to 12,370 MB | 5,485 to 5,497 MB | 5,730 to 5,846 MB | 2,812 to 2,974 MB |
| the processor time: after the edit | 301 to 388 s | 240 to 242 s | 199 to 202 s | 40 to 41 s |

Notes on the columns:

- **The cycle of today** needs 56 to 63 s after a change of one method, because one test part
  compiles for 37 s again.
- **The third column** adds four steps to the second. The files of the holders stay in the
  store. Only the reached test parts run. The child makes machine code at the level 1 of
  optimization and on all cores. All the test parts of a worktree run at one time.
- **The time for three worktrees** in the last two columns is the time with a full store. With
  an empty store it is 58.5 s for the last column: one compiler child prepares the code of the
  base.
- **The record of the calls** of the 10 platform parts is made one time for each commit of the
  main branch. It takes 141 s, 462 s of processor time and a peak of 7.4 GB.
- **The sum of Pss at rest** of the last two columns is a sample 2 s after the last worktree is
  ready. The cycle of today has 8,585 MB in that sample.

### Where the time of a change goes

The compiler child of the large change is the largest cost that stays. Without the stop it
works 28.4 s:

- 1.4 s for the apply and the scans,
- 10.3 s for the inference, of which the collector takes about half,
- 9.5 s for LLVM,
- about 7 s for the rest of its exit.

With the stop the child works 11.3 to 11.4 s. The load of the file and the 10 test parts then
take about 7 s.

## What is sure and what is open

**Sure by the design:**

- A holder of the tree has the stock method table and the stock world line. A test child runs
  stock dispatch on stock data.
- A file of the store never changes. A fault of a child damages only that child.
- A code part is taken only when its record holds in the process that takes it.

**Checked by a run:**

- Each run of a test part passed in each way: 480 runs in the comparison of the kernel sample,
  and 240 runs in the first comparison of the platform sample.
- A build that takes code parts gives the bytes of a whole build of the same sources. A
  compare of the bytes tests the reuse ([tour-julia.md](tour-julia.md), Part 3).
- For the stop, a check mode infers the whole cone again and compares each kept method
  instance with its old code.

**Open:**

- **The proof that the stop keeps only correct code.** An audit of each place that reads a
  callee found five ways in which kept code can depend on a changed body outside the trace.
  Rules over the stored data close four of them, and the rule of `current-code` closes the
  fifth. A read of the places that the audit did not read found two more: a macro in a
  generated body, and a copy that a pass of LLVM makes for an atomic modify in an image. Their
  rules are in the stop and in two more local changes of the compiler: the compiler writes each
  body that a generator gave, and the stop runs the generator again and compares. With them,
  the stop keeps the same code as before them.
- **A test part that reads more than its code.** The rule of the reached parts holds only for
  a part whose result follows from the code that it calls. A part that reads a data file or
  the clock needs a declaration.
- **The whole suites.** The tables are for samples of 10 test parts. No run of a whole suite
  in the tree exists.
- **The package.** The tree of holders and the stop are scripts of the study. `src/` has the
  parts A and B only.
- **Other systems.** The fork, the freeze and the client need Linux.

The details of each probe, with its scripts and its records, are in
[one-server](../study/one-server/README.md), [holder-tree](../study/one-server/holder-tree/README.md)
and [equal-summary](../study/one-server/equal-summary/README.md).
