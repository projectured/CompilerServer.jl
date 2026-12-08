# The requirements of the compiler server

> **Kind:** what · **For:** developer · **Status:** current · **Stands on:** [architecture.md](../design/architecture.md); the plan of the switch in projectured-julia

The owner gave the requirements, answered the questions of the first form, and
set the weights (2026-12-05 and 2026-12-06). This document says the
requirements in the words of `documentation/design/architecture.md`, and it shows how they
relate.

## 1. How to read the requirements

- Most requirements give a direction: less time, less memory, more reuse. A
  direction is not a strict rule and not a limit. When the rest stays equal,
  a plan that moves the product in the direction of a requirement is better
  on that point.
- One requirement is a rule, not a direction: R20, correct products. No other
  requirement is traded against it.
- A number of the docs is the target of a direction, not a limit (the owner,
  2026-12-06): the start of a program below 100 ms (§11.6), the targets of
  §11.1 (an apply under 0.5 s, an executable in 1 to 3 s), and the limits of
  the development cycle (§13.5: one step under 5 s, a history under 5 minutes,
  a run before a land under 30 minutes).
- Some directions oppose each other: a gain in one costs another. Section 4
  names the known trade-offs, with what the docs measured.
- The requirements are not equal. Some weigh more than others.
- So each plan names the requirements that it serves and those that it costs,
  with a measure of each, and it says why the trade is right. Section 5 gives
  a measure for each requirement, and the tool that gives it today. R35 asks
  the same of each decision of the architecture: a probe measures its benefit.

Each requirement has a number. A plan cites it by that number. A number stays
when its requirement moves to another group, and a new requirement takes the
next free number.

## 2. The requirements

### 2.1 Correctness

**R20. Correct products: a rule.** A program from a product gives what a
program from a whole build of the same sources gives: the same output, the
same errors and stack traces, and the same methods, names and docstrings in
each module (the owner, 2026-12-05). R20 is about what a program does; the
bytes are R17 and R18. When a fast way can not promise this for an edit, the
build takes a slower way that can (R21). Today the gates check the output of a
program, its stack traces, its docstrings and the names of each module, and
the run of each change compares a digest of the program with a fresh load
(§13.5 of `documentation/design/architecture.md`).

**R21. No refusal.** A build carries each edit. When a fast way can not carry
an edit, the build takes the next way by itself, and it reports the way that
it took and the reason. The one command for the executable does this today:
each build writes a line with its way and its reason (`builds.txt`, §11.3).

### 2.2 Stock Julia

**R1. Few changes of Julia.** The package needs as few changes of stock Julia
as it can, in lines and in places. Each change is work at each new version of
Julia, and upstream must review it. The changes of today are in
`documentation/design/julia-changes.md`.

**R2. The compiler of stock Julia does the work.** The package uses the stages
of stock Julia: inference, the code generation by LLVM, the image writer, the
loader. It does not write its own form of a stage that Julia has. The package
decides what goes through the stages, and what comes from earlier results.

**R22. Changes that upstream takes.** Each change of Julia has a form that
upstream can accept. The review of upstream decides this, not the count of
the lines (R1). `documentation/design/julia-changes.md` lists the open points for upstream.

**R23. New versions of Julia.** The package follows the versions of Julia: its
changes move to each new version, and the package works there. Today the
package works on Julia 1.14 (`release-1.14`), and two more branches hold the
changes on the master of upstream (`documentation/design/julia-changes.md`).

### 2.3 The cost of a build

**R3. Short wall time.** A build ends soon. This holds for each kind of build,
in this order of weight (the owner, 2026-12-05):

1. **From an edit to a result.** The result is the product that the person or
   the agent runs next: the executable, a process with the image of the
   project, the package files. This cycle repeats all day.
2. **A build after no change.** It is a check, and it costs nearly nothing.
3. **The first build.** It weighs least, and it counts: each new store, each
   new version of Julia and each changed input of a build pays it. A first
   build of the omnet IDE takes 673 to 798 s today (§11.3).

**R4. Little memory.** A build and a server need little memory, so that tests,
IDEs and other work fit beside them on the same machine. The owner,
2026-12-03: "we should bring this down, incremental or not, the compilation
peak should be much smaller to be able to run multiple tests, ides, etc. on
the same machine". R4 counts three amounts (the owner, 2026-12-05):

1. the peak of the job of a build (all its processes), and of its largest
   process;
2. the average of the job of a build;
3. the resident memory of a server between builds, for each server of the
   machine. When each worktree or agent has a server of its own, this amount
   is paid once for each.

**R5. Busy cores.** A build gives work to each core of the machine while it
has work. Its steps run in parallel where they can.

**R34. Little processor time in all.** The builds of one machine use little
processor time together, so that many agents can build on it at the same time
(the owner, 2026-12-05). With 8 agents at the same time, CompilerServer.jl
finishes 3,129 cycles in one hour, and stock Julia 2,042 (§9, case 4).

### 2.4 Reuse of results

**R6. Incremental.** The work of a build after an edit follows the size of the
edit, not the size of the program.

**R7. Reuse across edits.** A result of an earlier build serves a later build
when nothing that it depends on changed.

**R8. Sharing between versions at the same time.** Worktrees, branches and
agents that hold different versions of one project share the results that
their versions have in common. This holds also while they build at the same
time. The store of the parts holds the results of many versions of a program
at once, and each server holds one version at a time, because a Julia process
can not hold two versions of one module (the owner, 2026-12-06). So a store
gets the results of many versions from many servers, one for each worktree,
and from one server that moves from version to version with each edit. Today
the writers of package files share one store between worktrees (§9, case 4).
The one command for executables and for projects keeps a store for each app
folder (`<app_dir>.build/store`), so its builds share nothing between
worktrees.

**R9. No computation twice.** A computation with the same inputs runs once.
Its result is stored under a key from its content (a hash of its inputs), so
each build that needs it finds it: in the same build, after an edit, or in
another worktree.

**R24. Sharing between machines.** A build can use the results that a build on
another machine made: the machines of a team, or the machines of CI. A result
fits only a machine of its kind, because the processor target of the code is
an input of the build (`--cpu-target`, default `native`).

### 2.5 The products and the disk

**R10. Small executables.** The app folder of an executable, and its image,
are small. An executable can also have no compiler in it, as the option
`--trim` of Julia makes it (the owner, 2026-12-05). Such an executable is a
product too, and R10 weighs more for it. It can not compile a call itself. So
its build compiles each call ahead, or the program asks a process of the
system for the machine code of a call at its first call (the owner,
2026-12-06: "This could be allowed"). R14 does not hold for it.

**R11. Small package files.** The package files (`.ji` and `.so`) are small.

**R12. Little disk space.** The state of the builds needs little disk: the
store of parts, the base folders, the work folders.

**R13. Little disk access.** A build reads and writes few bytes and few files.

**R25. A store that does not grow with no bound.** The store removes the
results that no build uses, and it keeps each result that a product or a
running program uses. Today `apart_clean_store` removes a part that no
manifest names and that no build took for a grace time (7 days by default,
`src/store.jl`).

### 2.6 The running program

**R14. New code in a running process.** A process that runs can take the code
of an edit with no new start, when its product has the compiler (R10). This is a spectrum (the owner, 2026-12-05: "it's
a spectrum of what is requested and what can be done and what needs to be
rejected"):

- **What the process asks for.** From no edit, so that the process keeps the
  state of its start (point 4 of the design of §11.7, as today), to each edit
  while it runs, as Revise does.
- **What can be done.** The part of an edit that the process can take while it
  runs, for example a new body of a function.
- **What is rejected.** The part of an edit that the process can not take while
  it runs, for example a new field of a struct while objects of the old type
  live in the process. The process reports what it rejected, and a process
  that starts later has the edit.
- **An edit is taken whole or not at all.** When the process rejects a part
  of an edit, it takes nothing of that edit (the owner, 2026-12-05). So the
  code of the process is always that of one version of the sources.
- **The promise.** The process asks for one of two promises (the owner,
  2026-12-05). With the full promise, R20 holds: the program of the process
  (its methods, types, names and the values of its top level) is that of a
  fresh load of the edited sources, and the process rejects each edit after
  which it can not keep this. With the weaker promise, the code of the process
  is that of the edited sources, and its data can be from the old code.

R21 is for a build, which refuses no edit. A running process can reject one.

**R15. Compile at the first call.** The program can run code that no build
compiled ahead: Julia compiles such code when the program calls it the first
time. This holds for each product that has the compiler. A product with no
compiler can get the code of a first call from a process of the system (R10).

**R16. Shared code memory.** Processes that run the same code hold one copy of
it in memory.

**R26. A fast start, and a fast first call.** A program starts soon, and its
first call of a function answers soon. The target of the docs is a start
below 100 ms, with no compile (§11.6). An executable of stock Julia for the small test
project starts in 78 ms (§6.2).

**R27. Fast code.** A program that a fast way built runs as fast as the
program of a whole build of stock Julia. Code from parts, code from a file of
changes, and code that the program compiles at the first call run as fast as
the code of a stock image.

### 2.7 Determinism and equality with stock

**R17. Deterministic builds.** A build can run in a mode in which the same
inputs give the same bytes (the owner, 2026-12-05):

- in each folder of a worktree, and on each machine of the same kind: the same
  build of Julia and the same processor target;
- the inputs are the sources, the project, Julia and the options of the build,
  not the builds before it. So in this mode a build after an edit has the
  bytes of a whole build of the same sources: the goal of the README.

**R18. Builds equal to stock.** A build can run in a mode in which its product
has the bytes of a build of stock Julia of the same sources (the owner,
2026-12-05). This mode can need changes of Julia, as few as it can (R1). It is
the reference: a product of a fast way is compared with it, to find a fault.
Two builds of stock Julia give other bytes today: 50 bytes that come from the
temporary path of the build script of PackageCompiler
(`documentation/design/julia-changes.md`, group 5). So the reference is a build of stock Julia
that is itself deterministic.

**R19. Free builds.** Outside the modes of R17 and R18, a build may give other
bytes in each run, and a product that stock Julia does not give, when that
makes it faster or smaller. R20 still holds for it, and R17 and R18 do not
(the owner, 2026-12-05).

### 2.8 Safety and reports

**R28. A fault damages nothing.** A bad edit, an error, or a crash of a process
damages neither the server nor the store. The server checks an edit in a copy
of itself first (the trial, §11.4). Each file of the store is written whole,
by a rename (`src/store.jl`). After a crash, the next build starts from what
the disk holds.

**R29. Many at the same time.** Many builds and many processes use one store at
the same time, and each gets a correct result (R20). Today one build at a time
holds the store of an app folder, by a lock, and a process that starts takes
no lock. The gate of the project run starts 39 processes while 3 builds put
new small files, with no failure (§11.7).

**R30. Reports.** Each build reports its way and its reason (R21), the time of
each step, the peaks of its memory, the results that it took and those that
it made, and why each function compiled again. Today: the record of the
builds, the memory log of `src/memory.jl` (off by default), and the counts of
the manifest of a product.

**R36. Progress on the console.** The console shows what a build does: its
stages in plain words, and one line that changes each second. No stage is
silent (the owner, 2026-12-07: "the user should be able to follow what the
build is doing, not as a debug tool but to be able to tell it's progressing
and have a gut feeling what's happening", and "I would like to see a line that
moves but there should not be a large silence"). The details of a build are in
a file of its build state, not on the console. Today the build of an
executable shows them (`src/progress.jl`): 10 lines for a first build and 3
lines for a build after an edit, and the longest time with no change of the
console inside a first build is 1.2 s for projectured and 2.5 s for the omnet
IDE (2026-12-07). Before, the console of a first build of projectured did not
change for about 12 minutes. A compile that Julia does by itself shows no
progress: the package files of a start from the sources or of a test.

### 2.9 Where it works

**R31. Large programs.** The requirements hold on large programs, not only on
the test project: projectured (124 packages) and the omnet IDE (161 packages
in its manifest, about 100,000 functions in its image; §11.3). The test
project stands for them in the cycle of the work (§13), and a run on them is
the last check.

**R32. Platforms.** Linux first; then macOS and Windows, where slower ways are
allowed (the owner, 2026-12-05). The processors are those that Julia supports
(the owner, 2026-12-06). On each platform R20 and R21 hold: the
products are correct, and a build carries each edit. A fast way may stay on
Linux. Today the package is built and run on Linux x86-64 only. The fork of
the trial and the check of the written pages need Linux (§11.4, §11.6), and
the changes of Julia were not built on macOS or Windows, nor for another
processor (`documentation/design/julia-changes.md`). They change the code generation: objects
of parts, hidden symbols, the install of objects in a running process.

**R33. The tools of Julia.** The products work with the tools of Julia: the
projects and manifests of Pkg, the stock loader, stack traces, debuggers,
profilers, and the measure of code coverage. Today a package file and an
image have the formats of stock Julia, and a stack trace of an executable
with parts equals that of stock (change 4 of `documentation/design/julia-changes.md`). Code
coverage is open: the code of an image has no counters (§11.7).

### 2.10 Decisions

**R35. A decision is measured.** Each decision of the architecture names the
requirements that it serves, and a probe measures that it gives what they want
(the owner, 2026-12-06: "decisions in the architecture should be measured to
provide benefits that the requirements want. This should be probed"). A probe
is a small program or run that tries the decision on the test project, and then
on a large program (R31), and gives the measures of section 5 against the way of
today. A decision with no measure yet is a proposal. A decision whose probe does
not show the benefit is changed or set aside. Each design document holds a
table of its decisions, with the requirements, the probe and the result of each
(section 12 of `documentation/design/shared-compile.md`). Today the scripts of
`documentation/study/probe/` measured the decisions of §11.6 and §11.7, and the tables of §11.3
hold the measures of the shapes of the product.

## 3. The first goal and the weights

**The first goal: CompilerServer.jl replaces the merged branch on our Julia
fork, sooner rather than later** (the owner, 2026-12-06). The merged branch is
the reactive compiler of the branch `merged-next` (§7 of
`documentation/design/architecture.md`). When the goal is reached, the fork holds only the
changes of `documentation/design/julia-changes.md`, and the users of the merged branch build
with this package. The plans serve this goal first.

**The goal is reached** (2026-12-07). The builds of projectured and of the
omnet IDE compile with this package, the builder of projectured-julia holds no
code for the merged branch, and the owner closed the plan of the switch.

**The next first goal: a test starts from the image of the compiler server**
(the owner, 2026-12-07: "yes", the answer to the question "Do you agree that
the next first goal is "a test starts from the image of the compiler server",
with the move of the tests to our Julia as its first step?"). That first step
is done: since 2026-12-08 each test run of a worktree of projectured-julia and
of omnet-julia uses our Julia, and the Julia of the merged branch left the
machine. Its plan is
`plan/done/the-tests-run-on-the-julia-of-the-compiler-server.md` of
projectured-julia (D25 of the plan of the switch). The goal itself has no plan
yet.

The conditions of the switch, the measures and the work are in the plan
`plan/done/projectured-and-the-omnet-ide-build-with-the-compiler-server.md`
of the repository projectured-julia.

**The weights that the owner decided already.** The plan of the switch holds
these decisions of the owner (its D2 to D4, D9, D11 and D13, of 2026-12-04):

- **R1 and R23: a minimal Julia.** D2: "The compiler server is a separate
  project and it should stay like that, all fancy code goes there." D3: "This
  should be minimal, so we can easily update to upstream changes."
- **R1 weighs more than R26.** The image format of upstream is the limit for
  the start, and our Julia carries no change of its own for the start (D9).
  The start gets faster with the release of Julia 1.15 (D11).
- **R3 and R5 weigh more than R4.** A change that lowers the memory does not
  use fewer threads, and it does not make the build much slower (D4: "I don't
  want to make the build slower by reducing the number of threads"). So the
  build sets no heap limit (D13).
- **The switch does not need the bytes of a whole build** (the owner,
  2026-12-06: "relax M8"). For the builds of the switch R19 holds, and R20
  holds for each of them.

**The tiers** (the owner, 2026-12-06). When two requirements oppose each
other, the one of the higher tier weighs more. Inside a tier, an order holds
where a decision above names it. The first goal comes before the tiers.

1. R3, with R5, which serves it; R4, below R3 and R5 (D4); R1, with R22 and
   R23 (D2, D3); R6.
2. R7, R8, R9 and R34: reuse, and many agents on one machine. R21, R28 and
   R29: no refusal, no damage, many at the same time. R27: fast code. R17 and
   R18: the reference modes. R2. R30: reports. R26, below R1 (D9).
3. R10 and R11: size. R12 and R13: the disk. R14, R15 and R16: the running
   program. R24: between machines. R33: the tools of Julia. R32 for macOS
   and Windows.

R20 is a rule, so it has no tier. R19 allows, and it asks for nothing. R31
holds for each requirement. R35 also holds for each requirement (the owner,
2026-12-06: "Applies to every requirement"): the measure of a decision covers
each requirement that it serves or costs, and R35 has no tier. R36 has no
tier yet (section 6).

## 4. How the requirements relate

The sections (§) are those of `documentation/design/architecture.md`.

### 4.1 Requirements that serve each other

- **R6 to R9 are one goal, seen from four sides.** R6 is the property: the
  work follows the edit. R7 is reuse in time, and R8 is reuse in space. R9 is
  the mechanism of both: a key from content finds a result, whatever build
  made it. R6 can hold with no store. The server of the merged branch is
  incremental because it holds the program in its memory (§7).
  CompilerServer.jl keeps its results in a store (§8).
- **R9 is wider than R7 and R8.** It also counts work that one cycle does two
  times. Today the loaded process infers the cone, and then each writer loads,
  evaluates and infers its whole package again (§10). And a part saves only
  the work of LLVM, which is a quarter of a package writer and a third of an
  executable build (§10): the load and the inference are paid again.
- **R24 is R8 between machines.** It needs the same keys on each machine.
- **R17 serves R9 and R24.** A key from content needs a result that does not
  depend on the history of the process or on its folder. Two facts: Julia
  names a closure by what the process evaluated before, so 576 parts of each
  edit could not go from the loaded process to a writer (§11.5). The debug
  information named the folder of the worktree in 841 of 1,627 parts, until
  change 10 of `documentation/design/julia-changes.md`.
- **R17 and R18 serve R20.** A fault shows as bytes that differ, or as a
  product that differs from stock.
- **R20 bounds R19.** A free build may give other bytes, and never another
  program.
- **R14 and R15 can serve R9.** Code that a running process needs can come
  from the store and not from its JIT: `jl_install_objects` (change 3) links
  parts into a running process with no LLVM. No product uses it yet.
- **R25 serves R12.**
- **R30 serves each plan.** A build that reports its numbers gives the
  measures of section 5.
- **R30 serves R36.** The record of the builds holds the time of each step of
  the last build, so the console can show it beside the clock of the same
  step.
- **R5 serves R3**, where the work can run in parallel.
- **R6 to R9 serve R34.** Work that a build does not do costs no processor
  time.
- **R1 and R2 mostly serve each other.** A stage that stock Julia does needs no
  change of Julia.
- **Section 5 and R30 serve R35.** A probe gives its numbers by the measures of
  section 5. A build that reports them (R30) gives them with no probe of its
  own.

### 4.2 Trade-offs

| requirements | how they oppose | what the docs measured |
|---|---|---|
| R1, R2 against R3, R6 | Stock Julia makes each product in one process that does all seven stages (§3). A fast way needs hooks into the stages, or a writer of its own. | The merged branch is fast with about 4,600 lines of C, which upstream will not take (§7.6). With the stock image writer, the write of the whole image of projectured takes 29 s for each edit (§11.6). |
| R20 against R3 | A check of a build costs time. | A file of changes for a new body of a kernel function of projectured took 6.8 s, and 16.4 s with the two checks (§11.3). |
| R21 against R3 | The slower way can be very slow. | When an edit of projectured needs a load of the sources, the build takes about 15 minutes, in a job of 30 GB (§11.6). A name that leaves an export line took this way; with the replay of the shown names it gives a file of changes in 33.4 s (§11.6). |
| R28 against R3 | The trial of an edit costs time. | The apply of an edit of the body of a leaf function takes 0.32 s, of which the trial takes 0.09 s (§11.3). Before the rule of the reach, the trial took 2.1 s (§8.5). |
| R29 against R3 | One build at a time for one store: a second build waits. | Two commands at the same time run one build after the other (§11.7). |
| R3 against R4 | Less memory can cost time. A process that stays costs memory, to save the time of a load. | A heap limit of 2 times the live data lowered the largest process from 2,530 to 2,857 MiB to 2,161 MiB, and it added 71 s to a build of 144 s (§11.3). The two do not always oppose: the groups of the driver gave 144 s against 162 s, and a peak of 3,740 MiB against 5,143 MiB (§11.3). |
| R5 against R34 | Work in parallel costs work of its own: the split of the work and the join of the results. And one build that takes each core leaves no core to the other builds of the machine. | Not measured. |
| R5 against R4 | Work in parallel holds the data of more work at once. | Not measured. |
| R5 against R3 | The fast trial of an apply needs a fork, and the fork needs one thread. | The trial by a fork works only on Linux, in a process with one Julia thread and one GC thread (§11.4). |
| R32 against R3 | With no fork, each check of an apply starts a new process that loads the project. | 4.5 s for each check on the small test project, and minutes for a large project (§8.5). |
| R4 against R17 | An order of the work that saves memory gives another order of the bytes. | With the groups of the driver, the order of the functions in the image follows the order of the work, so two such images do not have the same bytes (§11.3). |
| R7, R8, R9, R24 against R20 | A result serves another version only when its record names each thing that its code depends on. A record that misses one gives wrong code, with no error. | Not measured. A known gap: the install of a part does not check the identity of the code yet, so it can take a part whose inlined callee of a callee changed (`documentation/design/compile-apart.md`, open question 4). The modes of R17 and R18 find such a fault. |
| R8, R9 against R1 | Julia names a closure by what the process evaluated before, so a part of the server does not serve a build in another process. | 576 parts of each edit (§11.5). The ways: two small changes of Julia, a change of its lowering, or a server that writes its products itself. |
| R4 against R3, for the servers | A server for each worktree pays its resident memory once for each. One server for several worktrees moves between their versions at each request. | Not measured. |
| R7, R9 against R3, R13 | A small unit of reuse finds more to reuse, and it costs a check and a file for each unit. | The check of the records of 127,000 parts takes 38 s on projectured (§11.3). The linker of the image of the omnet IDE reads up to 130,042 object files (§11.3). |
| R7, R8, R9 against R12 | Each kept result costs disk until a cleanup removes it. | Not measured. |
| R25 against R7, R8 | A cleanup removes results that a later build could use. | Today a part stays for a grace time of 7 days after the last build that took it (`src/store.jl`). |
| R24 against R27 | Results that machines share need one processor target, and code for a generic target can be slower than code for the processor of the machine. | Not measured. |
| R3 against R10 | A small file beside the image is fast to write, and the image keeps the old code. | The file of changes takes 0.3 to 1.4 s for an edit of the small test project, and the image keeps the old code until the next whole build (shape 3, §11.3). |
| R3, R10 against R26 | A small file beside the image costs time at each start. | The overlay of the merged branch: a start of 110 ms against 60 ms with the image alone (projectured). The file of changes: 0 to 15 ms more (the small test project; §11.6). |
| R15 against R26, R3, R10 | Code that no build compiled makes its first call slow. Code that a build compiles ahead makes the build longer and the image larger. | Not measured. |
| R14 against R20 | With the full promise, a running process rejects each edit after which its data is not that of a fresh load. With the weaker promise, it takes more edits, and it holds data that the old code made. | Not measured. |
| R14, R15 against R10 | Compile at the first call, and new code in a running process, need the compiler in the program, or a process of the system that serves it. The executable with no compiler (R10) is smaller, and it gets the code of a first call only from such a process. | Not measured. |
| R14, R15 against R16 | Code that a process compiles or takes while it runs is in its own memory. Only the code that the file of an image maps can be shared. | A process with the image of projectured has 0.81 GB resident at its start. How much two processes share is not measured (§11.7). |
| R6, R9 against R10, R27 | Code in many small units has a cost in size and at run time. | An image with parts has a compile unit of debug information for each part: 4.5 MB more in the executable of the test project, and the first stack trace takes 49.4 ms and 69 MiB against 35.9 ms and 34 MiB of stock (`documentation/design/julia-changes.md`, group 4). |
| R14, R15, R27 against R1 | Code that the JIT links object by object needed a change of Julia to run fast. | A throw through 223 frames in a process with 80,000 compiled functions took 269.86 ms, and 0.37 ms with change 27 (`documentation/design/julia-changes.md`). |
| R17, R18 against R1 | Equal bytes need changes of Julia. | Changes 12 and 13, and the option `--deterministic-object-ids` (`documentation/design/julia-changes.md`, group 2). |
| R17, R18 against R3 | Equal bytes need fixed orders and fixed ids; a fast way can need other ones. | R19 is for this case: a fast way need not hold R17 and R18, and the modes of R17 and R18 check it. |
| R10, R11 against R1 | Some gains of size need changes of Julia. | Changes 7, 8 and 9 made the image of the test project 211.0 MB, against 244.9 MB (`documentation/design/julia-changes.md`). |
| R30 against R3, R4 | A report costs time and memory. | Not measured. The memory log is off by default. |
| R36 against R3, R4 | A child process that reports during a step, and a line that is drawn each second, cost time and memory. | Not measured apart. With the progress, no stage of a first build of projectured or of the omnet IDE took longer than in the record of the build before, under other conditions (`plan/done/a-build-shows-what-it-does.md`, step 6). |
| R33 against R7, R16 | The measure of code coverage needs code with counters, which no image holds. | Not measured (§11.7). |
| R35 against R3 and the first goal | A probe costs time before a decision, and the first goal asks for the switch sooner rather than later. A probe on a large program takes longer than one on the test project (R31). | Not measured. |

## 5. The measures

| requirement | measure | the tool today |
|---|---|---|
| R1 | the lines that the Julia branch adds, and the files that it changes | the sums in `documentation/design/julia-changes.md` |
| R2 | each stage that the package does in place of Julia | none |
| R3 | the wall time of each kind of build, and of each step | `bench/history_run.jl`, `bench/land_run.jl`, the record of the builds |
| R4 | the peak and the average of the memory of the job (the anonymous memory of its control group), and the largest resident size of one process (`VmHWM`); the resident size of each server between builds | the peaks: `src/memory.jl`, `bench/build_memory.jl`, `bench/land_run.jl`; the average: none; a server: its `status` request (`src/server.jl`) |
| R5 | the processor time of a build, against its wall time times its cores | by hand (the tables of §11.3) |
| R34 | the processor time of each build; the cycles that the agents of one machine finish in one hour | the harness of `bench/run.jl` (2, 4 and 8 worktrees at the same time) |
| R35 | the decisions of each design document that have a probe and its result, against all its decisions | the tables of decisions of the design documents; the scripts of `documentation/study/probe/` |
| R6 | the functions that a build infers and compiles after an edit, against the cone | the rows of a run: the new parts, the functions that LLVM compiled |
| R7 | the parts that a build took, and those that it made | the manifest of a product |
| R8 | the functions that a new worktree of a built commit compiles (none today, §8.3) | `bench/run.jl` |
| R9 | the work that one cycle does two times: evaluations, inferences, compiles | none |
| R10 | the bytes of the image and of the app folder | by hand |
| R11 | the bytes of the `.ji` and `.so` files, against stock | by hand |
| R12 | the bytes of the store, the base folders and the work folders | none |
| R13 | the bytes and the files that a build reads and writes | none |
| R14 | the time from an edit to the new code in a running process; the edits that a process took, and those that it rejected | none: not built |
| R15 | the time of the first call of code that no build compiled | none |
| R16 | the proportional size (`Pss`) of the processes of one image, against their resident size | `bench/land_run.jl` sums the proportional sizes; the share: none |
| R17 | the bytes of two builds of the same inputs | the gates that compare bytes (`test/gates/link_cascade.jl`); `bench/image_log.jl` for the objects that differ |
| R18 | the product of the mode, against that of stock | none for a whole product; the harness compares the stack trace with stock |
| R19 | none: R19 allows, and it asks for nothing | |
| R20 | the digest of the program after each commit, against a fresh load; the output of a product, against a session of the sources | `bench/history_run.jl`; the gates of the executable, of the file of changes and of the project run |
| R21 | the edits that a run refuses, and the way of each build | the rows of a run; `builds.txt` |
| R22 | the changes with a pull request upstream, open or merged | the column "upstream" of `documentation/design/julia-changes.md` (group 2 only) |
| R23 | the newest Julia on which the unit tests and the gates pass | none |
| R24 | the results that a build takes from another machine | none: not built |
| R25 | the bytes of the store, against the bytes that the products of now name | none |
| R26 | the time of a start (the median of 10 starts) and of a first call | by hand (§11.3) |
| R27 | the time of a workload in a program of a fast way, against stock | none |
| R28 | the server and the store after a process is killed in each step | none |
| R29 | builds and processes at the same time on one store, each with a correct result | `test/gates/project_run.jl` |
| R30 | the numbers of R30 that each build reports | the record of the builds |
| R36 | the longest time with no change of the console in a build | by hand: a build in a terminal that `script --log-timing` records, and the longest time between two outputs |
| R31 | the measures of R3, R4 and R20 on projectured and on the omnet IDE | by hand (§11.3) |
| R32 | the platforms on which the unit tests and the gates pass | Linux x86-64 |
| R33 | the tools of Julia that work with a product | none |

## 6. Open questions

The owner answers them one by one. An answer goes into its requirement, and
its question leaves this list.

1. **The tier of R36.** The owner gave the requirement on 2026-12-07 and set
   no tier for it. The proposal of the assistant: tier 2, beside R30, because
   the two are reports of a build.
