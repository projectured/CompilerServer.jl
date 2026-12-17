# A tour of the modified Julia and of the compiler server

> **Kind:** why · **For:** developer · **Status:** current · **Stands on:** [requirements.md](../requirement/requirements.md)

This tour explains two projects at a high level: the modified Julia, and the package
CompilerServer.jl. The reader knows stock Julia and the internals of its compiler:

- the method table and the world counter,
- a method instance, a code instance and the back edges,
- inference, the code generator and the JIT,
- the format of a package file and of a system image.

The tour has three documents. Read them in this order:

1. This document: the problem, the two projects, and the whole design in one picture.
2. [tour-julia.md](tour-julia.md): the changes of Julia, one at a time. Each change starts with
   the fault of stock Julia that makes it necessary.
3. [tour-server.md](tour-server.md): the compiler server, one concept at a time, with the time
   and the memory that each concept saves.

The tour gives the reasons and the numbers. It does not give each detail. Each section names the
document that has the details.

## The problem

**A developer changes one function and wants the result of the tests. Stock Julia makes each
process pay for the whole program again, in time and in memory.** The problem grows with the
number of worktrees, because many developers and many agents work on one machine at one time.

Each product of stock Julia comes from one process that does seven stages:

| stage | what it makes | the writer of a small package file | the image process of an executable |
| --- | --- | --- | --- |
| 1 start Julia | a process | 0.07 s | in the 34 s below |
| 2 load the package files | the objects of the dependencies | 0.12 s | in the 34 s below |
| 3 evaluate the source, 4 run the workload | methods, types, constants; the list of the functions to compile | 0.52 s | in the 34 s below |
| 5 infer | typed code | in the stages 3, 4 and 7 | about 34 s for the stages 1 to 5 |
| 6 LLVM | machine code | 0.25 s | 21.7 s on 8 threads |
| 7 serialize, link, write | the files of the product | 0.14 s | about 10 s |
| all | | 1.09 s | 68.9 s |

The times are those of a small test project of three packages with about 1,100 functions
([architecture.md](architecture.md), section 3). The stages 1 to 5 leave nothing on a disk. A
process can not give its memory to another process. So each new process does the stages 1 to 5
again, and it holds its own copy of the result.

Four properties of stock Julia cause this cost:

1. **Machine code has no unit smaller than a package.** Machine code is in the memory of the JIT
   of one process, or in the one object of a whole package file or image. One changed function
   sends the whole package through LLVM again.
2. **A process can not share its loaded program.** Each test worker, each writer and each
   application loads the packages and compiles its code. A test process that compiles what it
   needs has 205 to 225 MB of its own for one part of a test suite.
3. **A process holds one version of the program.** It has one method table and one world
   counter. The versions of many worktrees form a tree, and a world range is one interval on one
   line. So each worktree needs its own processes: 1.0 to 1.5 GB for a test session of the
   kernel suite of projectured-julia.
4. **A new body ends the code of each caller.** Julia follows the back edges with no bound, and
   it does not compare the old result of the inference with the new result. One commit ended
   the typed code of 41,164 callers, and more than 99.9 % of them came out equal.

The measured cycle of today, with one test session with Revise for each worktree, shows the
result. After an edit, the last test result of a sample of 10 test parts comes after 26 to
119 s. Three worktrees need 8,585 to 8,625 MB at rest and 12,033 to 12,370 MB at the peak
([tour-server.md](tour-server.md), "The measurements").

## The two projects

**The work has two parts: a small set of changes of Julia, and a package that holds all the
logic.** The requirements ask for few changes of Julia, and for changes that upstream can take.
So a change of Julia is made only where the runtime alone can do the work.

- **The modified Julia** is a chain of ten branches on the tag `v1.14.0-beta2` of upstream.
  Each branch adds entry points or one rule to the runtime. A package file and an image keep
  the stock format, and the stock loader reads them. No branch changes what the compiler infers.
- **CompilerServer.jl** is a Julia package. It decides what to compile, what to reuse, and what
  to give to each process. It calls the entry points of the modified Julia.

![The chain of the branches of Julia](diagrams/tour-branches.svg)

Each branch stands on the branch at its left. A build needs the first branch only. The tree of
holders needs the whole chain. The picture ends at `current-code`; five small branches follow it,
and the table below names each of them.

## The whole in one picture

**Each mechanism removes one group of the seven stages, or does it one time in place of one time
for each process.**

![The seven stages and the mechanism that removes each](diagrams/tour-stages.svg)

The five mechanisms, from the lowest to the highest:

1. **The code part.** The machine code of one function is a file of its own in a store. A build
   takes the file when the function did not change. LLVM runs only for new code. A leaf edit in
   the small project makes 21 new code parts of about 2,200.
2. **The file of changes.** A process that has the program in memory applies an edit, and it
   writes one small package file with what changed. The image of the first build stays. An edit
   needs 0.6 to 1.8 s where a whole image needs 19.6 to 21.0 s.
3. **The holder and the fork.** A holder is a process that has one version of the program and
   only waits. A test or an application starts as a fork of a holder in some milliseconds. It
   shares each page of the holder. A kernel test part writes about 28 MB of its own in the
   median.
4. **The compiler child and the store.** A fork of a holder applies a change, compiles, writes
   one file into a store, and exits. The memory of the compile goes back to the system. Each
   holder that needs the change loads the file with no evaluation and no compile.
5. **The stop at an equal summary.** After a new body, only the code that read that body gets
   new code. The code of the other callers stays. For a large change, 922 of 49,837 method
   instances get new code.

![The tree of holders](diagrams/tour-tree.svg)

The tree of holders is the centre of the design. The root holds the base version. A holder of a
commit is a fork of a holder, with the file of that commit. A holder of a worktree is a fork of
the holder of its commit. A compiler child, a test and an application are forks at any level.
Memory is shared down the tree, because a fork shares each page that its parent does not write.

## Which change of Julia serves which mechanism

| mechanism | what the runtime must give | branch |
| --- | --- | --- |
| the code part | the machine code of a list of code instances as an object file; a writer that takes object files in place of its own LLVM work | `compiler-server-1.14` |
| the file of changes | a package file that carries the methods that a process added to a module of an image; a record of what an evaluation used | `compiler-server-1.14` |
| equal bytes for equal inputs | each order and each id in an image from the content, not from an address | `compiler-server-1.14` |
| the holder | a heap that a later collection does not write | `gc-freeze` |
| the test and the application as a fork | a child of `fork` with its own event loop, signal thread and JIT memory, and with threads | `fork-threads` |
| the stop at an equal summary | a record in each code instance of what it took from each callee | `read-trace` |
| the stop at an equal summary | a caller of the current world never runs a replaced body | `current-code` |
| the stop at an equal summary | the record names each callee that a pass of LLVM can copy, and what each generator gave | `atomic-copies`, `generated-bodies` |
| the compiler child | each function of an image gets its own level of optimization | `image-levels` |
| the apply of an edit in a holder | a method knows the top-level expression that defined it | `definition-places` |
| the stop at an equal summary | the record names each global that the inference read | `complete-record` |

## The result in numbers

**With all the mechanisms, the tree of holders is better than the cycle of today in each
measure.** The table gives the platform sample: 10 test parts of the platform suite of
projectured-julia, three worktrees, one change in each worktree. Each cell is the range of the
runs. 1 MB is 1,024 kB.

| measure | the cycle of today | the tree of holders |
| --- | --- | --- |
| the edit to the last test result: small / medium / large change | 56.4 to 63.3 / 26.1 to 56.0 / 113.9 to 119.2 s | 2.2 / 8.1 to 8.2 / 18.3 to 18.5 s |
| three worktrees ready, when the store has the files | 284.6 to 285.4 s | 13.5 s |
| the memory of all processes at rest (sum of Pss) | 8,585 to 8,625 MB | 1,009 to 1,066 MB |
| the largest memory after the edit (peak of the sum of Pss) | 12,033 to 12,370 MB | 2,812 to 2,974 MB |
| the processor time after the edit | 301 to 388 s | 40 to 41 s |

The first setup after a new commit of the base takes 58.5 s. A compiler child must then
prepare the code of the base one time. [tour-server.md](tour-server.md) explains each number
and each step that leads to it.

## What is a product and what is a study

**All five mechanisms are code of the package.** The upper three were a study first: probes that
measured the design. The study stays as the record of those measures.

| mechanism | state |
| --- | --- |
| the code part, the store, the writers that take parts | in `src/`, with tests; builds use it |
| the file of changes, the apply of an edit, the one build command | in `src/`, with tests; builds use it |
| equal bytes | in the branch `compiler-server-1.14`, with a guard in the tests |
| the tree of holders | in `src/`, with tests; it runs the suites of the kernel and the platform of projectured-julia ([edit-to-result.md](edit-to-result.md)) |
| the stop at an equal summary | in `src/` (`keep.jl`, `rounds.jl`), with tests; **the proof that the kept code is correct is open** |

The default Julia of the package has only the first branch. The tree needs a Julia of the whole
chain, and its last two branches, `definition-places` and `complete-record`, are local.

## Where the details are

| question | document |
| --- | --- |
| What must the compiler server do? | [requirements.md](../requirement/requirements.md) |
| How does a build work, and which decisions shape the package? | [architecture.md](architecture.md) |
| What is each change of Julia, with its commit? | [julia-changes.md](julia-changes.md) |
| What is computed from what, with no process and no file? | [information-flow.md](information-flow.md) |
| What does a forked copy write? | [copy-writes](../study/copy-writes/README.md) |
| Where does the runtime keep the version, and which forms can hold many versions? | [one-server](../study/one-server/README.md) |
| How does the tree of holders work, from a saved edit to a test result? | [edit-to-result.md](edit-to-result.md) |
| What did the first probe of the tree measure? | [holder-tree](../study/one-server/holder-tree/README.md) |
| How does a change stop at an equal summary, and what is not proved? | [equal-summary](../study/one-server/equal-summary/README.md) |
